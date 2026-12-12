import 'dart:async';
import 'dart:typed_data';

import 'package:PiliPlus/services/btr/metrics.dart';
import 'package:PiliPlus/services/btr/policy.dart';
import 'package:PiliPlus/services/btr/scheduler.dart';
import 'package:PiliPlus/services/btr/seek_index.dart';
import 'package:PiliPlus/services/btr/transport.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart';

import 'demand_lifecycle_test.dart' show waitUntil;
import 'fake_cdn.dart';

const head = 65536;
const segment = 4 * head;

// Two consecutive media segments, with media starting beyond the discovery
// sample. Exercise different time scales and offsets for video and audio.
Uint8List fixture({bool wide = false}) {
  final bytes = Uint8List(12 * head);
  for (var i = 128; i < bytes.length; i++) {
    bytes[i] = (i + (wide ? 71 : 0)) % 251;
  }
  final data = ByteData.sublistView(bytes);
  final end = wide ? 72 : 64;
  final scale = wide ? 48000 : 1000;
  data
    ..setUint32(0, 8)
    ..setUint32(4, 0x66747970)
    ..setUint32(8, end - 8)
    ..setUint32(12, 0x73696478)
    ..setUint8(16, wide ? 1 : 0)
    ..setUint32(24, scale)
    ..setUint32(wide ? 40 : 32, head - end)
    ..setUint16(end - 26, 2)
    ..setUint32(end - 24, wide ? 2 * head : segment)
    ..setUint32(end - 20, 10 * scale)
    ..setUint32(end - 12, segment)
    ..setUint32(end - 8, 15 * scale);
  return bytes;
}

