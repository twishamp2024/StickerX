import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:stickerx_core/stickerx_core.dart';

import '../render/render_worker.dart';
import '../render/vector_rasterizer.dart';

/// Interactive tools available on the canvas.
enum EditorTool {
  move,
  erase,
  restore,
  magicWand,
  colorKey,
  keepScribble,
  removeScribble,
  draw,
}

extension EditorToolX on EditorTool {
  bool get paintsMask =>
      this == EditorTool.erase || this == EditorTool.restore;
  bool get isScribble =>
      this == EditorTool.keepScribble || this == EditorTool.removeScribble;
  String get label => switch (this) {
        EditorTool.move => 'Move',
        EditorTool.erase => 'Erase',
        EditorTool.restore => 'Restore',
        EditorTool.magicWand => 'Magic wand',
        EditorTool.colorKey => 'Remove colour',
        EditorTool.keepScribble => 'Mark keep',
        EditorTool.removeScribble => 'Mark remove',
        EditorTool.draw => 'Draw',
      };
}

/// Editing session for one sticker document.
///
/// Owns undo history, the selected layer, tool settings, the rasters the
/// document references, and the live preview rendered by [RenderWorker].
/// Shared by StickerX Desktop and StickerX Mobile; only the views differ.
class EditorController extends ChangeNotifier {
  EditorController({
    required this.store,
    required this.worker,
    required StickerDocument document,
    VectorLayerRasterizer? rasterizer,
  })  : rasterizer = rasterizer ?? VectorLayerRasterizer(),
        _history = History(document);

  final LibraryStore store;
  final RenderWorker worker;
  final VectorLayerRasterizer rasterizer;
  final History<StickerDocument> _history;

  final _assets = <String, Raster>{};
  final _masks = <String, AlphaMask>{};
  final _unsavedMasks = <String>{};

  StickerDocument get document => _history.present;
  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;

  String? _selectedLayerId;
  String? get selectedLayerId => _selectedLayerId;
  Layer? get selectedLayer =>
      _selectedLayerId == null ? null : document.layerById(_selectedLayerId!);

  EditorTool _tool = EditorTool.move;
  EditorTool get tool => _tool;
  set tool(EditorTool t) {
    _tool = t;
    _scribbleKeep.clear();
    _scribbleRemove.clear();
    notifyListeners();
  }

  BrushSpec brush = const BrushSpec(size: 36, hardness: 0.7);
  double wandTolerance = 22;
  bool wandContiguous = true;
  double colorKeyTolerance = 20;
  Rgba drawColor = Rgba.black;
  double drawWidth = 8;

  bool _dirty = false;
  bool get isDirty => _dirty;

  /// Latest rendered preview (512 px), or null while the first render runs.
  ui.Image? preview;
  bool rendering = false;
  String? lastError;

  /// Shows the unedited source instead of the result ("before").
  bool showBefore = false;

  /// Render of the document with masks, adjustments and style removed.
  ui.Image? beforePreview;

  Future<void> setShowBefore(bool v) async {
    showBefore = v;
    notifyListeners();
    if (!v) return;
    final original = document.copyWith(
      style: StickerStyle.none,
      background: BackgroundSpec.transparent,
      layers: [
        for (final l in document.layers)
          if (l is ImageLayer)
            l.copyWith(clearMask: true, clearCrop: true, cropShape: CropShape.rectangle,
                adjustments: Adjustments.neutral)
          else
            l
      ],
    );
    final r = await worker.render(original);
    if (_disposed) return;
    beforePreview?.dispose();
    beforePreview = await rasterToImage(r);
    notifyListeners();
  }

  final _scribbleKeep = <Vec2>[];
  final _scribbleRemove = <Vec2>[];
  List<Vec2> get scribbleKeep => List.unmodifiable(_scribbleKeep);
  List<Vec2> get scribbleRemove => List.unmodifiable(_scribbleRemove);

  // ------------------------------------------------------------------ setup

  /// Loads every raster the document references and renders a preview.
  Future<void> load() async {
    for (final l in document.layers.whereType<ImageLayer>()) {
      await _ensureAsset(l.assetId);
      if (l.maskId != null) await _ensureMask(l.maskId!);
    }
    _selectedLayerId ??=
        document.layers.isEmpty ? null : document.layers.last.id;
    await refresh();
  }

