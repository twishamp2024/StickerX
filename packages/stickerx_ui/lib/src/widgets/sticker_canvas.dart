import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickerx_core/stickerx_core.dart';

import '../state/editor_controller.dart';
import '../theme/tokens.dart';

enum PreviewBackdrop { checker, light, dark }

/// View state of the canvas (zoom/pan), shared with toolbars.
class CanvasViewController extends ChangeNotifier {
  double zoom = 1;
  Offset pan = Offset.zero;
  PreviewBackdrop backdrop = PreviewBackdrop.checker;
  bool showSafeArea = true;

  void fit() {
    zoom = 1;
    pan = Offset.zero;
    notifyListeners();
  }

  void zoomBy(double f, {Offset focal = Offset.zero}) {
    final nz = (zoom * f).clamp(0.25, 12.0);
    // Keep the focal point fixed on screen.
    pan = focal - (focal - pan) * (nz / zoom);
    zoom = nz;
    notifyListeners();
  }

  void setZoomPan(double z, Offset p) {
    zoom = z.clamp(0.25, 12.0);
    pan = p;
    notifyListeners();
  }

  void panBy(Offset d) {
    pan += d;
    notifyListeners();
  }

  void setBackdrop(PreviewBackdrop b) {
    backdrop = b;
    notifyListeners();
  }

  void toggleSafeArea() {
    showSafeArea = !showSafeArea;
    notifyListeners();
  }
}

/// The sticker editing canvas used by both editions.
///
/// Input model:
///  * Move tool — drag a layer to move it; pinch/rotate (touch) or the
///    corner/rotation handles (mouse) to scale and rotate it; drag empty
///    space to pan.
///  * Brush tools — one pointer paints; two fingers zoom/pan.
///  * Wand / colour tools — tap.
///  * Mouse wheel zooms around the cursor; trackpad pan scrolls.
class StickerCanvas extends StatefulWidget {
  const StickerCanvas({
    super.key,
    required this.editor,
    required this.view,
    this.padding = 24,
  });

  final EditorController editor;
  final CanvasViewController view;
  final double padding;

  @override
  State<StickerCanvas> createState() => _StickerCanvasState();
}

enum _Drag { none, layer, view, brush, scribble, draw, scaleHandle, rotateHandle }

class _StickerCanvasState extends State<StickerCanvas> {
  EditorController get ed => widget.editor;
  CanvasViewController get view => widget.view;

  _Drag _drag = _Drag.none;
  LayerTransform? _startTransform;
  Offset _startFocal = Offset.zero;
  double _startZoom = 1;
  Offset _startPan = Offset.zero;
  Vec2 _startCanvasPt = Vec2.zero;
  final _drawPoints = <Vec2>[];
  Offset? _hover;

  /// Screen ← canvas (512 space) mapping for the current layout.
  late double _scale;
  late Offset _origin;

  void _layout(Size size) {
    final avail = math.max(1.0, math.min(size.width, size.height) - widget.padding * 2);
    final fitScale = avail / ed.document.canvasSize;
    _scale = fitScale * view.zoom;
    final cs = ed.document.canvasSize * _scale;
    _origin = Offset((size.width - cs) / 2, (size.height - cs) / 2) + view.pan;
  }

  Vec2 _toCanvas(Offset local) =>
      Vec2((local.dx - _origin.dx) / _scale, (local.dy - _origin.dy) / _scale);

  (double, double) _contentSize(Layer l) => switch (l) {
        ImageLayer() => (l.effectiveCrop.width, l.effectiveCrop.height),
        _ => StickerRenderer.vectorBoxSize(l),
      };

  bool _hits(Layer l, Vec2 p) {
    final (w, h) = _contentSize(l);
    final inv = l.transform.matrixFor(w, h).invert();
    if (inv == null) return false;
    final q = inv.apply(p);
    return q.x >= 0 && q.y >= 0 && q.x <= w && q.y <= h;
  }

  Layer? _layerAt(Vec2 p) {
    for (final l in ed.document.layers.reversed) {
      if (l.visible && !l.locked && _hits(l, p)) return l;
    }
    return null;
  }

