import 'dart:math' as math;

import '../../core/database/app_database.dart';
import '../optics_lab/optics_calculator.dart';
import '../optics_lab/sensor_mode_utils.dart';
import 'camera_plan_element_model.dart';

/// Cómo cubre la lente el modo de sensor de una cámara.
enum PlanCoverageStatus {
  /// El círculo de imagen llega a las esquinas.
  covers,

  /// Las esquinas se oscurecen (viñeteado).
  corners,

  /// El círculo entero se ve dentro del encuadre (portholing).
  porthole,

  /// No se sabe: la cámara no tiene lente del catálogo.
  unknown,
}

/// La cobertura de la lente en una cámara de la planta (UI.14), con las
/// mismas cuentas que el laboratorio de lentes: el modo de sensor elegido
/// (Open Gate, 4K 16:9…) y el círculo de imagen de la lente. Vive en los
/// `props` de la cámara; el ancho y el alto del modo van en
/// `sensorWidthMm`/`sensorHeightMm`, que ya mandan el campo y el formato.
abstract final class PlanLensCoverage {
  static const modeKey = 'sensorMode';
  static const circleKey = 'imageCircleMm';
  static const estimatedKey = 'imageCircleEstimated';

  /// El círculo de la lente: el del catálogo o, si no lo trae, el típico de
  /// su formato (estimado).
  static void applyLens(PlanElement el, Lense lens) {
    final circle =
        lens.imageCircleMm ??
        OpticsCalculator.imageCircleForFormat(lens.formatCoverage);
    el.props[circleKey] = circle;
    if (lens.imageCircleMm == null) {
      el.props[estimatedKey] = true;
    } else {
      el.props.remove(estimatedKey);
    }
  }

  /// Los modos del cuerpo, por su nombre.
  static List<String> modesOf(Camera camera) => [
    for (final m in parseSensorModesJson(camera.sensorModesJson)) m.name,
  ];

  /// Pone el modo [name] del cuerpo (o el primero, o el sensor entero).
  static void applyMode(PlanElement el, Camera camera, String? name) {
    final mode = modeNamedOrFallback(camera, name);
    el.props[modeKey] = mode.name;
    el.props['sensorWidthMm'] = mode.widthMm;
    el.props['sensorHeightMm'] = mode.heightMm;
    // El sensor entero y lo que graba el modo (UI.16): en el VF se ve el
    // marco del sensor alrededor de la grabación, como en una ARRI.
    final ctx = SensorModeContext.fromCamera(camera, mode);
    el.props[fullWidthKey] = ctx.fullWidthMm;
    el.props[fullHeightKey] = ctx.fullHeightMm;
    final px = mode.maxWidthPx, py = mode.maxHeightPx;
    if (px != null && py != null && px > 0 && py > 0) {
      el.props[pixelsKey] = '$px×$py';
    } else {
      el.props.remove(pixelsKey);
    }
  }

  static const fullWidthKey = 'sensorFullWidthMm';
  static const fullHeightKey = 'sensorFullHeightMm';
  static const pixelsKey = 'sensorModePx';

  /// El sensor entero (Open Gate), si el modo recorta: nulo si graba todo o
  /// no se sabe.
  static (double, double)? fullSensorOf(PlanElement el) {
    final w = (el.props[fullWidthKey] as num?)?.toDouble();
    final h = (el.props[fullHeightKey] as num?)?.toDouble();
    final mode = sensorOf(el);
    if (w == null || h == null || mode == null) return null;
    final (mw, mh) = mode;
    return w > mw + 0.05 || h > mh + 0.05 ? (w, h) : null;
  }

  static double? circleOf(PlanElement el) =>
      (el.props[circleKey] as num?)?.toDouble();

  static bool estimated(PlanElement el) => el.props[estimatedKey] == true;

  /// El ancho y alto del sensor que se usa, en mm (sin el squeeze).
  static (double, double)? sensorOf(PlanElement el) {
    final w = (el.props['sensorWidthMm'] as num?)?.toDouble();
    final h = (el.props['sensorHeightMm'] as num?)?.toDouble();
    return w == null || h == null || w <= 0 || h <= 0 ? null : (w, h);
  }

  /// La misma regla que el laboratorio: cubre si el círculo llega a la
  /// diagonal (con un 2 % de margen); portholing si ni siquiera llega al
  /// lado corto.
  static PlanCoverageStatus statusOf(PlanElement el) {
    final circle = circleOf(el);
    final sensor = sensorOf(el);
    if (circle == null || sensor == null) return PlanCoverageStatus.unknown;
    final (w, h) = sensor;
    final diag = math.sqrt(w * w + h * h);
    if (circle >= diag * 0.98) return PlanCoverageStatus.covers;
    if (circle >= math.min(w, h)) return PlanCoverageStatus.corners;
    return PlanCoverageStatus.porthole;
  }

  /// «Cubre · círculo 46 mm sobre 36,7 × 25,5 mm».
  static String describe(PlanElement el) {
    final status = statusOf(el);
    final circle = circleOf(el);
    final sensor = sensorOf(el);
    if (status == PlanCoverageStatus.unknown || circle == null) {
      return 'Sin lente del equipo: no se sabe si cubre';
    }
    String mm(double v) =>
        v.toStringAsFixed(v < 10 ? 1 : 0).replaceAll('.', ',');
    final what = switch (status) {
      PlanCoverageStatus.covers => 'Cubre',
      PlanCoverageStatus.corners => 'Viñetea las esquinas',
      PlanCoverageStatus.porthole => 'Portholing: el círculo se ve entero',
      PlanCoverageStatus.unknown => '',
    };
    final (w, h) = sensor!;
    return '$what · círculo ${mm(circle)} mm'
        '${estimated(el) ? ' (estimado)' : ''} sobre ${mm(w)} × ${mm(h)} mm';
  }
}
