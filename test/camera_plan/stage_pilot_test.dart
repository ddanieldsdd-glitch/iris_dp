import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/features/camera_plan/camera_aim.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/plan_light.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_edit.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_workspace.dart';

/// Datos inventados: 5 cm por unidad del lienzo.
const mpu = 0.05;

/// ST.4: la cámara pilotada desde su visor en el 3D vuelve a la planta.
void main() {
  test('la pose del visor mueve, gira, sube e inclina la cámara', () {
    final cam = PlanElement(
      id: 0,
      type: ElementType.camera,
      position: const Offset(100, 100),
      pathPoints: const [Offset(120, 100)],
    );
    // En el 3D, x igual y y hacia el norte (al revés que el lienzo).
    final changed = PlanScene3d.applyCamPose(
      cam,
      x: 6,
      y: -4,
      h: 1.234,
      yawDeg: -90,
      tiltDeg: -12.345,
      metersPerUnit: mpu,
    );
    expect(changed, isTrue);
    expect(cam.position.dx, closeTo(120, 1e-6));
    expect(cam.position.dy, closeTo(80, 1e-6));
    expect(cam.rotation, 270);
    expect(cam.props[PlanLight.heightKey], 1.234);
    expect(CameraAim.tiltDeg(cam), -12.35);
    // Su recorrido la acompaña.
    expect(cam.pathPoints.single.dx, closeTo(140, 1e-6));
    expect(cam.pathPoints.single.dy, closeTo(80, 1e-6));
  });

  test('lo que vuelve igual no cuenta como cambio; lo que no es cámara, '
      'tampoco', () {
    final cam = PlanElement(
      id: 0,
      type: ElementType.camera,
      position: const Offset(100, 100),
      rotation: 30,
    );
    cam.props[PlanLight.heightKey] = 1.5;
    expect(
      PlanScene3d.applyCamPose(
        cam,
        x: 5.001,
        y: -5,
        h: 1.501,
        yawDeg: 390,
        tiltDeg: 0.01,
        metersPerUnit: mpu,
      ),
      isFalse,
    );
    final actor = PlanElement(
      id: 0,
      type: ElementType.actor,
      position: Offset.zero,
    );
    expect(
      PlanScene3d.applyCamPose(
        actor,
        x: 1,
        y: 1,
        h: 1,
        yawDeg: 0,
        tiltDeg: 0,
        metersPerUnit: mpu,
      ),
      isFalse,
    );
  });

  test('cada entorno ofrece lo suyo para añadir', () {
    Future<void> none(Offset _) async {}
    final edit = Plan3dEditing(
      items: [
        for (final g in const [
          'Cámara y reparto',
          'Luces',
          'Grip',
          'Atrezzo',
          'Medición',
        ])
          Plan3dAddItem(group: g, label: g, icon: Icons.add, add: none),
      ],
    );
    List<String> groups(StageWorkspace ws) =>
        [for (final i in edit.only(ws.offers).items) i.group];
    expect(groups(StageWorkspace.architecture), ['Atrezzo']);
    expect(groups(StageWorkspace.cameraLight), [
      'Cámara y reparto',
      'Luces',
      'Grip',
      'Medición',
    ]);
    expect(StageWorkspace.architecture.realLight, isFalse);
    expect(StageWorkspace.cameraLight.realLight, isTrue);
    expect(StageWorkspace.fromKey('workspace2'), StageWorkspace.cameraLight);
    expect(StageWorkspace.fromKey('next'), isNull);
  });
}
