import 'dart:async' show Timer, StreamSubscription;

import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/services/playback_task_scope.dart';
import 'package:PiliPlus/services/player_disposal.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/services/shutdown_timer_service.dart'
    show shutdownTimerService;
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/video_utils.dart' show playerHeaders;
import 'package:flutter/widgets.dart'
    show AnimationController, TickerProvider, BuildContext;
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';

mixin BaseAudioController<T>
    on GetxController, TickerProvider, BlockConfigMixin, BlockMixin {
  bool hasInit = false;
  late final _taskScope = PlaybackTaskScope(onClose: _stopPlayback);
  @override
  Player? player;
  List<StreamSubscription>? subscriptions;

  int? index;
  List<T>? playlist;
  final audioItem = Rxn<T>();

  Duration? start;
  VideoDetailController? videoDetailController;

  late bool isDragging = false;
  final RxInt position = RxInt(0);
  final RxInt duration = RxInt(0);

  Timer? _statusTimer;
  double? _lastVolume;
  late double speed = 1.0;
  PlayerStatus playerStatus = .paused;
  late final RxDouble desktopVolume = RxDouble(Pref.desktopVolume);
  late final Rx<PlayRepeat> playMode = Pref.audioPlayMode.obs;
  late final AnimationController animController;

  void didChangeDependencies(BuildContext context) {}

  @override
  void onInit() {
    if (_taskScope.closed) return;
    super.onInit();
    final args = Get.arguments;
    start = args['start'];
    if (args['heroTag'] case String heroTag) {
      try {
        videoDetailController = Get.find<VideoDetailController>(tag: heroTag);
      } catch (_) {}
    }

    videoPlayerServiceHandler
      ?..onPlay = onPlay
      ..onPause = onPause
      ..onSeek = onSeek
      ..onSkipToNext = playNext
      ..onSkipToPrevious = playPrev
      ..isPlaying = (() => player?.state.playing ?? false)
      ..hasEpisodes = (() => playlist != null && playlist!.length > 1);

    animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

    if (shutdownTimerService.isActive) {
      shutdownTimerService
        ..onPause = onPause
        ..isPlaying = isPlaying;
    }
  }

  void setSpeed(double value) {
    if (player case final player?) {
      speed = value;
      player.setRate(value);
      updatePlaybackState();
    }
  }

  void toggleVolume() {
    if (_lastVolume == null) {
      _lastVolume = desktopVolume.value;
      setVolume(0, clearLastVolme: false);
    } else {
      setVolume(_lastVolume!);
    }
  }

  void setVolume(double volume, {bool clearLastVolme = true}) {
    if (clearLastVolme) {
      _lastVolume = null;
    }
    desktopVolume.value = volume;
    player?.setVolume(volume * 100);
  }

  void syncVolume([_]) {
    final volume = desktopVolume.value;
    PlPlayerController.instance
      ?..volume.value = volume
      ..videoPlayerController?.setVolume(volume * 100);
    GStorage.setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
  }

  void startStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = Timer(
      const Duration(milliseconds: 500),
      updatePlaybackState,
    );
  }

  void stopStatusTimer() {
    _statusTimer?.cancel();
    _statusTimer = null;
  }

  bool isPlaying() {
    return player?.state.playing ?? false;
  }

  Future<void> onPlay() async {
    final currentPlayer = player;
    if (_taskScope.closed || currentPlayer == null) return;
    await currentPlayer.play();
    if (_taskScope.closed || !identical(player, currentPlayer)) return;
    await audioSessionHandler?.setActive(true);
  }

  Future<void> onPause() async {
    final currentPlayer = player;
    if (_taskScope.closed || currentPlayer == null) return;
    await currentPlayer.pause();
    if (_taskScope.closed || !identical(player, currentPlayer)) return;
    await audioSessionHandler?.setActive(false);
  }

  Future<void>? playOrPause() {
    if (player == null) return null;
    if (player!.state.playing) {
      return onPause();
    } else {
      return onPlay();
    }
  }

  @override
  Future<void>? onSeek(Duration duration) {
    updatePlaybackState(position: duration);
    return player?.seek(duration);
  }

  void updateCurrItem(T item) {
    audioItem.value = item;
  }

  bool? _grpcHeader;

  void _setMediaHeaderIfNeeded(bool grpc) {
    if (isFileSource || _grpcHeader == grpc) return;
    _grpcHeader = grpc;
    final (String userAgent, String? referer) = playerHeaders(grpc);
    player!.setMediaHeader(
      userAgent: userAgent,
      // mpv cannot clear referer option
      headers: {'Referer': ?referer},
    );
  }

  Future<void> onOpenMedia(String url, {bool grpc = true}) async {
    if (_taskScope.closed) return;
    await videoPlayerServiceHandler?.beginPlayback();
    if (_taskScope.closed) return;
    await _initPlayerIfNeeded();
    final currentPlayer = player;
    if (_taskScope.closed || currentPlayer == null) return;
    _setMediaHeaderIfNeeded(grpc);
    await currentPlayer.open(Media(url, start: start), play: false);
    if (_taskScope.closed || !identical(player, currentPlayer)) return;
    await onPlay();
    start = null;
  }

  void updatePlaybackState({Duration? position, String? debugLabel}) {
    if (_taskScope.closed || player == null) return;
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      false,
      false,
      position: position ?? player?.state.position ?? .zero,
      speed: speed,
      debugLabel: debugLabel,
    );
  }

  Future<void> _initPlayerIfNeeded() async {
    if (_taskScope.closed || hasInit) return;
    hasInit = true;
    assert(player == null, subscriptions = null);
    final created = await _taskScope.acquire(
      () => Player.create(
        configuration: PlayerConfiguration(
          options: {
            'volume': PlatformUtils.isDesktop
                ? (desktopVolume.value * 100).toString()
                : Pref.playerVolume.toString(),
            ...Pref.initBuffer(),
          },
        ),
      ),
      disposePlaybackPlayer,
    );
    if (created == null || _taskScope.closed) return;
    if (isClosed) {
      await _taskScope.close();
      return;
    }
    player = created;
    final stream = created.stream;
    subscriptions = [
      stream.position.listen((position) {
        if (isDragging) return;
        final seconds = position.inSeconds;
        if (seconds != this.position.value) {
          if (seconds == 0 && playerStatus.isPlaying) {
            updatePlaybackState(position: position);
          }
          this.position.value = seconds;
          videoDetailController?.playedTime = position;
        }
      }),
      stream.duration.listen((duration) {
        this.duration.value = duration.inSeconds;
      }),
      stream.playing.listen((playing) {
        if (playing) {
          animController.forward();
          playerStatus = .playing;
          stopStatusTimer();
          updatePlaybackState();
        } else {
          animController.reverse();
          playerStatus = .paused;
          startStatusTimer();
        }
      }),
      stream.buffering.listen((bool buffering) {
        if (!playerStatus.isCompleted) {
          stopStatusTimer();
          updatePlaybackState();
        }
      }),
      stream.completed.listen((completed) {
        videoDetailController?.playedTime = player!.state.duration;
        if (completed) {
          playerStatus = .completed;
          startStatusTimer();
          if (shutdownTimerService.isWaiting) {
            shutdownTimerService.handleWaiting();
          } else {
            switch (playMode.value) {
              case .pause:
                break;
              case .listOrder:
                playNext();
                break;
              case .singleCycle:
                onPlay();
                break;
              case .listCycle:
                if (!playNext()) {
                  if (index != null && index != 0 && playlist != null) {
                    playIndex(0);
                  } else {
                    onPlay();
                  }
                }
                break;
              case .autoPlayRelated:
            }
          }
        }
      }),
    ];
  }

  bool playPrev();

  bool playNext();

  void playIndex(int index);

  @override
  BlockConfigMixin get blockConfig => this;

  @override
  int get currPosInMilliseconds => player?.state.position.inMilliseconds ?? 0;

  @override
  int? get timeLength => player?.state.duration.inMilliseconds ?? 0;

  @override
  bool get autoPlay => true;

  @override
  bool get preInitPlayer => true;

  Future<void> _stopPlayback() {
    stopStatusTimer();
    shutdownTimerService
      ..onPause = null
      ..isPlaying = null
      ..reset();
    final cancelled = subscriptions?.map((e) => e.cancel()).toList();
    subscriptions?.clear();
    subscriptions = null;
    player = null;
    return Future.wait(cancelled ?? []);
  }

  @override
  void onClose() {
    videoPlayerServiceHandler
      ?..onPlay = null
      ..onPause = null
      ..onSeek = null
      ..onSkipToNext = null
      ..onSkipToPrevious = null
      ..isPlaying = null
      ..hasEpisodes = null
      ..onVideoDetailDispose(hashCode.toString())
      ..clearIfNeeded();
    _taskScope.close();
    animController.dispose();
    videoDetailController = null;
    super.onClose();
  }
}
