import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'raster.dart';

/// Formats StickerX accepts on import.
enum SourceFormat { png, jpeg, webp, bmp, gif }

/// Why an imported file was rejected. User-presentable via [message].
class ImportException implements Exception {
  const ImportException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'ImportException($code): $message';
}

class DecodedImage {
  DecodedImage(this.raster, this.format, this.originalWidth,
      this.originalHeight);

  /// Working raster (possibly downscaled to the working-size limit).
  final Raster raster;
  final SourceFormat format;
  final int originalWidth;
  final int originalHeight;
}

/// Safe image decoding for untrusted files.
///
/// - The format is detected from magic bytes, never from the file name.
/// - Dimensions are read from the header and checked *before* full decode, to
///   refuse decompression bombs.
/// - Any decoder exception becomes an [ImportException]; nothing in the file
///   is ever executed.
class ImageDecoder {
  const ImageDecoder({
    this.maxFileBytes = 100 * 1024 * 1024,
    this.maxPixels = 80 * 1000 * 1000,
    this.maxEdge = 20000,
    this.workingMaxEdge = 2048,
  });

  final int maxFileBytes;
  final int maxPixels;
  final int maxEdge;

  /// Imported images are reduced to this size for editing; stickers are
  /// 512 px so 2048 leaves room for 4× zoom/crop while bounding memory.
  final int workingMaxEdge;

  static SourceFormat? sniff(Uint8List b) {
    bool at(int o, List<int> sig) {
      if (b.length < o + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (b[o + i] != sig[i]) return false;
      }
      return true;
    }

    if (at(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return SourceFormat.png;
    }
    if (at(0, [0xFF, 0xD8, 0xFF])) return SourceFormat.jpeg;
    if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) {
      return SourceFormat.webp;
    }
    if (at(0, [0x42, 0x4D])) return SourceFormat.bmp;
    if (at(0, [0x47, 0x49, 0x46, 0x38])) return SourceFormat.gif;
    return null;
  }

  DecodedImage decode(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const ImportException('empty', 'The file is empty.');
    }
    if (bytes.length > maxFileBytes) {
      throw ImportException('too_large',
          'The file is larger than ${maxFileBytes ~/ (1024 * 1024)} MB.');
    }
    final format = sniff(bytes);
    if (format == null) {
      throw const ImportException('unsupported',
          'Unsupported image format. Use PNG, JPEG, WebP, BMP or GIF.');
    }
    final decoder = switch (format) {
      SourceFormat.png => img.PngDecoder(),
      SourceFormat.jpeg => img.JpegDecoder(),
      SourceFormat.webp => img.WebPDecoder(),
      SourceFormat.bmp => img.BmpDecoder(),
      SourceFormat.gif => img.GifDecoder(),
    };

    img.Image? image;
    try {
      final info = decoder.startDecode(bytes);
      if (info == null) {
        throw const ImportException(
            'corrupt', 'The image header could not be read.');
      }
      final w = info.width, h = info.height;
      if (w <= 0 || h <= 0) {
        throw const ImportException('corrupt', 'The image has no pixels.');
      }
      if (w > maxEdge || h > maxEdge || w * h > maxPixels) {
        throw ImportException('dimensions',
            'The image is too large ($w×$h). Maximum is $maxEdge px per side.');
      }
      // Frame 0 only: GIF/animated WebP import their first frame.
      image = decoder.decodeFrame(0) ?? decoder.decode(bytes, frame: 0);
    } on ImportException {
      rethrow;
    } catch (_) {
      throw const ImportException('corrupt', 'The image is damaged or incomplete.');
    }
    if (image == null) {
      throw const ImportException(
          'corrupt', 'The image is damaged or incomplete.');
    }
    if (format == SourceFormat.jpeg) {
      image = img.bakeOrientation(image);
    }
    final full = Raster.fromImage(image);
    return DecodedImage(
        full.fitWithin(workingMaxEdge), format, image.width, image.height);
  }
}
