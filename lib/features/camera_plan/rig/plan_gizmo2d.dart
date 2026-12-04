import 'dart:math' as math;
import 'dart:ui';

import '../camera_plan_element_model.dart';
import '../plan_segment.dart';
import 'plan_dimensions.dart';
import 'plan_resize.dart';

/// Un arrastre del gizmo de la planta en marcha: qué se coge y cómo estaba
/// todo al empezar (se aplica siempre desde ahí, sin acumular errores).
class PlanGizmoDrag {
  /// `x`, `y`, `xy` (mover), `ring` (girar), `sx`, `sy`, `sall` (escalar).
  final String grip;
  final Offset from;
  final Offset center;
  final List<PlanElement> elements;
  final List<(Offset, List<Offset>)> starts;
  final double startRotation;
  final double? startWidth;
  final double? startDepth;
  double lastK = 1;

  PlanGizmoDrag._(
    this.grip,
    this.from,
    this.center,
    this.elements,
    this.starts,
    this.startRotation,
    this.startWidth,
    this.startDepth,
  );

  bool get moves => grip == 'x' || grip == 'y' || grip == 'xy';
}

/// El gizmo de la planta como el de Unreal (UI.7), en el centro de la
/// pieza: con W, flecha roja (X) y verde (Y) y el cuadrado amarillo para
/// mover libre; con E, el aro azul para girar; con R, ejes con cubo para
/// el ancho (rojo) y el fondo (verde) y el cubo blanco para todo. Mide lo
/// mismo en pantalla con cualquier zoom.
abstract final class PlanGizmo2d {
  /// Largo de los ejes, radio del aro y alcance del toque, en píxeles.
  static const armPx = 72.0;
  static const ringPx = 58.0;
  static const reachPx = 20.0;

  static const red = Color(0xFFE0483E);
  static const green = Color(0xFF3FBF6A);
  static const blue = Color(0xFF3D8BFD);
  static const yellow = Color(0xFFF2C230);
  static const white = Color(0xFFF2F2F2);

  /// El centro de la pieza en el lienzo.
  static Offset centerOf(PlanElement el, double mpu) {
    if (PlanSegment.isSegment(el)) {
      return (PlanSegment.start(el) + PlanSegment.end(el)) / 2;
    }
    return PlanResize.boxOf(el, mpu)?.center ?? el.position;
  }

  static Offset _turn(Offset v, double deg) {
    final r = deg * math.pi / 180;
    final c = math.cos(r), s = math.sin(r);
    return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
  }

  /// Los ejes del gizmo de [mode] para [el]: (asa, punta) en el lienzo.
  /// El aro no tiene punta: va como su punto más alto.
  static List<(String, Offset)> grips(
    String mode,
    PlanElement el,
    double mpu,
    double scale,
  ) {
    final c = centerOf(el, mpu);
    final arm = armPx / scale;
    switch (mode) {
      case 'move':
        return [
          ('x', c + Offset(arm, 0)),
          ('y', c + Offset(0, -arm)),
          ('xy', c + Offset(arm * 0.24, -arm * 0.24)),
        ];
      case 'rotate':
        if (PlanSegment.isSegment(el)) return const [];
        return [('ring', c + Offset(0, -ringPx / scale))];
      case 'scale':
        final box = PlanResize.boxOf(el, mpu);
        if (box == null) return const [];
        return [
          ('sx', c + _turn(Offset(arm, 0), el.rotation)),
          if (box.hasDepth) ('sy', c + _turn(Offset(0, -arm), el.rotation)),
          ('sall', c),
        ];
    }
    return const [];
  }

  /// El asa bajo [p] (lienzo), o nada.
  static String? hit(
    String mode,
    PlanElement el,
    double mpu,
    double scale,
    Offset p,
  ) {
    final reach = reachPx / scale;
    final c = centerOf(el, mpu);
    final grips = PlanGizmo2d.grips(mode, el, mpu, scale);
    if (grips.isEmpty) return null;
    if (mode == 'rotate') {
      final d = ((p - c).distance - ringPx / scale).abs();
      return d < reach ? 'ring' : null;
    }
    // Primero los cuadrados y cubos; luego, a lo largo de cada eje.
    for (final (id, at) in grips) {
      if (id == 'xy' || id == 'sall' || mode == 'scale') {
        if ((p - at).distance < reach * 1.2) return id;
      }
    }
    for (final (id, at) in grips) {
      if (id == 'xy' || id == 'sall') continue;
      if (_toSegment(p, c, at) < reach * 0.8) return id;
    }
    return null;
  }

