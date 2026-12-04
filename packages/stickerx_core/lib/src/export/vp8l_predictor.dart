import 'dart:typed_data';

/// VP8L spatial prediction (RFC 9649 §4.1).
///
/// The image is divided into `2^bits`-pixel square tiles; for each tile the
/// encoder picks the predictor mode (0–13) with the smallest residual
/// magnitude. [argb] is replaced by residuals (pixel − prediction, per
/// channel mod 256). Returns the per-tile mode image (mode in green).
Uint32List applyPredictor(Uint32List argb, int w, int h, int bits) {
  final orig = Uint32List.fromList(argb);
  final tile = 1 << bits;
  final tw = (w + tile - 1) >> bits, th = (h + tile - 1) >> bits;
  final modes = Uint32List(tw * th);

  for (var ty = 0; ty < th; ty++) {
    for (var tx = 0; tx < tw; tx++) {
      var best = 11, bestCost = 1 << 62;
      for (var mode = 0; mode < 14; mode++) {
        var cost = 0;
        for (var y = ty * tile; y < (ty + 1) * tile && y < h; y++) {
          if (y == 0) continue; // first row uses fixed predictors
          for (var x = tx * tile; x < (tx + 1) * tile && x < w; x++) {
            if (x == 0) continue; // first column uses fixed predictors
            final i = y * w + x;
            cost += _residualCost(orig[i], _predict(mode, orig, i, w));
          }
        }
        if (cost < bestCost) {
          bestCost = cost;
          best = mode;
        }
      }
      modes[ty * tw + tx] = 0xff000000 | (best << 8);
    }
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final int pred;
      if (y == 0) {
        pred = x == 0 ? 0xff000000 : orig[i - 1];
      } else if (x == 0) {
        pred = orig[i - w];
      } else {
        pred = _predict((modes[(y >> bits) * tw + (x >> bits)] >> 8) & 0xff, orig, i, w);
      }
      argb[i] = _sub(orig[i], pred);
    }
  }
  return modes;
}

int _residualCost(int p, int pred) {
  var c = 0;
  for (var s = 0; s < 32; s += 8) {
    final d = (((p >> s) & 0xff) - ((pred >> s) & 0xff)) & 0xff;
    c += d < 128 ? d : 256 - d;
  }
  return c;
}

int _sub(int a, int b) {
  var out = 0;
  for (var s = 0; s < 32; s += 8) {
    out |= ((((a >> s) & 0xff) - ((b >> s) & 0xff)) & 0xff) << s;
  }
  return out;
}

int _avg2(int a, int b) {
  var out = 0;
  for (var s = 0; s < 32; s += 8) {
    out |= ((((a >> s) & 0xff) + ((b >> s) & 0xff)) >> 1) << s;
  }
  return out;
}

int _clamp(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

int _clampAddSubFull(int a, int b, int c) {
  var out = 0;
  for (var s = 0; s < 32; s += 8) {
    out |= _clamp(((a >> s) & 0xff) + ((b >> s) & 0xff) - ((c >> s) & 0xff)) << s;
  }
  return out;
}

int _clampAddSubHalf(int a, int b) {
  var out = 0;
  for (var s = 0; s < 32; s += 8) {
    final ca = (a >> s) & 0xff, cb = (b >> s) & 0xff;
    out |= _clamp(ca + (ca - cb) ~/ 2) << s;
  }
  return out;
}

int _select(int l, int t, int tl) {
  var pl = 0, pt = 0;
  for (var s = 0; s < 32; s += 8) {
    final p = ((l >> s) & 0xff) + ((t >> s) & 0xff) - ((tl >> s) & 0xff);
    pl += (p - ((l >> s) & 0xff)).abs();
    pt += (p - ((t >> s) & 0xff)).abs();
  }
  return pl < pt ? l : t;
}

/// Prediction for pixel [i] (x ≥ 1, y ≥ 1). Indices are contiguous, so the
/// top-right of the last column is the first pixel of the current row, as
/// the specification requires.
int _predict(int mode, Uint32List p, int i, int w) {
  final l = p[i - 1], t = p[i - w], tl = p[i - w - 1], tr = p[i - w + 1];
  switch (mode) {
    case 0:
      return 0xff000000;
    case 1:
      return l;
    case 2:
      return t;
    case 3:
      return tr;
    case 4:
      return tl;
    case 5:
      return _avg2(_avg2(l, tr), t);
    case 6:
      return _avg2(l, tl);
    case 7:
      return _avg2(l, t);
    case 8:
      return _avg2(tl, t);
    case 9:
      return _avg2(t, tr);
    case 10:
      return _avg2(_avg2(l, tl), _avg2(t, tr));
    case 11:
      return _select(l, t, tl);
    case 12:
      return _clampAddSubFull(l, t, tl);
    default:
      return _clampAddSubHalf(_avg2(l, t), tl);
  }
}
