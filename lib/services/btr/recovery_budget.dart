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
  int _renewals = 0;
  int? _lastRenewal;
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
    _renewals = 0;
    _lastRenewal = null;
    _attempts.clear();
  }

  void interrupt() {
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
    _renewals = 0;
    _lastRenewal = null;
    resumeAnchor = null;
    interrupt();
    return true;
  }
}