void main() {
  test('flat sidx v0/v1, nonzero earliest time and bounded offsets', () {
    for (final wide in [false, true]) {
      final bytes = fixture(wide: wide);
      ByteData.sublistView(bytes)
          .setUint32(wide ? 32 : 28, wide ? 48000 : 1000);
      final index = BtrSeekIndex.parse(bytes, bytes.length)!;
      expect(index.byteAt(Duration.zero), isNull);
      expect(index.byteAt(const Duration(seconds: 1)), head);
      expect(index.byteAt(const Duration(milliseconds: 10999)), head);
      expect(
        index.byteAt(const Duration(seconds: 11)),
        wide ? 3 * head : 5 * head,
      );
      expect(index.byteAt(const Duration(seconds: 26)), isNull);
    }
  });

  test('malformed, truncated, nested and out-of-file indexes are ignored', () {
    final bytes = fixture();
    for (var i = 0; i < 64; i++) {
      expect(
        BtrSeekIndex.parse(Uint8List.sublistView(bytes, 0, i), bytes.length),
        isNull,
      );
    }
    for (final (offset, value) in [
      (0, 0),
      (8, 16),
      (16, 0x02000000),
      (24, 0),
      (32, 0xffffffff),
      (40, 0x80000001),
      (44, 0),
      (52, 0x7fffffff),
    ]) {
      final invalid = fixture();
      ByteData.sublistView(invalid).setUint32(offset, value);
      expect(BtrSeekIndex.parse(invalid, invalid.length), isNull);
    }
  });

  group('fast play over real loopback HTTP', () {
    late FakeCdn cdn;
    late BtrScheduler scheduler;
    late BtrMetrics metrics;
    late BtrTransport transport;
    late Map<String, String> urls;
    final video = fixture(), audio = fixture(wide: true);
    const target = Duration(seconds: 12);
    setUp(() async {
      cdn = FakeCdn(video)..audioBytes = audio;
      await cdn.start();
      scheduler = BtrScheduler();
      metrics = BtrMetrics(BtrMode.combined);
      transport = BtrTransport(
        mode: BtrMode.combined,
        metrics: metrics,
        scheduler: scheduler,
        network: FakeNetwork(
          scheduler,
          metrics,
          cdn,
          stallTimeout: const Duration(seconds: 2),
        ),
      );
      urls = await transport.start([
        for (final kind in ['video', 'audio'])
          BtrTrackSpec(
            kind: kind,
            urls: ['https://origin.bilivideo.com/$kind.m4s'],
          ),
      ]);
    });
    tearDown(() async {
      await transport.close();
      expect(scheduler.active, 0);
      expect(scheduler.queued, 0);
      await cdn.close();
    });

    Future<void> ready() async {
      transport.prime();
      await Future.wait(transport.tracks.values.map((t) => t.initialize()));
    }

    Future<Uint8List> fetch(String track, int offset, [int count = head]) =>
        fetchLocal(urls[track]!, range: 'bytes=$offset-${offset + count - 1}');
    int getHits() =>
        metrics.events.where((e) => e['event'] == 'seek-hint-hit').length;

    test(
      'discovery overlaps, slow audio does not block video or duplicate probes',
      () async {
        final gate = Completer<void>();
        cdn.handler = (r, range, n) async {
          if (r.uri.path.endsWith('/audio.m4s')) await gate.future;
          return false;
        };
        try {
          transport.prime();
          await waitUntil(() => cdn.requests.length >= 2);
          expect(
            cdn.requests.take(2).map((e) => e.$1.split('/').last).toSet(),
            {'video.m4s', 'audio.m4s'},
          );
          expect(
            await fetch('video', 0),
            orderedEquals(video.sublist(0, head)),
          );
          expect(transport.tracks['audio']!.sample, isNull);
        } finally {
          gate.complete();
        }
        expect(await fetch('audio', 0), orderedEquals(audio.sublist(0, head)));
        expect(
          cdn.requests.where((r) => r.$1.endsWith('/video.m4s')).length,
          1,
        );
      },
    );

    test('audio-only does not start a video request', () async {
      transport.prime(audioOnly: true);
      await transport.tracks['audio']!.initialize();
      expect(transport.tracks['video']!.selectionState, 'pending');
      expect(cdn.requests.every((e) => e.$1.endsWith('/audio.m4s')), isTrue);
    });

    test(
      'drag debounce and exact dual-track match reuse validated heads once',
      () async {
        await ready();
        final initial = cdn.requests.length;
        transport
          ..preview(const Duration(seconds: 4))
          ..preview(target);
        await waitUntil(
          () => cdn.requests.length == initial + 2 && scheduler.active == 0,
        );
        expect(cdn.requests.skip(initial).map((r) => r.$2.start).toSet(), {
          3 * head,
          5 * head,
        });
        expect(
          cdn.requests.skip(initial).every((r) => r.$3 == '"fixture-v1"'),
          isTrue,
        );
        transport.seek(target);
        expect(
          await fetch('video', 5 * head),
          orderedEquals(video.sublist(5 * head, 6 * head)),
        );
        expect(
          await fetch('audio', 3 * head, 4096),
          orderedEquals(audio.sublist(3 * head, 3 * head + 4096)),
        );
        expect(cdn.requests.length, initial + 2);
        expect(getHits(), 2);
      },
    );

    test('seek without dragging joins in-flight heads and preserves following bytes', () async {
      await ready();
      final gate = Completer<void>();
      cdn.handler = (r, range, n) async {
        if (range.start == 5 * head) await gate.future;
        return false;
      };
      try {
        transport.seek(target);
        final data = fetch('video', 5 * head, 5 * head);
        await waitUntil(() => cdn.requests.any((r) => r.$2.start == 6 * head));
        gate.complete();
        expect(await data, orderedEquals(video.sublist(5 * head, 10 * head)));
        expect(cdn.requests.where((r) => r.$2.start == 5 * head).length, 1);
        expect(getHits(), 1);
      } finally {
        if (!gate.isCompleted) gate.complete();
      }
    });

    test(
      'history primes both tracks; newer target cannot receive stale data',
      () async {
        transport.prime(start: target);
        await waitUntil(
          () =>
              cdn.requests.any((r) => r.$2.start == 3 * head) &&
              cdn.requests.any((r) => r.$2.start == 5 * head),
        );
        transport.seek(const Duration(seconds: 3));
        expect(
          await fetch('video', head),
          orderedEquals(video.sublist(head, 2 * head)),
        );
        expect(
          await fetch('audio', head),
          orderedEquals(audio.sublist(head, 2 * head)),
        );
        expect(getHits(), 2);
      },
    );

    test(
      'unknown identity uses direct response without speculative ranges',
      () async {
        cdn.etag = null;
        await ready();
        final count = cdn.requests.length;
        transport.seek(target);
        expect(
          await fetch('video', 5 * head),
          orderedEquals(video.sublist(5 * head, 6 * head)),
        );
        expect(cdn.requests.length, count + 1);
        expect(getHits(), 0);
      },
    );

    test(
      'wrong ETag on a hint never supplies bytes or bypasses validation',
      () async {
        await ready();
        cdn.etag = '"changed"';
        transport.seek(target);
        await waitUntil(
          () =>
              metrics.events
                  .where((e) => e['event'] == 'seek-hint-failed')
                  .length ==
              2,
        );
        await expectLater(fetch('video', 5 * head), throwsA(anything));
        expect(transport.tracks['video']!.terminal, isTrue);
        expect(getHits(), 0);
        expect(metrics.deliveredBytes, 0);
      },
    );

    test(
      'failed optional request falls back without interrupting the player',
      () async {
        await ready();
        var fail = true;
        cdn.handler = (request, range, n) async {
          if (!fail || range.start != 5 * head) return false;
          fail = false;
          request.response.statusCode = 503;
          await request.response.close();
          return true;
        };
        transport.seek(target);
        expect(
          await fetch('video', 5 * head),
          orderedEquals(video.sublist(5 * head, 6 * head)),
        );
        expect(metrics.terminalFailures, 0);
        expect(getHits(), 0);
      },
    );

    test(
      'a cached target skips speculation but still accepts actual GETs',
      () async {
        await ready();
        final count = cdn.requests.length;
        transport
          ..updateCacheHint(const Duration(seconds: 10), 5)
          ..seek(target);
        expect(
          await fetch('video', 5 * head),
          orderedEquals(video.sublist(5 * head, 6 * head)),
        );
        expect(getHits(), 0);
        expect(cdn.requests.length, count + 1);
      },
    );

    test('nonmatching range wins, pending hints cancel on close', () async {
      await ready();
      final gate = Completer<void>();
      cdn.handler = (r, range, n) async {
        if (range.start == 5 * head || range.start == 3 * head) {
          await gate.future;
        }
        return false;
      };
      try {
        transport.seek(target);
        await waitUntil(() => cdn.active == 2);
        expect(
          await fetch('video', 5 * head + 100),
          orderedEquals(video.sublist(5 * head + 100, 6 * head + 100)),
        );
        expect(getHits(), 0);
        await transport.close().timeout(const Duration(seconds: 1));
      } finally {
        gate.complete();
      }
    });
  });
}
