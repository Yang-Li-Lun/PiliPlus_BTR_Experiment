import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/services/btr/diagnostics.dart';
import 'package:PiliPlus/services/btr/buffer_ahead.dart';
import 'package:PiliPlus/services/btr/buffer_plan.dart';
import 'package:PiliPlus/services/btr/local_write_budget.dart';
import 'package:PiliPlus/services/btr/metrics.dart';
import 'package:PiliPlus/services/btr/native_property.dart';
import 'package:PiliPlus/services/btr/policy.dart';
import 'package:PiliPlus/services/btr/read_recovery.dart';
import 'package:PiliPlus/services/btr/settings.dart';
import 'package:PiliPlus/services/btr/transport.dart';
import 'package:PiliPlus/services/playback_task_scope.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

class BtrPlayback {
  static final settingsStore = BtrSettingsStore(
    (key) => GStorage.setting.get(key),
    (values) => GStorage.setting.putAll(values),
  );
  static BtrSettings get selectedSettings => settingsStore.current;
  static final settingsRevision = ValueNotifier<int>(0);
  static Future<void> saveSettings(BtrSettings settings) async {
    await settingsStore.save(settings);
    settingsRevision.value++;
  }

  static BtrPlayback? current;
  static final recent = <Map<String, Object?>>[];

  BtrPlayback(this.settings) : metrics = BtrMetrics(settings.mode) {
    _taskScope = PlaybackTaskScope(onClose: _closeResources);
  }
  final BtrSettings settings;
  BtrMode get mode => settings.mode;
  final BtrMetrics metrics;
  final readRecovery = BtrReadRecovery();
  BtrTransport? transport;
  BtrBufferPlan? _plan;
  Map<String, String>? _initialBuffer;
  Map<String, String>? get nativeBuffer => _initialBuffer;
  int _planOpen = -1;
  bool _bufferVerified = false;
  int _bufferFailures = 0;
  int _retryBufferAt = 0;
  (double, int)? _attemptedPlan;
  String? _rejectedOption;
  int _forwardMiB = 0;
  double _rate = 1;
  Timer? _meter;
  final _subscriptions = <StreamSubscription>[];
  late final PlaybackTaskScope _taskScope;
  bool get _closed => _taskScope.closed;

  static Future<(BtrPlayback?, DataSource)> prepare(
    DataSource source,
    bool live, {
    double? nativeCacheSeconds,
    double nativePlaybackRate = 1,
    bool audioOnly = false,
    Map<String, String> failedHosts = const {},
  }) async {
    if (!Platform.isAndroid || live || source is! NetworkSource) {
      return (null, source);
    }
    final playback = BtrPlayback(selectedSettings);
    playback.metrics.separateAudioExpected =
        source.audioSource?.isNotEmpty == true;
    try {
      await settingsStore.load();
    } catch (_) {
      playback.metrics.event('settings-migration-failed');
    }
    if (playback._closed) return (null, source);
    current = playback;
    if (playback.mode == BtrMode.original || source.videoCandidates.isEmpty) {
      playback.metrics.transportMeasured = false;
      playback.metrics.event('native-path');
      return (playback, source);
    }
    final plan = playback.settings.autoBuffer
        ? BtrBufferPlan(
            audioOnly: audioOnly && (source.audioSource?.isNotEmpty ?? false),
            videoBitrate: source.videoBitrate,
            audioBitrate: source.audioBitrate,
            rate: nativePlaybackRate,
          )
        : null;
    final transport = BtrTransport(
      mode: playback.mode,
      metrics: playback.metrics,
      settings: playback.settings,
      deferredHosts: failedHosts,
      localWriteIdleTimeout: BtrLocalWriteBudget.forNativeCache(
        cacheSeconds: plan == null
            ? nativeCacheSeconds
            : BtrBufferPlan.targetSeconds * plan.initialRate,
        playbackRate: plan?.initialRate ?? nativePlaybackRate,
      ),
      headers: {'User-Agent': BrowserUa.pc, 'Referer': HttpString.baseUrl},
    );
    playback.transport = transport;
    try {
      final urls = await transport.start([
        BtrTrackSpec(kind: 'video', urls: source.videoCandidates),
        if (source.audioCandidates.isNotEmpty)
          BtrTrackSpec(kind: 'audio', urls: source.audioCandidates),
      ]);
      if (playback._closed) return (null, source);
      playback.metrics.transportMeasured = urls.isNotEmpty;
      if (!urls.containsKey('video')) {
        playback.metrics.event('native-video-fallback');
      }
      if (source.audioSource?.isNotEmpty == true &&
          !urls.containsKey('audio')) {
        playback.metrics.event('native-audio-fallback');
      }
      if (plan != null) {
        final size = plan.forwardMiB(plan.initialRate);
        playback
          .._plan = plan
          .._rate = plan.initialRate
          .._forwardMiB = size
          .._initialBuffer = plan.options(plan.initialRate, size);
      }
      return (
        playback,
        NetworkSource(
          videoSource: urls['video'] ?? source.videoSource,
          audioSource: urls['audio'] ?? source.audioSource,
        ),
      );
    } catch (_) {
      await transport.close();
      if (playback._closed) return (null, source);
      playback.transport = null;
      playback.metrics.transportMeasured = false;
      playback.metrics.event('native-fallback', {
        'reason': 'local-service-unavailable',
      });
      return (playback, source);
    }
  }

