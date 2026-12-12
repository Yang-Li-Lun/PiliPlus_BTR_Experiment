/// Automatic native reopens are scoped to the selected video, across its loads.
class BtrRecoveryBudget {
  BtrRecoveryBudget({int Function()? clock})
    : _now = clock ?? (() => _uptime.elapsedMilliseconds);

  static final _uptime = Stopwatch()..start();
  static const _windowMs = 10 * 60 * 1000;
  static const _stableMs = 60 * 1000;
  // The player normally samples twice a second. Suspended timers earn no time.
  static const _maxGapMs = 2500;
  final int Function() _now;
  final videoProgress = BtrVideoProgress();
  final _attempts = <int>[];
  final _lookups = <int>[];
  Object? _media;
  bool _spent = false;
  int _renewals = 0;
  int? _lastRenewal;
  bool get spent => _spent;
  int? _healthySince, _lastAdvance, _lastFailureAt;
  Duration? _sample;
  Duration? resumeAnchor;

  void selectMedia(Object key) {
    interruptHealthyPeriod();
    videoProgress.reset(forgetMotion: key != _media);
    _lastFailureAt = null;
    if (key == _media) return;
    resumeAnchor = null;
    _media = key;
    _spent = false;
    _renewals = 0;
    _lastRenewal = null;
    _attempts.clear();
    _lookups.clear();
  }

  void interrupt() {
    videoProgress.reset();
    interruptHealthyPeriod();
  }

  void interruptHealthyPeriod() {
    _healthySince = _lastAdvance = null;
    _sample = null;
  }

  // Native reloads and URL lookups have separate rolling limits. Never
  // leave the player paused behind a multi-minute rate-limit timer.
  Duration? get nextRenewalDelay {
    if (_renewals >= 3) return null;
    final now = _now();
    _lookups.removeWhere((at) => now - at >= _windowMs);
    if (_lookups.length >= 3) return null;
    var next = now;
    if (_lastRenewal case final last?) {
      final backoff = last + (_renewals == 1 ? 3000 : 12000);
      if (backoff > next) next = backoff;
    }
    return Duration(milliseconds: next - now);
  }

  bool trySpend(Duration target, {bool freshSource = false}) {
    if (freshSource ? nextRenewalDelay != Duration.zero : _spent) return false;
    final now = _now();
    _attempts.removeWhere((at) => now - at >= _windowMs);
    _spent = true;
    resumeAnchor = target;
    interrupt();
    if (freshSource) {
      _lookups.add(now);
      _renewals++;
      _lastRenewal = now;
    } else {
      if (_attempts.length >= 3) return false;
      _attempts.add(now);
    }
    return true;
  }

  bool observe({
    required bool healthy,
    required Duration position,
    required double speed,
    required int? failureAt,
  }) {
    if (!_spent) return false;
    final newFailure = failureAt != null && failureAt != _lastFailureAt;
    _lastFailureAt = failureAt;
    if (!healthy || newFailure || videoProgress.waitingForFrame) {
      interruptHealthyPeriod();
      return false;
    }
    final now = _now();
    final previous = _sample;
    if (previous != null) {
      final gap = now - _lastAdvance!;
      final delta = (position - previous).inMilliseconds;
      if (gap > _maxGapMs || delta < 0 || delta > gap * speed + 750) {
        interruptHealthyPeriod();
      } else if (position == previous) {
        return false;
      } else if (position > Duration.zero) {
        resumeAnchor = position;
      }
    }
    _sample = position;
    _lastAdvance = now;
    _healthySince ??= now;
    if (now - _healthySince! < _stableMs) return false;
    _spent = false;
    _renewals = 0;
    _lastRenewal = null;
    resumeAnchor = null;
    interruptHealthyPeriod();
    return true;
  }
}

class PlayerReopenCause {
  static const user = PlayerReopenCause._('user');
  static const read = PlayerReopenCause._('read-error');
  static const seekRead = PlayerReopenCause._('seek-read-error');

