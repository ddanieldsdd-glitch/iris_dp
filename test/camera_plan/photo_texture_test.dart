import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:iris_dp/features/camera_plan/arch/arch_solid.dart';
import 'package:iris_dp/features/camera_plan/arch/photo_texture.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_rig.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';

/// Datos inventados: 5 cm por unidad del lienzo.
const mpu = 0.05;

/// ST.2: textura desde la foto de la localización.
void main() {
  test('la homografía lleva el cuadrado a las cuatro esquinas', () {
    const q = [
      Offset(10, 20),
      Offset(110, 5),
      Offset(130, 140),
      Offset(0, 120),
    ];
    final m = PhotoTexture.squareTo(q);
    Offset at(double u, double v) {
      final den = m[6] * u + m[7] * v + 1;
      return Offset(
        (m[0] * u + m[1] * v + m[2]) / den,
        (m[3] * u + m[4] * v + m[5]) / den,
      );
    }

    for (final (i, uv) in const [
      (0, Offset(0, 0)),
      (1, Offset(1, 0)),
      (2, Offset(1, 1)),
      (3, Offset(0, 1)),
    ]) {
      expect((at(uv.dx, uv.dy) - q[i]).distance, lessThan(1e-9));
    }
  });

  test('endereza un trozo de la foto y saca su color medio', () {
    // Una foto inventada: mitad izquierda roja, mitad derecha azul.
    final src = img.Image(width: 200, height: 100);
    for (var y = 0; y < 100; y++) {
      for (var x = 0; x < 200; x++) {
        src.setPixelRgb(x, y, x < 100 ? 255 : 0, 0, x < 100 ? 0 : 255);
      }
    }
    // Solo el cuarto derecho: sale todo azul.
    final out = PhotoTexture.rectify(src, const [
      Offset(150, 0),
      Offset(200, 0),
      Offset(200, 100),
      Offset(150, 100),
    ], 40, 40);
    expect(out.width, 40);
    final c = out.getPixel(20, 20);
    expect(c.b, greaterThan(200));
    expect(c.r, lessThan(40));
    final mean = PhotoTexture.meanLinear(out);
    expect(mean[2], greaterThan(0.8));
    expect(mean[0], lessThan(0.1));
    // Todo: mitad y mitad.
    final all = PhotoTexture.rectify(src, const [
      Offset(0, 0),
      Offset(200, 0),
      Offset(200, 100),
      Offset(0, 100),
    ], 100, 50);
    expect(all.getPixel(10, 25).r, greaterThan(200));
    expect(all.getPixel(90, 25).b, greaterThan(200));
  });

  test('el JPEG enderezado tiene la forma de la cara', () {
    final src = img.Image(width: 64, height: 64);
    img.fill(src, color: img.ColorRgb8(128, 128, 128));
    final res = PhotoTexture.process((
      img.encodeJpg(src),
      const [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)],
      4,
    ))!;
    final back = img.decodeJpg(res.$1)!;
    expect(back.width, PhotoTexture.maxSide);
    expect(back.height, PhotoTexture.maxSide ~/ 4);
    expect(res.$2[0], closeTo(0.216, 0.02));
  });

  test('paredes y forjados la llevan al 3D', () {
    final wall = PlanSegment.create(
      start: const Offset(0, 0),
      end: const Offset(100, 0),
    );
    final slab = ArchSolid.rectangle(
      RigType.slab,
      const Offset(0, 0),
      const Offset(80, 40),
      mpu,
    );
    final actor = PlanElement(
      id: 0,
      type: ElementType.actor,
      position: Offset.zero,
    );
    expect(PhotoTexture.applies(wall), isTrue);
    expect(PhotoTexture.applies(slab), isTrue);
    expect(PhotoTexture.applies(actor), isFalse);
    expect(PhotoTexture.aspectOf(slab, mpu), closeTo(2, 1e-6));
    PhotoTexture.set(wall, 'foto_1.jpg', [0.2, 0.3, 0.4]);
    PhotoTexture.set(slab, 'foto_2.jpg', [0.5, 0.5, 0.5]);
    final sc = PlanScene3d.build([wall, slab], metersPerUnit: mpu);
    expect((sc['walls'] as List).single['photo'], 'foto_1.jpg');
    expect((sc['solids'] as List).single['photo'], 'foto_2.jpg');
    PhotoTexture.clear(wall);
    expect(PhotoTexture.fileOf(wall), isNull);
    expect(PhotoTexture.meanOf(slab), [0.5, 0.5, 0.5]);
  });
}
