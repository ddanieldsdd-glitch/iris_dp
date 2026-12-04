import 'dart:math' as math;
import 'dart:ui';

import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';
import '../plan_marks.dart';
import 'plan_scene3d.dart';

/// Una pose de la cámara en una toma grabada: segundos desde el principio,
/// posición en metros de la planta (y hacia arriba), altura, rumbo e
/// inclinación en grados.
typedef CameraMoveSample = ({
  double t,
  double x,
  double y,
  double h,
  double yaw,
  double tilt,
});

/// Grabar un movimiento (ST.4): lo que se hace con la cámara pilotada en
/// su visor se guarda entero en la cámara, para verlo otra vez en el 3D,
/// y se resume en marcas del plano (por dónde pasa y hacia dónde mira),
/// que es lo que entiende la planta y el PDF.
abstract final class CameraMove {
  static const key = 'camMove';

  /// Como mucho, tantas poses (a 15 por segundo, dos minutos).
  static const maxSamples = 1800;

  /// Una marca nueva cada tanto movimiento o giro.
  static const markEveryM = 0.5;
  static const markEveryDeg = 20.0;

  static List<CameraMoveSample> of(PlanElement el) {
    final raw = el.props[key];
    final list = raw is Map ? raw['s'] : null;
    if (list is! List) return const [];
    return [
      for (final s in list)
        if (s is List && s.length >= 6)
          (
            t: (s[0] as num).toDouble(),
            x: (s[1] as num).toDouble(),
            y: (s[2] as num).toDouble(),
            h: (s[3] as num).toDouble(),
            yaw: (s[4] as num).toDouble(),
            tilt: (s[5] as num).toDouble(),
          ),
    ];
  }

  /// Duración de la toma, en segundos.
  static double durationOf(PlanElement el) {
    final s = of(el);
    return s.isEmpty ? 0 : s.last.t;
  }

  /// Lee las poses que manda el visor (`[[t, x, y, h, yaw, tilt]…]`).
  static List<CameraMoveSample> parse(Object? raw) => [
    if (raw is List)
      for (final s in raw.take(maxSamples))
        if (s is List && s.length >= 6 && s.every((v) => v is num))
          (
            t: (s[0] as num).toDouble(),
            x: (s[1] as num).toDouble(),
            y: (s[2] as num).toDouble(),
            h: (s[3] as num).toDouble(),
            yaw: (s[4] as num).toDouble(),
            tilt: (s[5] as num).toDouble(),
          ),
  ];

  /// Guarda la toma en la cámara [el]: la cámara vuelve a donde empezó y
  /// sus marcas pasan a ser las de la toma. Devuelve cuántas marcas salen,
  /// o null si la toma no sirve (menos de dos poses).
  static int? apply(
    PlanElement el,
    List<CameraMoveSample> samples,
    double metersPerUnit,
  ) {
    if (el.type != ElementType.camera || samples.length < 2) return null;
    double r(double v, int d) => double.parse(v.toStringAsFixed(d));
    final t0 = samples.first.t;
    el.props[key] = {
      'dur': r(samples.last.t - t0, 2),
      's': [
        for (final s in samples)
          [r(s.t - t0, 3), r(s.x, 3), r(s.y, 3), r(s.h, 3), r(s.yaw, 2), r(s.tilt, 2)],
      ],
    };
    PlanMarks.clear(el);
    final first = samples.first;
    PlanScene3d.applyCamPose(
      el,
      x: first.x,
      y: first.y,
      h: first.h,
      yawDeg: first.yaw,
      tiltDeg: first.tilt,
      metersPerUnit: metersPerUnit,
    );
    var last = first;
    for (final (i, s) in samples.indexed.skip(1)) {
      final moved = math.sqrt(
        math.pow(s.x - last.x, 2) + math.pow(s.y - last.y, 2),
      );
      final turned = _turn(s.yaw, last.yaw).abs();
      final isLast = i == samples.length - 1;
      if (moved >= markEveryM ||
          turned >= markEveryDeg ||
          (isLast && (moved > 0.05 || turned > 2))) {
        PlanMarks.add(el, Offset(s.x / metersPerUnit, -s.y / metersPerUnit));
        PlanMarks.setRotation(el, el.pathPoints.length - 1, s.yaw);
        last = s;
      }
    }
    return el.pathPoints.length;
  }

  static void clear(PlanElement el) => el.props.remove(key);

  /// Lo que hay que girar de [b] a [a], entre -180 y 180.
  static double _turn(double a, double b) {
    final d = (a - b) % 360;
    return d > 180 ? d - 360 : (d < -180 ? d + 360 : d);
  }
}
