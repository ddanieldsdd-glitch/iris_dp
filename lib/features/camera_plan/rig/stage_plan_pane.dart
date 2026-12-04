import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../arch/arch_solid.dart';
import '../camera_plan_element_model.dart';
import '../plan_segment.dart';
import '../camera_plan_constants.dart';
import '../camera_plan_painter.dart';
import '../plan_blocking.dart';
import '../plan_thumbnail.dart';
import 'stage_light_desk.dart';

/// La planta al lado del 3D en IRIS Stage (ST.1, vista partida), viva
/// (UI.14): se acerca y se mueve (pellizco, rueda, dos dedos), los actores
/// y las cámaras se arrastran y, al tocar un foco, se regula ahí mismo. La
/// selección se comparte con el 3D.
class StagePlanPane extends StatefulWidget {
  final List<PlanElement> elements;
  final PlanElement? selected;
  final double metersPerUnit;
  final ValueChanged<PlanElement?> onSelect;

  /// Guardar una pieza movida o un foco regulado (el 3D se rehace).
  final Future<void> Function(PlanElement el)? onChanged;

  /// Antes de tocar una luz: «Solo este plano» (UI.12).
  final ValueChanged<PlanElement>? onBeforeEdit;

  const StagePlanPane({
    super.key,
    required this.elements,
    required this.selected,
    required this.metersPerUnit,
    required this.onSelect,
    this.onChanged,
    this.onBeforeEdit,
  });

  /// Lo más cerca que se acerca (píxeles por unidad del lienzo), como el
  /// editor.
  static const maxScale = 6.0;

  /// La pieza bajo [p] (lienzo), con [reach] de tolerancia: primero lo
  /// pequeño (cámaras, focos, personajes), luego paredes y, por último,
  /// suelos y volúmenes.
  static PlanElement? hit(
    List<PlanElement> elements,
    Offset p,
    double reach,
    double metersPerUnit,
  ) {
    PlanElement? best;
    var bestD = reach;
    for (final el in elements) {
      if (PlanSegment.isSegment(el) || ArchSolid.isSolid(el)) continue;
      final d = (el.position - p).distance;
      if (d < bestD) {
        bestD = d;
        best = el;
      }
    }
    if (best != null) return best;
    bestD = reach;
    for (final el in elements) {
      if (!PlanSegment.isSegment(el)) continue;
      final d = PlanSegment.distanceTo(el, p);
      if (d < bestD) {
        bestD = d;
        best = el;
      }
    }
    if (best != null) return best;
    for (final el in elements.reversed) {
      if (ArchSolid.isSolid(el) && ArchSolid.contains(el, p, metersPerUnit)) {
        return el;
      }
    }
    return null;
  }

  /// Se arrastran actores y cámaras; lo demás se mueve en la planta.
  static bool draggable(PlanElement el) =>
      el.type == ElementType.actor || el.type == ElementType.camera;

  @override
  State<StagePlanPane> createState() => _StagePlanPaneState();
}

class _StagePlanPaneState extends State<StagePlanPane> {
  /// Lo que se ve, en el lienzo. Nulo: todo encuadrado.
  Rect? _view;

  PlanElement? _dragging;
  Offset _grab = Offset.zero;
  double _scaleAtStart = 1;
  Offset? _lastFocal;

  /// Donde se posó el dedo: el gesto empieza unos píxeles después, y la
  /// pieza que se arrastra es la que había bajo el dedo al tocar.
  Offset? _downAt;

  ({double scale, Offset offset}) _frame(Size size) {
    final view = _view;
    if (view != null) {
      final scale = math.min(
        StagePlanPane.maxScale,
        math.min(size.width / view.width, size.height / view.height),
      );
      return (
        scale: scale,
        offset: size.center(Offset.zero) - view.center * scale,
      );
    }
    return PlanThumbnail.frame(
      size,
      all: widget.elements,
      focus: null,
      zones: const [],
      drawn: null,
    );
  }

