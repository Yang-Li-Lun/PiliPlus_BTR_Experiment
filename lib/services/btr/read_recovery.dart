import 'package:PiliPlus/services/btr/native_failure_hint.dart';

/// Evidence for one native load/seek, independent of proxy error arrival order.
/// A network log is a read failure signal, not attribution to a CDN or socket.
class BtrReadRecovery {
  bool failed = false;
  bool abnormalCompleted = false;
  Duration? resumePosition;
  Duration? _previousPosition;
  Duration? _lastPlayingPosition;
  Duration _knownDuration = Duration.zero;
  int? _pauseSince;
  bool _triedUnpause = false;
  bool get hasPlayed => _lastPlayingPosition != null;
  int revision = 0;
  bool draining = false;
  int? _drainAdvance;
  Duration? _drainPosition;

  // Keep consuming verified packets while a replacement URL is in flight.
  // A stale buffer estimate must never keep a dead source alive.
  bool canDrain(
    int now,
    Duration position,
    double? ahead,
    double speed, {
    Duration duration = Duration.zero,
  }) {
    if (ahead == null ||
        !ahead.isFinite ||
        ahead <= 0 ||
        position <= Duration.zero) {
      return false;
    }
    final remaining = rememberDuration(duration) - position;
    final cachedToEnd =
        remaining > Duration.zero &&
        ahead >= remaining.inMicroseconds / Duration.microsecondsPerSecond;
    if (!cachedToEnd && ahead <= 1.5 * speed) return false;
    if (_drainPosition == null || position > _drainPosition!) {
      _drainPosition = position;
      _drainAdvance = now;
    }
    return now - _drainAdvance! < 2000;
  }

  bool shouldUnpause(int now, {required bool unexpected}) {
    if (!unexpected) {
      _pauseSince = null;
      return false;
    }
    _pauseSince ??= now;
    if (_triedUnpause || now - _pauseSince! < 1500) return false;
    return _triedUnpause = true;
  }

  Duration rememberDuration(Duration duration) {
    if (duration > Duration.zero) _knownDuration = duration;
    return _knownDuration;
  }

  Duration anchor(Duration position) =>
      position > Duration.zero ? position : _lastPlayingPosition ?? position;

  int? _stallSince;
  Duration? _stallPosition;

  /// Require prolonged waiting plus either read evidence or a confirmed
  /// mid-film playback condition before reloading a source.
  bool observeStall({
    required int now,
    required Duration position,
    required bool waiting,
    required bool eligible,
    required int? failureAt,
    bool prematureEnd = false,
    bool emptyCache = false,
    bool unexpectedPause = false,
  }) {
    if (!eligible || !waiting) {
      _stallSince = null;
      _stallPosition = null;
      return false;
    }
    if (_stallPosition == null || position != _stallPosition) {
      _stallSince = now;
      _stallPosition = position;
    }
    if (_stallSince == null ||
        now - _stallSince! < 15000 ||
        (!failed &&
            !prematureEnd &&
            !emptyCache &&
            !unexpectedPause &&
            (failureAt == null ||
                failureAt < _stallSince! - 1000 ||
                now - failureAt > 30000))) {
      return false;
    }
    failed = true;
    resumePosition ??= anchor(position);
    return true;
  }

  static String? classify(String message) {
    final text = message.trim();
    if (RegExp(
      r'\bHTTP error [45]\d\d\b',
      caseSensitive: false,
    ).hasMatch(text)) {
      return 'http-status';
    }
    if (RegExp(r'\bffurl_read returned\s+').hasMatch(text)) {
      return 'native-read';
    }
    if ((text.startsWith('Failed to open ') ||
            text.startsWith('Can not open external file ')) &&
        text.contains('http://127.0.0.1:')) {
      return 'proxy-open';
    }
    final hint = BtrNativeFailureHint.read(text)['failureHint'];
    return switch (hint) {
      'http-short-stream' ||
      'http-reconnect-failed' ||
      'connection-reset' ||
      'http-response-read' ||
      'http-url-read' => 'native-read',
      _ => null,
    };
  }

  bool record(String message, Duration position) {
    if (classify(message) == null) return false;
    failed = true;
    resumePosition ??= anchor(position);
    return true;
  }

  void reset() {
    failed = abnormalCompleted = false;
    resumePosition = _previousPosition = _lastPlayingPosition = null;
    _pauseSince = _stallSince = null;
    _triedUnpause = false;
    _stallPosition = null;
    revision++;
  }

  void position(Duration position, {required bool advancing}) {
    final previous = _previousPosition;
    _previousPosition = position;
    if (advancing && previous != null && position > previous) {
      reset();
      _previousPosition = position;
    }
    if (advancing && position > Duration.zero) _lastPlayingPosition = position;
  }

  bool acceptCompleted(Duration position, Duration duration, Duration? target) {
    duration = rememberDuration(duration);
    position = anchor(position);
    // An explicit seek to the end is completion; a target elsewhere is not.
    if (duration > Duration.zero && target != null && target >= duration) {
      reset();
      return true;
    }
    final premature =
        duration > Duration.zero &&
        position + const Duration(seconds: 2) < duration;
    if (target != null || failed || premature) {
      abnormalCompleted = true;
      resumePosition ??= target ?? position;
      return false;
    }
    return true;
  }
}
