import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import '../geometry/affine.dart';
import '../imaging/raster.dart';
import 'alpha_mask.dart';

/// Brush stroke parameters shared by the eraser and restore brushes.
class BrushSpec {
  const BrushSpec({this.size = 40, this.hardness = 0.8, this.strength = 1});

  /// Diameter in raster pixels.
  final double size;

  /// 0 = very soft falloff, 1 = hard edge.
  final double hardness;

  /// 0..1 per dab.
  final double strength;
}

enum BrushMode { erase, restore }

/// Paints eraser/restore dabs into an [AlphaMask].
class MaskBrush {
  const MaskBrush(this.spec, this.mode);
  final BrushSpec spec;
  final BrushMode mode;

  /// Applies a stroke through [points] (raster coordinates). Dabs are spaced
  /// at 1/4 of the brush radius so fast strokes stay continuous.
  void stroke(AlphaMask mask, List<Vec2> points) {
    if (points.isEmpty) return;
    final r = spec.size / 2;
    final spacing = math.max(0.5, r / 4);
    dab(mask, points.first);
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final len = (b - a).length;
      final steps = (len / spacing).ceil();
      for (var s = 1; s <= steps; s++) {
        dab(mask, a + (b - a) * (s / steps));
      }
    }
  }

  void dab(AlphaMask mask, Vec2 c) {
    final r = spec.size / 2;
    if (r <= 0) return;
    final inner = r * spec.hardness.clamp(0.0, 1.0);
    final x0 = (c.x - r).floor().clamp(0, mask.width - 1);
    final x1 = (c.x + r).ceil().clamp(0, mask.width - 1);
    final y0 = (c.y - r).floor().clamp(0, mask.height - 1);
    final y1 = (c.y + r).ceil().clamp(0, mask.height - 1);
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final d = math.sqrt(math.pow(x + 0.5 - c.x, 2) + math.pow(y + 0.5 - c.y, 2));
        if (d > r) continue;
        final falloff =
            d <= inner ? 1.0 : 1 - (d - inner) / math.max(1e-6, r - inner);
        final amt = falloff * spec.strength;
        final i = y * mask.width + x;
        final cur = mask.data[i];
        mask.data[i] = mode == BrushMode.erase
            ? math.min(cur, (cur * (1 - amt)).round())
            : math.max(cur, (cur + (255 - cur) * amt).round());
      }
    }
  }
}

/// Perceptual-ish colour distance in 0..~441 (RGB Euclidean weighted).
double _colorDist(Uint8List p, int i, int r, int g, int b) {
  final dr = p[i] - r, dg = p[i + 1] - g, db = p[i + 2] - b;
  // "Redmean" approximation of perceived difference.
  final rm = (p[i] + r) / 2;
  return math.sqrt((2 + rm / 256) * dr * dr +
          4 * dg * dg +
          (2 + (255 - rm) / 256) * db * db) /
      3;
}

/// Magic wand: selects pixels similar to the seed colour.
///
/// Returns a selection mask (255 = selected). [tolerance] is 0..100.
/// With [contiguous] the selection is a scanline flood fill from the seed;
/// otherwise every similar pixel in the image is selected. Already
/// transparent pixels are always treated as selectable.
AlphaMask magicWand(Raster r, int seedX, int seedY,
    {double tolerance = 20, bool contiguous = true, double softness = 0.15}) {
  final sel = AlphaMask.empty(r.width, r.height);
  if (seedX < 0 || seedY < 0 || seedX >= r.width || seedY >= r.height) {
    return sel;
  }
  final p = r.pixels;
  final si = (seedY * r.width + seedX) * 4;
  final sr = p[si], sg = p[si + 1], sb = p[si + 2];
  final tol = tolerance.clamp(0, 100) * 1.6; // map to colour distance scale
  final soft = math.max(1.0, tol * softness);

  int coverage(int idx) {
    if (p[idx * 4 + 3] < 8) return 255;
    final d = _colorDist(p, idx * 4, sr, sg, sb);
    if (d <= tol) return 255;
    if (d >= tol + soft) return 0;
    return (255 * (1 - (d - tol) / soft)).round();
  }

  if (!contiguous) {
    for (var i = 0; i < sel.data.length; i++) {
      sel.data[i] = coverage(i);
    }
    return sel;
  }

  // Scanline flood fill; partially covered pixels are included but do not
  // propagate the fill further, giving a soft but bounded edge.
  final w = r.width, h = r.height;
  final visited = Uint8List(w * h);
  final queue = Queue<int>()..add(seedY * w + seedX);
  while (queue.isNotEmpty) {
    final start = queue.removeFirst();
    if (visited[start] == 1) continue;
    final y = start ~/ w;
    var lx = start % w;
    while (lx > 0 && visited[y * w + lx - 1] == 0 && coverage(y * w + lx - 1) == 255) {
      lx--;
    }
    var x = lx;
    var aboveOpen = false, belowOpen = false;
    while (x < w) {
      final i = y * w + x;
      if (visited[i] == 1) break;
      final c = coverage(i);
      if (c == 0) break;
      visited[i] = 1;
      sel.data[i] = c;
      if (c < 255) break;
      if (y > 0) {
        final up = i - w;
        final open = visited[up] == 0 && coverage(up) > 0;
        if (open && !aboveOpen) queue.add(up);
        aboveOpen = open;
      }
      if (y < h - 1) {
        final dn = i + w;
        final open = visited[dn] == 0 && coverage(dn) > 0;
        if (open && !belowOpen) queue.add(dn);
        belowOpen = open;
      }
      x++;
    }
  }
  return sel;
}

