import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/light_scene.dart';
import 'package:iris_dp/features/camera_plan/light/photometry.dart';
import 'package:iris_dp/features/camera_plan/light/plan_light.dart';
import 'package:iris_dp/features/camera_plan/light/wall_mount.dart';

/// El tubo partido en miles de anillos mates, que dan `sen θ` a un ángulo θ
/// de su eje: la suma de sus vectores de luz.
double brute(double cd, double length, double across, double along) {
  const n = 20000;
  var x = 0.0, y = 0.0;
  for (var i = 0; i < n; i++) {
    final s = ((i + 0.5) / n - 0.5) * length;
    final dy = along - s, r2 = across * across + dy * dy, r = math.sqrt(r2);
    final i0 = cd / n * across / r;
    x += i0 * across / (r2 * r);
    y += i0 * dy / (r2 * r);
  }
  return math.sqrt(x * x + y * y);
}

void main() {
  const tube = LightSource(candela: 400, beamDeg: 360, sizeM: 1.2, tubeM: 1.2);

  test('un tubo suma toda su longitud, como la cuenta a mano', () {
    for (final (across, along) in [
      (0.2, 0.0),
      (0.6, 0.0),
      (0.6, 0.5),
      (0.4, 1.3),
      (0.06, 1.0),
      (3.0, 2.0),
    ]) {
      final exact = brute(400, 1.2, across, along);
      expect(
        tube.illuminance(
          math.sqrt(across * across + along * along),
          alongM: along,
        ),
        closeTo(exact, exact * 0.001),
        reason: 'a $across m de lado y $along m a lo largo',
      );
    }
  });

  test('de lejos es la ley del cuadrado y distanceFor la deshace', () {
    expect(tube.illuminance(12), closeTo(400 / 144, 400 / 144 * 0.005));
    for (final d in [0.3, 1.0, 5.0]) {
      expect(tube.distanceFor(tube.illuminance(d)), closeTo(d, 1e-6));
    }
  });

  test('sin luz, o pegado al tubo, da un número', () {
    expect(tube.illuminance(0).isFinite, isTrue);
    expect(tube.copyWith(candela: 0).distanceFor(10), 0);
  });

  LightScene sceneOf(Map<String, dynamic> props, {double rotation = 0}) =>
      LightScene.from([
        PlanElement(
          id: 1,
          type: ElementType.light,
          lightType: LightType.floSingle,
          position: Offset.zero,
          rotation: rotation,
          props: {
            'spread': 360.0,
            PlanLight.measuredLuxKey: 400.0,
            PlanLight.measuredMetersKey: 1.0,
            PlanLight.sizeKey: 1.2,
            ...props,
          },
        ),
      ], metersPerUnit: 0.01);

  test(
    'en la planta, un tubo tumbado da de frente y casi nada por las puntas',
    () {
      for (final (turn, front, tip) in [
        (0.0, const Offset(0, -100), const Offset(100, 0)),
        (90.0, const Offset(100, 0), const Offset(0, -100)),
      ]) {
        final scene = sceneOf({
          LightWallMount.tubeAxisKey: LightWallMount.axisHorizontal,
        }, rotation: turn);
        final cd = scene.lights.single.source.candela;
        expect(scene.luxAt(front), closeTo(brute(cd, 1.2, 1, 0), cd * 0.002));
        // Por la punta, casi nada: menos de la décima parte.
        expect(scene.luxAt(tip), lessThan(scene.luxAt(front) / 10));
      }
    },
  );

  test('el haz de un tubo no se descuenta dos veces hacia las puntas', () {
    final scene = sceneOf({
      'spread': 110.0,
      LightWallMount.tubeAxisKey: LightWallMount.axisHorizontal,
    });
    final cd = scene.lights.single.source.candela;
    final exact = brute(cd, 1.2, 1, 1);
    expect(scene.luxAt(const Offset(100, -100)), closeTo(exact, exact * 0.01));
    // Por detrás, nada.
    expect(scene.luxAt(const Offset(0, 100)), lessThan(cd * 0.01));
  });

  test('de pie da lo mismo por todos los lados', () {
    final scene = sceneOf({
      LightWallMount.tubeAxisKey: LightWallMount.axisVertical,
    });
    final cd = scene.lights.single.source.candela;
    for (final p in const [Offset(0, -60), Offset(60, 0), Offset(0, 60)]) {
      expect(scene.luxAt(p), closeTo(brute(cd, 1.2, 0.6, 0), cd * 0.002));
    }
  });
}