  Rect _visible(Size size, ({double scale, Offset offset}) f) => Rect.fromLTWH(
    -f.offset.dx / f.scale,
    -f.offset.dy / f.scale,
    size.width / f.scale,
    size.height / f.scale,
  );

  /// Acerca ([k] > 1) o aleja alrededor de [focal] (píxeles del panel).
  void _zoom(Size size, Offset focal, double k) {
    final f = _frame(size);
    final scale = (f.scale * k).clamp(0.02, StagePlanPane.maxScale);
    final c = (focal - f.offset) / f.scale;
    final offset = focal - c * scale;
    setState(() => _view = _visible(size, (scale: scale, offset: offset)));
  }

  void _pan(Size size, Offset delta) {
    final f = _frame(size);
    setState(() => _view = _visible(size, f).shift(-delta / f.scale));
  }

  Offset _toCanvas(Size size, Offset local) {
    final f = _frame(size);
    return (local - f.offset) / f.scale;
  }

  PlanElement? _hitAt(Size size, Offset local) {
    final f = _frame(size);
    return StagePlanPane.hit(
      widget.elements,
      _toCanvas(size, local),
      18 / f.scale,
      widget.metersPerUnit,
    );
  }

  Future<void> _save(PlanElement el) async {
    await widget.onChanged?.call(el);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (widget.elements.isEmpty) {
      return Center(
        child: Text(
          'La planta está vacía',
          style: AppTypography.caption(palette),
        ),
      );
    }
    return ListenableBuilder(
      listenable: PlanPlayback.instance,
      builder: (context, _) => _build(context, palette),
    );
  }

