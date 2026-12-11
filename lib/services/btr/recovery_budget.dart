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
  }

  void interrupt() {
    videoProgress.reset();
    interruptHealthyPeriod();
  }

  void interruptHealthyPeriod() {
    _healthySince = _lastAdvance = null;
    _sample = null;
  }

  /// Each outage gets at most three fresh-source lookups. Independent faults
  /// share the existing rolling limit with same-source native reopens.
  Duration? get nextRenewalDelay {
    if (_renewals >= 3) return null;
    final now = _now();
    _attempts.removeWhere((at) => now - at >= _windowMs);
    var next = now;
    if (_attempts.length >= 3) next = _attempts.first + _windowMs;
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
    if (_attempts.length >= 3) return false;
    _attempts.add(now);
    if (freshSource) {
      _renewals++;
      _lastRenewal = now;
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
}

/// A texture timestamp identifies a latched buffer, even for identical pictures.
/// Playback position alone cannot show whether Flutter received a new image.
class BtrVideoProgress {
  int? _stamp, _sampleAt;
  int _frameAt = 0;
  Duration _lastPosition = Duration.zero;
  Duration _frameClock = Duration.zero;
  Duration _framePosition = Duration.zero;
  bool _usingAudio = false;
  bool _observedMotion = false;
  bool get waitingForFrame =>
      _observedMotion && _sampleAt != null && _sampleAt! - _frameAt > 2000;

  void reset({bool forgetMotion = false}) {
    _stamp = _sampleAt = null;
    if (forgetMotion) _observedMotion = false;
  }

  FrozenVideoFrame? observe({
    required int now,
    required int? stamp,
    required Duration position,
    required double? audioSeconds,
    required double speed,
  }) {
    if (stamp == null) {
      reset();
      return null;
    }
    final previous = _sampleAt;
    final elapsed = previous == null ? 0 : now - previous;
    final hasAudio =
        audioSeconds != null && audioSeconds.isFinite && audioSeconds >= 0;
    final clock = hasAudio
        ? Duration(milliseconds: (audioSeconds * 1000).round())
        : position;
    final advance = (clock - _lastPosition).inMilliseconds;
    final continuous =
        previous != null &&
        hasAudio == _usingAudio &&
        elapsed >= 0 &&
        elapsed <= 2500 &&
        advance >= 0 &&
        advance <= elapsed * speed + 750;
    if (continuous && advance > 0 && _stamp != stamp) _observedMotion = true;
    if (!continuous || stamp != _stamp) {
      _frameAt = now;
      _frameClock = clock;
      _framePosition = position;
    }
    _sampleAt = now;
    _stamp = stamp;
    _lastPosition = clock;
    _usingAudio = hasAudio;
    if (_observedMotion &&
        advance > 0 &&
        now - _frameAt >= 6000 &&
        clock - _frameClock >= const Duration(seconds: 2)) {
      return FrozenVideoFrame(stamp, _framePosition);
    }
    return null;
  }
}
