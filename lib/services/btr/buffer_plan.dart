import 'dart:math' as math;

/// A per-open mpv packet cache. The byte limit includes headroom for variable
/// bitrate and packet overhead. The BTR range queue has a separate hard limit.
class BtrBufferPlan {
  BtrBufferPlan({
    required this.audioOnly,
    required this.videoBitrate,
    required this.audioBitrate,
    required double rate,
  }) : initialRate = validRate(rate);

  final bool audioOnly;
  final int? videoBitrate, audioBitrate;
  final double initialRate;
  static const targetSeconds = 30;
  static const refillSeconds = 22;
  static const _mib = 1024 * 1024;

  static bool matches(String expected, String actual) {
    if (expected == actual) return true;
    final number = double.tryParse(expected);
    final value = double.tryParse(actual);
    return number != null && value != null && (number - value).abs() < 0.001;
  }

  // Check each setting independently. One unsupported option must not
  // suppress the byte cap or hysteresis updates on another mpv version.
  static (String, int?)? applyChecked(
    Map<String, String> options,
    String Function(String) read,
    int Function(String, String) write,
  ) {
    (String, int?)? rejected;
    for (final option in options.entries) {
      final key = option.key;
      try {
        if (matches(option.value, read(key))) continue;
        final code = write(key, option.value);
        if (code < 0 || !matches(option.value, read(key))) {
          rejected ??= (key, code);
        }
      } catch (_) {
        rejected ??= (key, null);
      }
    }
    return rejected;
  }

  static double validRate(double rate) =>
      rate.isFinite && rate > 0 ? rate.clamp(0.1, 8.0).toDouble() : 1.0;

  // Actual track averages become available after discovery and native open.
  // Round to 8 MiB steps so small duration changes do not resize the cache.
  int forwardMiB(double rate, {double? measuredBytesPerSecond}) {
    final video = (videoBitrate ?? 0) > 0 ? videoBitrate! : 16000000;
    final audio = (audioBitrate ?? 0) > 0 ? audioBitrate! : 256000;
    final nominal = ((audioOnly ? 0 : video) + audio) / 8;
    final measured = measuredBytesPerSecond ?? 0.0;
    var bytesPerSecond = nominal;
    if (measured > 0 && measured.isFinite) {
      bytesPerSecond = !audioOnly && (videoBitrate ?? 0) <= 0
          ? measured
          : math.max(nominal, measured);
    }
    final bytes = bytesPerSecond * rate * targetSeconds * 1.25;
    final blocks = (bytes / (8 * _mib)).ceil();
    return audioOnly ? blocks.clamp(1, 3) * 8 : blocks.clamp(4, 16) * 8;
  }

  // Keep more time in reserve at high throughput or accelerated playback.
  // Byte-capped streams continue refilling as soon as space is available.
  int refillAt(double rate, int forwardMiB) =>
      rate > 1 || forwardMiB >= 96 ? 26 : refillSeconds;

  Map<String, String> options(double rate, int forwardMiB) => {
    'cache': 'yes',
    'cache-secs': (targetSeconds * rate).toStringAsFixed(3),
    'demuxer-hysteresis-secs': (refillAt(rate, forwardMiB) * rate)
        .toStringAsFixed(3),
    'demuxer-max-bytes': (forwardMiB * _mib).toString(),
    'demuxer-max-back-bytes': ((audioOnly ? 2 : 12) * _mib).toString(),
    'demuxer-donate-buffer': 'no',
  };
}
