import 'dart:typed_data';

import '../imaging/raster.dart';
import 'huffman.dart';
import 'vp8l_predictor.dart';

/// Pure-Dart WebP lossless (VP8L) encoder.
///
/// Implements the subset of the bitstream (RFC 9649) needed for small,
/// exact sticker files:
///  * subtract-green + per-tile spatial predictor transforms (full colour), or
///  * colour-indexing transform with pixel bundling (≤ 256 colours),
///  * LZ77 backward references (hash chains + run/row candidates),
///  * an optional colour cache,
///  * one prefix-code group per image (no meta prefix codes).
///
/// Distances are always emitted as `distance + 120` (the non-plane form),
/// which every conforming decoder accepts; this trades a few bits for a much
/// simpler encoder.
class WebpLosslessEncoder {
  const WebpLosslessEncoder(
      {this.colorCacheBits = 10, this.maxChain = 24, this.predictorBits = 4});

  /// 0 disables the colour cache; otherwise 1..11.
  final int colorCacheBits;

  /// Hash-chain candidates examined per position (speed/size trade-off).
  final int maxChain;

  /// log2 of the predictor tile size (2..9); 0 disables spatial prediction.
  final int predictorBits;

  /// Encodes [r] as a complete RIFF/WEBP file. If the raster has ≤ 256
  /// distinct colours the palette path is used automatically.
  Uint8List encode(Raster r) {
    if (r.width > 16384 || r.height > 16384) {
      throw ArgumentError('VP8L supports at most 16384 px per side');
    }
    final argb = Uint32List(r.width * r.height);
    var hasAlpha = false;
    for (var i = 0; i < argb.length; i++) {
      final p = i * 4;
      final a = r.pixels[p + 3];
      if (a != 255) hasAlpha = true;
      argb[i] = a == 0
          ? 0 // invisible: canonicalise so it compresses to nothing
          : (a << 24) | (r.pixels[p] << 16) | (r.pixels[p + 1] << 8) | r.pixels[p + 2];
    }

    final w = BitWriter();
    // VP8L header.
    w.write(0x2f, 8);
    w.write(r.width - 1, 14);
    w.write(r.height - 1, 14);
    w.write(hasAlpha ? 1 : 0, 1);
    w.write(0, 3); // version

    final palette = _palette(argb, 256);
    if (palette != null) {
      _writePaletteImage(w, argb, r.width, r.height, palette);
    } else {
      // Subtract-green transform.
      w.write(1, 1);
      w.write(2, 2);
      for (var i = 0; i < argb.length; i++) {
        final p = argb[i];
        final g = (p >> 8) & 0xff;
        final rr = (((p >> 16) & 0xff) - g) & 0xff;
        final bb = ((p & 0xff) - g) & 0xff;
        argb[i] = (p & 0xff00ff00) | (rr << 16) | bb;
      }
      if (predictorBits >= 2) {
        // Predictor transform on the green-subtracted image.
        final modes = applyPredictor(argb, r.width, r.height, predictorBits);
        w.write(1, 1);
        w.write(0, 2);
        w.write(predictorBits - 2, 3);
        final tile = 1 << predictorBits;
        _writeImageData(w, modes, (r.width + tile - 1) ~/ tile,
            (r.height + tile - 1) ~/ tile,
            isMain: false, cacheBits: 0);
      }
      w.write(0, 1); // no more transforms
      _writeImageData(w, argb, r.width, r.height,
          isMain: true, cacheBits: colorCacheBits);
    }
    return _riff(w.finish());
  }

  // ---------------------------------------------------------------------

  static List<int>? _palette(Uint32List argb, int max) {
    final set = <int>{};
    for (final p in argb) {
      if (set.add(p) && set.length > max) return null;
    }
    final list = set.toList()..sort();
    return list;
  }

