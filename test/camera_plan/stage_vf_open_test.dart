import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_view.dart';

/// El VF pequeño («Por la cámara») abre el VF grande; «Para el storyboard»
/// solo sale en el grande.
void main() {
  PlanElement camera() => PlanElement(
    id: 1,
    type: ElementType.camera,
    position: Offset.zero,
    cameraLetter: 'A',
    lens: '35mm',
  );

  Future<String> still(Uint8List png, String id) async => 'ok';

  Future<void> pump(WidgetTester tester, Plan3dView view) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: view),
      ),
    );
    await tester.pump();
    (tester.state(find.byType(Plan3dView)) as dynamic).debugMessage({
      'type': 'view',
      'view': 'cam:c1',
    });
    await tester.pump();
  }

  testWidgets('en pequeño: botón al VF grande y sin storyboard', (
    tester,
  ) async {
    String? opened;
    await pump(
      tester,
      Plan3dView(
        elements: [camera()],
        metersPerUnit: 0.02,
        onCameraStill: still,
        onOpenVf: (v) => opened = v,
      ),
    );
    expect(find.byKey(const ValueKey('still-for-storyboard')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('open-vf')));
    expect(opened, 'cam:c1');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('en grande: «Para el storyboard»', (tester) async {
    await pump(
      tester,
      Plan3dView(
        elements: [camera()],
        metersPerUnit: 0.02,
        full: true,
        onCameraStill: still,
        onOpenVf: (_) {},
      ),
    );
    expect(find.byKey(const ValueKey('still-for-storyboard')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-vf')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('el ND automático avisa, y sin él no hay aviso', (tester) async {
    const notice = ValueKey('auto-nd-notice');
    for (final nd in [0.0, 9.0]) {
      await pump(
        tester,
        Plan3dView(
          elements: const [],
          metersPerUnit: 0.02,
          full: true,
          autoNd: nd,
        ),
      );
      (tester.state(find.byType(Plan3dView)) as dynamic).debugMessage({
        'type': 'lightMode',
        'physical': true,
        'ev100': 14.5,
      });
      await tester.pump();
      expect(find.byKey(notice), nd > 0 ? findsOneWidget : findsNothing);
    }
    expect(find.textContaining('9 stops'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
