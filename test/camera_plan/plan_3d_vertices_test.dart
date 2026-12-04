import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/features/camera_plan/arch/arch_solid.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_vertices.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_rig.dart';

/// ST.2: modelar en el 3D arrastrando puntas y vértices.
void main() {
  const mpu = 0.05; // 20 unidades del lienzo por metro

  test('una pared da sus dos puntas en metros de la planta', () {
    final wall = PlanSegment.create(
      start: const Offset(0, 0),
      end: const Offset(100, 0),
    );
    final h = Plan3dVertices.of(wall, 'w', mpu)!;
    expect(h['closed'], isFalse);
    expect(h['pts'], [
      [0.0, 0.0],
      [5.0, 0.0],
    ]);
  });

  test('mover una punta arrastra la pared unida y se pega a la rejilla', () {
    final a = PlanSegment.create(
      start: const Offset(0, 0),
      end: const Offset(100, 0),
    );
    final b = PlanSegment.create(
      start: const Offset(100, 0),
      end: const Offset(100, 80),
    );
    // La esquina a (6.02, 0.51) m: la rejilla de 5 cm la deja en (6.0, 0.5).
    final changed = Plan3dVertices.move(a, 1, 6.02, -0.51, [a, b], mpu);
    expect(changed.toSet(), {a, b});
    expect(PlanSegment.end(a).dx, closeTo(120, 1e-6));
    expect(PlanSegment.end(a).dy, closeTo(10, 1e-6));
    expect(PlanSegment.start(b), PlanSegment.end(a));
    // El otro extremo de b no se mueve.
    expect(PlanSegment.end(b), const Offset(100, 80));
  });

  test('una punta cerca de otra se pega a ella', () {
    final a = PlanSegment.create(
      start: const Offset(0, 0),
      end: const Offset(100, 0),
    );
    final c = PlanSegment.create(
      start: const Offset(200, 50),
      end: const Offset(300, 50),
    );
    // 10 cm de la punta de c, que está en (10, -2.5) m.
    Plan3dVertices.move(a, 1, 10.07, -2.43, [a, c], mpu);
    expect(PlanSegment.end(a), const Offset(200, 50));
  });

  test('un forjado mueve, añade y quita vértices', () {
    final slab = ArchSolid.rectangle(
      RigType.slab,
      const Offset(0, 0),
      const Offset(80, 60),
      mpu,
    );
    final h = Plan3dVertices.of(slab, 's', mpu)!;
    expect(h['closed'], isTrue);
    expect((h['pts']! as List), hasLength(4));

    // La esquina de arriba a la derecha, un metro más a la derecha.
    final pts = (h['pts']! as List).cast<List<double>>();
    final corner = pts[1];
    expect(
      Plan3dVertices.move(slab, 1, corner[0] + 1, corner[1], [slab], mpu),
      [slab],
    );
    expect(ArchSolid.sizeM(slab).width, closeTo(5, 1e-6));

    // El centro del lado 0 (arriba): un vértice nuevo, más arriba.
    Plan3dVertices.move(slab, 0, 2, 0.5, [slab], mpu, insert: true);
    expect(ArchSolid.outlineM(slab), hasLength(5));

    expect(Plan3dVertices.remove(slab, 1), isTrue);
    expect(ArchSolid.outlineM(slab), hasLength(4));
    Plan3dVertices.remove(slab, 0);
    expect(Plan3dVertices.remove(slab, 0), isFalse, reason: 'al menos tres');
    expect(ArchSolid.outlineM(slab), hasLength(3));
  });

  test('lo que no es pared ni sólido no tiene asas', () {
    final rail = PlanSegment.create(
      start: const Offset(0, 0),
      end: const Offset(10, 0),
      kind: PlanSegment.kindStreet,
    );
    expect(Plan3dVertices.of(rail, 'r', mpu), isNull);
  });

  group('dibujar a mano', () {
    test('paredes abiertas: un tramo por cada dos puntos, en la rejilla', () {
      final walls = Plan3dDraw.build(
        Plan3dDrawKind.walls,
        const [Offset(0.01, 0), Offset(4.02, 0), Offset(4, -3.01)],
        const [],
        mpu,
      );
      expect(walls, hasLength(2));
      expect(PlanSegment.start(walls[0]), Offset.zero);
      expect(PlanSegment.end(walls[0]), const Offset(80, 0));
      expect(PlanSegment.start(walls[1]), PlanSegment.end(walls[0]));
      expect(PlanSegment.end(walls[1]).dy, closeTo(60, 1e-6));
    });

    test('volver a la primera cierra las paredes', () {
      final walls = Plan3dDraw.build(
        Plan3dDrawKind.walls,
        const [Offset(0, 0), Offset(4, 0), Offset(4, -3), Offset(0.08, -0.1)],
        const [],
        mpu,
      );
      expect(walls, hasLength(3));
      expect(PlanSegment.end(walls.last), PlanSegment.start(walls.first));
    });

    test('un suelo con su contorno; se pega a una pared que ya está', () {
      final wall = PlanSegment.create(
        start: const Offset(0, 0),
        end: const Offset(100, 0),
      );
      final slab = Plan3dDraw.build(
        Plan3dDrawKind.slab,
        const [Offset(0.1, 0.05), Offset(5, 0), Offset(5, -4), Offset(0, -4)],
        [wall],
        mpu,
      ).single;
      expect(ArchSolid.isSlab(slab), isTrue);
      final outline = ArchSolid.outline(slab, mpu);
      expect(outline.first.dx, closeTo(0, 1e-6));
      expect(outline.first.dy, closeTo(0, 1e-6));
      expect(ArchSolid.areaM2(slab), closeTo(20, 1e-6));
    });

    test('un hueco dibujado cae en el suelo que lo contiene', () {
      final slab = ArchSolid.rectangle(
        RigType.slab,
        const Offset(0, 0),
        const Offset(200, 200),
        mpu,
      );
      final host = Plan3dDraw.hole(
        const [Offset(2, -2), Offset(4, -2), Offset(4, -4), Offset(2, -4)],
        [slab],
        mpu,
      );
      expect(host, same(slab));
      expect(ArchSolid.holesM(slab), hasLength(1));
      expect(ArchSolid.areaM2(slab), closeTo(100 - 4, 1e-6));
      // Fuera de todo, nada.
      expect(
        Plan3dDraw.hole(
          const [Offset(20, 0), Offset(21, 0), Offset(21, -1)],
          [slab],
          mpu,
        ),
        isNull,
      );
    });

    test('sin esquinas suficientes no hay pieza', () {
      expect(
        Plan3dDraw.build(
          Plan3dDrawKind.volume,
          const [Offset(0, 0), Offset(2, 0)],
          const [],
          mpu,
        ),
        isEmpty,
      );
      expect(
        Plan3dDraw.build(Plan3dDrawKind.walls, const [Offset(1, 1)], const [], mpu),
        isEmpty,
      );
    });
  });
}
