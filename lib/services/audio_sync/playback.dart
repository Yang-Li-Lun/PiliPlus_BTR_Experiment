import 'dart:ffi';

import 'package:PiliPlus/services/audio_sync/controller.dart';
import 'package:PiliPlus/services/audio_sync/settings.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';

/// The only app/native adapter. No dependency on BTR or its selected mode.
class AudioSyncPlayback {
  static final settingsStore = AudioSyncSettingsStore(
    (key) => GStorage.setting.get(key),
    (key, value) => GStorage.setting.put(key, value),
  );
  static final _memory = AudioSyncMemory();

  final state = AudioSyncController(settingsStore, memory: _memory);
  NativePlayer? _player;

  Object selectMedia({
    required String source,
    required bool isLive,
    int? cid,
    int? epid,
    String? bvid,
    int? aid,
  }) {
    final key = audioSyncMediaKey(
      source: source,
      isLive: isLive,
      cid: cid,
      epid: epid,
      bvid: bvid,
      aid: aid,
    );
    state.selectMedia(key);
    return key;
  }

  void attach(NativePlayer player) {
    if (state.closed) return;
    if (identical(_player, player)) {
      state.reapply();
      return;
    }
    _detach();
    _player = player;
    final onLoad = state.attach((property, value) {
      player.throwIfDisposed();
      final name = property.toNativeUtf8().cast<Uint8>();
      final data = value.toNativeUtf8().cast<Uint8>();
      try {
        // media_kit's void setProperty discards mpv's return code. Preserve it
        // here so a rejected adjustment is visible instead of reported applied.
        final result = NativePlayer.mpv.mpv_set_property_string(
          player.ctx,
          name,
          data,
        );
        if (result < 0) throw StateError('audio-delay rejected: $result');
      } finally {
        calloc
          ..free(name)
          ..free(data);
      }
    });
    player.onLoadHooks.add(onLoad);
  }

  void _detach() {
    _player = null;
    state.detach();
  }

  void dispose() {
    _detach();
    state.dispose();
  }
}
