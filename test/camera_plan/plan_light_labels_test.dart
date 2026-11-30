import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_colors.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_painter.dart';

/// Rótulos de luces legibles (UI.9): no se pisan y en Arquitectura no salen.
void main() {
  PlanElement lamp(int id, Offset at) => PlanElement(
    id: id,
    type: ElementType.light,
    position: at,
    lightType: LightType.practical,
    label: 'Practical Edison 60W',
  );

  int labels(List<PlanElement> els, {bool lightLabels = true}) {
    final painter = CameraPlanPainter(
      elements: els,
      palette: AppPalette.dark,
      metersPerUnit: 0.01,
      lightLabels: lightLabels,
    );
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), const Size(800, 600));
    recorder.endRecording().dispose();
    return painter.debugLightLabels;
  }

  test('dos luces pegadas: un solo rótulo; separadas, dos', () {
    expect(
      labels([
        lamp(1, const Offset(200, 200)),
        lamp(2, const Offset(210, 205)),
      ]),
      1,
    );
    expect(
      labels([
        lamp(1, const Offset(100, 100)),
        lamp(2, const Offset(500, 400)),
      ]),
      2,
    );
  });

  test('en Arquitectura no se rotulan las luces', () {
    expect(labels([lamp(1, const Offset(200, 200))], lightLabels: false), 0);
  });
}