  const PlayerReopenCause._(this.event);
  final String event;
}

final class FrozenVideoFrame extends PlayerReopenCause {
  const FrozenVideoFrame(this.stamp, this.position) : super._('video-stall');
  final int stamp;
  final Duration position;

  bool stillPending(int? sample) => sample == stamp;
}

/// The native sample contains the last consumed frame sequence and a pending
/// producer notification in bit zero. A quiet producer can be a valid VFR hold.
class BtrVideoProgress {
  int? _sequence, _sampleAt, _dueSince;
  int _frameAt = 0, _mediaAdvance = 0;
  Duration _lastPosition = Duration.zero, _framePosition = Duration.zero;
  double? _lastAudio, _lastVideoPacket;
  bool _observedMotion = false, _awaitingFrame = false;
  bool get waitingForFrame => _awaitingFrame;

  void reset({bool forgetMotion = false}) {
    _sequence = _sampleAt = _dueSince = null;
    _lastAudio = _lastVideoPacket = null;
    _awaitingFrame = false;
    _mediaAdvance = 0;
    if (forgetMotion) _observedMotion = false;
  }

  FrozenVideoFrame? observe({
    required int now,
    required int? stamp,
    required Duration position,
    required double? audioSeconds,
    double? videoPacketSeconds,
    required double speed,
  }) {
    if (stamp == null) {
      reset();
      return null;
    }
    final elapsed = now - (_sampleAt ?? now);
    final positionDelta = (position - _lastPosition).inMilliseconds;
    final audioDelta = _deltaMs(audioSeconds, _lastAudio);
    final packetDelta = _deltaMs(videoPacketSeconds, _lastVideoPacket);
    final maxStep = elapsed * speed + 750;
    final sequence = stamp < 0 ? null : stamp >> 1;
    final continuous =
        _sampleAt != null &&
        elapsed >= 0 &&
        elapsed <= 2500 &&
        positionDelta >= 0 &&
        positionDelta <= maxStep;
    final advanced = continuous && sequence != null && sequence != _sequence;
    if (advanced && _sequence != null) _observedMotion = true;
    if (!continuous || advanced) {
      _dueSince = null;
      _frameAt = now;
      _framePosition = position;
      _mediaAdvance = 0;
    }
    final clockStep = audioDelta > positionDelta && audioDelta <= maxStep
        ? audioDelta
        : positionDelta;
    if (continuous && !advanced) _mediaAdvance += clockStep;
    if (sequence != null) _sequence = sequence;
    _lastPosition = position;
    _lastAudio = audioSeconds;
    _lastVideoPacket = videoPacketSeconds;
    _sampleAt = now;

    // A missing output after established motion, an unconsumed notification,
    // or ongoing decoder input near presentation time corroborates a stall.
    final duePacket =
        packetDelta > 0 &&
        packetDelta <= maxStep &&
        videoPacketSeconds! <= position.inMicroseconds / 1000000 + 1;
    final overdue = _observedMotion && (stamp < 0 || stamp.isOdd || duePacket);
    if (overdue) {
      if (_dueSince == null) {
        _dueSince = now - _frameAt <= elapsed ? _frameAt : now;
        if (_dueSince == now) _framePosition = position;
        _mediaAdvance = continuous ? clockStep : 0;
      }
    } else {
      _dueSince = null;
    }
    final waitingMs = now - (_dueSince ?? now);
    _awaitingFrame = waitingMs > 2000;
    if (overdue &&
        clockStep > 0 &&
        waitingMs >= 6000 &&
        _mediaAdvance >= 2000) {
      return FrozenVideoFrame(stamp, _framePosition);
    }
    return null;
  }

  static int _deltaMs(double? current, double? previous) {
    if (current == null ||
        previous == null ||
        !current.isFinite ||
        !previous.isFinite ||
        current < 0 ||
        previous < 0) {
      return 0;
    }
    return ((current - previous) * 1000).round();
  }
}