  Widget _build(BuildContext context, AppPalette palette) {
    // Con la animación de las marcas, actores y cámaras van en su pose.
    final pos = PlanPlayback.instance.position;
    final shown = pos == null
        ? widget.elements
        : [
            for (final el in widget.elements)
              el.type != ElementType.light && PlanBlocking.moves(el)
                  ? PlanBlocking.poseAt(el, pos)
                  : el,
          ];
    return LayoutBuilder(
      builder: (context, c) {
        final size = c.biggest;
        final f = _frame(size);
        final sel = widget.selected;
        final light =
            sel != null &&
                sel.type == ElementType.light &&
                StageLightDesk.lightsOf([sel]).isNotEmpty
            ? sel
            : null;
        final canEdit = widget.onChanged != null;
        return Listener(
          // Rueda del ratón: acercar. Trackpad: dos dedos mueven y el
          // pellizco acerca.
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver.register(e, (_) {
                _zoom(size, e.localPosition, math.exp(-e.scrollDelta.dy / 300));
              });
            }
          },
          onPointerDown: (e) => _downAt = e.localPosition,
          onPointerPanZoomUpdate: (e) {
            if (e.panDelta != Offset.zero) _pan(size, e.panDelta);
          },
          child: GestureDetector(
            key: const ValueKey('stage-plan-pane'),
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => widget.onSelect(_hitAt(size, d.localPosition)),
            onScaleStart: (d) {
              _scaleAtStart = 1;
              _lastFocal = d.localFocalPoint;
              final down = _downAt ?? d.localFocalPoint;
              final hit = d.pointerCount == 1 && canEdit
                  ? _hitAt(size, down)
                  : null;
              if (hit != null && StagePlanPane.draggable(hit)) {
                _dragging = hit;
                _grab = hit.position - _toCanvas(size, down);
                widget.onSelect(hit);
              }
            },
            onScaleUpdate: (d) {
              final drag = _dragging;
              if (drag != null) {
                final to = _toCanvas(size, d.localFocalPoint) + _grab;
                final delta = to - drag.position;
                setState(() {
                  drag.position = to;
                  // Sus marcas siguientes van con ella.
                  for (var i = 0; i < drag.pathPoints.length; i++) {
                    drag.pathPoints[i] += delta;
                  }
                });
                return;
              }
              final last = _lastFocal;
              if (last != null) _pan(size, d.localFocalPoint - last);
              _lastFocal = d.localFocalPoint;
              if (d.pointerCount > 1 && d.scale != _scaleAtStart) {
                _zoom(size, d.localFocalPoint, d.scale / _scaleAtStart);
                _scaleAtStart = d.scale;
              }
            },
            onScaleEnd: (_) {
              final drag = _dragging;
              _dragging = null;
              _lastFocal = null;
              if (drag != null) _save(drag);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: palette.background),
                ClipRect(
                  child: CustomPaint(
                    key: const ValueKey('stage-plan-canvas'),
                    size: size,
                    painter: CameraPlanPainter(
                      elements: shown,
                      inheritedElements: pos == null
                          ? const []
                          : [
                              for (final el in widget.elements)
                                if (el.type != ElementType.light &&
                                    PlanBlocking.moves(el))
                                  el,
                            ],
                      palette: palette,
                      showGrid: false,
                      showRotationHandle: false,
                      metersPerUnit: widget.metersPerUnit,
                      selectedElement: sel,
                      interacting:
                          _dragging != null || PlanPlayback.instance.playing,
                      scale: f.scale,
                      offset: f.offset,
                    ),
                  ),
                ),
                if (sel case final sel?)
                  CustomPaint(
                    painter: _SelectionPainter(
                      selected: sel,
                      scale: f.scale,
                      offset: f.offset,
                      metersPerUnit: widget.metersPerUnit,
                      color: palette.accent,
                    ),
                  ),
                Positioned(
                  left: 8,
                  top: 6,
                  child: Text(
                    'Planta',
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: palette.textTertiary),
                  ),
                ),
                Positioned(
                  right: 4,
                  top: 2,
                  child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('stage-plan-zoom-out'),
                        tooltip: 'Alejar',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _zoom(size, size.center(Offset.zero), 1 / 1.4),
                        icon: const Icon(Icons.remove, size: 18),
                      ),
                      IconButton(
                        key: const ValueKey('stage-plan-zoom-in'),
                        tooltip: 'Acercar',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _zoom(size, size.center(Offset.zero), 1.4),
                        icon: const Icon(Icons.add, size: 18),
                      ),
                      IconButton(
                        key: const ValueKey('stage-plan-fit'),
                        tooltip: 'Verlo todo',
                        visualDensity: VisualDensity.compact,
                        onPressed: _view == null
                            ? null
                            : () => setState(() => _view = null),
                        icon: const Icon(Icons.fit_screen_outlined, size: 18),
                      ),
                    ],
                  ),
                ),
                // Un foco tocado: se regula aquí, como en la Mesa de luces.
                if (light != null)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 380),
                        child: Material(
                          key: const ValueKey('stage-plan-light'),
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          elevation: 4,
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: StageLightDesk(
                              elements: [light],
                              selected: light,
                              onSelect: (_) {},
                              onPreview: () => setState(() {}),
                              onSave: canEdit ? (el) => _save(el) : null,
                              onBeforeEdit: widget.onBeforeEdit,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SelectionPainter extends CustomPainter {
  final PlanElement selected;
  final double scale;
  final Offset offset;
  final double metersPerUnit;
  final Color color;

  _SelectionPainter({
    required this.selected,
    required this.scale,
    required this.offset,
    required this.metersPerUnit,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    Offset s(Offset p) => offset + p * scale;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    final el = selected;
    if (PlanSegment.isSegment(el)) {
      canvas.drawLine(s(PlanSegment.start(el)), s(PlanSegment.end(el)), stroke);
    } else if (ArchSolid.isSolid(el)) {
      canvas.drawPath(
        Path()..addPolygon([
          for (final p in ArchSolid.outline(el, metersPerUnit)) s(p),
        ], true),
        stroke,
      );
    } else {
      canvas.drawCircle(s(el.position), 12, stroke);
    }
  }

  @override
  bool shouldRepaint(_SelectionPainter old) =>
      old.selected != selected || old.scale != scale || old.offset != offset;
}
