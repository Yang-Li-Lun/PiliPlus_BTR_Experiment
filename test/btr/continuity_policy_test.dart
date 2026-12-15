import 'dart:async';

import 'package:PiliPlus/services/btr/buffer_plan.dart';
import 'package:PiliPlus/services/btr/read_recovery.dart';
import 'package:PiliPlus/services/btr/recovery_budget.dart';
import 'package:PiliPlus/services/btr/scheduler.dart';
import 'package:PiliPlus/services/btr/source_prefetch.dart';
import 'package:PiliPlus/services/playback_seek_intent.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart';

void main() {
  test(
    'gradual track drain opens a trial before either track runs dry',
    () async {
      var now = 100000;
      final gate = BtrScheduler();
      final a = BtrAdaptive(gate, clock: () => now);
      final token = BtrCancel();
      final releases = [
        for (var i = 0; i < 6; i++)
          await gate.acquire(token, audio: false, priority: () => 1),
      ];
      for (var i = 0; i <= 6; i++) {
        now += 500;
        a
          ..delivered(100000)
          ..demand(
            playing: true,
            buffering: false,
            ahead: 48,
            videoAhead: 32 - i * .2,
            audioAhead: 48,
            rate: 2,
          );
      }
      expect(a.ahead, closeTo(15.4, .001));
      expect(a.remaining(audio: true), 24);
      expect(gate.limit, 12);
      a.sample(2000000, 500);
      expect(
        a.pieceSizeFor(audio: false, total: 100000000),
        equals((BtrAdaptive.windowBytes / 10).ceil()),
      );
      for (final release in releases) {
        release();
      }
    },
  );

  test(
    'stable refill, pauses, speed changes and stale samples reset drain',
    () async {
      var now = 100000;
      final gate = BtrScheduler();
      final a = BtrAdaptive(gate, clock: () => now);
      final token = BtrCancel();
      final releases = [
        for (var i = 0; i < 6; i++)
          await gate.acquire(token, audio: false, priority: () => 1),
      ];
      void tick(double? ahead, {double rate = 1, bool playing = true}) {
        now += 500;
        a
          ..delivered(100000)
          ..demand(
            playing: playing,
            buffering: false,
            ahead: ahead,
            rate: rate,
          );
      }

      for (var i = 0; i < 100; i++) {
        tick(16 - (i % 2) * .1);
      }
      tick(16, playing: false);
      tick(11);
      tick(11, rate: 2);
      a.resetDemand();
      tick(10, rate: 2);
      now += 5000;
      tick(8, rate: 2);
      tick(null);
      tick(3);
      expect(gate.limit, 8);
      for (final release in releases) {
        release();
      }
    },
  );

  test('stale advance data cannot prolong a terminal stream', () {
    final r = BtrReadRecovery();
    const at = Duration(seconds: 32);
    expect(r.canDrain(0, at, 20, 2), isTrue);
    expect(r.canDrain(1999, at, 20, 2), isTrue);
    expect(r.canDrain(2000, at, 20, 2), isFalse);
    expect(r.canDrain(2010, at, 3, 2), isFalse);
    expect(r.canDrain(2100, at, null, 1), isFalse);
    final tail = BtrReadRecovery();
    expect(
      tail.canDrain(
        0,
        at,
        0.8,
        2,
        duration: at + const Duration(milliseconds: 750),
      ),
      isTrue,
    );
    expect(tail.canDrain(500, at, 0.5, 2), isFalse);
  });

  test('a prefetched manifest never migrates into another selection', () async {
    final slot = BtrSourcePrefetch<String>();
    final pending = Completer<String>();
    slot.prime(1, () => pending.future);
    expect(slot.take(2), isNull);
    pending.complete('old');
    slot.prime(2, () async => 'fresh');
    expect(await slot.take(2), 'fresh');
    expect(slot.take(2), isNull);
    slot.prime(3, () async => throw StateError('network'));
    expect(await slot.take(3), isNull);
  });

  test(
    'one final valid position can confirm a seek within the last second',
    () {
      final intent = PlaybackSeekIntent()..reset(playing: true);
      const end = Duration(seconds: 100);
      const target = Duration(milliseconds: 99750);
      intent.sourceOpened(intent.beginSource(target));
      expect(intent.reachedTail(end, end), isFalse);
      intent.position(target, requireProgress: true);
      expect(intent.reachedTail(end, end), isTrue);
      expect(intent.acceptCompleted(end), isTrue);
    },
  );

  test('paused or suspended time never counts toward a seek deadline', () {
    final intent = PlaybackSeekIntent()..reset(playing: true);
    intent.sourceOpened(intent.beginSource(const Duration(seconds: 20)));
    bool stuck(int at) => intent.stalled(at, Duration.zero, eligible: true);
    expect(stuck(0), isFalse);
    expect(stuck(15000), isFalse);
    intent.requestPlaying(false);
    for (int i = 16; i <= 30; i++) {
      expect(stuck(i * 1000), isFalse);
    }
    intent.requestPlaying(true);
    expect(stuck(31000), isFalse);
  });

  test('both rate limits are bounded even after independent recoveries', () {
    int now = 0;
    final budget = BtrRecoveryBudget(clock: () => now);
    for (int i = 0; i < 3; i++) {
      expect(budget.trySpend(Duration.zero, freshSource: true), isTrue);
      for (int n = 0; n <= 60; n++) {
        budget.observe(
          healthy: true,
          position: Duration(milliseconds: now),
          speed: 1,
          failureAt: null,
        );
        now += 1000;
      }
    }
    expect(budget.nextRenewalDelay, isNull);
    expect(budget.trySpend(Duration.zero), isTrue);
    now = 600000;
    expect(budget.nextRenewalDelay, Duration.zero);
  });

  test(
    'verified settings reject silent writes but still fix other options',
    () {
      final options = {
        'cache': 'yes',
        'cache-secs': '60.000',
        'demuxer-max-bytes': '134217728',
      };
      final store = {'cache': 'no', 'cache-secs': '60'};
      final writes = <String>[];
      final result = BtrBufferPlan.applyChecked(
        options,
        (k) => store[k] ?? '',
        (k, v) {
          writes.add(k);
          if (k != 'cache') store[k] = v;
          return 0;
        },
      );
      expect(result, ('cache', 0));
      expect(writes, ['cache', 'demuxer-max-bytes']);
      expect(
        BtrBufferPlan.applyChecked(
          options,
          (k) => store[k] ?? '',
          (k, v) => -8,
        ),
        ('cache', -8),
      );
      store['cache'] = 'yes';
      expect(
        BtrBufferPlan.applyChecked(
          options,
          (k) => store[k]!,
          (k, v) => throw StateError('unnecessary'),
        ),
        isNull,
      );
    },
  );

  test(
    'high bitrate 2x refills earlier without expanding the memory ceiling',
    () {
      final plan = BtrBufferPlan(
        audioOnly: false,
        videoBitrate: 40000000,
        audioBitrate: 320000,
        rate: 2,
      );
      expect(plan.forwardMiB(2), 128);
      expect(plan.refillAt(2, 128), 26);
      expect(plan.refillAt(1, 32), 22);
    },
  );

  test('full cache samples remain bounded, urgent audio respects pushback', () {
    int now = 0;
    final a = BtrAdaptive(BtrScheduler(), clock: () => now);
    for (int i = 0; i < 28800; i++) {
      now += 250;
      a.delivered(4096);
    }
    expect(a.sampleCount, lessThanOrEqualTo(21));
    a.demand(
      playing: true,
      buffering: false,
      ahead: 35,
      audioAhead: 4,
      videoAhead: 35,
      rate: 2,
    );
    expect(a.rescueDelayMs(audio: true), 250);
    expect(a.rescueDelayMs(audio: false), 900);
    a.pushback();
    expect(a.rescueDelayMs(audio: true), 900);
  });
}