  /// Handle positions (canvas space) for the selected layer.
  ({Vec2 corner, Vec2 rotate, List<Vec2> quad})? _handles() {
    final l = ed.selectedLayer;
    if (l == null || !l.visible) return null;
    final (w, h) = _contentSize(l);
    final m = l.transform.matrixFor(w, h);
    final quad = [m.apply(Vec2.zero), m.apply(Vec2(w, 0)), m.apply(Vec2(w, h)), m.apply(Vec2(0, h))];
    final topMid = m.apply(Vec2(w / 2, 0));
    final up = (topMid - l.transform.position);
    final len = up.length == 0 ? 1.0 : up.length;
    final rot = topMid + up * (28 / _scale / len);
    return (corner: quad[2], rotate: rot, quad: quad);
  }

  bool _near(Vec2 a, Vec2 b) => (a - b).length * _scale < 14;

  void _onScaleStart(ScaleStartDetails d) {
    final p = _toCanvas(d.localFocalPoint);
    _startFocal = d.localFocalPoint;
    _startZoom = view.zoom;
    _startPan = view.pan;
    _startCanvasPt = p;
    final multi = d.pointerCount > 1;
    final tool = ed.tool;
    if (multi && tool != EditorTool.move) {
      _drag = _Drag.view;
      return;
    }
    switch (tool) {
      case EditorTool.erase || EditorTool.restore:
        _drag = _Drag.brush;
        ed.beginMaskStroke(p);
      case EditorTool.keepScribble || EditorTool.removeScribble:
        _drag = _Drag.scribble;
        ed.addScribble(p);
      case EditorTool.draw:
        _drag = _Drag.draw;
        _drawPoints
          ..clear()
          ..add(p);
      case EditorTool.magicWand || EditorTool.colorKey:
        _drag = _Drag.view;
      case EditorTool.move:
        final h = _handles();
        final sel = ed.selectedLayer;
        if (h != null && sel != null && !sel.locked && !multi) {
          if (_near(p, h.rotate)) {
            _drag = _Drag.rotateHandle;
            _startTransform = sel.transform;
            return;
          }
          if (_near(p, h.corner)) {
            _drag = _Drag.scaleHandle;
            _startTransform = sel.transform;
            return;
          }
        }
        final target = (sel != null && !sel.locked && _hits(sel, p)) ? sel : _layerAt(p);
        if (target != null) {
          if (target.id != ed.selectedLayerId) ed.select(target.id);
          _drag = _Drag.layer;
          _startTransform = target.transform;
        } else if (multi && sel != null && !sel.locked) {
          _drag = _Drag.layer;
          _startTransform = sel.transform;
        } else {
          _drag = _Drag.view;
        }
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final p = _toCanvas(d.localFocalPoint);
    switch (_drag) {
      case _Drag.view:
        view.setZoomPan(_startZoom * d.scale, _startPan + (d.localFocalPoint - _startFocal));
      case _Drag.layer:
        final sel = ed.selectedLayer;
        final t = _startTransform;
        if (sel == null || t == null) return;
        final delta = Vec2((d.localFocalPoint.dx - _startFocal.dx) / _scale,
            (d.localFocalPoint.dy - _startFocal.dy) / _scale);
        ed.setTransform(
            sel.id,
            t.copyWith(
              position: t.position + delta,
              scale: (t.scale * d.scale).clamp(0.01, 100.0),
              rotation: t.rotation + d.rotation,
            ),
            coalesce: 'gesture:${sel.id}');
      case _Drag.scaleHandle:
        final sel = ed.selectedLayer;
        final t = _startTransform;
        if (sel == null || t == null) return;
        final d0 = (_startCanvasPt - t.position).length;
        final d1 = (p - t.position).length;
        if (d0 > 0) {
          ed.setTransform(sel.id, t.copyWith(scale: (t.scale * d1 / d0).clamp(0.01, 100.0)),
              coalesce: 'gesture:${sel.id}');
        }
      case _Drag.rotateHandle:
        final sel = ed.selectedLayer;
        final t = _startTransform;
        if (sel == null || t == null) return;
        final a0 = math.atan2(_startCanvasPt.y - t.position.y, _startCanvasPt.x - t.position.x);
        final a1 = math.atan2(p.y - t.position.y, p.x - t.position.x);
        var rot = t.rotation + a1 - a0;
        // Snap to 15° with Shift (desktop).
        if (HardwareKeyboard.instance.isShiftPressed) {
          const step = math.pi / 12;
          rot = (rot / step).round() * step;
        }
        ed.setTransform(sel.id, t.copyWith(rotation: rot), coalesce: 'gesture:${sel.id}');
      case _Drag.brush:
        ed.continueMaskStroke(p);
      case _Drag.scribble:
        ed.addScribble(p);
      case _Drag.draw:
        setState(() => _drawPoints.add(p));
      case _Drag.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    switch (_drag) {
      case _Drag.brush:
        ed.endMaskStroke();
      case _Drag.draw:
        _commitDrawing();
      default:
        break;
    }
    _drag = _Drag.none;
    _startTransform = null;
  }

  void _commitDrawing() {
    if (_drawPoints.length < 2) return;
    final size = ed.document.canvasSize.toDouble();
    final stroke = Stroke(points: [..._drawPoints], color: ed.drawColor, width: ed.drawWidth);
    final existing = ed.selectedLayer;
    if (existing is DrawingLayer && existing.transform == LayerTransform(position: Vec2(size / 2, size / 2))) {
      ed.updateLayer(existing.copyWith(strokes: [...existing.strokes, stroke]), coalesce: 'draw');
    } else {
      ed.addLayer(DrawingLayer(
        id: Ids.next(),
        name: 'Drawing',
        width: size,
        height: size,
        strokes: [stroke],
        transform: LayerTransform(position: Vec2(size / 2, size / 2)),
      ));
    }
    setState(_drawPoints.clear);
  }

  void _onTapUp(TapUpDetails d) {
    final p = _toCanvas(d.localPosition);
    switch (ed.tool) {
      case EditorTool.magicWand:
        ed.magicWandAt(p);
      case EditorTool.colorKey:
        ed.colorKeyAt(p);
      case EditorTool.move:
        ed.select(_layerAt(p)?.id);
      default:
        break;
    }
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      final box = context.findRenderObject() as RenderBox;
      final center = box.size.center(Offset.zero);
      final focal = e.localPosition - center;
      final ctrl = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
      if (ctrl || e.kind == PointerDeviceKind.mouse) {
        view.zoomBy(math.pow(1.0015, -e.scrollDelta.dy).toDouble(), focal: focal);
      } else {
        view.panBy(-e.scrollDelta);
      }
    } else if (e is PointerScaleEvent) {
      view.zoomBy(e.scale);
    }
  }

  MouseCursor get _cursor => switch (ed.tool) {
        EditorTool.move => SystemMouseCursors.move,
        EditorTool.magicWand || EditorTool.colorKey => SystemMouseCursors.precise,
        _ => SystemMouseCursors.none,
      };

  @override
  Widget build(BuildContext context) {
    final sx = context.sx;
    return ListenableBuilder(
      listenable: Listenable.merge([ed, view]),
      builder: (context, _) => LayoutBuilder(builder: (context, c) {
        _layout(c.biggest);
        return Listener(
          onPointerSignal: _onPointerSignal,
          child: MouseRegion(
            cursor: _cursor,
            onHover: (e) => setState(() => _hover = e.localPosition),
            onExit: (_) => setState(() => _hover = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              onScaleEnd: _onScaleEnd,
              onTapUp: _onTapUp,
              onDoubleTap: view.fit,
              child: Semantics(
                label: 'Sticker canvas, ${ed.document.layers.length} layers. Tool: ${ed.tool.label}.',
                child: CustomPaint(
                  size: c.biggest,
                  painter: _CanvasPainter(
                    editor: ed,
                    view: view,
                    scale: _scale,
                    origin: _origin,
                    colors: sx,
                    handles: ed.tool == EditorTool.move ? _handles() : null,
                    drawPoints: _drawPoints,
                    hover: _hover,
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter({
    required this.editor,
    required this.view,
    required this.scale,
    required this.origin,
    required this.colors,
    required this.handles,
    required this.drawPoints,
    required this.hover,
  });

  final EditorController editor;
  final CanvasViewController view;
  final double scale;
  final Offset origin;
  final SxColors colors;
  final ({Vec2 corner, Vec2 rotate, List<Vec2> quad})? handles;
  final List<Vec2> drawPoints;
  final Offset? hover;

  Offset _s(Vec2 p) => origin + Offset(p.x * scale, p.y * scale);

  @override
  void paint(Canvas canvas, Size size) {
    final n = editor.document.canvasSize.toDouble();
    final rect = Rect.fromLTWH(origin.dx, origin.dy, n * scale, n * scale);

    // Backdrop.
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(4)));
    switch (view.backdrop) {
      case PreviewBackdrop.checker:
        paintCheckerboard(canvas, rect, colors.checkerA, colors.checkerB, cell: 12);
      case PreviewBackdrop.light:
        canvas.drawRect(rect, Paint()..color = const Color(0xFFEFEAE2));
      case PreviewBackdrop.dark:
        canvas.drawRect(rect, Paint()..color = const Color(0xFF0B141A));
    }
    canvas.restore();

    // Rendered sticker, or the unedited original in before/after mode.
    final img = editor.showBefore ? (editor.beforePreview ?? editor.preview) : editor.preview;
    if (img != null) {
      paintImage(
        canvas: canvas,
        rect: rect,
        image: img,
        filterQuality: scale > 1.5 ? FilterQuality.none : FilterQuality.medium,
      );
    }

    // Canvas border and safe area.
    canvas.drawRect(rect, Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.border);
    if (view.showSafeArea) {
      final m = editor.document.safeMargin * scale;
      canvas.drawRect(
          rect.deflate(m),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = colors.violet.withValues(alpha: 0.35));
    }

    // Selection handles.
    final h = handles;
    final sel = editor.selectedLayer;
    if (h != null && sel != null) {
      final path = Path()..addPolygon([for (final p in h.quad) _s(p)], true);
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = sel.locked ? colors.textMuted : colors.violet;
      canvas.drawPath(path, stroke);
      if (!sel.locked) {
        for (final p in h.quad) {
          canvas.drawCircle(_s(p), 4, Paint()..color = Colors.white);
          canvas.drawCircle(_s(p), 4, stroke);
        }
        final topMid = (h.quad[0] + h.quad[1]) * 0.5;
        canvas.drawLine(_s(topMid), _s(h.rotate), stroke);
        canvas.drawCircle(_s(h.rotate), 6, Paint()..color = colors.violet);
        canvas.drawCircle(_s(h.corner), 7, Paint()..color = colors.violet);
      }
    }

    // Scribbles.
    void dots(List<Vec2> pts, Color c) {
      final l = editor.maskTarget;
      if (l == null) return;
      final crop = l.effectiveCrop;
      final m = l.transform.matrixFor(crop.width, crop.height);
      for (final p in pts) {
        canvas.drawCircle(_s(m.apply(Vec2(p.x - crop.left, p.y - crop.top))), 3, Paint()..color = c);
      }
    }

    dots(editor.scribbleKeep, colors.mint);
    dots(editor.scribbleRemove, colors.coral);

    // In-progress drawing stroke.
    if (drawPoints.length > 1) {
      final p = Path()..moveTo(_s(drawPoints.first).dx, _s(drawPoints.first).dy);
      for (final q in drawPoints.skip(1)) {
        p.lineTo(_s(q).dx, _s(q).dy);
      }
      final c = editor.drawColor;
      canvas.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = editor.drawWidth * scale
            ..color = Color.fromARGB(c.a, c.r, c.g, c.b));
    }

    // Brush cursor.
    final hv = hover;
    if (hv != null && (editor.tool.paintsMask || editor.tool == EditorTool.draw)) {
      final r = (editor.tool == EditorTool.draw ? editor.drawWidth : editor.brush.size) / 2 * scale;
      canvas.drawCircle(hv, r, Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white
        ..strokeWidth = 2.5);
      canvas.drawCircle(hv, r, Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.black
        ..strokeWidth = 1);
      if (editor.brush.hardness < 0.95 && editor.tool.paintsMask) {
        canvas.drawCircle(hv, r * editor.brush.hardness, Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white54);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CanvasPainter old) => true;
}

/// Transparency checkerboard.
void paintCheckerboard(Canvas canvas, Rect rect, Color a, Color b, {double cell = 10}) {
  canvas.drawRect(rect, Paint()..color = a);
  final p = Paint()..color = b;
  for (var y = rect.top; y < rect.bottom; y += cell) {
    final row = ((y - rect.top) / cell).floor();
    for (var x = rect.left + (row.isOdd ? cell : 0); x < rect.right; x += cell * 2) {
      canvas.drawRect(Rect.fromLTWH(x, y, cell, cell).intersect(rect), p);
    }
  }
}
