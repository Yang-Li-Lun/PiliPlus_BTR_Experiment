import 'dart:ffi' show Uint8, Void;

import 'package:ffi/ffi.dart';

import 'package:PiliPlus/services/btr/native_property_string.dart';
import 'package:jni/jni.dart';
import 'package:media_kit/media_kit.dart';

/// Checked mpv property access and Android output texture progress.
abstract final class BtrNativeProperty {
  static final _output = JClass.forName(
    'com/alexmercerind/media_kit_video/VideoOutput',
  );
  static final _progress = _output.staticMethodId('frameProgress', '(J)J');

  // null excludes tracks without moving video. -1 is loss of a visible output.
  static int? frameProgress(Player player) {
    if (!player.state.tracks.video.any(
      (track) =>
          track.selected &&
          track.image != true &&
          track.albumart != true &&
          (track.fps == null || track.fps == 0 || track.fps! >= 1),
    )) {
      return null;
    }
    try {
      return _progress.call(_output, jlong.type, [player.handle]);
    } catch (_) {
      return -1;
    }
  }

  static int setBufferOption(
    NativePlayer player,
    String property,
    String value,
  ) {
    player.throwIfDisposed();
    return using(
      (arena) => NativePlayer.mpv.mpv_set_property_string(
        player.ctx,
        property.toNativeUtf8(allocator: arena).cast<Uint8>(),
        value.toNativeUtf8(allocator: arena).cast<Uint8>(),
      ),
    );
  }

  static String read(NativePlayer player, String property) {
    player.throwIfDisposed();
    return BtrNativePropertyString.read(
      property,
      query: (name) =>
          NativePlayer.mpv.mpv_get_property_string(player.ctx, name),
      releaseValue: (value) => NativePlayer.mpv.mpv_free(value.cast<Void>()),
    );
  }
}
