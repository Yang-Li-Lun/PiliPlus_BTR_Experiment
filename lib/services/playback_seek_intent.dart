/// Keeps explicit play/pause intent separate from mpv's automatic EOF pause.
/// Native seek completion does not unpause `keep-open=yes` playback. Only the
/// latest seek may restore that intent; a new source or explicit pause wins.
class PlaybackSeekIntent {
  bool _playRequested = false;
  bool _resumePending = false;
  int _intentRevision = 0;
  int _seekRevision = 0;
  Duration? _target;
  Duration? _lastPosition;
  Duration? _progressStart;
  bool _commandCompleted = false;
  bool _eofRetried = false;
  Duration? get pendingTarget => _target;
  int get seekRevision => _seekRevision;
  bool get playRequested => _playRequested;
  int get revision => _intentRevision;

  int? _stationarySince;
  Duration? _stationaryAt;
  int _observedSeek = -1;
  // Measure continuous lack of motion only after a completed native command.
  // Changing intent, a new seek, and suspended clocks invalidate the sample.
  int? _sampleAt;
  bool stalled(int now, Duration position, {required bool eligible}) {
    final gap = now - (_sampleAt ?? now);
    _sampleAt = now;
    if (!eligible || !_playRequested || _target == null || !_commandCompleted) {
      _stationarySince = null;
      return false;
    }
    if (gap < 0 ||
        gap > 2500 ||
        _observedSeek != _seekRevision ||
        _stationaryAt != position) {
      _stationarySince = null;
    }
    _observedSeek = _seekRevision;
    _stationaryAt = position;
    _stationarySince ??= now;
    return now - _stationarySince! >= 8000;
  }

  // A seek within the last second can finish before two advancing packets.
  // Require a genuine end position and a post-command sample near the target.
  bool reachedTail(Duration position, Duration duration) {
    final target = _target;
    if (target == null ||
        !_commandCompleted ||
        duration <= Duration.zero ||
        duration < target ||
        duration - target > const Duration(seconds: 1) ||
        position < duration - const Duration(milliseconds: 100) ||
        _lastPosition == null ||
        _lastPosition! < target - const Duration(milliseconds: 150)) {
      return false;
    }
    _target = null;
    _resumePending = false;
    return true;
  }

  int requestPlaying(bool playing) {
    _stationarySince = null;
    _playRequested = playing;
    _resumePending = false;
    return ++_intentRevision;
  }

  bool isCurrent(int revision) => revision == _intentRevision;

  /// One native EOF correction per explicit seek, never an automatic loop.
  bool claimEofRecovery(int revision) {
    if (revision != _seekRevision || _target == null || _eofRetried) {
      return false;
    }
    return _eofRetried = true;
  }

  /// Media.start is also an unconfirmed seek. EOF/zero events during open
  /// must not discard a history target before actual playback reaches it.
  int beginSource(Duration target) {
    _target = target;
    _lastPosition = null;
    _commandCompleted = false;
    _eofRetried = false;
    return ++_seekRevision;
  }

  void sourceOpened(int revision) {
    if (revision != _seekRevision) return;
    _commandCompleted = true;
    _stationarySince = null;
    _lastPosition = _progressStart = null;
  }

  void reset({bool playing = false}) {
    requestPlaying(playing);
    _seekRevision++;
    _target = null;
    _lastPosition = _progressStart = null;
    _commandCompleted = false;
  }

  void position(
    Duration position, {
    bool advancing = true,
    bool requireProgress = false,
  }) {
    final previous = _lastPosition;
    _lastPosition = advancing ? position : null;
    final target = _target;
    if (!_commandCompleted || target == null) return;
    final near = (position - target).inMilliseconds.abs() < 2500;
    if (!requireProgress && near && previous != null && position > previous) {
      _target = null;
      return;
    }
    // Progress callbacks may be coalesced past the landing window. A single
    // discontinuity or a stale EOF is not evidence of sustained playback.
    if (!advancing || previous == null || position < previous) {
      _progressStart = advancing ? position : null;
      return;
    }
    if (position == previous) return;
    final landed = near && (previous - target).inMilliseconds.abs() < 2500;
    if (previous < target && !landed) {
      _progressStart = position;
      return;
    }
    final start = _progressStart ??= previous;
    if (landed || position - start >= const Duration(milliseconds: 2500)) {
      _target = null;
    }
  }

  /// Seeking deliberately to the end must still publish natural completion.
  /// An EOF for a different, pending target cannot finish that seek.
  bool acceptCompleted(Duration duration) {
    if (_target != null && duration > Duration.zero && _target! >= duration) {
      _target = null;
      _resumePending = false;
    }
    return _target == null;
  }

  Future<bool> seek({
    required bool completed,
    required Future<void> Function(bool Function() isCurrent) perform,
    required Future<void> Function() resume,
    bool Function()? needsResume,
    bool Function()? isCurrentSource,
    Duration? target,
    Future<void> Function(Future<void> Function())? serialize,
  }) async {
    final revision = ++_seekRevision;
    _target = target;
    _lastPosition = null;
    _commandCompleted = false;
    _eofRetried = false;
    final intentRevision = _intentRevision;
    bool isCurrentSeek() =>
        revision == _seekRevision && (isCurrentSource?.call() ?? true);
    if (completed && _playRequested) _resumePending = true;

    var performed = false;
    Future<void> execute() async {
      if (!isCurrentSeek()) return;
      try {
        await perform(isCurrentSeek);
      } catch (_) {
        if (isCurrentSeek()) _target = null;
        rethrow;
      }
      if (!isCurrentSeek()) return;
      performed = true;
      _commandCompleted = true;
      _lastPosition = _progressStart = null;
      // Carry pending EOF intent across coalesced seeks, including a seek
      // queued after the first native command has cleared completed.
      if ((_resumePending || (needsResume?.call() ?? false)) &&
          _playRequested &&
          intentRevision == _intentRevision) {
        _resumePending = false;
        await resume();
      }
    }

    if (serialize == null) {
      await execute();
    } else {
      await serialize(execute);
    }
    return performed && isCurrentSeek();
  }
}
