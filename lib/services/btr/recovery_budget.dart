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
  final _attempts = <int>[];
  Object? _media;
  bool _spent = false;
  bool _renewed = false;
  bool get spent => _spent;
  int? _healthySince, _lastAdvance, _lastFailureAt;
  Duration? _sample;
  Duration? resumeAnchor;

  void selectMedia(Object key) {
    interrupt();
    _lastFailureAt = null;
    if (key == _media) return;
    resumeAnchor = null;
    _media = key;
    _spent = false;
    _renewed = false;
    _attempts.clear();
  }

  void interrupt() {
    _healthySince = _lastAdvance = null;
    _sample = null;
  }

  /// Called only after the source queue rechecks ownership and read evidence.
  bool trySpend(Duration target, {bool freshSource = false}) {
    // Once the original source has failed, a fresh URL can still recover it.
    // Both stages count towards the same per-video rolling limit.
    if (freshSource ? _renewed : _spent) return false;
    if (freshSource) _renewed = true;
    final now = _now();
    _attempts.removeWhere((at) => now - at >= _windowMs);
    _spent = true;
    resumeAnchor = target;
    interrupt();
    if (_attempts.length >= 3) return false;
    _attempts.add(now);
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
    if (!healthy || newFailure) {
      interrupt();
      return false;
    }
    final now = _now();
    final previous = _sample;
    if (previous != null) {
      final gap = now - _lastAdvance!;
      final delta = (position - previous).inMilliseconds;
      if (gap > _maxGapMs || delta < 0 || delta > gap * speed + 750) {
        interrupt();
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
    _renewed = false;
    resumeAnchor = null;
    interrupt();
    return true;
  }
}