/// Colour-based removal (chroma key): returns a keep-mask where pixels near
/// [key] become transparent, with a soft ramp over [softness].
AlphaMask colorKey(Raster r, int keyArgb,
    {double tolerance = 25, double softness = 10}) {
  final m = AlphaMask(r.width, r.height);
  final kr = (keyArgb >> 16) & 0xff,
      kg = (keyArgb >> 8) & 0xff,
      kb = keyArgb & 0xff;
  final tol = tolerance * 1.6, soft = math.max(1.0, softness * 1.6);
  for (var i = 0; i < m.data.length; i++) {
    final d = _colorDist(r.pixels, i * 4, kr, kg, kb);
    if (d <= tol) {
      m.data[i] = 0;
    } else if (d < tol + soft) {
      m.data[i] = (255 * (d - tol) / soft).round();
    }
  }
  return m;
}

/// "Remove plain background": flood fills inward from every border pixel
/// whose colour matches the dominant border colour. Works without any model
/// for screenshots, product shots and photos on plain backdrops.
///
/// Returns a keep-mask (255 = foreground), or null when the border has no
/// dominant colour (i.e. a busy background — suggest other tools).
AlphaMask? removeUniformBackground(Raster r,
    {double tolerance = 18, double minBorderShare = 0.35}) {
  final w = r.width, h = r.height;
  final border = <int>[
    for (var x = 0; x < w; x++) ...[x, (h - 1) * w + x],
    for (var y = 1; y < h - 1; y++) ...[y * w, y * w + w - 1],
  ];
  // Quantised histogram of border colours.
  final hist = <int, int>{};
  for (final i in border) {
    final p = i * 4;
    if (r.pixels[p + 3] < 8) continue;
    final key = ((r.pixels[p] >> 4) << 8) |
        ((r.pixels[p + 1] >> 4) << 4) |
        (r.pixels[p + 2] >> 4);
    hist[key] = (hist[key] ?? 0) + 1;
  }
  final keep = AlphaMask(w, h);
  if (hist.isEmpty) {
    // Border already transparent: nothing to remove.
    return keep;
  }
  final top = hist.entries.reduce((a, b) => a.value >= b.value ? a : b);
  if (top.value / border.length < minBorderShare) return null;

  // Average colour of the dominant bin.
  var sr = 0, sg = 0, sb = 0, cnt = 0;
  for (final i in border) {
    final p = i * 4;
    if (r.pixels[p + 3] < 8) continue;
    final key = ((r.pixels[p] >> 4) << 8) |
        ((r.pixels[p + 1] >> 4) << 4) |
        (r.pixels[p + 2] >> 4);
    if (key != top.key) continue;
    sr += r.pixels[p];
    sg += r.pixels[p + 1];
    sb += r.pixels[p + 2];
    cnt++;
  }
  sr ~/= cnt;
  sg ~/= cnt;
  sb ~/= cnt;
  final tol = tolerance * 1.6, soft = math.max(4.0, tol * 0.5);
  int coverage(int i) {
    if (r.pixels[i * 4 + 3] < 8) return 255;
    final d = _colorDist(r.pixels, i * 4, sr, sg, sb);
    if (d <= tol) return 255;
    if (d >= tol + soft) return 0;
    return (255 * (1 - (d - tol) / soft)).round();
  }

  // Multi-seed BFS from the border through background-coloured pixels.
  final sel = AlphaMask.empty(w, h);
  final visited = Uint8List(w * h);
  final queue = Queue<int>();
  for (final i in border) {
    if (visited[i] == 0 && coverage(i) == 255) {
      visited[i] = 1;
      queue.add(i);
    }
  }
  while (queue.isNotEmpty) {
    final i = queue.removeFirst();
    final c = coverage(i);
    sel.data[i] = c;
    if (c < 255) continue; // soft edge pixel: include, do not spread
    final x = i % w, y = i ~/ w;
    void visit(int j) {
      if (visited[j] == 0 && coverage(j) > 0) {
        visited[j] = 1;
        queue.add(j);
      }
    }

    if (x > 0) visit(i - 1);
    if (x < w - 1) visit(i + 1);
    if (y > 0) visit(i - w);
    if (y < h - 1) visit(i + w);
  }
  keep.subtract(sel);
  return keep.refine(minArea: math.max(16, (w * h) ~/ 4000), feather: 0.7);
}

