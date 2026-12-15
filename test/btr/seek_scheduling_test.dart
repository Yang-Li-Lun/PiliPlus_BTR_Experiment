import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/services/btr/metrics.dart';
import 'package:PiliPlus/services/btr/policy.dart';
import 'package:PiliPlus/services/btr/proxy_capacity.dart';
import 'package:PiliPlus/services/btr/scheduler.dart';
import 'package:PiliPlus/services/btr/transport.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart';

import 'demand_lifecycle_test.dart' show waitUntil;
import 'fake_cdn.dart';

void main() {
  final bytes = Uint8List.fromList(
    List.generate(6 * 1024 * 1024, (i) => i % 251),
  );
  late FakeCdn cdn;
  late BtrScheduler scheduler;
  late BtrMetrics metrics;
  late BtrTransport transport;
  late String url;
  Future<void> setup(Duration attempt) async {
    cdn = FakeCdn(bytes);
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
        attemptTimeout: attempt,
        stallTimeout: const Duration(seconds: 3),
      ),
    );
    url = (await transport.start([
      BtrTrackSpec(
        kind: 'video',
        urls: ['https://origin.bilivideo.com/video.m4s'],
      ),
    ]))['video']!;
    await transport.tracks['video']!.initialize();
  }

  tearDown(() async {
    await transport.close();
    await cdn.close();
  });

  const block = 65536;
  const gap = 2 * block;

  Future<void> refill() async {
    await setup(const Duration(seconds: 5));
    transport.adaptive
      ..connectionBps = 100 * 1024 * 1024
      ..demand(playing: true, buffering: false, ahead: 3);
  }

  for (final corrupt in [false, true]) {
    test(
      'mid-stream rescue verifies the previous boundary (corrupt: $corrupt)',
      () async {
        await refill();
        final release = Completer<void>();
        var overlap = 0;
        cdn.handler = (r, range, _) async {
          if (range.start == gap) await release.future;
          if (range.start >= gap || range.end < gap) return false;
          overlap = gap - range.start;
          if (!corrupt) return false;
          r.response.statusCode = 206;
          r.response.contentLength = range.length;
          r.response.headers
            ..set('etag', '"fixture-v1"')
            ..set(
              'content-range',
              'bytes ${range.start}-${range.end}/${bytes.length}',
            );
          final data = bytes.sublist(range.start, range.end + 1);
          data[overlap - 1] ^= 1;
          r.response.add(data);
          await r.response.close();
          return true;
        };
        final read = fetchLocal(
          url,
          range: 'bytes=$block-${gap + 4 * block - 1}',
        );
        try {
          if (corrupt) {
            await expectLater(read, throwsA(anything));
            expect(transport.tracks['video']!.terminal, isTrue);
            expect(metrics.deliveredBytes, block);
          } else {
            expect(
              await read.timeout(const Duration(seconds: 2)),
              orderedEquals(bytes.sublist(block, gap + 4 * block)),
            );
            await transport.settled;
            expect(metrics.deliveredBytes, 5 * block);
          }
          expect(overlap, inInclusiveRange(1, 4096));
          expect(cdn.requests.last.$3, '"fixture-v1"');
          expect(cdn.requests.map((r) => r.$1).toSet(), hasLength(1));
          expect(metrics.hedges, 1);
        } finally {
          release.complete();
          await transport.settled;
        }
        expect(scheduler.active, 0);
      },
    );
  }

  test(
    'a partial head reaches the reader before the rest of the range',
    () async {
      await refill();
      final release = Completer<void>();
      final flushed = Completer<void>();
      cdn.handler = (r, range, _) async {
        if (range.start != gap || flushed.isCompleted) {
          if (range.end >= gap) await release.future;
          return false;
        }
        r.response.statusCode = 206;
        r.response.contentLength = range.length;
        r.response.headers
          ..set('etag', '"fixture-v1"')
          ..set(
            'content-range',
            'bytes ${range.start}-${range.end}/${bytes.length}',
          );
        r.response.add(bytes.sublist(gap, gap + block));
        await r.response.flush();
        flushed.complete();
        await release.future;
        r.response.add(bytes.sublist(gap + block, range.end + 1));
        await r.response.close();
        return true;
      };
      final read = fetchLocal(
        url,
        range: 'bytes=$block-${gap + 4 * block - 1}',
      );
      try {
        await flushed.future.timeout(const Duration(seconds: 2));
        await waitUntil(() => metrics.deliveredBytes == 2 * block)
            .timeout(const Duration(seconds: 1));
      } finally {
        release.complete();
        expect(
          await read,
          orderedEquals(bytes.sublist(block, gap + 4 * block)),
        );
      }
      await transport.settled;
      expect(metrics.deliveredBytes, 5 * block);
      expect(scheduler.active, 0);
    },
  );

  test(
    'a rescue continues a partially delivered piece without replay',
    () async {
      await refill();
      final release = Completer<void>();
      final prefix = Completer<void>();
      cdn.handler = (r, range, _) async {
        if (range.start != gap || prefix.isCompleted) return false;
        r.response.statusCode = 206;
        r.response.contentLength = range.length;
        r.response.headers
          ..set('etag', '"fixture-v1"')
          ..set(
            'content-range',
            'bytes ${range.start}-${range.end}/${bytes.length}',
          );
        r.response.add(bytes.sublist(gap, gap + block));
        await r.response.flush();
        prefix.complete();
        await release.future;
        r.response.deadline = Duration.zero;
        return true;
      };
      try {
        final read = fetchLocal(
          url,
          range: 'bytes=$block-${gap + 4 * block - 1}',
        );
        expect(
          await read.timeout(const Duration(seconds: 3)),
          orderedEquals(bytes.sublist(block, gap + 4 * block)),
        );
        await transport.settled;
        expect(prefix.isCompleted, isTrue);
        expect(cdn.requests.last.$2.start, gap + block);
        expect(cdn.requests.last.$3, '"fixture-v1"');
        expect(metrics.resumedBytes, block);
        expect(metrics.deliveredBytes, 5 * block);
        expect(metrics.terminalFailures, 0);
      } finally {
        release.complete();
      }
      expect(scheduler.active, 0);
    },
  );

  test(
    'a failed range can retry across the boundary without a new source',
    () async {
      await refill();
      cdn.handler = (r, range, _) async {
        if (range.start != gap) return false;
        r.response.statusCode = 503;
        await r.response.close();
        return true;
      };
      expect(
        await fetchLocal(url, range: 'bytes=$block-${gap + 4 * block - 1}'),
        orderedEquals(bytes.sublist(block, gap + 4 * block)),
      );
      await transport.settled;
      expect(cdn.requests.last.$2.start, gap - 4096);
      expect(metrics.retries, 1);
      expect(metrics.deliveredBytes, 5 * block);
      expect(transport.interruptedRead, isNull);
      expect(scheduler.active, 0);
    },
  );

  test('a sole briefly blocked reader keeps its completed prefetch', () async {
    await setup(const Duration(seconds: 5));
    transport.adaptive.connectionBps = 100 * 1024 * 1024;
    final capacity = BtrProxyCapacity(), token = BtrCancel();
    final slot = capacity.admit()!;
    await slot.acquire(token);
    final entered = Completer<void>(),
        release = Completer<void>(),
        done = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      try {
        await transport.tracks['video']!.serve(
          GatedRequest(request, entered, release),
          slot: slot,
        );
      } finally {
        slot.close();
        done.complete();
      }
    });
    final before = metrics.networkBytes;
    final reading = fetchLocal(
      'http://127.0.0.1:${server.port}/sole',
      range: 'bytes=65536-3211263',
    );
    try {
      await entered.future;
      await waitUntil(() => capacity.suspensions > 0);
      expect(
        metrics.events.where((e) => e['event'] == 'prefetch-reclaimed'),
        isEmpty,
        reason: 'a short consumer pause with no competitor must not discard useful prefetch',
      );
      release.complete();
      expect(await reading, orderedEquals(bytes.sublist(65536, 3211264)));
      await done.future;
      expect(metrics.networkBytes - before, 3211264 - 65536);
    } finally {
      if (!release.isCompleted) release.complete();
      await reading;
      await done.future;
      await server.close(force: true);
    }
  });

  test('progress above continuous playback demand does not hedge a burst-speed estimate', () async {
    await setup(const Duration(seconds: 5));
    transport.adaptive.connectionBps = 100 * 1024 * 1024;
    // Also run this scenario against the unchanged diagnostic source.
    try {
      (transport.adaptive as dynamic).durationSeconds = 60.0;
    } on NoSuchMethodError {
      /* older version has no demand estimate */
    }
    cdn.handler = (r, range, _) async {
      r.response.statusCode = 206;
      r.response.contentLength = range.length;
      r.response.headers
        ..set('etag', '"fixture-v1"')
        ..set(
          'content-range',
          'bytes ${range.start}-${range.end}/${bytes.length}',
        );
      for (var cursor = range.start; cursor <= range.end; cursor += 65536) {
        await Future<void>.delayed(const Duration(milliseconds: 55));
        final end = (cursor + 65536).clamp(0, range.end + 1);
        r.response.add(Uint8List.sublistView(bytes, cursor, end));
        await r.response.flush();
      }
      await r.response.close();
      return true;
    };
    final before = metrics.networkBytes;
    final elapsed = Stopwatch()..start();
    final result = await fetchLocal(url, range: 'bytes=65536-1179647');
    stdout.writeln(
      'delivery-observation ${jsonEncode({
        'usefulBytes': result.length,
        'upstreamBodyBytes': metrics.networkBytes - before,
        'elapsedMs': elapsed.elapsedMilliseconds,
        'hedges': metrics.hedges,
        'resumes': metrics.resumes,
      })}',
    );
    expect(result, orderedEquals(bytes.sublist(65536, 1179648)));
    expect(metrics.hedges, 0);
    expect(metrics.networkBytes - before, result.length);
  });

  test('refill can occupy all video slots within the byte window', () async {
    await setup(const Duration(seconds: 5));
    scheduler.limit = 12;
    transport.adaptive
      ..connectionBps = 100 * 1024 * 1024
      ..demand(playing: true, buffering: false, ahead: 16);
    final release = Completer<void>();
    cdn.handler = (_, _, _) async {
      await release.future;
      return false;
    };
    final read = fetchLocal(url, range: 'bytes=65536-');
    try {
      await waitUntil(() => scheduler.videoActive == 10);
    } finally {
      release.complete();
    }
    expect(await read, bytes.sublist(65536));
    expect(transport.tracks['video']!.peakReservedBytes, 4 * 1024 * 1024);
    expect(scheduler.active, 0);
  });

  test(
    'a sole reader uses the original full window without raising the cap',
    () async {
      await setup(const Duration(seconds: 5));
      // Keep the piece at its 1 MiB cap despite noisy loopback timing samples.
      transport.adaptive.connectionBps = 100 * 1024 * 1024;
      expect(
        await fetchLocal(url, range: 'bytes=65536-'),
        bytes.sublist(65536),
      );
      expect(
        transport.tracks['video']!.peakReservedBytes,
        4 * 1024 * 1024,
        reason: 'idle handler head slots unnecessarily reduce steady prefetch',
      );
    },
  );

  test(
    'late exhausted old GETs cannot terminate a successful newer generation',
    () async {
      await setup(const Duration(seconds: 5));
      final gate = Completer<void>();
      cdn.handler = (r, range, n) async {
        if (range.start >= 4 * 1024 * 1024) return false;
        await gate.future;
        r.response.statusCode = 503;
        await r.response.close();
        return true;
      };
      final old = [
        for (var i = 1; i <= 3; i++)
          expectLater(
            fetchLocal(url, range: 'bytes=${i * 65536}-${(i + 1) * 65536 - 1}'),
            throwsA(anything),
          ),
      ];
      try {
        await waitUntil(() => transport.snapshot()['activeProxyHandlers'] == 3);
        transport.seek();
        expect(
          await fetchLocal(url, range: 'bytes=4194304-4259839'),
          bytes.sublist(4194304, 4259840),
        );
      } finally {
        gate.complete();
        await Future.wait(old);
      }
      await transport.settled;
      expect(transport.tracks['video']!.terminal, false);
      expect(transport.currentReadFailureAt, isNull);
      expect(
        await fetchLocal(url, range: 'bytes=4194304-4259839'),
        bytes.sublist(4194304, 4259840),
      );
    },
  );

  test(
    'scheduler wait does not consume an upstream attempt or retry',
    () async {
      await setup(const Duration(milliseconds: 100));
      final token = BtrCancel();
      final releases = <void Function()>[];
      for (var i = 0; i < 7; i++) {
        releases.add(
          await scheduler.acquire(token, audio: false, priority: () => 500),
        );
      }
      final downloading = fetchLocal(url, range: 'bytes=65536-131071');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      for (final release in releases) {
        release();
      }
      expect(await downloading, bytes.sublist(65536, 131072));
      expect(metrics.requestFailures, 0);
      expect(metrics.retries, 0);
    },
  );

  for (final notifySeek in [false, true]) {
    test(
      'new GET reclaims speculation and completes both; seek=$notifySeek',
      () async {
        await setup(const Duration(seconds: 5));
        transport.adaptive.connectionBps = 65536 / .6;
        final releaseOld = Completer<void>();
        cdn.handler = (r, range, n) async {
          if (range.start < 3 * 1024 * 1024) await releaseOld.future;
          return false;
        };
        final old = fetchLocal(url, range: 'bytes=65536-2097151');
        // Observe old prefetch plus its head hedge occupying all video slots.
        try {
          await waitUntil(() => scheduler.videoActive == 7);
          if (notifySeek) transport.seek();
          final fresh = await fetchLocal(
            url,
            range: 'bytes=4194304-4259839',
          ).timeout(const Duration(milliseconds: 700));
          expect(fresh, bytes.sublist(4194304, 4259840));
          expect(
            metrics.cancellations,
            0,
            reason: 'old HTTP demand remains valid',
          );
          expect(metrics.requestFailures, 0);
        } finally {
          releaseOld.complete();
          expect(await old, bytes.sublist(65536, 2097152));
        }
        await transport.settled;
        expect(scheduler.active, 0);
        expect(scheduler.queued, 0);
        expect(
          transport.tracks['video']!.peakReservedBytes,
          lessThanOrEqualTo(4 * 1024 * 1024),
        );
      },
    );
  }

  test(
    'new GET retains one completed prefetch piece for the active old reader',
    () async {
      await setup(const Duration(seconds: 5));
      transport.adaptive.connectionBps = 1024 * 1024 / .6;
      final entered = Completer<void>(), release = Completer<void>();
      final oldDone = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await transport.tracks['video']!.serve(
          GatedRequest(request, entered, release),
        );
        oldDone.complete();
      });
      final old = fetchLocal(
        'http://127.0.0.1:${server.port}/old',
        range: 'bytes=65536-2162687',
      );
      try {
        await entered.future;
        await waitUntil(() => scheduler.active == 0);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        transport.seek();
        expect(
          await fetchLocal(url, range: 'bytes=4194304-4259839'),
          bytes.sublist(4194304, 4259840),
        );
        release.complete();
        expect(await old, bytes.sublist(65536, 2162688));
        await oldDone.future;
        final firstPrefetch = cdn.requests.where((r) => r.$2.start == 131072);
        expect(
          firstPrefetch,
          hasLength(1),
          reason: 'validated completed prefix was downloaded twice',
        );
        expect(
          transport.tracks['video']!.peakReservedBytes,
          lessThanOrEqualTo(4 * 1024 * 1024),
        );
      } finally {
        if (!release.isCompleted) release.complete();
        await old;
        await server.close(force: true);
      }
    },
  );

  test(
    'rebalancing cannot discard an observed speculative identity violation',
    () async {
      await setup(const Duration(seconds: 5));
      transport.adaptive.connectionBps = 1024 * 1024 / .6;
      final gate = Completer<void>();
      cdn.handler = (r, range, _) async {
        if (range.start == 65536) await gate.future;
        if (range.start == 131072) {
          r.response.statusCode = 206;
          r.response.headers.set(
            'content-range',
            'bytes ${range.start}-${range.end}/${bytes.length}',
          );
          r.response.headers.set('etag', '"changed-identity"');
          r.response.contentLength = range.length;
          r.response.add(bytes.sublist(range.start, range.end + 1));
          await r.response.close();
          return true;
        }
        return false;
      };
      final old = fetchLocal(
        url,
        range: 'bytes=65536-2097151',
      ).then<bool>((_) => true, onError: (Object _) => false);
      try {
        await waitUntil(() => metrics.requestFailures > 0);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final fresh = await fetchLocal(
          url,
          range: 'bytes=4194304-4259839',
        ).then<bool>((_) => true, onError: (Object _) => false);
        expect(
          fresh,
          false,
          reason: 'rebalance hid a known identity contradiction',
        );
        expect(transport.tracks['video']!.terminal, true);
        expect(metrics.terminalFailures, 1);
      } finally {
        gate.complete();
        await old;
      }
      await transport.settled;
      expect(scheduler.active, 0);
      expect(scheduler.queued, 0);
    },
  );
}

class GatedRequest implements HttpRequest {
  GatedRequest(this.inner, Completer<void> entered, Completer<void> release)
    : response = GatedResponse(inner.response, entered, release);
  final HttpRequest inner;
  @override
  final HttpResponse response;
  @override
  String get method => inner.method;
  @override
  HttpHeaders get headers => inner.headers;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class GatedResponse implements HttpResponse {
  GatedResponse(this.inner, this.entered, this.release);
  final HttpResponse inner;
  final Completer<void> entered, release;
  @override
  HttpHeaders get headers => inner.headers;
  @override
  Future get done => inner.done;
  @override
  set statusCode(int v) => inner.statusCode = v;
  @override
  set contentLength(int v) => inner.contentLength = v;
  @override
  set deadline(Duration? v) => inner.deadline = v;
  @override
  void add(List<int> bytes) => inner.add(bytes);
  @override
  Future<void> close() async {
    await inner.close();
  }

  @override
  Future<void> flush() async {
    await inner.flush();
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
