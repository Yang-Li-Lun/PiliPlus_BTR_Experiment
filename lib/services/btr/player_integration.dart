part of '../../plugin/pl_player/controller.dart';

// BTR recovery hooks share the controller's source/seek ownership. Keep these
// private to this library; transport and policy remain independent modules.
extension _BtrPlayerIntegration on PlPlayerController {
  bool get _btrPausedDuringPlayback {
    final state = _videoPlayerController?.state;
    // mpv also reports core-idle (media-kit buffering) on a native pause.
    return _btrPlayback?.readRecovery.hasPlayed == true &&
        state != null &&
        !state.playing &&
        !state.completed;
  }

  void _attachBtrSurfaceProbe(Player player) {
    final probe = BtrSurfaceProbe();
    // Appended after the Android controller's surface load/unload hooks.
    player.onLoadHooks.add(() {
      if (_taskScope.closed) return;
      _btrPlayback?.metrics.event(
        'native-surface-load',
        probe.loaded((key) => BtrNativeProperty.read(player, key)),
      );
    });
    player.onUnloadHooks.add(() {
      if (_taskScope.closed) return;
      _btrPlayback?.metrics.event(
        'native-surface-unload',
        probe.unloaded((key) => BtrNativeProperty.read(player, key)),
      );
    });
  }

