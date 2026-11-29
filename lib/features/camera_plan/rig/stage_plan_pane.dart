import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../arch/arch_solid.dart';
import '../camera_plan_element_model.dart';
import '../plan_segment.dart';
import '../plan_thumbnail.dart';

/// La planta al lado del 3D en el estudio (ST.1, vista partida): la misma
/// escena vista desde arriba, con la selección compartida. Tocar una pieza
/// la selecciona también en el 3D. Para dibujar en 2D, la planta entera.
class StagePlanPane extends StatelessWidget {
  final List<PlanElement> elements;
  final PlanElement? selected;
  final double metersPerUnit;
  final ValueChanged<PlanElement?> onSelect;

  const StagePlanPane({
    super.key,
    required this.elements,
    required this.selected,
    required this.metersPerUnit,
    required this.onSelect,
  });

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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, c) {
        final size = c.biggest;
        if (elements.isEmpty) {
          return Center(
            child: Text(
              'La planta está vacía',
              style: AppTypography.caption(palette),
            ),
          );
        }
        final frame = PlanThumbnail.frame(
          size,
          all: elements,
          focus: null,
          zones: const [],
          drawn: null,
        );
        Offset toCanvas(Offset local) => (local - frame.offset) / frame.scale;
        return GestureDetector(
          key: const ValueKey('stage-plan-pane'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => onSelect(
            hit(
              elements,
              toCanvas(d.localPosition),
              18 / frame.scale,
              metersPerUnit,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: palette.background),
              PlanThumbnail(elements: elements),
              if (selected case final sel?)
                CustomPaint(
                  painter: _SelectionPainter(
                    selected: sel,
                    scale: frame.scale,
                    offset: frame.offset,
                    metersPerUnit: metersPerUnit,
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
            ],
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
        Path()
          ..addPolygon([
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
