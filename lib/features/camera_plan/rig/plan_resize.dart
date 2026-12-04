import 'dart:math' as math;
import 'dart:ui';

import '../arch/arch_solid.dart';
import '../camera_plan_element_model.dart';
import '../plan_segment.dart';
import 'plan_dimensions.dart';

/// La caja de una pieza en la planta, para cambiarle las medidas con asas
/// (UI.4, la R de Unreal): centro y medio ancho y medio fondo en unidades
/// del lienzo, girada [rotation] grados.
typedef PlanResizeBox = ({
  Offset center,
  double rotation,
  double halfW,
  double halfD,
  bool hasDepth,
});

/// Asas de medida en la planta: en los lados (ancho o fondo) y, si tiene
/// fondo, en las esquinas (los dos a la vez). Se escala desde el centro,
/// como el gizmo del 3D.
abstract final class PlanResize {
  /// Las asas: `e`/`w` ancho, `n`/`s` fondo y las cuatro esquinas.
  static const edges = ['e', 'w', 'n', 's'];
  static const corners = ['ne', 'nw', 'se', 'sw'];

  static PlanResizeBox? boxOf(PlanElement el, double mpu) {
    if (PlanSegment.isSegment(el)) return null;
    final dims = PlanDimensions.of(el, mpu);
    final w = dims.where((d) => d.id == PlanDimensions.width).firstOrNull;
    if (w == null) return null;
    final d = dims.where((d) => d.id == PlanDimensions.depth).firstOrNull;
    var center = el.position;
    if (ArchSolid.isSolid(el)) {
      // El contorno no tiene por qué estar centrado en su punto.
      final pts = ArchSolid.outlineM(el);
      final xs = pts.map((p) => p.dx), ys = pts.map((p) => p.dy);
      final local = Offset(
        (xs.reduce(math.max) + xs.reduce(math.min)) / 2,
        (ys.reduce(math.max) + ys.reduce(math.min)) / 2,
      );
      center = el.position + _rotate(local, el.rotation) / mpu;
    }
    return (
      center: center,
      rotation: el.rotation,
      halfW: w.value / mpu / 2,
      halfD: (d?.value ?? w.value) / mpu / 2,
      hasDepth: d != null,
    );
  }

  /// Dónde va cada asa, en el lienzo.
  static List<(String, Offset)> handles(PlanResizeBox box) {
    Offset at(double x, double y) =>
        box.center + _rotate(Offset(x, y), box.rotation);
    final w = box.halfW, d = box.halfD;
    return [
      ('e', at(w, 0)),
      ('w', at(-w, 0)),
      if (box.hasDepth) ...[
        ('n', at(0, -d)),
        ('s', at(0, d)),
        ('ne', at(w, -d)),
        ('nw', at(-w, -d)),
        ('se', at(w, d)),
        ('sw', at(-w, d)),
      ],
    ];
  }

  /// El asa bajo [p] (lienzo), a menos de [reach].
  static String? handleAt(PlanResizeBox box, Offset p, double reach) {
    String? best;
    var bestD = reach;
    for (final (id, at) in handles(box)) {
      final dist = (at - p).distance;
      if (dist < bestD) {
        bestD = dist;
        best = id;
      }
    }
    return best;
  }

  /// Arrastra el asa [handle] de [el] hasta [p] (lienzo). Con [keepRatio]
  /// (Mayús), todas las medidas crecen igual. Devuelve si cambió.
  static bool drag(
    PlanElement el,
    String handle,
    Offset p,
    double mpu, {
    bool keepRatio = false,
  }) {
    final box = boxOf(el, mpu);
    if (box == null) return false;
    final local = _rotate(p - box.center, -box.rotation);
    final alongW = handle.contains('e') || handle.contains('w');
    final alongD = handle.contains('n') || handle.contains('s');
    // Desde el centro: la mitad del asa a cada lado.
    final newW = alongW ? (local.dx.abs() * 2 * mpu) : null;
    final newD = alongD ? (local.dy.abs() * 2 * mpu) : null;
    if (keepRatio) {
      final k = newW != null
          ? newW / (box.halfW * 2 * mpu)
          : newD! / (box.halfD * 2 * mpu);
      if (!k.isFinite || k <= 0) return false;
      return PlanDimensions.scale(el, k, k, k, mpu);
    }
    var changed = false;
    if (newW != null) {
      changed = PlanDimensions.set(el, PlanDimensions.width, newW, mpu);
    }
    if (newD != null) {
      changed =
          PlanDimensions.set(el, PlanDimensions.depth, newD, mpu) || changed;
    }
    return changed;
  }

  static Offset _rotate(Offset v, double deg) {
    final r = deg * math.pi / 180;
    final c = math.cos(r), s = math.sin(r);
    return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
  }
}
