import 'dart:math' as math;
import 'dart:typed_data';

/// Exact Euclidean distance transform (Felzenszwalb & Huttenlocher 2012).
///
/// Given a boolean field (`inside[i] == true` = feature pixel), returns for
/// each pixel the Euclidean distance to the nearest feature pixel. Runs in
/// O(w·h): one 1-D lower-envelope-of-parabolas pass over columns, one over
/// rows. Used for silhouette outlines, mask grow/shrink and glows, which is
/// why outlines follow the real shape instead of the bounding box.
Float32List distanceTransform(
    int width, int height, bool Function(int index) inside) {
  const inf = 1e20;
  final n = width * height;
  final f = Float64List(n);
  for (var i = 0; i < n; i++) {
    f[i] = inside(i) ? 0 : inf;
  }
  final maxDim = math.max(width, height);
  final d = Float64List(maxDim);
  final v = Int32List(maxDim);
  final z = Float64List(maxDim + 1);
  final col = Float64List(maxDim);

  // Columns.
  for (var x = 0; x < width; x++) {
    for (var y = 0; y < height; y++) {
      col[y] = f[y * width + x];
    }
    _edt1d(col, height, d, v, z);
    for (var y = 0; y < height; y++) {
      f[y * width + x] = d[y];
    }
  }
  // Rows.
  for (var y = 0; y < height; y++) {
    final row = y * width;
    for (var x = 0; x < width; x++) {
      col[x] = f[row + x];
    }
    _edt1d(col, width, d, v, z);
    for (var x = 0; x < width; x++) {
      f[row + x] = d[x];
    }
  }
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    out[i] = math.sqrt(f[i]);
  }
  return out;
}

void _edt1d(Float64List f, int n, Float64List d, Int32List v, Float64List z) {
  var k = 0;
  v[0] = 0;
  z[0] = -double.infinity;
  z[1] = double.infinity;
  for (var q = 1; q < n; q++) {
    var p = v[k];
    var s = ((f[q] + q * q) - (f[p] + p * p)) / (2 * q - 2 * p);
    // z[0] is -inf, so this always stops at k == 0.
    while (s <= z[k]) {
      k--;
      p = v[k];
      s = ((f[q] + q * q) - (f[p] + p * p)) / (2 * q - 2 * p);
    }
    k++;
    v[k] = q;
    z[k] = s;
    z[k + 1] = double.infinity;
  }
  k = 0;
  for (var q = 0; q < n; q++) {
    while (z[k + 1] < q) {
      k++;
    }
    final dq = q - v[k];
    d[q] = dq * dq + f[v[k]];
  }
}

/// Signed-ish helper: distance from every pixel to the nearest pixel whose
/// alpha is at least [threshold].
Float32List distanceToOpaque(Uint8List alpha, int width, int height,
        {int threshold = 128}) =>
    distanceTransform(width, height, (i) => alpha[i] >= threshold);

/// Distance from every pixel to the nearest *transparent* pixel (pixels
/// outside the raster count as transparent).
Float32List distanceToTransparent(Uint8List alpha, int width, int height,
    {int threshold = 128}) {
  // Pad by one so the image border counts as "outside".
  final pw = width + 2, ph = height + 2;
  final dt = distanceTransform(pw, ph, (i) {
    final x = i % pw - 1, y = i ~/ pw - 1;
    if (x < 0 || y < 0 || x >= width || y >= height) return true;
    return alpha[y * width + x] < threshold;
  });
  final out = Float32List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      out[y * width + x] = dt[(y + 1) * pw + x + 1];
    }
  }
  return out;
}
