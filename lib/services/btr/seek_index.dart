import 'dart:typed_data';

/// A flat ISO BMFF sidx contained entirely in the validated discovery sample.
/// This is only a hint. The player's actual byte range is always authoritative.
class BtrSeekIndex {
  BtrSeekIndex._(
    this._data,
    this._entries,
    this._count,
    this._scale,
    this._earliest,
    this._firstByte,
  );

  final ByteData _data;
  final int _entries, _count, _scale, _earliest, _firstByte;
  int _segment = 0;
  late int _segmentStart = _firstByte;

  static BtrSeekIndex? parse(Uint8List sample, int total) {
    final data = ByteData.sublistView(sample);
    for (var box = 0; box + 8 <= sample.length;) {
      final size = data.getUint32(box);
      final end = box + size;
      if (size < 8 || end > sample.length) return null;
      if (data.getUint32(box + 4) != 0x73696478) {
        box = end;
        continue;
      }
      if (size < 32) return null;
      final version = data.getUint8(box + 8);
      final scale = data.getUint32(box + 16);
      if (version > 1 || scale == 0 || (version == 1 && size < 40)) {
        return null;
      }
      final wide = version == 1;
      final earliest = wide
          ? data.getUint64(box + 20)
          : data.getUint32(box + 20);
      final offset = wide ? data.getUint64(box + 28) : data.getUint32(box + 24);
      if (earliest < 0 || offset < 0 || offset > total - end) return null;
      final entries = box + (wide ? 40 : 32);
      final count = data.getUint16(entries - 2);
      if (count == 0 || entries + count * 12 != end) return null;
      var remaining = total - end - offset;
      for (var p = entries; p < end; p += 12) {
        final bytes = data.getUint32(p);
        // Nested references need another index and are not guessed.
        if (bytes == 0 ||
            bytes >= 0x80000000 ||
            bytes > remaining ||
            data.getUint32(p + 4) == 0) {
          return null;
        }
        remaining -= bytes;
      }
      return BtrSeekIndex._(
        data,
        entries,
        count,
        scale,
        earliest,
        end + offset,
      );
    }
    return null;
  }

  // Estimate the rate of the fragment actually being requested. Walking
  // from the last match keeps sequential reads cheap. No range is derived
  // from this estimate, and seeks can freely move the cursor backwards.
  double? bytesPerSecondAt(int offset) {
    if (offset < _firstByte) return null;
    if (offset < _segmentStart) {
      _segment = 0;
      _segmentStart = _firstByte;
    }
    while (_segment < _count) {
      final p = _entries + _segment * 12;
      final size = _data.getUint32(p);
      if (offset < _segmentStart + size) {
        return size / _data.getUint32(p + 4) * _scale;
      }
      _segmentStart += size;
      _segment++;
    }
    return null;
  }

  int? byteAt(Duration position) {
    final ms = position.inMilliseconds;
    if (ms < 0 || ms > 0x7fffffffffffffff ~/ _scale) return null;
    var ticks = ms * _scale ~/ 1000 - _earliest;
    if (ticks < 0) return null;
    var offset = _firstByte;
    for (var i = 0; i < _count; i++) {
      final p = _entries + i * 12;
      final duration = _data.getUint32(p + 4);
      if (ticks < duration) return offset;
      ticks -= duration;
      offset += _data.getUint32(p);
    }
    return null;
  }
}