  void _syncBuffer(Player player, double rate, double duration) {
    final plan = _plan;
    if (plan == null || !player.state.playing || duration <= 0) return;
    if (_planOpen != metrics.playerOpenCount) {
      // Reopening a Media restores the loadfile options from the first open.
      _planOpen = metrics.playerOpenCount;
      _bufferVerified = false;
      _bufferFailures = _retryBufferAt = 0;
      _rejectedOption = null;
      _rate = plan.initialRate;
      _forwardMiB = plan.forwardMiB(_rate);
    }
    final tracks = transport!.tracks;
    final video = plan.audioOnly ? 0 : tracks['video']?.sample?.identity.total;
    final audio = tracks['audio']?.sample?.identity.total ?? 0;
    final size = plan.forwardMiB(
      rate,
      measuredBytesPerSecond: video == null ? null : (video + audio) / duration,
    );
    if (_bufferVerified && rate == _rate && size == _forwardMiB) return;
    if (_attemptedPlan != (rate, size)) {
      _attemptedPlan = (rate, size);
      _bufferFailures = _retryBufferAt = 0;
    }
    if (_bufferFailures >= 3 || metrics.now() < _retryBufferAt) return;
    final failure = BtrBufferPlan.applyChecked(
      plan.options(rate, size),
      (key) => BtrNativeProperty.read(player, key),
      (key, value) => BtrNativeProperty.setBufferOption(player, key, value),
    );
    _bufferVerified = failure == null;
    if (failure == null) {
      _rate = rate;
      _forwardMiB = size;
      _bufferFailures = 0;
      _rejectedOption = null;
    } else {
      final (key, status) = failure;
      _bufferFailures++;
      _retryBufferAt = metrics.now() + 2000;
      _rejectedOption = key;
      metrics.event('buffer-resize-unavailable', {
        'option': key,
        'attempt': _bufferFailures,
        'status': ?status,
      });
    }
  }