  void _writePaletteImage(
      BitWriter w, Uint32List argb, int width, int height, List<int> palette) {
    final n = palette.length;
    final widthBits = n <= 2 ? 3 : n <= 4 ? 2 : n <= 16 ? 1 : 0;
    w.write(1, 1);
    w.write(3, 2); // colour indexing
    w.write(n - 1, 8);
    // Palette, delta-coded per channel, as a width-n entropy-coded image.
    final pal = Uint32List(n);
    var prev = 0;
    for (var i = 0; i < n; i++) {
      pal[i] = _subPixels(palette[i], prev);
      prev = palette[i];
    }
    _writeImageData(w, pal, n, 1, isMain: false, cacheBits: 0);
    w.write(0, 1); // no more transforms

    final index = <int, int>{for (var i = 0; i < n; i++) palette[i]: i};
    final xsub = 1 << widthBits;
    final bitsPerPixel = 8 >> widthBits;
    final pw = (width + xsub - 1) >> widthBits;
    final packed = Uint32List(pw * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final idx = index[argb[y * width + x]]!;
        final px = y * pw + (x >> widthBits);
        final shift = bitsPerPixel * (x & (xsub - 1));
        packed[px] |= idx << (8 + shift); // indices live in the green channel
      }
    }
    for (var i = 0; i < packed.length; i++) {
      packed[i] |= 0xff000000;
    }
    _writeImageData(w, packed, pw, height,
        isMain: true, cacheBits: 0);
  }

  static int _subPixels(int a, int b) {
    final aa = (((a >> 24) & 0xff) - ((b >> 24) & 0xff)) & 0xff;
    final rr = (((a >> 16) & 0xff) - ((b >> 16) & 0xff)) & 0xff;
    final gg = (((a >> 8) & 0xff) - ((b >> 8) & 0xff)) & 0xff;
    final bb = ((a & 0xff) - (b & 0xff)) & 0xff;
    return (aa << 24) | (rr << 16) | (gg << 8) | bb;
  }

  /// Writes colour-cache info, (meta-prefix bit), prefix codes and the
  /// LZ77-coded pixel stream.
  void _writeImageData(BitWriter w, Uint32List argb, int xsize, int ysize,
      {required bool isMain, required int cacheBits}) {
    final tokens = _lz77(argb, xsize, cacheBits);

    // Histograms.
    final cacheSize = cacheBits > 0 ? 1 << cacheBits : 0;
    final greenH = List<int>.filled(256 + 24 + cacheSize, 0);
    final redH = List<int>.filled(256, 0);
    final blueH = List<int>.filled(256, 0);
    final alphaH = List<int>.filled(256, 0);
    final distH = List<int>.filled(40, 0);
    for (var t = 0; t < tokens.length; t += 3) {
      final kind = tokens[t];
      if (kind == _literal) {
        final p = tokens[t + 1];
        greenH[(p >> 8) & 0xff]++;
        redH[(p >> 16) & 0xff]++;
        blueH[p & 0xff]++;
        alphaH[(p >> 24) & 0xff]++;
      } else if (kind == _cache) {
        greenH[256 + 24 + tokens[t + 1]]++;
      } else {
        greenH[256 + _prefix(tokens[t + 1]).$1]++;
        distH[_prefix(tokens[t + 2] + 120).$1]++;
      }
    }

    if (cacheBits > 0) {
      w.write(1, 1);
      w.write(cacheBits, 4);
    } else {
      w.write(0, 1);
    }
    if (isMain) w.write(0, 1); // no meta prefix codes

    final codes = [
      _writePrefixCode(w, greenH),
      _writePrefixCode(w, redH),
      _writePrefixCode(w, blueH),
      _writePrefixCode(w, alphaH),
      _writePrefixCode(w, distH),
    ];
    final green = codes[0], red = codes[1], blue = codes[2], alpha = codes[3], dist = codes[4];

    for (var t = 0; t < tokens.length; t += 3) {
      final kind = tokens[t];
      if (kind == _literal) {
        final p = tokens[t + 1];
        green.writeSymbol(w, (p >> 8) & 0xff);
        red.writeSymbol(w, (p >> 16) & 0xff);
        blue.writeSymbol(w, p & 0xff);
        alpha.writeSymbol(w, (p >> 24) & 0xff);
      } else if (kind == _cache) {
        green.writeSymbol(w, 256 + 24 + tokens[t + 1]);
      } else {
        final (lp, lbits, lextra) = _prefix(tokens[t + 1]);
        green.writeSymbol(w, 256 + lp);
        w.write(lextra, lbits);
        final (dp, dbits, dextra) = _prefix(tokens[t + 2] + 120);
        dist.writeSymbol(w, dp);
        w.write(dextra, dbits);
      }
    }
  }

  /// Writes a prefix code for histogram [h] and returns it for symbol output.
  static PrefixCode _writePrefixCode(BitWriter w, List<int> h) {
    final used = <int>[for (var i = 0; i < h.length; i++) if (h[i] > 0) i];
    // Simple code: 1 or 2 symbols, all < 256.
    if (used.length <= 2 && used.every((s) => s < 256)) {
      final syms = used.isEmpty ? [0] : used;
      w.write(1, 1); // simple
      w.write(syms.length - 1, 1);
      if (syms[0] <= 1) {
        w.write(0, 1);
        w.write(syms[0], 1);
      } else {
        w.write(1, 1);
        w.write(syms[0], 8);
      }
      if (syms.length == 2) w.write(syms[1], 8);
      final lengths = Uint8List(h.length);
      if (syms.length == 2) {
        lengths[syms[0]] = 1;
        lengths[syms[1]] = 1;
      }
      // One symbol: zero-length code, nothing is written per symbol.
      return PrefixCode(lengths);
    }

    final freqs = [...h];
    if (used.length == 1) {
      // A single symbol ≥ 256 needs a normal code; add a never-used partner
      // so the code is complete.
      freqs[used.first == 0 ? 1 : 0] = 1;
    }
    final lengths = huffmanLengths(freqs, 15);
    _writeCodeLengths(w, lengths);
    return PrefixCode(lengths);
  }

  static const _codeLengthOrder = [
    17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 //
  ];

  /// Normal prefix code: RLE of code lengths (literals 0–15, 17/18 for zero
  /// runs) coded with a code-length code.
  static void _writeCodeLengths(BitWriter w, Uint8List lengths) {
    final tokens = <int>[]; // pairs (symbol, extra)
    var i = 0;
    while (i < lengths.length) {
      final l = lengths[i];
      if (l == 0) {
        var run = 0;
        while (i + run < lengths.length && lengths[i + run] == 0 && run < 138) {
          run++;
        }
        if (run >= 11) {
          tokens..add(18)..add(run - 11);
          i += run;
          continue;
        } else if (run >= 3) {
          tokens..add(17)..add(run - 3);
          i += run;
          continue;
        }
      }
      tokens..add(l)..add(0);
      i++;
    }
    final clFreq = List<int>.filled(19, 0);
    for (var t = 0; t < tokens.length; t += 2) {
      clFreq[tokens[t]]++;
    }
    final usedCl = clFreq.where((f) => f > 0).length;
    if (usedCl < 2) {
      // Keep the code-length code complete.
      clFreq[clFreq[0] == 0 ? 0 : 1] += 1;
    }
    final clLengths = huffmanLengths(clFreq, 7);
    var numCodes = 19;
    while (numCodes > 4 && clLengths[_codeLengthOrder[numCodes - 1]] == 0) {
      numCodes--;
    }
    w.write(0, 1); // normal code
    w.write(numCodes - 4, 4);
    for (var k = 0; k < numCodes; k++) {
      w.write(clLengths[_codeLengthOrder[k]], 3);
    }
    w.write(0, 1); // max_symbol = alphabet size
    final cl = PrefixCode(clLengths);
    for (var t = 0; t < tokens.length; t += 2) {
      final s = tokens[t];
      cl.writeSymbol(w, s);
      if (s == 17) w.write(tokens[t + 1], 3);
      if (s == 18) w.write(tokens[t + 1], 7);
    }
  }

  /// LZ77 prefix coding of a length or distance value ≥ 1:
  /// returns (prefix symbol, extra bit count, extra bits value).
  static (int, int, int) _prefix(int value) {
    final d = value - 1;
    if (d < 4) return (d, 0, 0);
    final h = d.bitLength - 1;
    final second = (d >> (h - 1)) & 1;
    final extraBits = h - 1;
    return (2 * h + second, extraBits, d & ((1 << extraBits) - 1));
  }

  static const _literal = 0, _cache = 1, _copy = 2;
  static const _maxLength = 4096;
  static const _minLength = 3;

  /// Greedy LZ77 with hash chains. Tokens are triples:
  /// (literal, argb, 0) | (cache, index, 0) | (copy, length, distance).
  /// The colour cache is updated exactly as a decoder would.
  List<int> _lz77(Uint32List argb, int xsize, int cacheBits) {
    final n = argb.length;
    final tokens = <int>[];
    const hashBits = 16;
    final head = Int32List(1 << hashBits)..fillRange(0, 1 << hashBits, -1);
    final chain = Int32List(n);
    final cache = cacheBits > 0 ? Uint32List(1 << cacheBits) : null;
    final cacheValid = cacheBits > 0 ? Uint8List(1 << cacheBits) : null;
    final maxDist = (1 << 20) - 120;

    int hashAt(int i) {
      final a = argb[i];
      final b = i + 1 < n ? argb[i + 1] : 0;
      return (((a * 0x9E3779B1) ^ (b * 0x85EBCA6B)) & 0xffffffff) >>
          (32 - hashBits);
    }

    void insert(int i) {
      if (i + 1 >= n) return;
      final h = hashAt(i);
      chain[i] = head[h];
      head[h] = i;
    }

    int matchLen(int i, int j) {
      var l = 0;
      final lim = (n - i) < _maxLength ? n - i : _maxLength;
      while (l < lim && argb[i + l] == argb[j + l]) {
        l++;
      }
      return l;
    }

    void cacheInsert(int p) {
      if (cache == null) return;
      final k = ((p * 0x1e35a7bd) & 0xffffffff) >> (32 - cacheBits);
      cache[k] = p;
      cacheValid![k] = 1;
    }

    var i = 0;
    while (i < n) {
      var bestLen = 0, bestDist = 0;
      if (i >= 1) {
        final l = matchLen(i, i - 1);
        if (l > bestLen) {
          bestLen = l;
          bestDist = 1;
        }
      }
      if (i >= xsize && xsize > 1) {
        final l = matchLen(i, i - xsize);
        if (l > bestLen) {
          bestLen = l;
          bestDist = xsize;
        }
      }
      if (bestLen < _maxLength && i + 1 < n) {
        var j = head[hashAt(i)];
        var tries = maxChain;
        while (j >= 0 && tries-- > 0 && i - j <= maxDist) {
          final l = matchLen(i, j);
          if (l > bestLen) {
            bestLen = l;
            bestDist = i - j;
            if (l >= _maxLength) break;
          }
          j = chain[j];
        }
      }
      if (bestLen >= _minLength) {
        tokens..add(_copy)..add(bestLen)..add(bestDist);
        for (var k = 0; k < bestLen; k++) {
          insert(i + k);
          cacheInsert(argb[i + k]);
        }
        i += bestLen;
      } else {
        final p = argb[i];
        if (cache != null) {
          final k = ((p * 0x1e35a7bd) & 0xffffffff) >> (32 - cacheBits);
          if (cacheValid![k] == 1 && cache[k] == p) {
            tokens..add(_cache)..add(k)..add(0);
          } else {
            tokens..add(_literal)..add(p)..add(0);
          }
        } else {
          tokens..add(_literal)..add(p)..add(0);
        }
        insert(i);
        cacheInsert(p);
        i++;
      }
    }
    return tokens;
  }

  static Uint8List _riff(Uint8List vp8l) {
    final pad = vp8l.length.isOdd ? 1 : 0;
    final total = 4 + 8 + vp8l.length + pad;
    final out = Uint8List(8 + total);
    final bd = ByteData.view(out.buffer);
    out.setAll(0, 'RIFF'.codeUnits);
    bd.setUint32(4, total, Endian.little);
    out.setAll(8, 'WEBP'.codeUnits);
    out.setAll(12, 'VP8L'.codeUnits);
    bd.setUint32(16, vp8l.length, Endian.little);
    out.setAll(20, vp8l);
    return out;
  }
}
