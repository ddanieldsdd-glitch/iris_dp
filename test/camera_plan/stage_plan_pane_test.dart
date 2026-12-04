import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_painter.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_plan_pane.dart';

/// La planta junto al VF (UI.14): se acerca más allá de 1:1 y los actores
/// se arrastran y se guardan.
void main() {
  testWidgets('acercar y arrastrar un actor', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 500);
    addTearDown(tester.view.reset);
    final actor = PlanElement(
      id: 1,
      type: ElementType.actor,
      position: const Offset(100, 100),
    );
    final cam = PlanElement(
      id: 2,
      type: ElementType.camera,
      position: const Offset(300, 260),
      cameraLetter: 'A',
      lens: '35mm',
    );
    final saved = <PlanElement>[];
    PlanElement? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => StagePlanPane(
              elements: [actor, cam],
              selected: selected,
              metersPerUnit: 0.02,
              onSelect: (el) => setState(() => selected = el),
              onChanged: (el) async => saved.add(el),
            ),
          ),
        ),
      ),
    );
    double scale() =>
        (tester
                    .widget<CustomPaint>(
                      find.byKey(const ValueKey('stage-plan-canvas')),
                    )
                    .painter!
                as CameraPlanPainter)
            .scale;
    final start = scale();
    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byKey(const ValueKey('stage-plan-zoom-in')));
      await tester.pump();
    }
    expect(scale(), greaterThan(1.0), reason: 'pasa de 1:1');
    expect(scale(), greaterThan(start));

    await tester.tap(find.byKey(const ValueKey('stage-plan-fit')));
    await tester.pump();
    expect(scale(), closeTo(start, 1e-6));

    // El actor, en pantalla, y arrastrado 60 px a la derecha.
    final painter =
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('stage-plan-canvas')),
                )
                .painter!
            as CameraPlanPainter;
    final topLeft = tester.getTopLeft(
      find.byKey(const ValueKey('stage-plan-pane')),
    );
    final at = topLeft + painter.offset + actor.position * painter.scale;
    final before = actor.position;
    await tester.dragFrom(at, const Offset(60, 0));
    await tester.pump();
    expect(actor.position.dx, greaterThan(before.dx));
    expect(saved, [actor]);
    expect(tester.takeException(), isNull);
  });
}
