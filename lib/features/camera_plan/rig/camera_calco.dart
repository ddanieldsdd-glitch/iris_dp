import '../camera_plan_element_model.dart';

/// El calco de una cámara (ST.2): una foto de la localización que el visor
/// enseña en transparencia dentro de su marco, para encajar la cámara con
/// ella y modelar encima. Vive en `props['calco'] = {file, opacity}` de la
/// cámara; la foto, en la carpeta de texturas del proyecto.
abstract final class CameraCalco {
  static const key = 'calco';
  static const defaultOpacity = 0.5;

  static String? fileOf(PlanElement el) {
    final raw = el.props[key];
    return raw is Map && raw['file'] is String ? raw['file'] as String : null;
  }

  static double opacityOf(PlanElement el) {
    final raw = el.props[key];
    final v = raw is Map ? raw['opacity'] : null;
    return v is num ? v.toDouble().clamp(0.05, 1.0) : defaultOpacity;
  }

  static void set(PlanElement el, String file, {double? opacity}) =>
      el.props[key] = {
        'file': file,
        'opacity': double.parse(
          (opacity ?? opacityOf(el)).clamp(0.05, 1.0).toStringAsFixed(2),
        ),
      };

  static void setOpacity(PlanElement el, double opacity) {
    final file = fileOf(el);
    if (file != null) set(el, file, opacity: opacity);
  }

  static void clear(PlanElement el) => el.props.remove(key);
}
