import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/light_scene.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_gizmo2d.dart';

/// UI.7: el gizmo de la planta como el de Unreal, en el centro de la pieza.
void main() {
  const mpu = 0.05;
  const scale = 2.0;

  PlanElement table() => PlanElement(
    id: 1,
    type: ElementType.prop,
    position: const Offset(100, 100),
    label: PropType.table.dbValue,
  );

  test('W: la flecha roja mueve solo en X, el cuadrado libre', () {
    final t = table();
    final grips = PlanGizmo2d.grips('move', t, mpu, scale);
    final x = grips.firstWhere((g) => g.$1 == 'x').$2;
    // El eje mide lo mismo en pantalla: 72 px a zoom 2 son 36 unidades.
    expect(x, const Offset(136, 100));
    // Tocar a media flecha la coge.
    expect(
      PlanGizmo2d.hit('move', t, mpu, scale, const Offset(120, 101)),
      'x',
    );
    final g = PlanGizmo2d.start('x', [t], const Offset(120, 100), mpu);
    final text = PlanGizmo2d.apply(g, const Offset(130, 140), mpu);
    expect(t.position, const Offset(110, 100));
    expect(text, 'X +0,50 m');
    // Lejos de todo, nada.
    expect(PlanGizmo2d.hit('move', t, mpu, scale, const Offset(60, 60)), isNull);

    final free = PlanGizmo2d.grips('move', t, mpu, scale)
        .firstWhere((g) => g.$1 == 'xy')
        .$2;
    expect(PlanGizmo2d.hit('move', t, mpu, scale, free), 'xy');
  });

  test('E: el aro gira alrededor del centro', () {
    final t = table();
    final top = const Offset(100, 100) + const Offset(0, -29); // 58 px / 2
    expect(PlanGizmo2d.hit('rotate', t, mpu, scale, top), 'ring');
    expect(PlanGizmo2d.hit('rotate', t, mpu, scale, const Offset(100, 100)),
        isNull);
    final g = PlanGizmo2d.start('ring', [t], top, mpu);
    // Un cuarto de vuelta a la derecha.
    final text = PlanGizmo2d.apply(g, const Offset(129, 100), mpu);
    expect(t.rotation, closeTo(90, 1e-6));
    expect(text, 'Giro 90° (+90°)');
  });

  test('R: el cubo rojo cambia solo el ancho; el blanco, todo', () {
    final t = table();
    final sx = PlanGizmo2d.grips('scale', t, mpu, scale)
        .firstWhere((g) => g.$1 == 'sx')
        .$2;
    expect(PlanGizmo2d.hit('scale', t, mpu, scale, sx), 'sx');
    final g = PlanGizmo2d.start('sx', [t], sx, mpu);
    // Llevar el cubo al doble de distancia dobla el ancho.
    final text = PlanGizmo2d.apply(g, sx + const Offset(36, 0), mpu);
    expect(LightScene.furnitureSizeM(t).width, closeTo(3.2, 1e-9));
    expect(LightScene.furnitureSizeM(t).depth, closeTo(0.9, 1e-9));
    expect(text, 'Ancho 1,60 → 3,20 m');

    final all = PlanGizmo2d.start('sall', [t], const Offset(100, 100), mpu);
    // 50 px a la derecha (25 unidades a zoom 2): ×1,5.
    PlanGizmo2d.apply(all, const Offset(125, 100), mpu, scale: scale);
    expect(LightScene.furnitureSizeM(t).width, closeTo(4.8, 1e-6));
    expect(LightScene.furnitureSizeM(t).depth, closeTo(1.35, 1e-2));
  });

  test('una luz no tiene asas de medida, pero sí se mueve y gira', () {
    final light = PlanElement(
      id: 2,
      type: ElementType.light,
      position: Offset.zero,
    );
    expect(PlanGizmo2d.grips('scale', light, mpu, 1), isEmpty);
    expect(PlanGizmo2d.grips('move', light, mpu, 1), hasLength(3));
    expect(PlanGizmo2d.grips('rotate', light, mpu, 1), hasLength(1));
  });
}
