import 'dart:typed_data';

/// LSB-first bit writer, as used by the WebP lossless (VP8L) bitstream.
class BitWriter {
  final _bytes = BytesBuilder(copy: false);
  final _chunk = Uint8List(1 << 16);
  int _chunkLen = 0;
  int _acc = 0;
  int _nbits = 0;

  /// Writes the low [n] bits of [value] (n ≤ 32).
  void write(int value, int n) {
    if (n == 0) return;
    _acc |= (value & ((1 << n) - 1)) << _nbits;
    _nbits += n;
    while (_nbits >= 8) {
      _put(_acc & 0xff);
      _acc >>= 8;
      _nbits -= 8;
    }
  }

  void _put(int b) {
    _chunk[_chunkLen++] = b;
    if (_chunkLen == _chunk.length) {
      _bytes.add(Uint8List.fromList(_chunk));
      _chunkLen = 0;
    }
  }

  Uint8List finish() {
    if (_nbits > 0) {
      _put(_acc & 0xff);
      _acc = 0;
      _nbits = 0;
    }
    if (_chunkLen > 0) {
      _bytes.add(Uint8List.fromList(_chunk.sublist(0, _chunkLen)));
      _chunkLen = 0;
    }
    return _bytes.takeBytes();
  }
}

/// Computes length-limited Huffman code lengths.
///
/// Builds an ordinary Huffman tree; if the deepest code exceeds [maxLength],
/// small counts are raised (count_min doubling, as libwebp does) and the tree
/// rebuilt. The result is always a complete prefix code when ≥ 2 symbols are
/// used.
Uint8List huffmanLengths(List<int> freqs, int maxLength) {
  final n = freqs.length;
  final lengths = Uint8List(n);
  final used = <int>[for (var i = 0; i < n; i++) if (freqs[i] > 0) i];
  if (used.isEmpty) return lengths;
  if (used.length == 1) {
    lengths[used.first] = 1;
    return lengths;
  }
  for (var countMin = 1;; countMin *= 2) {
    final f = [for (final s in used) freqs[s] < countMin ? countMin : freqs[s]];
    final depth = _treeDepths(f);
    var maxD = 0;
    for (final d in depth) {
      if (d > maxD) maxD = d;
    }
    if (maxD <= maxLength) {
      for (var i = 0; i < used.length; i++) {
        lengths[used[i]] = depth[i];
      }
      return lengths;
    }
  }
}

/// Huffman depths for the given positive weights (two-queue O(n log n)).
List<int> _treeDepths(List<int> weights) {
  final m = weights.length;
  // Nodes: leaves 0..m-1, internal m..2m-2.
  final w = List<int>.filled(2 * m - 1, 0);
  final parent = List<int>.filled(2 * m - 1, -1);
  final order = List<int>.generate(m, (i) => i)
    ..sort((a, b) {
      final c = weights[a].compareTo(weights[b]);
      return c != 0 ? c : a.compareTo(b);
    });
  for (var i = 0; i < m; i++) {
    w[i] = weights[i];
  }
  var leafPos = 0;
  var internalHead = m, internalTail = m;
  int popMin() {
    if (leafPos < m &&
        (internalHead >= internalTail ||
            w[order[leafPos]] <= w[internalHead])) {
      return order[leafPos++];
    }
    return internalHead++;
  }

  for (var k = 0; k < m - 1; k++) {
    final a = popMin(), b = popMin();
    final node = internalTail++;
    w[node] = w[a] + w[b];
    parent[a] = node;
    parent[b] = node;
  }
  final depth = List<int>.filled(2 * m - 1, 0);
  for (var i = 2 * m - 3; i >= 0; i--) {
    depth[i] = depth[parent[i]] + 1;
  }
  return depth.sublist(0, m);
}

/// Canonical codes (MSB-first values) for the given lengths, assigned in
/// order of (length, symbol) — identical to DEFLATE and VP8L decoders.
Int32List canonicalCodes(Uint8List lengths) {
  var maxLen = 0;
  for (final l in lengths) {
    if (l > maxLen) maxLen = l;
  }
  final blCount = List<int>.filled(maxLen + 1, 0);
  for (final l in lengths) {
    if (l > 0) blCount[l]++;
  }
  final next = List<int>.filled(maxLen + 2, 0);
  var code = 0;
  for (var bits = 1; bits <= maxLen; bits++) {
    code = (code + blCount[bits - 1]) << 1;
    next[bits] = code;
  }
  final codes = Int32List(lengths.length);
  for (var s = 0; s < lengths.length; s++) {
    final l = lengths[s];
    if (l > 0) codes[s] = next[l]++;
  }
  return codes;
}

int reverseBits(int v, int n) {
  var r = 0;
  for (var i = 0; i < n; i++) {
    r = (r << 1) | (v & 1);
    v >>= 1;
  }
  return r;
}

/// A prefix code ready for writing (codes pre-reversed for LSB-first output).
class PrefixCode {
  PrefixCode(this.lengths) : _rev = _reversed(lengths);

  final Uint8List lengths;
  final Int32List _rev;

  static Int32List _reversed(Uint8List lengths) {
    final c = canonicalCodes(lengths);
    for (var i = 0; i < c.length; i++) {
      c[i] = reverseBits(c[i], lengths[i]);
    }
    return c;
  }

  void writeSymbol(BitWriter w, int s) => w.write(_rev[s], lengths[s]);
}
