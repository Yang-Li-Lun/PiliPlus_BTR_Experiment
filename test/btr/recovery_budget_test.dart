import 'package:PiliPlus/services/btr/recovery_budget.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart';

void main() {
  late int now;
  late BtrRecoveryBudget budget;
  late Duration position;
  setUp(() {
    now = 0;
    position = Duration.zero;
    budget = BtrRecoveryBudget(clock: () => now)..selectMedia(('cid', 10));
  });

  void tick({double speed = 1, bool healthy = true, int? failureAt}) {
    now += 1000;
    position += Duration(milliseconds: (1000 * speed).round());
    budget.observe(
      healthy: healthy,
      position: position,
      speed: speed,
      failureAt: failureAt,
    );
  }

  FrozenVideoFrame? sample(int? stamp, {int advanceMs = 500, int gapMs = 500}) {
    now += gapMs;
    position += Duration(milliseconds: advanceMs);
    return budget.videoProgress.observe(
      now: now,
      stamp: stamp == null ? null : stamp * 2 + 1,
      position: position,
      audioSeconds: null,
      speed: 1,
    );
  }

  test('missing timestamps, a never-moving clock and a withheld timer cannot prove a freeze', () {
    for (final stamp in [null, 11, 12]) {
      budget.selectMedia(stamp ?? 0);
      for (var i = 0; i < 20; i++) {
        expect(sample(stamp), isNull);
      }
    }
    expect(sample(13), isNull);
    expect(sample(13, gapMs: 30000, advanceMs: 30000), isNull);
    for (var i = 0; i < 6; i++) {
      expect(sample(13), isNull);
    }
    for (var i = 0; i < 20; i++) {
      expect(sample(13, advanceMs: 0), isNull);
    }
  });

  test('a source renewal keeps known frame timing and a different video starts with new evidence', () {
    expect(sample(10), isNull);
    expect(sample(11), isNull);
    budget.selectMedia(('cid', 10));
    expect(sample(20), isNull);
    final lastSeen = position;
    for (var i = 0; i < 11; i++) {
      expect(sample(20), isNull);
    }
    expect(sample(20)?.position, lastSeen);
    budget.selectMedia(('cid', 11));
    for (var i = 0; i < 15; i++) {
      expect(sample(20), isNull);
    }
  });

  test('ongoing due video packets without a surface submission confirm a stall', () {
    FrozenVideoFrame? fault;
    for (var i = 0; i <= 10; i++) {
      fault = budget.videoProgress.observe(
        now: i * 1000, position: Duration(seconds: i + 10), speed: 1,
        audioSeconds: null, videoPacketSeconds: (i + 10).toDouble(),
        stamp: i == 0 ? 2 : 4,
      );
      if (fault != null) break;
    }
    expect(fault?.position, const Duration(seconds: 11));
  });

  test(
    'requires sixty wall seconds of movement at either slow or fast speed',
    () {
      for (final speed in [0.5, 2.0]) {
        expect(budget.trySpend(position), isTrue);
        for (var i = 0; i < 60; i++) {
          tick(speed: speed);
        }
        expect(budget.spent, isTrue);
        tick(speed: speed);
        expect(budget.spent, isFalse);
      }
    },
  );

  test(
    'one fault stays spent through buffering, new evidence, jumps and sleeping',
    () {
      expect(budget.trySpend(position), isTrue);
      for (var i = 0; i < 55; i++) {
        tick();
      }
      tick(healthy: false);
      for (var i = 0; i < 55; i++) {
        tick();
      }
      tick(failureAt: now);
      for (var i = 0; i < 55; i++) {
        tick();
      }
      final anchor = budget.resumeAnchor;
      position += const Duration(minutes: 10);
      tick();
      expect(budget.resumeAnchor, anchor);
      for (var i = 0; i < 55; i++) {
        tick();
      }
      now += 900000;
      tick();
      expect(budget.trySpend(position), isFalse);
    },
  );

  test('quality switches retain budget, a different episode starts fresh', () {
    expect(budget.trySpend(position), isTrue);
    budget.selectMedia(('cid', 10));
    expect(budget.trySpend(position), isFalse);
    budget.selectMedia(('cid', 11));
    expect(budget.trySpend(position), isTrue);
  });

  test('spaced URL renewals respect the window and stop during a persistent outage', () {
    expect(budget.trySpend(position), isTrue);
    expect(budget.trySpend(position, freshSource: true), isTrue);
    expect(budget.nextRenewalDelay, const Duration(seconds: 3));
    now = 3000;
    expect(budget.trySpend(position, freshSource: true), isTrue);
    expect(budget.nextRenewalDelay, const Duration(milliseconds: 597000));
    now = 600000;
    expect(budget.trySpend(position, freshSource: true), isTrue);
    expect(budget.nextRenewalDelay, isNull);
    now += 600000;
    expect(budget.trySpend(position, freshSource: true), isFalse);
  });

  test('one fresh URL after native reopen shares the rolling limit', () {
    expect(budget.trySpend(position), isTrue);
    expect(budget.trySpend(position, freshSource: true), isTrue);
    budget.selectMedia(('cid', 10));
    expect(budget.trySpend(position, freshSource: true), isFalse);
    for (var i = 0; i < 61; i++) {
      tick();
    }
    expect(budget.trySpend(position), isTrue);
    expect(budget.trySpend(position, freshSource: true), isFalse);
  });

  test(
    'rolling window expires for a recovered video but not a continuing outage',
    () {
      for (var i = 0; i < 3; i++) {
        expect(budget.trySpend(position), isTrue);
        for (var s = 0; s < 61; s++) {
          tick();
        }
      }
      now = 600000;
      expect(budget.trySpend(position), isTrue);
      for (var s = 0; s < 61; s++) {
        tick();
      }
      expect(budget.trySpend(position), isTrue);
      now += 600000;
      expect(budget.trySpend(position), isFalse);
    },
  );
}
