/// Values are stored in milliseconds; mpv's audio-delay uses seconds.
abstract final class AudioSyncValue {
  static const minMs = -2000;
  static const maxMs = 2000;
  static const stepMs = 10;

  static int normalize(int value) =>
      (value.clamp(minMs, maxMs) / stepMs).round() * stepMs;

  static String seconds(int value) =>
      (normalize(value) / 1000).toStringAsFixed(3);

  static String label(int value) => '${value > 0 ? '+' : ''}$value ms';

  static String direction(int value) => value > 0
      ? '聲音延後'
      : value < 0
      ? '畫面延後'
      : '不補償';
}

/// One dedicated key in the existing settings box. Only explicit saves write it.
class AudioSyncSettingsStore {
  const AudioSyncSettingsStore(this.read, this.write);

  static const key = 'audioSyncDefaultMsV1';
  final Object? Function(String) read;
  final Future<void> Function(String, int) write;

  int get defaultMs {
    final value = read(key);
    return value is int ? AudioSyncValue.normalize(value) : 0;
  }

  Future<void> save(int value) => write(key, AudioSyncValue.normalize(value));
}