  void attach(
    Player player, {
    void Function()? onTerminalFailure,
    void Function()? onPlaybackSample,
  }) {
    if (_closed) return;
    var terminalReported = false;
    void reportTerminal() {
      if (_closed ||
          terminalReported ||
          transport?.tracks.values.any((track) => track.terminal) != true) {
        return;
      }
      terminalReported = true;
      onTerminalFailure?.call();
    }

    String read(String key) => BtrNativeProperty.read(player, key);
    Map<String, Object> bufferDetails() {
      if (_closed || transport == null) return const {};
      final details = <String, Object>{
        'positionMs': player.state.position.inMilliseconds,
        'playbackRate': player.state.rate,
        'retries': metrics.retries,
        'hedges': metrics.hedges,
      };
      // A brief pause can fall between the periodic samples. Capture the
      // native reason at the transition without retaining native log text.
      try {
        for (final key in ['paused-for-cache', 'core-idle', 'pause']) {
          final value = read(key);
          if (value == 'yes' || value == 'no') details[key] = value == 'yes';
        }
        final ahead = BtrBufferAhead.read(
          read,
          player.state.position.inMicroseconds / 1000000,
          onTrackDurations: (video, audio) {
            if (video != null) details['videoSeconds'] = video;
            if (audio != null) details['audioSeconds'] = audio;
          },
        );
        if (ahead != null) details['aheadSeconds'] = ahead;
      } catch (_) {
        // Unavailable observations must not affect playback or event counts.
      }
      return details;
    }

    Duration? observedBuffer;
    metrics.playing = player.state.playing;
    _subscriptions.add(
      player.stream.buffering.listen(
        (value) => metrics.buffering(value, details: bufferDetails),
      ),
    );
    _subscriptions.add(
      player.stream.buffer.listen((value) => observedBuffer = value),
    );
    _subscriptions.add(
      player.stream.playing.listen((value) => metrics.playing = value),
    );
    _subscriptions.add(
      player.stream.completed.listen(metrics.nativeCompleted),
    );
    _subscriptions.add(
      player.stream.position.listen((p) {
        metrics.position(p.inMilliseconds, player.state.playing);
      }),
    );
    _subscriptions.add(
      player.stream.tracks.listen((tracks) {
        final count = tracks.audio
            .where((track) => track.id != 'auto' && track.id != 'no')
            .length;
        metrics.nativeTracks(count, metrics.nativeAudioSelected);
      }),
    );
    _subscriptions.add(
      player.stream.track.listen((track) {
        final selected = track.audio.id == 'auto'
            ? null
            : track.audio.id != 'no';
        // Unknown until a track-list event has actually been observed.
        if (metrics.nativeAudioTracks case final count?) {
          metrics.nativeTracks(count, selected);
        }
      }),
    );
    _subscriptions.add(
      player.stream.error.listen((message) {
        metrics.playerError(
          message,
          transportTerminal:
              transport?.tracks.values.any((track) => track.terminal) ?? false,
        );
        reportTerminal();
      }),
    );
    if (transport != null || const bool.fromEnvironment('BTR_DEVICE_TEST')) {
      _subscriptions.add(
        player.stream.log.listen((log) {
          metrics.nativeLog(log.prefix, log.level, log.text);
        }),
      );
    }
    _meter = Timer.periodic(const Duration(milliseconds: 500), (_) {
      reportTerminal();
      if (_closed) return;
      metrics.nativePlayerVolume = player.state.volume;
      final rate = BtrBufferPlan.validRate(player.state.rate);
      final duration = player.state.duration.inMicroseconds / 1000000;
      if (transport != null) {
        _syncBuffer(player, rate, duration);
        metrics.sampleNativeAv(
          read,
          includeVideoPipeline: const bool.fromEnvironment('BTR_DEVICE_TEST'),
        );
      }
      metrics.videoPacketSeconds = null;
      double? videoAhead, audioAhead;
      metrics.bufferAheadSeconds = transport != null
          ? BtrBufferAhead.read(
              read,
              player.state.position.inMicroseconds / 1000000,
              onVideoPacket: (pts) => metrics.videoPacketSeconds = pts,
              onTrackDurations: (video, audio) {
                videoAhead = video;
                audioAhead = audio;
              },
            )
          : observedBuffer == null
          ? null
          : ((observedBuffer! - player.state.position).inMilliseconds / 1000)
                .clamp(0.0, double.infinity);
      transport?.updateCacheHint(
        player.state.position,
        metrics.bufferAheadSeconds,
      );
      transport?.adaptive.durationSeconds = duration;
      transport?.adaptive.demand(
        playing: player.state.playing,
        buffering:
            metrics.nativeAvProbe?['paused-for-cache'] as bool? ??
            player.state.buffering,
        ahead: metrics.bufferAheadSeconds,
        videoAhead: videoAhead,
        audioAhead: audioAhead,
        rate: rate,
      );
      try {
        final bytes = int.tryParse(
          read('demuxer-cache-state/total-bytes'),
        );
        metrics.nativeQueueBytes = bytes != null && bytes >= 0 ? bytes : null;
        final input = int.tryParse(read('cache-speed'));
        metrics.nativeInputBps = input != null && input >= 0 ? input : null;
      } catch (_) {
        metrics.nativeQueueBytes = null;
        metrics.nativeInputBps = null;
      }
      onPlaybackSample?.call();
    });
  }

  void seek(Duration position) {
    readRecovery.reset();
    metrics.seek(position.inMilliseconds);
    transport?.seek(position);
  }

  Map<String, Object?> snapshot() {
    final data = metrics.snapshot();
    final events = data.remove('events');
    return {
      ...data,
      'bufferAheadBasis': transport == null
          ? 'native-cache-end-minus-position'
          : 'main-demuxer-current-cached-range',
      'sessionSettings': {'mode': mode.name, ...settings.options},
      if (_initialBuffer != null)
        'bufferPlan': {
          'targetWallSeconds': BtrBufferPlan.targetSeconds,
          'refillWallSeconds': _plan!.refillAt(_rate, _forwardMiB),
          'verified': _bufferVerified,
          'rejectedOption': ?_rejectedOption,
          'forwardMiB': _forwardMiB,
          'rate': _rate,
        },
      if (transport case final value?) ...value.snapshot(),
      'events': events,
    };
  }

  static Map<String, Object?> diagnosticSnapshot() => BtrDiagnostics.report(
    selectedSettings: {
      'mode': selectedSettings.mode.name,
      ...selectedSettings.options,
    },
    current: current?.snapshot(),
    recent: recent,
  );

  static String diagnosticReport() => BtrDiagnostics.full(diagnosticSnapshot());

  static String compactDiagnosticReport() =>
      BtrDiagnostics.compact(diagnosticSnapshot());

  Future<void> close() => _taskScope.close();

  Future<void> _closeResources() async {
    _meter?.cancel();
    final cancelled = _subscriptions.map((sub) => sub.cancel()).toList();
    _subscriptions.clear();
    await Future.wait([
      if (transport != null) transport!.close(),
      ...cancelled,
    ]);
    metrics.ended = true;
    recent.add(snapshot());
    if (recent.length > 8) recent.removeAt(0);
    if (identical(current, this)) current = null;
  }
}
