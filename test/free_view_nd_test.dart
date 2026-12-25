import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/ambient.dart';
import 'package:iris_dp/features/camera_plan/light/exposure.dart';
import 'package:iris_dp/features/camera_plan/light/free_view_nd.dart';
import 'package:iris_dp/features/camera_plan/light/light_scene.dart';
import 'package:iris_dp/features/camera_plan/light/meter.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';

/// De día y sin cámara, el 3D lleva su ND; y una cámara sin diafragma dice
/// el mismo T con el que se ve.
void main() {
  PlanElement piece(ElementType type) =>
      PlanElement(id: 1, type: type, position: Offset.zero);

  double nd(
    PlanAmbient ambient,
    List<PlanElement> elements, {
    ExposureSettings exposure = const ExposureSettings(),
  }) => FreeViewNd.stopsFor(
    LightScene(
      lights: const [],
      blockers: const [],
      metersPerUnit: 0.01,
      ambient: ambient,
    ),
    elements,
    exposure: exposure,
    stop: 2.8,
    exterior: true,
  );

  test('al sol, a T2.8 e ISO 800, unos nueve stops', () {
    const day = PlanAmbient(day: true);
    expect(nd(day, [piece(ElementType.actor)]), inInclusiveRange(8, 9));
    expect(nd(day, [piece(ElementType.prop)]), inInclusiveRange(8, 9));
  });

  test('de noche, con cámara o con ND puesto, ninguno', () {
    const day = PlanAmbient(day: true);
    final actor = piece(ElementType.actor);
    expect(nd(const PlanAmbient(), [actor]), 0);
    expect(nd(day, [actor, piece(ElementType.camera)]), 0);
    expect(nd(day, [actor], exposure: const ExposureSettings(ndStops: 2)), 0);
    expect(nd(day, const []), 0, reason: 'planta vacía');
  });

  test('sin diafragma en la cámara, el visor dice el del plano', () {
    final cam = piece(ElementType.camera);
    double shown() {
      final scene = PlanScene3d.build(
        [cam],
        metersPerUnit: 0.01,
        exposure: const ExposureSettings(),
        stop: 2.1,
      );
      return ((scene['cameras'] as List).single as Map)['tStop'] as double;
    }

    expect(shown(), 2.1);
    cam.props[CameraExposure.stopKey] = 9.0;
    expect(shown(), 9);
  });
}
