import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/arch/arch_solid.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/light_scene.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_dimensions.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_resize.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_rig.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_transform_fields.dart';

/// UI.3: medidas de cada pieza en un solo sitio, y Detalles con números.
void main() {
  const mpu = 0.05;

  PlanElement table() => PlanElement(
    id: 1,
    type: ElementType.prop,
    position: Offset.zero,
    label: PropType.table.dbValue,
  );

  test('un mueble: ancho, fondo y alto', () {
    final t = table();
    final dims = PlanDimensions.of(t, mpu);
    expect([for (final d in dims) d.id], ['w', 'd', 'h']);
    expect(dims.first.value, 1.6);
    expect(PlanDimensions.set(t, 'w', 2.004, mpu), isTrue);
    expect(t.props[LightScene.widthKey], 2.0);
    // Igual que estaba: nada cambia.
    expect(PlanDimensions.set(t, 'w', 2, mpu), isFalse);
    // Escalar el doble lo dobla todo.
    PlanDimensions.scale(t, 2, 2, 2, mpu);
    final s = LightScene.furnitureSizeM(t);
    expect(s.width, 4);
    expect(s.depth, 1.8);
    expect(LightScene.propHeightM(t), 1.6);
  });

  test('una pared: largo (mueve el final), grosor y alto', () {
    final wall = PlanSegment.create(
      start: Offset.zero,
      end: const Offset(100, 0),
    );
    final dims = PlanDimensions.of(wall, mpu);
    expect([for (final d in dims) d.id], ['l', 't', 'h']);
    expect(dims.first.value, closeTo(5, 1e-9));
    PlanDimensions.set(wall, 'l', 3, mpu);
    expect(PlanSegment.end(wall).dx, closeTo(60, 1e-6));
    expect(PlanSegment.start(wall), Offset.zero);
    PlanDimensions.set(wall, 't', 0.2, mpu);
    expect(PlanSegment.thicknessM(wall), 0.2);
    // Escalar no toca el grosor.
    PlanDimensions.scale(wall, 2, 2, 2, mpu);
    expect(PlanSegment.thicknessM(wall), 0.2);
    expect(PlanSegment.length(wall) * mpu, closeTo(6, 1e-6));
  });

  test('un volumen se escala desde su centro y crece en alto', () {
    final v = ArchSolid.rectangle(
      RigType.volume,
      Offset.zero,
      const Offset(80, 40),
      mpu,
    );
    final centre = ArchSolid.outline(v, mpu).reduce((a, b) => a + b) / 4;
    PlanDimensions.set(v, 'w', 6, mpu);
    expect(ArchSolid.sizeM(v).width, closeTo(6, 1e-6));
    expect(ArchSolid.sizeM(v).height, closeTo(2, 1e-6));
    final after = ArchSolid.outline(v, mpu).reduce((a, b) => a + b) / 4;
    expect((after - centre).distance, lessThan(1e-6));
    PlanDimensions.set(v, 'h', 4.5, mpu);
    expect(ArchSolid.heightM(v), 4.5);
  });

  test('un árbol se mide de lado a lado, y lo pequeño tiene un mínimo', () {
    final tree = PlanElement(
      id: 2,
      type: ElementType.prop,
      position: Offset.zero,
      label: PropType.tree.dbValue,
    );
    expect(PlanDimensions.of(tree, mpu).first.value, 2.4);
    PlanDimensions.set(tree, 'w', 5, mpu);
    expect(tree.props[LightScene.sizeKey], 2.5);
    PlanDimensions.set(tree, 'h', 0, mpu);
    expect(LightScene.propHeightM(tree), PlanDimensions.minM);
  });

  test('con proporción fija, una medida arrastra a las demás', () {
    final t = table();
    final k = PlanDimensions.ratioFor(t, 'd', 1.8, mpu);
    expect(k, closeTo(2, 1e-9));
  });

  test('un foco no tiene medidas', () {
    final light = PlanElement(
      id: 3,
      type: ElementType.light,
      position: Offset.zero,
    );
    expect(PlanDimensions.has(light, mpu), isFalse);
  });

  test('asas de medida en la planta: lados, esquinas y giro', () {
    final t = table()..rotation = 90;
    final box = PlanResize.boxOf(t, mpu)!;
    expect(box.hasDepth, isTrue);
    expect(box.halfW, closeTo(1.6 / mpu / 2, 1e-9));
    // Girada 90°, el asa del ancho («e») queda abajo en el lienzo.
    final e = PlanResize.handles(box).firstWhere((h) => h.$1 == 'e').$2;
    expect(e.dx, closeTo(0, 1e-6));
    expect(e.dy, closeTo(16, 1e-6));
    expect(PlanResize.handleAt(box, e + const Offset(2, 0), 5), 'e');
    // Arrastrarla hasta 30 unidades del centro: 3 m de ancho.
    PlanResize.drag(t, 'e', const Offset(0, 30), mpu);
    expect(LightScene.furnitureSizeM(t).width, 3);
    expect(LightScene.furnitureSizeM(t).depth, 0.9);
    // Una esquina con Mayús: todo crece igual.
    PlanResize.drag(t, 'se', const Offset(-18, 60), mpu, keepRatio: true);
    expect(LightScene.furnitureSizeM(t).width, 6);
    expect(LightScene.furnitureSizeM(t).depth, 1.8);
    // Lo que no tiene ancho no lleva asas.
    final wall = PlanSegment.create(start: Offset.zero, end: const Offset(9, 0));
    expect(PlanResize.boxOf(wall, mpu), isNull);
  });

  testWidgets('Detalles: escribir, escalar y arrastrar el nombre', (
    tester,
  ) async {
    final t = table();
    var saved = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, refresh) => PlanTransformFields(
                  element: t,
                  elements: [t],
                  metersPerUnit: mpu,
                  onUpdate: () => refresh(() => saved++),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Medidas'), findsOneWidget);
    expect(find.text('Escala'), findsOneWidget);

    // Escribir el ancho.
    final ancho = find.ancestor(
      of: find.byKey(const ValueKey('scrub-Ancho')),
      matching: find.byType(Row),
    );
    await tester.enterText(
      find.descendant(of: ancho.first, matching: find.byType(TextField)),
      '2,5',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(LightScene.furnitureSizeM(t).width, 2.5);
    expect(saved, 1);

    // Arrastrar «Alto» 48 px a la derecha: 4 medios pasos de 5 cm.
    final h0 = LightScene.propHeightM(t);
    await tester.drag(
      find.byKey(const ValueKey('scrub-Alto')),
      const Offset(48, 0),
    );
    await tester.pump();
    expect(LightScene.propHeightM(t), closeTo(h0 + 0.1, 1e-9));
    expect(saved, 2);

    // Con el candado, el fondo arrastra a las demás.
    await tester.tap(find.byKey(const ValueKey('dims-keep-ratio')));
    await tester.pump();
    final fondo = find.ancestor(
      of: find.byKey(const ValueKey('scrub-Fondo')),
      matching: find.byType(Row),
    );
    await tester.enterText(
      find.descendant(of: fondo.first, matching: find.byType(TextField)),
      '1,8',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(LightScene.furnitureSizeM(t).width, 5);
    expect(LightScene.furnitureSizeM(t).depth, 1.8);
  });
}
