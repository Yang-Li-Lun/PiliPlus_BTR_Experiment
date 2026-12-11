import 'dart:ffi' show Void;

import 'package:PiliPlus/services/btr/native_property_string.dart';
import 'package:jni/jni.dart';
import 'package:media_kit/media_kit.dart';

/// Read-only signals from the native player and the Android output texture.
abstract final class BtrNativeProperty {
  static final _output = JClass.forName(
    'com/alexmercerind/media_kit_video/VideoOutput',
  );
  static final _timestamp = _output.staticMethodId('frameTimestamp', '(J)J');

  static int? frameTimestamp(Player player) {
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
      final stamp = _timestamp.call(_output, jlong.type, [player.handle]);
      return stamp > 0 ? stamp : null;
    } catch (_) {
      // An unavailable texture sample must leave the transport monitor running.
      return null;
    }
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
