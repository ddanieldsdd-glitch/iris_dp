import 'dart:math' as math;
import 'dart:ui';

import '../arch/arch_solid.dart';
import '../arch/arch_stair.dart';
import '../arch/arch_sweep.dart';
import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';
import '../light/light_scene.dart';
import '../plan_opening.dart';
import '../plan_segment.dart';
import 'plan_rig.dart';

/// Una medida de una pieza, en metros: su clave (`w` ancho, `d` fondo,
/// `h` alto, `l` largo, `t` grosor), su nombre y entre qué valores va.
typedef PlanDim = ({
  String id,
  String label,
  double value,
  double min,
  double max,
});

/// Las medidas de cada pieza en un solo sitio (UI.3), como el «Scale» y
/// las dimensiones de Unreal: las que hoy están repartidas en los
/// deslizadores de cada tipo. Las usan el panel Detalles, las asas de la
/// planta y el gizmo de escalar del 3D.
abstract final class PlanDimensions {
  /// Ancho, fondo y alto (con largo y grosor en las paredes).
  static const width = 'w';
  static const depth = 'd';
  static const height = 'h';
  static const length = 'l';
  static const thickness = 't';

  /// Lo más pequeño que se deja una medida.
  static const minM = 0.02;

  static PlanDim _dim(String id, String label, double v, double max) =>
      (id: id, label: label, value: v, min: minM, max: max);

  /// Las medidas de [el], vacía si no tiene (un foco, una cámara).
  static List<PlanDim> of(PlanElement el, double mpu) {
    if (PlanSegment.isSegment(el)) {
      if (PlanSegment.kind(el) != PlanSegment.kindWall) return const [];
      return [
        _dim(length, 'Largo', PlanSegment.length(el) * mpu, 500),
        _dim(thickness, 'Grosor', PlanSegment.thicknessM(el), 3),
        _dim(
          height,
          'Alto',
          PlanSegment.heightM(el) ?? PlanSegment.defaultProfileM,
          60,
        ),
      ];
    }
    if (ArchSolid.isSolid(el)) {
      final size = ArchSolid.sizeM(el);
      if (size.isEmpty) return const [];
      return [
        _dim(width, 'Ancho', size.width, 1000),
        _dim(depth, 'Fondo', size.height, 1000),
        if (ArchSolid.isVolume(el))
          _dim(height, 'Alto', ArchSolid.heightM(el), 300)
        else
          _dim(height, 'Grosor', ArchSolid.slabThickM(el), 5),
      ];
    }
    if (ArchStair.isStair(el)) {
      return [
        _dim(width, 'Ancho', ArchStair.widthM(el), 20),
        _dim(depth, 'Fondo', ArchStair.runM(el), 50),
      ];
    }
    if (ArchSweep.isSweep(el)) {
      return [
        _dim(width, 'Ancho', ArchSweep.widthM(el), 50),
        _dim(height, 'Alto', ArchSweep.heightM(el), 50),
      ];
    }
    if (PlanPillar.isPillar(el)) {
      return [
        _dim(width, 'Ancho', PlanPillar.sizeM(el), 10),
        _dim(height, 'Alto', PlanPillar.heightM(el), 60),
      ];
    }
    if (PlanOpening.isOpening(el)) {
      return [_dim(width, 'Ancho', PlanOpening.width(el) * mpu, 20)];
    }
    if (el.type == ElementType.prop) {
      if (_isFurniture(el)) {
        final s = LightScene.furnitureSizeM(el);
        return [
          _dim(width, 'Ancho', s.width, 30),
          _dim(depth, 'Fondo', s.depth, 30),
          _dim(height, 'Alto', LightScene.propHeightM(el), 10),
        ];
      }
      if (_isTerrain(el)) {
        return [
          if (el.propType != PropType.vehicle)
            _dim(width, 'Ancho', LightScene.propSizeM(el) * 2, 80),
          _dim(height, 'Alto', LightScene.propHeightM(el), 60),
        ];
      }
    }
    return const [];
  }

  static bool has(PlanElement el, double mpu) => of(el, mpu).isNotEmpty;

