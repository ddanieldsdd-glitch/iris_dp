import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_view.dart';

/// En IRIS Stage, mirar por una cámara abre el VF en su propio visor
/// (UI.15): el 3D sigue libre y es el mismo, y el VF se puede ver solo,
/// junto al 3D o cerrar.
void main() {
  testWidgets('entrar en el VF, partir la pantalla y salir no rehacen el '
      'visor', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final cam = PlanElement(
      id: 1,
      type: ElementType.camera,
      position: Offset.zero,
      cameraLetter: 'A',
      lens: '35mm',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Plan3dScreen(
          elements: [cam],
          metersPerUnit: 0.02,
          name: 'CALLE',
          outliner: (_) => const Text('lista'),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('lista'), findsOneWidget);
    final before = tester.state(find.byType(Plan3dView));

    (before as dynamic).debugMessage({'type': 'view', 'view': 'cam:c1'});
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('vf-title-mark')), findsOneWidget);
    expect(find.text(' · CALLE'), findsOneWidget);
    expect(find.text('lista'), findsNothing, reason: 'sin lista en el VF');
    // Dos visores: el 3D (el mismo, sin mirar por la cámara) y el VF.
    expect(find.byType(Plan3dView), findsNWidgets(2));
    expect(tester.state(find.byType(Plan3dView).first), same(before));
    expect((before as dynamic).debugView, isNot(startsWith('cam:')));

    await tester.tap(find.byKey(const ValueKey('stage-vf-only')));
    await tester.pump();
    expect(
      tester.state(find.byType(Plan3dView, skipOffstage: false).first),
      same(before),
      reason: 'el 3D se esconde, no se rehace',
    );

    await tester.tap(find.byKey(const ValueKey('stage-split')));
    await tester.pump();
    expect(
      tester.state(find.byType(Plan3dView, skipOffstage: false).first),
      same(before),
    );

    await tester.tap(find.byKey(const ValueKey('stage-vf-close')));
    await tester.pump();
    expect(find.text('IRIS Stage · CALLE'), findsOneWidget);
    expect(find.byType(Plan3dView), findsOneWidget);
    expect(tester.state(find.byType(Plan3dView)), same(before));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('IRIS Viewfinder entra en el VF aunque el visor arranque en '
      'el 3D', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final cam = PlanElement(
      id: 1,
      type: ElementType.camera,
      position: Offset.zero,
      cameraLetter: 'A',
      lens: '35mm',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Plan3dScreen(
          elements: [cam],
          metersPerUnit: 0.02,
          name: 'CALLE',
          initialView: 'cam:c1',
        ),
      ),
    );
    await tester.pump();
    final vf = tester.state(find.byType(Plan3dView).last);
    // Al cargar, el visor dice que está en «iso» antes de ir a la cámara.
    (vf as dynamic).debugMessage({'type': 'view', 'view': 'iso'});
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('vf-title-mark')), findsOneWidget);

    // Ya mirando por la cámara, «3D libre» sí cierra el VF.
    (vf as dynamic).debugMessage({'type': 'view', 'view': 'cam:c1'});
    await tester.pump();
    await tester.pump();
    (vf as dynamic).debugMessage({'type': 'view', 'view': 'iso'});
    await tester.pump();
    await tester.pump();
    // Se espera un poco por si es solo el paso a la cámara de otro plano.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('IRIS Stage · CALLE'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
