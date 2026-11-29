import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/features/camera_plan/camera_aim.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/ies_profile.dart';
import 'package:iris_dp/features/camera_plan/light/plan_light.dart';
import 'package:iris_dp/features/camera_plan/plan_marks.dart';
import 'package:iris_dp/features/camera_plan/rig/camera_calco.dart';
import 'package:iris_dp/features/camera_plan/rig/camera_move.dart';
import 'package:iris_dp/features/camera_plan/arch/arch_solid.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_rig.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_plan_pane.dart';

/// Herramientas del estudio (tanda 7): IES en el 3D, grabar un movimiento
/// y el calco.
void main() {
  const mpu = 0.05;

  PlanElement camera() => PlanElement(
    id: 0,
    type: ElementType.camera,
    position: Offset.zero,
    cameraLetter: 'A',
  );

  group('IES', () {
    // Tipo C: 1000 cd en el eje, la mitad a 20°, nada a 90°.
    const sample = '''IESNA:LM-63-2002
TILT=NONE
1 -1 2 5 1 1 2 0.3 0.3 0.1
1 1 150
0 10 20 40 90
0
500 450 250 50 0
''';

    test('la caída del haz, cada 2,5° desde el eje', () {
      final p = IesProfile.parse(sample);
      expect(p.curve, hasLength(37));
      expect(p.curve.first, 1);
      expect(p.curve[8], closeTo(0.5, 1e-3)); // 20°
      expect(p.curve[16], closeTo(0.1, 1e-3)); // 40°
      expect(p.curve.last, 0);
    });

    test('se guarda en el foco y llega al 3D', () {
      final light = PlanElement(
        id: 0,
        type: ElementType.light,
        position: Offset.zero,
        lightType: LightType.fresnelMedium,
      );
      PlanLight.applyIes(light, IesProfile.parse(sample));
      expect(PlanLight.iesCurveOf(light), hasLength(37));
      final scene = PlanScene3d.build([light], metersPerUnit: mpu);
      final fixture = (scene['fixtures'] as List).single as Map;
      expect(fixture['ies'], hasLength(37));
    });
  });

  group('grabar un movimiento', () {
    test('la toma queda en la cámara y se resume en marcas', () {
      final cam = camera();
      // Dos metros hacia el este en dos segundos, girando 30° al final.
      final samples = [
        for (var k = 0; k <= 20; k++)
          (
            t: 5 + k * 0.1,
            x: k * 0.1,
            y: 0.0,
            h: 1.5,
            yaw: k < 15 ? 90.0 : 90.0 + (k - 14) * 5,
            tilt: -2.0,
          ),
      ];
      final marks = CameraMove.apply(cam, samples, mpu)!;
      // Vuelve a donde empezó, con su altura e inclinación.
      expect(cam.position, Offset.zero);
      expect(cam.rotation, 90);
      expect(CameraAim.heightM(cam), 1.5);
      // Una marca cada medio metro, otra al girar 20° y la del final.
      expect(marks, 5);
      expect(cam.pathPoints.last.dx, closeTo(2 / mpu, 1e-6));
      expect(PlanMarks.rotationAt(cam, marks - 1), closeTo(120, 1e-6));
      // La toma, desde cero.
      expect(CameraMove.durationOf(cam), closeTo(2, 1e-6));
      expect(CameraMove.of(cam), hasLength(21));
      expect(CameraMove.of(cam).first.t, 0);
    });

    test('lo que manda el visor se lee con cuidado', () {
      expect(CameraMove.parse('no'), isEmpty);
      expect(
        CameraMove.parse([
          [0, 1, 2, 3, 4, 5],
          [0.1, 'x', 2, 3, 4, 5],
          [0.2, 1, 2],
        ]),
        hasLength(1),
      );
      expect(CameraMove.apply(camera(), const [], mpu), isNull);
    });
  });

  test('el calco: archivo y transparencia', () {
    final cam = camera();
    expect(CameraCalco.fileOf(cam), isNull);
    CameraCalco.set(cam, 'foto_1.jpg');
    expect(CameraCalco.fileOf(cam), 'foto_1.jpg');
    expect(CameraCalco.opacityOf(cam), CameraCalco.defaultOpacity);
    CameraCalco.setOpacity(cam, 2);
    expect(CameraCalco.opacityOf(cam), 1);
    CameraCalco.clear(cam);
    expect(CameraCalco.fileOf(cam), isNull);
  });

  test('la planta partida: lo pequeño gana a la pared y la pared al suelo',
      () {
    final slab = ArchSolid.rectangle(
      RigType.slab,
      const Offset(0, 0),
      const Offset(200, 200),
      mpu,
    );
    final wall = PlanSegment.create(
      start: const Offset(0, 100),
      end: const Offset(200, 100),
    );
    final cam = camera()..position = const Offset(100, 104);
    final all = [slab, wall, cam];
    expect(StagePlanPane.hit(all, const Offset(101, 103), 10, mpu), cam);
    expect(StagePlanPane.hit(all, const Offset(30, 102), 10, mpu), wall);
    expect(StagePlanPane.hit(all, const Offset(30, 30), 10, mpu), slab);
    expect(StagePlanPane.hit(all, const Offset(500, 500), 10, mpu), isNull);
  });
}
