import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:stickerx_core/stickerx_core.dart';

/// A long-lived background isolate that renders sticker documents.
///
/// Rasters are uploaded once (by id) and cached in the worker, so each
/// render request only carries the document JSON. Callers (see
/// `EditorController`) keep at most one render in flight and coalesce newer
/// requests, which keeps interactive editing responsive on slow devices.
class RenderWorker {
  RenderWorker._(this._isolate, this._send, this._responses);

  final Isolate _isolate;
  final SendPort _send;
  final ReceivePort _responses;
  final _pending = <int, Completer<Raster>>{};
  var _nextId = 0;

  static Future<RenderWorker> spawn() async {
    final responses = ReceivePort();
    final ready = Completer<SendPort>();
    final isolate = await Isolate.spawn(_main, responses.sendPort,
        debugName: 'stickerx-render');
    late RenderWorker worker;
    responses.listen((msg) {
      if (msg is SendPort) {
        ready.complete(msg);
        return;
      }
      final m = msg as List<Object?>;
      final id = m[0] as int;
      final c = worker._pending.remove(id);
      if (c == null) return;
      if (m[1] == 'ok') {
        final w = m[2] as int, h = m[3] as int;
        final bytes = (m[4] as TransferableTypedData).materialize().asUint8List();
        c.complete(Raster(w, h, bytes));
      } else {
        c.completeError(StateError(m[2] as String));
      }
    });
    worker = RenderWorker._(isolate, await ready.future, responses);
    return worker;
  }

  void putAsset(String id, Raster r) => _send.send(['asset', id, r.width, r.height,
      TransferableTypedData.fromList([r.pixels])]);

  void putMask(String id, AlphaMask m) =>
      _send.send(['mask', id, m.width, m.height, TransferableTypedData.fromList([m.data])]);

  void putVector(String layerId, VectorRaster v) => _send.send([
        'vector', layerId, v.raster.width, v.raster.height,
        TransferableTypedData.fromList([v.raster.pixels]),
        v.pixelRatio, v.originX, v.originY,
      ]);

  void evict(String id) => _send.send(['evict', id]);

  /// Renders [doc] at [size] px in the background.
  Future<Raster> render(StickerDocument doc, {int? size, bool applyStyle = true}) {
    final id = _nextId++;
    final c = Completer<Raster>();
    _pending[id] = c;
    _send.send(['render', id, jsonEncode(doc.toJson()), size, applyStyle]);
    return c.future;
  }

  void dispose() {
    _isolate.kill(priority: Isolate.immediate);
    _responses.close();
    for (final c in _pending.values) {
      c.completeError(StateError('Render worker disposed'));
    }
    _pending.clear();
  }

  // ------------------------------------------------------------ isolate side

  static void _main(SendPort out) {
    final inbox = ReceivePort();
    out.send(inbox.sendPort);
    final inputs = MapRenderInputs();
    const renderer = StickerRenderer();
    inbox.listen((msg) {
      final m = msg as List<Object?>;
      switch (m[0]) {
        case 'asset':
          inputs.assets[m[1] as String] = Raster(m[2] as int, m[3] as int,
              (m[4] as TransferableTypedData).materialize().asUint8List());
        case 'mask':
          inputs.masks[m[1] as String] = AlphaMask(m[2] as int, m[3] as int,
              (m[4] as TransferableTypedData).materialize().asUint8List());
        case 'vector':
          inputs.vectors[m[1] as String] = VectorRaster(
            Raster(m[2] as int, m[3] as int,
                (m[4] as TransferableTypedData).materialize().asUint8List()),
            pixelRatio: m[5] as double,
            originX: m[6] as double,
            originY: m[7] as double,
          );
        case 'evict':
          inputs.assets.remove(m[1]);
          inputs.masks.remove(m[1]);
          inputs.vectors.remove(m[1]);
        case 'render':
          final id = m[1] as int;
          try {
            final doc = StickerDocument.fromJson(jsonDecode(m[2] as String));
            final r = renderer.render(doc, inputs,
                RenderOptions(size: m[3] as int?, applyStyle: m[4] as bool));
            out.send([id, 'ok', r.width, r.height,
                TransferableTypedData.fromList([r.pixels])]);
          } catch (e) {
            out.send([id, 'error', '$e']);
          }
      }
    });
  }
}

/// Runs an expensive pure function off the UI isolate.
Future<T> runInBackground<T>(T Function() fn) => Isolate.run(fn);