/// Interactive foreground/background segmentation from user scribbles.
///
/// Implements seeded region competition: foreground and background seeds
/// grow simultaneously through a priority queue ordered by accumulated colour
/// gradient cost (a geodesic Voronoi partition), which snaps the boundary to
/// colour edges between the user's strokes. Pure Dart, no model required.
AlphaMask scribbleSegment(Raster r,
    {required List<Vec2> foreground, required List<Vec2> background,
    double feather = 1}) {
  final w = r.width, h = r.height, n = w * h;
  final cost = Float64List(n)..fillRange(0, n, double.infinity);
  final label = Int8List(n); // 0 unknown, 1 fg, 2 bg
  final heap = _MinHeap();
  void seed(Vec2 v, int lab) {
    final x = v.x.round(), y = v.y.round();
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    final i = y * w + x;
    cost[i] = 0;
    label[i] = lab;
    heap.push(0, i);
  }

  for (final v in foreground) {
    seed(v, 1);
  }
  for (final v in background) {
    seed(v, 2);
  }
  // Pixels that are already transparent count as background seeds.
  for (var i = 0; i < n; i++) {
    if (r.pixels[i * 4 + 3] < 8 && label[i] == 0) {
      cost[i] = 0;
      label[i] = 2;
      heap.push(0, i);
    }
  }
  if (heap.isEmpty) return AlphaMask(w, h);
  final p = r.pixels;
  while (heap.isNotEmpty) {
    final (c, i) = heap.pop();
    if (c > cost[i]) continue;
    final x = i % w, y = i ~/ w;
    void relax(int j) {
      final g = _colorDist(p, j * 4, p[i * 4], p[i * 4 + 1], p[i * 4 + 2]);
      final nc = c + 1 + g * g * 0.05;
      if (nc < cost[j]) {
        cost[j] = nc;
        label[j] = label[i];
        heap.push(nc, j);
      }
    }

    if (x > 0) relax(i - 1);
    if (x < w - 1) relax(i + 1);
    if (y > 0) relax(i - w);
    if (y < h - 1) relax(i + w);
  }
  final m = AlphaMask.empty(w, h);
  for (var i = 0; i < n; i++) {
    m.data[i] = label[i] == 1 ? 255 : 0;
  }
  return feather > 0 ? m.feather(feather) : m;
}

class _MinHeap {
  final _k = <double>[];
  final _v = <int>[];
  bool get isEmpty => _k.isEmpty;
  bool get isNotEmpty => _k.isNotEmpty;

  void push(double k, int v) {
    _k.add(k);
    _v.add(v);
    var i = _k.length - 1;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_k[parent] <= _k[i]) break;
      _swap(i, parent);
      i = parent;
    }
  }

  (double, int) pop() {
    final k = _k.first, v = _v.first;
    final lk = _k.removeLast(), lv = _v.removeLast();
    if (_k.isNotEmpty) {
      _k[0] = lk;
      _v[0] = lv;
      var i = 0;
      while (true) {
        final l = 2 * i + 1, rr = l + 1;
        var m = i;
        if (l < _k.length && _k[l] < _k[m]) m = l;
        if (rr < _k.length && _k[rr] < _k[m]) m = rr;
        if (m == i) break;
        _swap(i, m);
        i = m;
      }
    }
    return (k, v);
  }

  void _swap(int a, int b) {
    final tk = _k[a];
    _k[a] = _k[b];
    _k[b] = tk;
    final tv = _v[a];
    _v[a] = _v[b];
    _v[b] = tv;
  }
}