  static double _toSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 == 0) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(
      0.0,
      1.0,
    );
    return (p - (a + ab * t)).distance;
  }

  /// Empieza a arrastrar [grip]. Al mover van todas las [elements]; al
  /// girar y escalar, la primera.
  static PlanGizmoDrag start(
    String grip,
    List<PlanElement> elements,
    Offset from,
    double mpu,
  ) {
    final el = elements.first;
    double? dim(String id) =>
        PlanDimensions.of(el, mpu).where((d) => d.id == id).firstOrNull?.value;
    return PlanGizmoDrag._(
      grip,
      from,
      centerOf(el, mpu),
      List.of(elements),
      [for (final e in elements) (e.position, List.of(e.pathPoints))],
      el.rotation,
      dim(PlanDimensions.width),
      dim(PlanDimensions.depth),
    );
  }

  static String _m(double m) =>
      '${m >= 0 ? '+' : '−'}${m.abs().toStringAsFixed(2).replaceAll('.', ',')} m';
  static String _len(double m) =>
      '${m.toStringAsFixed(2).replaceAll('.', ',')} m';

  /// Aplica el arrastre hasta [p] y devuelve lo que se enseña junto al
  /// cursor («X +0,50 m», «Giro 35°», «Ancho 1,60 → 2,10 m»…). Con
  /// [shift], el giro va de 15 en 15 y la medida mantiene la proporción.
  static String apply(
    PlanGizmoDrag g,
    Offset p,
    double mpu, {
    double scale = 1,
    bool shift = false,
  }) {
    final el = g.elements.first;
    final delta = p - g.from;
    switch (g.grip) {
      case 'x' || 'y' || 'xy':
        final d = switch (g.grip) {
          'x' => Offset(delta.dx, 0),
          'y' => Offset(0, delta.dy),
          _ => delta,
        };
        for (final (i, e) in g.elements.indexed) {
          final (pos, path) = g.starts[i];
          e.position = pos + d;
          e.pathPoints = [for (final q in path) q + d];
        }
        // En la planta, la Y crece hacia arriba.
        return switch (g.grip) {
          'x' => 'X ${_m(d.dx * mpu)}',
          'y' => 'Y ${_m(-d.dy * mpu)}',
          _ => 'X ${_m(d.dx * mpu)} · Y ${_m(-d.dy * mpu)}',
        };
      case 'ring':
        final a0 = math.atan2(g.from.dy - g.center.dy, g.from.dx - g.center.dx);
        final a1 = math.atan2(p.dy - g.center.dy, p.dx - g.center.dx);
        var turn = (a1 - a0) * 180 / math.pi;
        turn = (turn + 540) % 360 - 180;
        if (shift) turn = (turn / 15).round() * 15.0;
        el.rotation = ((g.startRotation + turn) % 360 + 360) % 360;
        final sign = turn >= 0 ? '+' : '−';
        return 'Giro ${el.rotation.round()}° ($sign${turn.abs().round()}°)';
      case 'sx' || 'sy':
        final width = g.grip == 'sx';
        final start = width ? g.startWidth : g.startDepth;
        if (start == null || start <= 0) return '';
        final axis = _turn(
          width ? const Offset(1, 0) : const Offset(0, -1),
          g.startRotation,
        );
        double along(Offset q) =>
            (q - g.center).dx * axis.dx + (q - g.center).dy * axis.dy;
        final from = along(g.from);
        if (from.abs() < 1e-6) return '';
        final k = (along(p) / from).clamp(0.05, 50.0);
        if (shift) {
          PlanDimensions.scale(el, k / g.lastK, k / g.lastK, k / g.lastK, mpu);
          g.lastK = k;
        } else {
          PlanDimensions.set(
            el,
            width ? PlanDimensions.width : PlanDimensions.depth,
            start * k,
            mpu,
          );
        }
        final now = PlanDimensions.of(el, mpu)
            .where(
              (d) =>
                  d.id == (width ? PlanDimensions.width : PlanDimensions.depth),
            )
            .firstOrNull
            ?.value;
        return '${width ? 'Ancho' : 'Fondo'} '
            '${start.toStringAsFixed(2).replaceAll('.', ',')} → '
            '${_len(now ?? start * k)}';
      case 'sall':
        // 100 px a la derecha, el doble; a la izquierda, más pequeño.
        final k = math.max(0.05, 1 + delta.dx * scale / 100);
        PlanDimensions.scale(el, k / g.lastK, k / g.lastK, k / g.lastK, mpu);
        g.lastK = k;
        return 'Escala ×${k.toStringAsFixed(2).replaceAll('.', ',')}';
    }
    return '';
  }
}