  /// Pone la medida [id] de [el] a [m] metros. Devuelve si cambió.
  static bool set(PlanElement el, String id, double m, double mpu) {
    final dim = of(el, mpu).where((d) => d.id == id).firstOrNull;
    if (dim == null) return false;
    final v = _cm(m.clamp(dim.min, dim.max).toDouble());
    if ((v - dim.value).abs() < 1e-6) return false;
    if (PlanSegment.isSegment(el)) {
      switch (id) {
        case length:
          final start = PlanSegment.start(el);
          final dir = PlanSegment.end(el) - start;
          if (dir.distance < 1e-9) return false;
          PlanSegment.setEnd(el, start + dir / dir.distance * (v / mpu));
        case thickness:
          el.props[PlanSegment.thicknessKey] = v;
        case height:
          el.props[PlanSegment.heightKey] = v;
      }
      return true;
    }
    if (ArchSolid.isSolid(el)) {
      final size = ArchSolid.sizeM(el);
      switch (id) {
        case width:
          ArchSolid.resize(el, Size(v, size.height));
        case depth:
          ArchSolid.resize(el, Size(size.width, v));
        case height:
          el.props[ArchSolid.isVolume(el)
                  ? ArchSolid.heightKey
                  : ArchSolid.thickKey] =
              v;
      }
      return true;
    }
    final key = switch (id) {
      width when ArchStair.isStair(el) => ArchStair.widthKey,
      depth when ArchStair.isStair(el) => ArchStair.runKey,
      width when ArchSweep.isSweep(el) => ArchSweep.widthKey,
      height when ArchSweep.isSweep(el) => ArchSweep.heightKey,
      width when PlanPillar.isPillar(el) => PlanPillar.sizeKey,
      height when PlanPillar.isPillar(el) => PlanPillar.heightKey,
      width when PlanOpening.isOpening(el) => PlanOpening.widthKey,
      width when _isFurniture(el) => LightScene.widthKey,
      depth when _isFurniture(el) => LightScene.depthKey,
      width when _isTerrain(el) => LightScene.sizeKey,
      height => LightScene.heightKey,
      _ => null,
    };
    if (key == null) return false;
    el.props[key] = switch (key) {
      PlanOpening.widthKey => v / mpu,
      LightScene.sizeKey => _cm(v / 2),
      _ => v,
    };
    return true;
  }

  /// Escala [el] por ancho ([sx]), fondo ([sy]) y alto ([sz]), como el
  /// gizmo de escalar: el largo de una pared va con el ancho y su grosor no
  /// cambia. Devuelve si cambió algo.
  static bool scale(
    PlanElement el,
    double sx,
    double sy,
    double sz,
    double mpu,
  ) {
    var changed = false;
    for (final d in of(el, mpu)) {
      final k = switch (d.id) {
        width || length => sx,
        depth => sy,
        height => sz,
        _ => 1.0,
      };
      if ((k - 1).abs() < 1e-6) continue;
      changed = set(el, d.id, d.value * k, mpu) || changed;
    }
    return changed;
  }

  /// Lo que hay que multiplicar a todas las medidas para que [id] pase a
  /// [m] (el candado de proporción).
  static double ratioFor(PlanElement el, String id, double m, double mpu) {
    final dim = of(el, mpu).where((d) => d.id == id).firstOrNull;
    if (dim == null || dim.value <= 0) return 1;
    return math.max(minM, m) / dim.value;
  }

  static bool _isFurniture(PlanElement el) =>
      el.type == ElementType.prop &&
      (el.propType == PropType.table ||
          el.propType == PropType.chair ||
          el.propType == PropType.sofa ||
          el.propType == PropType.bed ||
          el.propType == PropType.rectangle);

  static bool _isTerrain(PlanElement el) =>
      el.type == ElementType.prop &&
      (el.propType == PropType.tree ||
          el.propType == PropType.rock ||
          el.propType == PropType.hill ||
          el.propType == PropType.vehicle);

  static double _cm(double v) => (v * 100).round() / 100;
}
