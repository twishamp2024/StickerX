import 'dart:typed_data';

import '../imaging/raster.dart';
import 'alpha_mask.dart';

/// Description of an optional, user-supplied segmentation model.
class SegmentationModelInfo {
  const SegmentationModelInfo({
    required this.id,
    required this.name,
    required this.inputSize,
    required this.mean,
    required this.std,
    required this.license,
    this.sha256,
  });

  final String id;
  final String name;

  /// Square input edge, e.g. 320 for U²-Netp.
  final int inputSize;
  final List<double> mean;
  final List<double> std;
  final String license;

  /// Expected checksum of the model file, when known.
  final String? sha256;

  static const u2netp = SegmentationModelInfo(
    id: 'u2netp',
    name: 'U²-Netp (salient object)',
    inputSize: 320,
    mean: [0.485, 0.456, 0.406],
    std: [0.229, 0.224, 0.225],
    license: 'Apache-2.0',
  );

  static const known = [u2netp];
}

/// Runs a local segmentation model. Implemented by each app with a native
/// ONNX Runtime binding; StickerX Core only defines the contract and the
/// pre/post-processing so results are identical on every platform.
abstract interface class SegmentationEngine {
  /// Whether a model is installed and loadable on this device.
  Future<bool> get isAvailable;

  SegmentationModelInfo? get model;

  /// Raw model inference: NCHW float input → single-channel saliency map
  /// (inputSize²) in 0..1.
  Future<Float32List> infer(Float32List nchw);
}

/// Shared pre/post-processing around a [SegmentationEngine].
class AutoBackgroundRemover {
  AutoBackgroundRemover(this.engine);
  final SegmentationEngine engine;

  Future<AlphaMask> removeBackground(Raster source) async {
    final info = engine.model;
    if (info == null || !await engine.isAvailable) {
      throw const SegmentationUnavailable();
    }
    final input = preprocess(source, info);
    final out = await engine.infer(input);
    return postprocess(out, info.inputSize, source.width, source.height);
  }

  /// Resize to the model input and normalise into NCHW floats.
  static Float32List preprocess(Raster src, SegmentationModelInfo info) {
    final s = info.inputSize;
    final r = src.resize(s, s);
    final out = Float32List(3 * s * s);
    for (var i = 0; i < s * s; i++) {
      final a = r.pixels[i * 4 + 3] / 255;
      for (var c = 0; c < 3; c++) {
        // Composite transparent areas on white before inference.
        final v = (r.pixels[i * 4 + c] / 255) * a + (1 - a);
        out[c * s * s + i] = (v - info.mean[c]) / info.std[c];
      }
    }
    return out;
  }

  /// Min-max normalises the saliency map, upsamples to the source size and
  /// refines edges.
  static AlphaMask postprocess(Float32List map, int s, int w, int h) {
    var lo = double.infinity, hi = -double.infinity;
    for (final v in map) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    final range = (hi - lo).abs() < 1e-6 ? 1.0 : hi - lo;
    final small = Raster(s, s);
    for (var i = 0; i < s * s; i++) {
      final v = (((map[i] - lo) / range) * 255).round().clamp(0, 255);
      small.pixels[i * 4] = v;
      small.pixels[i * 4 + 3] = 255;
    }
    final big = small.resize(w, h);
    final m = AlphaMask.empty(w, h);
    for (var i = 0; i < w * h; i++) {
      m.data[i] = big.pixels[i * 4];
    }
    return m.refine(minArea: (w * h) ~/ 2000 + 8, feather: 0.6);
  }
}

class SegmentationUnavailable implements Exception {
  const SegmentationUnavailable();
  @override
  String toString() =>
      'Automatic background removal needs an optional model. Import one in Settings → Models, or use the manual, colour or magic-wand tools.';
}
