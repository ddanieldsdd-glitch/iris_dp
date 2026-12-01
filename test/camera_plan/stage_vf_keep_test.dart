import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_view.dart';

/// En IRIS Stage, mirar por una cámara entra en el VF y el visor sigue
/// siendo el mismo (antes se rehacía al quitar la lista y volvía a «Iso»).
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
    expect(tester.state(find.byType(Plan3dView)), same(before));

    await tester.tap(find.byKey(const ValueKey('stage-split')));
    await tester.pump();
    expect(tester.state(find.byType(Plan3dView)), same(before));

    (before as dynamic).debugMessage({'type': 'view', 'view': 'iso'});
    await tester.pump();
    await tester.pump();
    expect(find.text('IRIS Stage · CALLE'), findsOneWidget);
    expect(tester.state(find.byType(Plan3dView)), same(before));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
