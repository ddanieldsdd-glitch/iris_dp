import 'dart:math' as math;
import 'dart:ui';

import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';
import 'exposure.dart';
import 'light_scene.dart';

/// El ND con el que se ve el 3D de día cuando la planta no tiene cámara: sin
/// él, la exposición general (pensada para focos) deja la imagen en blanco.
abstract final class FreeViewNd {
  /// Stops enteros de ND para ver [scene] a [stop], o 0 si no hace falta: es
  /// de noche, hay cámara (el ND lo lleva ella) o [exposure] ya lleva uno.
  ///
  /// Se mide donde están los actores o, si no hay, por toda la planta. Fuera
  /// manda lo que está al sol; dentro, lo que hay en la mayor parte.
  static double stopsFor(
    LightScene scene,
    List<PlanElement> elements, {
    required ExposureSettings exposure,
    required double stop,
    required bool exterior,
  }) {
    if (!(scene.ambient?.day ?? false) || exposure.ndStops > 0 || stop <= 0) {
      return 0;
    }
    if (elements.any((e) => e.type == ElementType.camera)) return 0;
    final points = _points(scene, elements);
    if (points.isEmpty) return 0;
    final lux = [
      for (final p in points)
        scene.contributionsAt(p).fold(0.0, (sum, part) => sum + part.lux),
    ]..sort();
    final level = lux[((lux.length - 1) * (exterior ? 0.8 : 0.5)).round()];
    final over = stopsBetweenApertures(exposure.stopFor(level), stop);
    return over.round().clamp(0, 10).toDouble();
  }

  static List<Offset> _points(LightScene scene, List<PlanElement> elements) {
    final actors = [
      for (final e in elements)
        if (e.type == ElementType.actor) e.position,
    ];
    if (actors.isNotEmpty) return actors;
    final all = [
      for (final e in elements) e.position,
      for (final b in scene.blockers)
        if (b.isWall) ...[b.a, b.b],
    ];
    if (all.isEmpty) return const [];
    var left = all.first.dx, right = left, top = all.first.dy, bottom = top;
    for (final p in all) {
      left = math.min(left, p.dx);
      right = math.max(right, p.dx);
      top = math.min(top, p.dy);
      bottom = math.max(bottom, p.dy);
    }
    return [
      for (var i = 1; i <= 5; i++)
        for (var j = 1; j <= 5; j++)
          Offset(left + (right - left) * i / 6, top + (bottom - top) * j / 6),
    ];
  }
}
