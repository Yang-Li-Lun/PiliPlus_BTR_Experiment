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

  Map<String, String> options(double rate, int forwardMiB) => {
    'cache': 'yes',
    'cache-secs': (targetSeconds * rate).toStringAsFixed(3),
    'demuxer-hysteresis-secs': (refillSeconds * rate).toStringAsFixed(3),
    'demuxer-max-bytes': (forwardMiB * _mib).toString(),
    'demuxer-max-back-bytes': ((audioOnly ? 2 : 12) * _mib).toString(),
    'demuxer-donate-buffer': 'no',
  };
}
