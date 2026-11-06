import 'package:PiliPlus/services/audio_sync/settings.dart';
import 'package:flutter/foundation.dart';

/// Only the most recent video is retained, in memory, across player recreation.
/// Returning to A after playing B starts A with the saved default again.
class AudioSyncMemory {
  Object? _key;
  int _valueMs = 0;
}

typedef AudioSyncPropertyWriter = void Function(String property, String value);

/// Independent of transport, media URLs, playback/seek/rate and native resources.
class AudioSyncController extends ChangeNotifier {
  AudioSyncController(this.store, {AudioSyncMemory? memory})
    : _memory = memory ?? AudioSyncMemory(),
      _valueMs = store.defaultMs;

  final AudioSyncSettingsStore store;
  final AudioSyncMemory _memory;
  Object? _mediaKey;
  AudioSyncPropertyWriter? _writeProperty;
  int _attachment = 0;
  int _valueMs;
  bool _closed = false;
  bool _saving = false;
  bool _applyFailed = false;
  bool _saveFailed = false;

  int get valueMs => _valueMs;
  int get defaultMs => store.defaultMs;
  bool get closed => _closed;
  bool get saving => _saving;
  bool get attached => _writeProperty != null;
  bool get applyFailed => _applyFailed;
  bool get saveFailed => _saveFailed;

  void selectMedia(Object key) {
    if (_closed || key == _mediaKey) return;
    _mediaKey = key;
    _valueMs = key == _memory._key ? _memory._valueMs : store.defaultMs;
    _remember();
    reapply();
  }

  VoidCallback attach(AudioSyncPropertyWriter writer) {
    if (_closed) return () {};
    final attachment = ++_attachment;
    _writeProperty = writer;
    reapply();
    // Native hook lists are asynchronously iterated. Invalidate old callbacks
    // without mutating a list that may currently be handling on_load.
    return () {
      if (!_closed && attachment == _attachment) reapply();
    };
  }

  void detach() {
    _attachment++;
    _writeProperty = null;
    _applyFailed = false;
  }

  void setValue(int value) {
    if (_closed) return;
    _valueMs = AudioSyncValue.normalize(value);
    _remember();
    reapply();
  }

  void step(int direction) =>
      setValue(_valueMs + direction * AudioSyncValue.stepMs);

  void reset() => setValue(0);

  /// Called on every native load, including quality changes and refreshPlayer.
  /// The locked media_kit setter is synchronous, so rapid changes cannot reorder.
  void reapply() {
    if (_closed) return;
    _applyFailed = false;
    try {
      _writeProperty?.call('audio-delay', AudioSyncValue.seconds(_valueMs));
    } catch (_) {
      _applyFailed = true;
    }
    notifyListeners();
  }

  Future<bool> saveDefault() async {
    if (_closed || _saving) return false;
    _saving = true;
    _saveFailed = false;
    final value = _valueMs;
    notifyListeners();
    try {
      await store.save(value);
      return true;
    } catch (_) {
      _saveFailed = true;
      return false;
    } finally {
      _saving = false;
      if (!_closed) notifyListeners();
    }
  }

  void _remember() {
    if (_mediaKey == null) {
      return; // Settings-page draft is never a playback value.
    }
    _memory
      .._key = _mediaKey
      .._valueMs = _valueMs;
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    detach();
    super.dispose();
  }
}

/// A cid identifies an individual part/episode independently of quality or CDN.
/// Sources without Bilibili IDs use their original source, never the BTR proxy.
Object audioSyncMediaKey({
  required String source,
  bool isLive = false,
  int? cid,
  int? epid,
  String? bvid,
  int? aid,
}) {
  if (isLive) return ('live', source);
  if (cid != null && cid > 0) return ('cid', cid);
  if (epid != null && epid > 0) return ('epid', epid);
  if (bvid != null && bvid.isNotEmpty) return ('bvid', bvid);
  if (aid != null && aid > 0) return ('aid', aid);
  return ('source', source);
}