  Future<Raster> _ensureAsset(String id) async {
    final hit = _assets[id];
    if (hit != null) return hit;
    final r = await store.loadAsset(id);
    _assets[id] = r;
    worker.putAsset(id, r);
    return r;
  }

  Future<AlphaMask> _ensureMask(String id) async {
    final hit = _masks[id];
    if (hit != null) return hit;
    final m = await store.loadMask(id);
    _masks[id] = m;
    worker.putMask(id, m);
    return m;
  }

  Raster? assetRaster(String id) => _assets[id];
  AlphaMask? maskFor(ImageLayer l) => l.maskId == null ? null : _masks[l.maskId!];

  // -------------------------------------------------------------- rendering

  bool _renderQueued = false;
  bool _renderRunning = false;

  /// Re-renders the preview. Coalesces: at most one render in flight, and
  /// only the newest document is rendered next.
  Future<void> refresh() async {
    _renderQueued = true;
    if (_renderRunning) return;
    _renderRunning = true;
    rendering = true;
    notifyListeners();
    try {
      while (_renderQueued) {
        _renderQueued = false;
        final doc = document;
        for (final l in doc.layers) {
          if (!l.isVector || !l.visible) continue;
          final v = await rasterizer.rasterize(l);
          if (v != null) worker.putVector(l.id, v);
        }
        final r = await worker.render(doc);
        final img = await rasterToImage(r);
        if (_disposed) {
          img.dispose();
          return;
        }
        preview?.dispose();
        preview = img;
        lastError = null;
      }
    } catch (e) {
      lastError = '$e';
    } finally {
      _renderRunning = false;
      rendering = false;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- editing

  /// Applies a document change as one undoable step.
  void apply(StickerDocument next, {String? coalesce}) {
    _history.push(next, coalesceKey: coalesce);
    _dirty = true;
    notifyListeners();
    unawaited(refresh());
  }

  void updateLayer(Layer l, {String? coalesce}) =>
      apply(document.replaceLayer(l), coalesce: coalesce ?? 'layer:${l.id}');

  void select(String? layerId) {
    _selectedLayerId = layerId;
    notifyListeners();
  }

  void undo() {
    if (_history.undo() != null) {
      _dirty = true;
      _fixSelection();
      notifyListeners();
      unawaited(refresh());
    }
  }

  void redo() {
    if (_history.redo() != null) {
      _dirty = true;
      _fixSelection();
      notifyListeners();
      unawaited(refresh());
    }
  }

  void _fixSelection() {
    if (_selectedLayerId != null && document.layerById(_selectedLayerId!) == null) {
      _selectedLayerId = document.layers.isEmpty ? null : document.layers.last.id;
    }
  }

  // Layer commands ---------------------------------------------------------

  void addLayer(Layer l) {
    apply(document.addLayer(l));
    select(l.id);
  }

  /// Adds a photo layer for an already-imported asset (collages, overlays).
  Future<void> addImage(String assetId, int width, int height, {String name = 'Photo'}) async {
    await _ensureAsset(assetId);
    final base = StickerOps.fromAsset(assetId: assetId, width: width, height: height).layers.first;
    addLayer(base.copyBase(name: name));
  }

  void deleteSelected() {
    final l = selectedLayer;
    if (l == null || l.locked) return;
    apply(document.removeLayer(l.id));
    _fixSelection();
  }

  void duplicateSelected() {
    final l = selectedLayer;
    if (l == null) return;
    final id = Ids.next();
    apply(document.duplicateLayer(l.id, newId: id));
    select(id);
  }

  void moveLayer(String id, int index) => apply(document.moveLayer(id, index));

  void toggleVisible(String id) {
    final l = document.layerById(id)!;
    apply(document.replaceLayer(l.copyBase(visible: !l.visible)));
  }

  void toggleLocked(String id) {
    final l = document.layerById(id)!;
    apply(document.replaceLayer(l.copyBase(locked: !l.locked)));
  }

  void rename(String id, String name) {
    final l = document.layerById(id)!;
    apply(document.replaceLayer(l.copyBase(name: name)));
  }

  void setOpacity(String id, double v) {
    final l = document.layerById(id)!;
    apply(document.replaceLayer(l.copyBase(opacity: v)), coalesce: 'opacity:$id');
  }

  void setTransform(String id, LayerTransform t, {String? coalesce}) {
    final l = document.layerById(id)!;
    if (l.locked) return;
    apply(document.replaceLayer(l.copyBase(transform: t)),
        coalesce: coalesce ?? 'transform:$id');
  }

  void setStyle(StickerStyle s, {String? coalesce}) =>
      apply(document.copyWith(style: s), coalesce: coalesce ?? 'style');

  void applyPreset(StylePreset p) => apply(p.applyTo(document));

  void centerSelected() {
    final l = selectedLayer;
    if (l != null) apply(StickerOps.centerLayer(document, l.id));
  }

  Future<void> autoCropSelected() async {
    final l = selectedLayer;
    if (l is! ImageLayer) return;
    final src = await _ensureAsset(l.assetId);
    apply(StickerOps.autoCrop(document, l.id, src, maskFor(l)));
  }

  // --------------------------------------------------------- mask editing

  /// The image layer mask tools act on: the selection if it is an image,
  /// else the topmost image layer.
  ImageLayer? get maskTarget {
    final s = selectedLayer;
    if (s is ImageLayer) return s;
    for (final l in document.layers.reversed) {
      if (l is ImageLayer) return l;
    }
    return null;
  }

  /// Converts a canvas point (512 space) into source-raster pixels of [l].
  Vec2? canvasToSource(ImageLayer l, Vec2 canvasPt) {
    final crop = l.effectiveCrop;
    final inv = l.transform.matrixFor(crop.width, crop.height).invert();
    if (inv == null) return null;
    final local = inv.apply(canvasPt);
    return Vec2(local.x + crop.left, local.y + crop.top);
  }

  AlphaMask? _strokeMask;
  StickerDocument? _strokeBase;
  List<Vec2> _strokePoints = [];

  void beginMaskStroke(Vec2 canvasPt) {
    final l = maskTarget;
    if (l == null) return;
    final src = _assets[l.assetId];
    if (src == null) return;
    _strokeBase = document;
    _strokeMask = (maskFor(l) ?? AlphaMask(src.width, src.height)).clone();
    final p = canvasToSource(l, canvasPt);
    _strokePoints = p == null ? [] : [p];
    _paintStroke();
  }

  void continueMaskStroke(Vec2 canvasPt) {
    final l = maskTarget;
    if (l == null || _strokeMask == null) return;
    final p = canvasToSource(l, canvasPt);
    if (p == null) return;
    _strokePoints = [if (_strokePoints.isNotEmpty) _strokePoints.last, p];
    _paintStroke();
  }

  void _paintStroke() {
    final l = maskTarget;
    final m = _strokeMask;
    if (l == null || m == null) return;
    // Brush size is specified in canvas px; convert to source px.
    final scale = l.transform.scale.abs();
    final spec = BrushSpec(
        size: brush.size / (scale == 0 ? 1 : scale),
        hardness: brush.hardness,
        strength: brush.strength);
    MaskBrush(spec, _tool == EditorTool.restore ? BrushMode.restore : BrushMode.erase)
        .stroke(m, _strokePoints);
    _previewMask(l, m);
  }

  /// Temporarily shows [m] while a stroke is in progress (no history step).
  void _previewMask(ImageLayer l, AlphaMask m) {
    const tempId = '__stroke__';
    _masks[tempId] = m;
    worker.putMask(tempId, m);
    final tmpDoc = document.replaceLayer(l.copyWith(maskId: tempId));
    _history.replacePresent(tmpDoc);
    unawaited(refresh());
  }

  void endMaskStroke() {
    final m = _strokeMask;
    final l = maskTarget;
    _strokeMask = null;
    if (m == null || l == null) return;
    // Restore the pre-stroke document, then commit the stroke as one step.
    _history.replacePresent(_strokeBase!);
    _strokeBase = null;
    _commitMask(l.id, m);
  }

  void _commitMask(String layerId, AlphaMask m) {
    final id = Ids.next();
    _masks[id] = m;
    _unsavedMasks.add(id);
    worker.putMask(id, m);
    final l = document.layerById(layerId) as ImageLayer;
    apply(document.replaceLayer(l.copyWith(maskId: id)));
  }

  /// Applies a whole-mask operation (wand, colour key, auto) as one step.
  Future<void> _maskOp(AlphaMask Function(Raster src, AlphaMask current) op) async {
    final l = maskTarget;
    if (l == null) return;
    final src = await _ensureAsset(l.assetId);
    final cur = maskFor(l) ?? AlphaMask(src.width, src.height);
    final next = await runInBackground(() => op(src, cur));
    _commitMask(l.id, next);
  }

  /// Magic wand at a canvas point: removes the similar region.
  Future<void> magicWandAt(Vec2 canvasPt) async {
    final l = maskTarget;
    if (l == null) return;
    final p = canvasToSource(l, canvasPt);
    if (p == null) return;
    final tol = wandTolerance, contiguous = wandContiguous;
    await _maskOp((src, cur) {
      final sel = magicWand(src, p.x.floor(), p.y.floor(),
          tolerance: tol, contiguous: contiguous);
      return cur.clone()..subtract(sel);
    });
  }

  /// Colour key: removes every pixel close to the colour under the point.
  Future<void> colorKeyAt(Vec2 canvasPt) async {
    final l = maskTarget;
    if (l == null) return;
    final p = canvasToSource(l, canvasPt);
    final src = _assets[l.assetId];
    if (p == null || src == null) return;
    final x = p.x.floor().clamp(0, src.width - 1), y = p.y.floor().clamp(0, src.height - 1);
    final key = src.argbAt(x, y);
    final tol = colorKeyTolerance;
    await _maskOp((s, cur) => cur.clone()..intersect(colorKey(s, key, tolerance: tol)));
  }

  /// One-tap "remove plain background". Returns false when the background
  /// is too busy for the model-free method.
  Future<bool> removePlainBackground() async {
    final l = maskTarget;
    if (l == null) return false;
    final src = await _ensureAsset(l.assetId);
    final keep = await runInBackground(() => removeUniformBackground(src));
    if (keep == null) return false;
    final cur = maskFor(l);
    if (cur != null) keep.intersect(cur);
    _commitMask(l.id, keep);
    await autoCropSelected();
    return true;
  }

  void addScribble(Vec2 canvasPt) {
    final l = maskTarget;
    if (l == null) return;
    final p = canvasToSource(l, canvasPt);
    if (p == null) return;
    (_tool == EditorTool.keepScribble ? _scribbleKeep : _scribbleRemove).add(p);
    notifyListeners();
  }

  /// Runs foreground/background segmentation from the scribbles.
  Future<void> applyScribbles() async {
    if (_scribbleKeep.isEmpty || _scribbleRemove.isEmpty) return;
    final keep = [..._scribbleKeep], remove = [..._scribbleRemove];
    await _maskOp((src, cur) =>
        scribbleSegment(src, foreground: keep, background: remove)..intersect(cur));
    _scribbleKeep.clear();
    _scribbleRemove.clear();
    notifyListeners();
  }

  Future<void> refineMask({double grow = 0, double feather = 0.8}) =>
      _maskOp((src, cur) {
        var m = cur.refine(feather: 0);
        if (grow != 0) m = m.grow(grow);
        return feather > 0 ? m.feather(feather) : m;
      });

  void invertMask() => unawaited(_maskOp((src, cur) => cur.clone()..invert()));

  void resetMask() {
    final l = maskTarget;
    if (l == null) return;
    apply(document.replaceLayer(l.copyWith(clearMask: true)));
  }

  /// Applies an externally computed mask (e.g. from an optional AI model).
  void applyMask(AlphaMask m) {
    final l = maskTarget;
    if (l == null) return;
    _commitMask(l.id, m);
  }

  // ------------------------------------------------------------------ save

  Future<void> save() async {
    final doc = document;
    for (final l in doc.layers.whereType<ImageLayer>()) {
      final mid = l.maskId;
      if (mid != null && _unsavedMasks.contains(mid)) {
        await store.saveMask(_masks[mid]!, id: mid);
        _unsavedMasks.remove(mid);
      }
    }
    await store.saveDocument(doc);
    // Cache renders for galleries.
    final full = await worker.render(doc);
    final thumb = await worker.render(doc, size: 192);
    await store.saveRender(doc.id, full, thumb: thumb);
    _dirty = false;
    notifyListeners();
  }

  bool _disposed = false;

  /// Renders finish asynchronously; a screen may close before they do.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    preview?.dispose();
    beforePreview?.dispose();
    super.dispose();
  }
}

/// Converts a core raster to a Flutter image (for display).
Future<ui.Image> rasterToImage(Raster r) {
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(
      r.pixels, r.width, r.height, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}