  void _scheduleBtrSourceRenewal() {
    if (_taskScope.closed ||
        !_seekIntent.playRequested ||
        !(_btrSourceIsCurrent?.call() ?? true)) {
      return;
    }
    final target = btrRetryPosition.value;
    if (target == null) return;
    final delay = _btrRecovery.nextRenewalDelay;
    if (_renewBtrSource == null || delay == null) {
      _seekIntent.requestPlaying(false);
      dataStatus.value = DataStatus.error;
      return;
    }
    dataStatus.value = DataStatus.loaded;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (delay == Duration.zero &&
        _btrRecovery.trySpend(target, freshSource: true)) {
      unawaited(_retryFailedBtrSource());
      return;
    }
    final intent = _seekIntent.revision;
    final generation = _btrOpenGeneration;
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_seekIntent.isCurrent(intent) &&
          generation == _btrOpenGeneration &&
          target == btrRetryPosition.value) {
        _scheduleBtrSourceRenewal();
      }
    });
  }

  Future<void> _retryFailedBtrSource() async {
    final renew = _renewBtrSource;
    final target = btrRetryPosition.value;
    if (renew == null ||
        target == null ||
        _renewBtrIntent == _seekIntent.revision) {
      return;
    }
    _retryTimer?.cancel();
    _retryTimer = null;
    final generation = _btrOpenGeneration;
    final seek = _seekIntent.seekRevision;
    final intent = _seekIntent.requestPlaying(true);
    _renewBtrIntent = intent;
    dataStatus.value = DataStatus.loaded;
    bool current() =>
        !_taskScope.closed &&
        _seekIntent.isCurrent(intent) &&
        _seekIntent.seekRevision == seek &&
        _btrOpenGeneration == generation &&
        (_btrSourceIsCurrent?.call() ?? true) &&
        btrRetryPosition.value == target;
    try {
      await renew(target, current);
    } catch (_) {
      // Keep the saved position available when the play URL request fails.
    } finally {
      if (_renewBtrIntent == intent) _renewBtrIntent = null;
      if (current()) _scheduleBtrSourceRenewal();
    }
  }

  Future<void> _stopTerminalBtr(
    BtrPlayback session, {
    bool stalled = false,
    Duration? resumeAt,
  }) async {
    final generation = _btrOpenGeneration;
    if (_taskScope.closed ||
        !(_btrSourceIsCurrent?.call() ?? true) ||
        !identical(_btrPlayback, session) ||
        _btrFailedGeneration == generation ||
        (!stalled &&
            session.transport?.tracks.values.any((track) => track.terminal) !=
                true)) {
      return;
    }
    final player = _videoPlayerController;
    final recovery = session.readRecovery;
    if (!stalled &&
        player != null &&
        _renewBtrSource != null &&
        _seekIntent.playRequested &&
        _seekIntent.pendingTarget == null &&
        !_reopening &&
        !_processing &&
        player.state.playing &&
        !player.state.completed &&
        !player.state.buffering &&
        recovery.canDrain(
          session.metrics.now(),
          player.state.position,
          session.metrics.bufferAheadSeconds,
          playbackSpeed,
          duration: player.state.duration,
        )) {
      if (!recovery.draining) {
        recovery.draining = true;
        _retryTimer?.cancel();
        _retryTimer = null;
        session.metrics.event('draining-verified-buffer');
        if (_btrRecovery.nextRenewalDelay == Duration.zero) {
          _primeBtrSource?.call();
        }
      }
      return;
    }
    _btrFailedGeneration = generation;
    int? automaticIntent;
    if (_btrSourceIsCurrent?.call() ?? true) {
      final observed =
          session.readRecovery.resumePosition ??
          session.readRecovery.anchor(player?.state.position ?? Duration.zero);
      final target =
          _seekIntent.pendingTarget ??
          resumeAt ??
          (observed > Duration.zero ? observed : _btrRecovery.resumeAnchor) ??
          Duration.zero;
      btrRetryPosition.value = target;
      if (_renewBtrSource != null &&
          _seekIntent.playRequested &&
          _btrRecovery.nextRenewalDelay != null) {
        automaticIntent = _seekIntent.revision;
      } else {
        _seekIntent.requestPlaying(false);
      }
      dataStatus.value = automaticIntent == null
          ? DataStatus.error
          : DataStatus.loaded;
      isBuffering.value = false;
      playerStatus = .paused;
      _updatePlaybackState();
    }
    try {
      // Capture the player before the await; a stale failure must not pause a
      // replacement source or publish its status after the source has changed.
      await Future.wait([
        if (player != null) player.pause(),
        session.close(),
      ]);
    } catch (error) {
      if (kDebugMode) debugPrint('terminal BTR pause failed: $error');
    }
    if (_taskScope.closed ||
        generation != _btrOpenGeneration ||
        !identical(_btrPlayback, session) ||
        !(_btrSourceIsCurrent?.call() ?? true)) {
      return;
    }
    audioSessionHandler?.setActive(false);
    if (automaticIntent != null && _seekIntent.isCurrent(automaticIntent)) {
      // A terminal callback can run inside the source queue. The fresh load
      // joins that queue after this callback has released the failed session.
      _scheduleBtrSourceRenewal();
    }
  }

  void _scheduleBtrReadRecovery(
    BtrPlayback session, {
    bool Function()? interrupted,
  }) {
    if (_taskScope.closed ||
        !identical(session, _btrPlayback) ||
        !_seekIntent.playRequested) {
      return;
    }
    final pendingSeek = _seekIntent.pendingTarget != null;
    final recoverSeek =
        pendingSeek &&
        (session.readRecovery.failed ||
            session.transport?.currentSeekHasLocalFailure == true);
    if (_processing ||
        _reopening ||
        _btrRecovery.spent ||
        (pendingSeek && !recoverSeek)) {
      session.metrics.event('player-reopen-skipped', {
        'reason': _btrRecovery.spent
            ? 'retry-budget'
            : _processing || _reopening
            ? 'opening'
            : 'seek-pending',
      });
      return;
    }
    // Keep the first deadline: repeated native errors must not starve recovery.
    if (_retryTimer?.isActive == true) return;
    final generation = _btrOpenGeneration;
    final seekRevision = _seekIntent.seekRevision;
    final readRevision = session.readRecovery.revision;
    final playRevision = _seekIntent.revision;
    _retryTimer = Timer(const Duration(seconds: 3), () {
      _retryTimer = null;
      final proxyOnly =
          !recoverSeek &&
          !session.readRecovery.failed &&
          !session.readRecovery.abnormalCompleted;
      if (!_taskScope.closed &&
          _seekIntent.playRequested &&
          _seekIntent.isCurrent(playRevision) &&
          generation == _btrOpenGeneration &&
          identical(session, _btrPlayback) &&
          seekRevision == _seekIntent.seekRevision &&
          readRevision == session.readRecovery.revision &&
          (recoverSeek
              ? _seekIntent.pendingTarget != null &&
                    (session.readRecovery.failed ||
                        session.transport?.currentSeekHasLocalFailure == true)
              : (proxyOnly && interrupted?.call() == true) ||
                    session.readRecovery.abnormalCompleted ||
                    (session.readRecovery.failed &&
                        (isBuffering.value ||
                            (session.readRecovery.hasPlayed &&
                                _videoPlayerController?.state.playing ==
                                    false))))) {
        _reopenPlayer(
          recoverSeek ? .seekRead : .read,
          interrupted: proxyOnly ? interrupted : null,
        );
      }
    });
  }

  Future<void>? _reopenPlayer(
    PlayerReopenCause cause, {
    bool Function()? interrupted,
  }) {
    final frozenFrame = cause is FrozenVideoFrame ? cause : null;
    final automatic = cause != .user;
    final recoverSeek = cause == .seekRead;
    final session = _btrPlayback;
    if (_taskScope.closed ||
        _processing ||
        _reopening ||
        !(_btrSourceIsCurrent?.call() ?? true) ||
        _btrFailedGeneration == _btrOpenGeneration) {
      return null;
    }
    if (dataSource is FileSource) {
      return null;
    }
    if (automatic && session?.transport != null) {
      if (!_seekIntent.playRequested || session!.readRecovery.draining) {
        return null;
      }
      if ((_seekIntent.pendingTarget != null &&
              !(recoverSeek &&
                  (session.readRecovery.failed ||
                      session.transport!.currentSeekHasLocalFailure))) ||
          (_btrRecovery.spent && frozenFrame == null)) {
        session.metrics.event('player-reopen-skipped', {
          'reason': _btrRecovery.spent ? 'retry-budget' : 'seek-pending',
        });
        return null;
      }
    }
    if (_videoPlayerController case final ctr? when (ctr.current.isNotEmpty)) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _reopening = true;
      var media = ctr.current.last;
      final target =
          _seekIntent.pendingTarget ??
          frozenFrame?.position ??
          session?.readRecovery.resumePosition ??
          ctr.state.position;
      final seekRevision = _seekIntent.seekRevision;
      final readRevision = session?.readRecovery.revision;
      final playRevision = _seekIntent.revision;
      if (!isLive) media = media.copyWith(start: target);
      return _sourceSequence
          .runCurrent((isCurrent) async {
            if (!isCurrent() ||
                _taskScope.closed ||
                !identical(ctr, _videoPlayerController) ||
                interrupted?.call() == false) {
              return;
            }
            // A queued retry must not unload a newer seek's current stream.
            if (automatic && seekRevision != _seekIntent.seekRevision) {
              session?.metrics.event('player-reopen-skipped', {
                'reason': 'new-seek',
              });
              return;
            }
            // The timer may have fired before this operation obtained the
            // source queue. Timeline progress in that wait invalidates the
            // read evidence for non-seek recovery as well as seek recovery.
            if (automatic &&
                session?.transport != null &&
                (frozenFrame != null
                    ? !frozenFrame.stillPending(_visibleVideoStamp(ctr))
                    : readRevision != session!.readRecovery.revision)) {
              session!.metrics.event('player-reopen-skipped', {
                'reason': frozenFrame != null
                    ? 'frame-evidence-stale'
                    : 'read-evidence-stale',
              });
              return;
            }
            if (automatic &&
                recoverSeek &&
                session?.readRecovery.failed != true &&
                session?.transport?.currentSeekHasLocalFailure != true) {
              session?.metrics.event('player-reopen-skipped', {
                'reason': 'local-failure-stale',
              });
              return;
            }
            if (automatic && session?.transport != null) {
              if (!_seekIntent.isCurrent(playRevision) ||
                  !_seekIntent.playRequested ||
                  !(_btrSourceIsCurrent?.call() ?? true) ||
                  _btrFailedGeneration == _btrOpenGeneration) {
                return;
              }
              if (!_btrRecovery.trySpend(target)) {
                session!.metrics.event('player-recovery-exhausted', {
                  'reason': frozenFrame != null ? cause.event : 'rolling-limit',
                });
                await _stopTerminalBtr(
                  session,
                  stalled: true,
                  resumeAt: target,
                );
                return;
              }
            }
            session?.metrics.playerOpening(
              cause.event,
              target.inMilliseconds,
            );
            try {
              _sourceSequence.replacingPlayer = session?.transport != null;
              await ctr.stop();
              // stop is the ownership boundary: only now may all old GETs retire.
              await session?.transport?.retirePlayerRequests();
              if (!isCurrent() ||
                  _taskScope.closed ||
                  !identical(session, _btrPlayback) ||
                  _btrFailedGeneration == _btrOpenGeneration) {
                return;
              }
              // A BTR seek during stop owns the new load's start position too.
              if (!isLive && session?.transport != null) {
                media = media.copyWith(
                  start: _seekIntent.pendingTarget ?? target,
                );
              }
              session?.readRecovery.reset();
              _btrRecovery.videoProgress.reset();
              await ctr.open(media, play: false);
              if (recoverSeek && isCurrent()) {
                _seekIntent.sourceOpened(seekRevision);
              }
              _sourceSequence.replacingPlayer = false;
              if (!isCurrent() || _taskScope.closed) return;
              if (_seekIntent.playRequested) {
                if (session?.transport != null) {
                  await _resumeAfterSeek(ctr);
                } else {
                  await ctr.play();
                }
              }
              session?.metrics.event('player-open-ended', {
                'outcome': 'command-complete',
              });
            } catch (_) {
              session?.metrics.event('player-open-ended', {
                'outcome': 'failed',
              });
              if (isCurrent() && !_taskScope.closed) {
                if (automatic && session?.transport != null) {
                  await _stopTerminalBtr(
                    session!,
                    stalled: true,
                    resumeAt: _seekIntent.pendingTarget ?? target,
                  );
                } else {
                  dataStatus.value = DataStatus.error;
                }
              }
            } finally {
              _sourceSequence.replacingPlayer = false;
            }
          })
          .whenComplete(() => _reopening = false);
    }
    return null;
  }

  int? _visibleVideoStamp(Player player) {
    if (onlyPlayAudio.value ||
        !player.state.playing ||
        player.state.completed ||
        !_seekIntent.playRequested ||
        _seekIntent.pendingTarget != null ||
        !(isPipMode ||
            (WidgetsBinding.instance.lifecycleState ==
                    AppLifecycleState.resumed &&
                PlPlayerController._isCurrVideoPage))) {
      return null;
    }
    return BtrNativeProperty.frameProgress(player);
  }

  void _checkBtrPlayback(BtrPlayback session) {
    final player = _videoPlayerController;
    if (player == null ||
        session.transport == null ||
        _taskScope.closed ||
        !identical(session, _btrPlayback) ||
        !(_btrSourceIsCurrent?.call() ?? true) ||
        _btrFailedGeneration == _btrOpenGeneration) {
      return;
    }
    if (session.readRecovery.draining) {
      // User pause and natural EOF must never force a background restart.
      if (_seekIntent.playRequested &&
          !_processing &&
          !_reopening &&
          (!player.state.completed || session.readRecovery.abnormalCompleted)) {
        unawaited(_stopTerminalBtr(session));
      }
      return;
    }
    final duration = session.readRecovery.rememberDuration(
      player.state.duration,
    );
    final anchor = session.readRecovery.anchor(player.state.position);
    final midFilm =
        _seekIntent.pendingTarget == null &&
        anchor > Duration.zero &&
        anchor + const Duration(seconds: 2) < duration;
    final eligible = _seekIntent.playRequested && !_processing && !_reopening;
    final now = session.metrics.now();
    if (_seekIntent.stalled(now, player.state.position, eligible: eligible)) {
      final target = _seekIntent.pendingTarget!;
      session.metrics.event('seek-progress-timeout', {
        'targetMs': target.inMilliseconds,
      });
      session.readRecovery.failed = true;
      if (_btrRecovery.spent) {
        unawaited(_stopTerminalBtr(session, stalled: true, resumeAt: target));
      } else {
        _reopenPlayer(.seekRead);
      }
      return;
    }
    final stamp = eligible && midFilm ? _visibleVideoStamp(player) : null;
    final frozenFrame = _btrRecovery.videoProgress.observe(
      now: now,
      stamp: stamp,
      position: player.state.position,
      audioSeconds: session.metrics.nativeAvProbe?['audio-pts'] as double?,
      videoPacketSeconds: session.metrics.videoPacketSeconds,
      speed: playbackSpeed,
    );
    if (frozenFrame != null) {
      _reopenPlayer(frozenFrame);
      return;
    }
    final unexpectedPause =
        midFilm &&
        _btrPausedDuringPlayback &&
        !session.readRecovery.abnormalCompleted;
    if (session.readRecovery.shouldUnpause(
      now,
      unexpected: eligible && unexpectedPause,
    )) {
      unawaited(_resumePausedBtr(player, session));
    }
    final waiting =
        player.state.buffering ||
        session.readRecovery.abnormalCompleted ||
        unexpectedPause;
    if (_btrRecovery.observe(
      healthy:
          eligible &&
          !waiting &&
          player.state.playing &&
          !player.state.completed &&
          !session.readRecovery.failed &&
          _seekIntent.pendingTarget == null,
      position: player.state.position,
      speed: playbackSpeed,
      failureAt: session.transport!.currentReadFailureAt,
    )) {
      session.metrics.event('player-recovery-rearmed');
    }
    bool dry() =>
        player.state.buffering &&
        (session.metrics.bufferAheadSeconds ?? double.infinity) <= 0.5;
    // A classified native read error can arrive while open/reopen owns the
    // source queue. Reconsider that latched evidence after opening finishes;
    // no second native error or proxy failure is required to arm the timer.
    if (eligible && !_btrRecovery.spent && _retryTimer?.isActive != true) {
      if (session.readRecovery.failed &&
          (waiting || _seekIntent.pendingTarget != null)) {
        _scheduleBtrReadRecovery(session);
      } else if (midFilm && dry()) {
        // A closed, exhausted GET is direct evidence. Use the existing
        // recovery timer, but leave an in-flight native reconnect alone.
        final lost = session.transport!.interruptedRead;
        if (lost != null) {
          session.metrics.event('player-read-interrupted', {
            'track': lost.$1,
            'request': lost.$2,
          });
          _scheduleBtrReadRecovery(
            session,
            interrupted: () =>
                dry() && session.transport?.interruptedRead == lost,
          );
        }
      }
    }
    if (!session.readRecovery.observeStall(
      now: now,
      position: player.state.position,
      waiting: waiting,
      eligible: eligible,
      failureAt: session.transport!.currentReadFailureAt,
      prematureEnd:
          midFilm &&
          session.readRecovery.abnormalCompleted &&
          player.state.completed &&
          anchor == session.readRecovery.resumePosition,
      unexpectedPause: unexpectedPause,
      emptyCache: midFilm && dry(),
    )) {
      return;
    }
    if (_btrRecovery.spent) {
      session.metrics.event('player-recovery-exhausted', {
        'reason': 'read-stall',
      });
      _stopTerminalBtr(session, stalled: true);
      return;
    }
    if (_retryTimer?.isActive != true) {
      session.metrics.event('player-read-stall', {
        'seekRevision': _seekIntent.seekRevision,
        'positionMs': player.state.position.inMilliseconds,
      });
    }
    _scheduleBtrReadRecovery(session);
  }

  Future<void> _resumePausedBtr(Player player, BtrPlayback session) async {
    final intent = _seekIntent.revision;
    final seek = _seekIntent.seekRevision;
    try {
      await player.lock.synchronized(() async {
        if (_taskScope.closed ||
            !_seekIntent.isCurrent(intent) ||
            !_seekIntent.playRequested ||
            seek != _seekIntent.seekRevision ||
            !identical(session, _btrPlayback) ||
            !identical(player, _videoPlayerController) ||
            _processing ||
            _reopening ||
            _btrOpenGeneration == _btrFailedGeneration ||
            !(_btrSourceIsCurrent?.call() ?? true) ||
            !_btrPausedDuringPlayback) {
          return;
        }
        await player.play(synchronized: false);
        session.metrics.event('player-unpause');
      });
    } catch (_) {
      session.metrics.event('player-unpause-failed');
    }
  }

  bool _handleBtrNativeError(String event) {
    final session = _btrPlayback;
    if (session?.transport == null) return false;
    if (_taskScope.closed || !(_btrSourceIsCurrent?.call() ?? true)) {
      return true;
    }
    if (session!.transport!.tracks.values.any((track) => track.terminal)) {
      _stopTerminalBtr(session);
      return true;
    }
    if (!session.readRecovery.record(
      event,
      _videoPlayerController!.state.position,
    )) {
      return false;
    }
    _btrRecovery.interruptHealthyPeriod();
    session.metrics.event('native-read-failure', {
      'kind': BtrReadRecovery.classify(event)!,
      'localFailureObserved': session.transport!.currentSeekHasLocalFailure,
      'seekRevision': _seekIntent.seekRevision,
    });
    _scheduleBtrReadRecovery(session);
    return true;
  }

  bool _acceptBtrCompleted(Player player) {
    final session = _btrPlayback;
    if (session?.readRecovery.failed != true) {
      _seekIntent.reachedTail(player.state.position, player.state.duration);
    }
    if (session?.transport == null) return true;
    if (session!.readRecovery.acceptCompleted(
      player.state.position,
      player.state.duration,
      _seekIntent.pendingTarget,
    )) {
      return true;
    }
    session.metrics.event('player-completed-suppressed', {
      'reason': session.readRecovery.failed
          ? 'read-failure'
          : 'unconfirmed-eof',
      'positionMs': player.state.position.inMilliseconds,
      'durationMs': player.state.duration.inMilliseconds,
    });
    if (session.readRecovery.failed ||
        session.transport!.currentSeekHasLocalFailure) {
      _scheduleBtrReadRecovery(session);
    }
    if (_seekIntent.pendingTarget != null) {
      unawaited(_recoverBtrSeekEof(player));
    }
    return false;
  }

  Future<void> _recoverBtrSeekEof(Player player) async {
    final session = _btrPlayback;
    final revision = _seekIntent.seekRevision;
    final generation = _btrOpenGeneration;
    final target = _seekIntent.pendingTarget;
    if (session?.transport == null || target == null) return;
    bool eligible() =>
        !_taskScope.closed &&
        generation == _btrOpenGeneration &&
        revision == _seekIntent.seekRevision &&
        identical(player, _videoPlayerController) &&
        identical(session, _btrPlayback) &&
        (_btrSourceIsCurrent?.call() ?? true) &&
        _seekIntent.playRequested &&
        _seekIntent.pendingTarget == target &&
        _btrFailedGeneration != generation;
    try {
      await _sourceSequence.runCurrent((isCurrent) async {
        // A command reply is not a playback-restart barrier. Handle an EOF
        // that arrived AFTER it with one real seek to the still-pending target.
        // Classified read failures keep their existing bounded recovery path.
        if (!isCurrent() ||
            !eligible() ||
            !player.state.completed ||
            session!.readRecovery.failed ||
            session.transport!.currentReadFailureAt != null ||
            !_seekIntent.claimEofRecovery(revision)) {
          return;
        }
        session.metrics.event('seek-eof-correction', {
          'targetMs': target.inMilliseconds,
          'seekRevision': revision,
        });
        await player.seek(target);
        if (!isCurrent() || !eligible()) return;
        await _resumeAfterSeek(player);
      });
    } catch (_) {
      session!.metrics.seekCommand('failed', target.inMilliseconds);
    }
  }

  Future<void> _seekWithIntent(
    Duration position, {
    required bool isSeek,
  }) async {
    if (_loadingRenewedBtr && btrRetryPosition.value == null) {
      // The previous native player may still own the surface while the new
      // source is queued. Deliver only the latest seek after the handoff.
      final revision = _seekIntent.beginSource(position);
      await _sourceSequence.runCurrent((_) async {});
      if (_taskScope.closed || revision != _seekIntent.seekRevision) return;
    }
    _btrRecovery.interrupt();
    if (_btrRecovery.spent) _btrRecovery.resumeAnchor = position;
    _cancelSubForSeek();
    _retryTimer?.cancel();
    _retryTimer = null;
    if (btrRetryPosition.value != null && !_taskScope.closed) {
      // A failed transport cannot seek. Apply the latest target to its
      // replacement, including when the previous URL lookup is still pending.
      final playing = _seekIntent.playRequested;
      _seekIntent.requestPlaying(playing);
      btrRetryPosition.value = position;
      if (playing) unawaited(_retryFailedBtrSource());
      return;
    }
    final player = _videoPlayerController;
    if (player == null || _taskScope.closed) return;
    final generation = _btrOpenGeneration;
    final session = _btrPlayback;
    final completed = player.state.completed;
    try {
      final current = await _seekIntent.seek(
        completed: completed,
        // keep-open can pause during the command, after the captured EOF flag.
        // Original mode retains its existing seek/resume behavior.
        needsResume: session?.transport == null
            ? null
            : () => !player.state.playing || player.state.completed,
        target: position,
        serialize: (operation) =>
            _sourceSequence.runCurrent((_) => operation()),
        isCurrentSource: () =>
            !_taskScope.closed &&
            generation == _btrOpenGeneration &&
            identical(player, _videoPlayerController),
        perform: (isCurrent) async {
          if (isSeek &&
              session?.transport == null &&
              player.state.playing &&
              !completed) {
            // Keep the original playing seek's buffer synchronization, but a
            // fully buffered/paused EOF source need not emit another event.
            await player.stream.buffer
                .timeout(
                  const Duration(milliseconds: 250),
                  onTimeout: (sink) => sink.add(player.state.buffer),
                )
                .first;
          }
          if (!isCurrent() ||
              _taskScope.closed ||
              generation != _btrOpenGeneration ||
              !identical(player, _videoPlayerController)) {
            return;
          }
          danmakuController?.clear();
          session?.seek(position);
          final transport = session?.transport;
          if (!isLive &&
              transport != null &&
              transport.seekRequiresPlayerRetirement &&
              player.current.isNotEmpty) {
            final media = player.current.last;
            _reopening = true;
            session!.metrics.playerOpening(
              'seek-capacity',
              position.inMilliseconds,
            );
            try {
              // The native stop establishes that old GETs have no consumers.
              // A seek generation or blocked write alone cannot establish it.
              await player.stop();
              await transport.retirePlayerRequests();
              if (_taskScope.closed ||
                  generation != _btrOpenGeneration ||
                  _btrFailedGeneration == generation ||
                  !identical(session, _btrPlayback) ||
                  !identical(player, _videoPlayerController)) {
                return;
              }
              session.readRecovery.reset();
              await player.open(
                media.copyWith(start: _seekIntent.pendingTarget ?? position),
                play: false,
              );
              session.metrics.event('player-open-ended', {
                'outcome': 'command-complete',
              });
            } finally {
              _reopening = false;
            }
          } else {
            await player.seek(position);
          }
          session?.metrics.seekCommand(
            'command-complete',
            position.inMilliseconds,
          );
        },
        resume: () async {
          if (player.state.duration > Duration.zero &&
              position >= player.state.duration) {
            return;
          }
          // NativePlayer.play replays from zero if a late eof-reached event
          // reasserted completed after seek's command reply. Resume the chosen
          // position without entering that replay branch or issuing loadfile.
          await _resumeAfterSeek(player);
          if (_seekIntent.playRequested && !_taskScope.closed) {
            audioSessionHandler?.setActive(true);
          }
        },
      );
      if (current &&
          generation == _btrOpenGeneration &&
          identical(player, _videoPlayerController)) {
        if (playerStatus.isCompleted && !player.state.completed) {
          playerStatus = player.state.playing ? .playing : .paused;
          _updatePlaybackState(position: position);
        }
        _updateIOSPip(position);
      }
    } catch (e) {
      session?.metrics.seekCommand('failed', position.inMilliseconds);
      if (kDebugMode) debugPrint('seek failed: $e');
    }
  }

  Future<void> _resumeAfterSeek(Player player) async {
    // Match the locked native seek/play contract: clear a late EOF flag inside
    // the SAME native lock as play's synchronous completed/replay decision.
    // Keep media-kit's playing notification and pause bookkeeping intact.
    await player.lock.synchronized(() async {
      if (!_seekIntent.playRequested ||
          _taskScope.closed ||
          !identical(player, _videoPlayerController) ||
          !(_btrSourceIsCurrent?.call() ?? true)) {
        return;
      }
      player.state.completed = false;
      await player.play(synchronized: false);
      _btrPlayback?.metrics.nativeCompleted(false);
    });
  }
}
