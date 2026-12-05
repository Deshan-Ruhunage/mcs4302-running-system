// Week 10 lab: the compute task used on both sides.
// The same algorithm runs in backend/w10_router.py (box_blur), so the
// checksum of a local run and a server run must be identical.
import 'dart:typed_data';

/// A deterministic grayscale test image of size x size pixels (1 byte each).
Uint8List makeImage(int size) {
  final img = Uint8List(size * size);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      img[y * size + x] = (x * 7 + y * 13 + (x * y) % 31) & 0xFF;
    }
  }
  return img;
}

/// 3x3 box blur, applied [passes] times. Integer arithmetic; border pixels
/// stay unchanged. More passes = more computation on the same data.
Uint8List boxBlur(Uint8List src, int size, int passes) {
  var a = Uint8List.fromList(src);
  var b = Uint8List.fromList(src);
  for (var p = 0; p < passes; p++) {
    for (var y = 1; y < size - 1; y++) {
      final row = y * size;
      for (var x = 1; x < size - 1; x++) {
        final i = row + x;
        final s = a[i - size - 1] + a[i - size] + a[i - size + 1] +
            a[i - 1] + a[i] + a[i + 1] +
            a[i + size - 1] + a[i + size] + a[i + size + 1];
        b[i] = s ~/ 9;
      }
    }
    final t = a;
    a = b;
    b = t;
  }
  return a;
}

int checksum(Uint8List img) {
  var s = 0;
  for (final v in img) {
    s += v;
  }
  return s;
}

/// Input for a background isolate (compute()).
class BlurJob {
  final Uint8List pixels;
  final int size;
  final int passes;
  const BlurJob(this.pixels, this.size, this.passes);
}

/// Output from the isolate: the checksum and the pure computation time.
class BlurResult {
  final int checksum;
  final double computeMs;
  const BlurResult(this.checksum, this.computeMs);
}

/// Top-level function, so it can be passed to compute().
BlurResult runBlurJob(BlurJob job) {
  final sw = Stopwatch()..start();
  final out = boxBlur(job.pixels, job.size, job.passes);
  final c = checksum(out);
  sw.stop();
  return BlurResult(c, sw.elapsedMicroseconds / 1000.0);
}
