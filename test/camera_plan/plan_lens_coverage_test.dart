import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/plan_lens_coverage.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';
import 'package:iris_dp/features/optics_lab/optics_calculator.dart';

/// La cobertura de la lente en el VF (UI.14): la misma regla que el
/// laboratorio de lentes, con el modo de sensor elegido.
void main() {
  final body = Camera(
    id: 1,
    brand: 'ARRI',
    model: 'Alexa Mini LF',
    sensorWidthMm: 36.7,
    sensorHeightMm: 25.54,
    isCustom: false,
    vintage: false,
    lukaCompatible: false,
    sensorModesJson: jsonEncode([
      {'name': 'LF Open Gate', 'widthMm': 36.7, 'heightMm': 25.54},
      {'name': 'S35 3.4K', 'widthMm': 28.25, 'heightMm': 18.17},
    ]),
  );
  Lense lens({double? circle, String format = 'S35'}) => Lense(
    id: 7,
    brand: 'Cooke',
    model: 'S4/i 32mm',
    focalLength: 32,
    minTStop: 2,
    formatCoverage: format,
    isAnamorphic: false,
    isCustom: false,
    vintage: false,
    lukaCompatible: false,
    imageCircleMm: circle,
  );
  PlanElement cam() => PlanElement(
    id: 1,
    type: ElementType.camera,
    position: Offset.zero,
    cameraLetter: 'A',
  );

  test('coincide con el laboratorio en cada modo', () {
    for (final mode in PlanLensCoverage.modesOf(body)) {
      for (final circle in [31.2, 34.0, 43.3, 46.0]) {
        final el = cam();
        PlanLensCoverage.applyMode(el, body, mode);
        PlanLensCoverage.applyLens(el, lens(circle: circle));
        final (w, h) = PlanLensCoverage.sensorOf(el)!;
        final lab = OpticsCalculator.compute(
          sensorWidthMm: w,
          sensorHeightMm: h,
          focalMm: 32,
          imageCircleMm: circle,
          formatCoverage: 'S35',
          aspectRatio: w / h,
        );
        expect(
          PlanLensCoverage.statusOf(el) == PlanCoverageStatus.covers,
          lab.coversSensor,
          reason: '$mode con círculo $circle',
        );
      }
    }
  });

  test(
    'una S35 en Open Gate de LF viñetea o hace portholing; en S35 cubre',
    () {
      final el = cam();
      PlanLensCoverage.applyLens(el, lens());
      expect(PlanLensCoverage.estimated(el), isTrue);
      PlanLensCoverage.applyMode(el, body, 'LF Open Gate');
      expect(PlanLensCoverage.statusOf(el), PlanCoverageStatus.corners);
      PlanLensCoverage.applyLens(el, lens(circle: 22));
      expect(PlanLensCoverage.statusOf(el), PlanCoverageStatus.porthole);
      PlanLensCoverage.applyLens(el, lens(circle: 34));
      PlanLensCoverage.applyMode(el, body, 'S35 3.4K');
      expect(el.props['sensorWidthMm'], 28.25);
      expect(PlanLensCoverage.statusOf(el), PlanCoverageStatus.covers);
      expect(PlanLensCoverage.describe(el), startsWith('Cubre'));
    },
  );

  test('sin lente no se sabe', () {
    expect(PlanLensCoverage.statusOf(cam()), PlanCoverageStatus.unknown);
  });

  test('una anamórfica no cuenta su squeeze dos veces', () {
    final once = OpticsCalculator.horizontalFovDegrees(
      focalMm: 50,
      sensorWidthMm: 28,
      isAnamorphic: true,
      squeezeRatio: 2,
      desqueeze: 2,
    );
    final spherical25 = OpticsCalculator.horizontalFovDegrees(
      focalMm: 25,
      sensorWidthMm: 28,
    );
    expect(once, closeTo(spherical25, 1e-9));
  });

  test('el modo que recorta guarda el sensor entero para el VF (UI.16)', () {
    final el = cam();
    PlanLensCoverage.applyMode(el, body, 'S35 3.4K');
    expect(PlanLensCoverage.sensorOf(el), (28.25, 18.17));
    expect(PlanLensCoverage.fullSensorOf(el), (36.7, 25.54));
    // Open Gate graba todo: no hay marco del sensor que enseñar.
    PlanLensCoverage.applyMode(el, body, 'LF Open Gate');
    expect(PlanLensCoverage.fullSensorOf(el), isNull);
  });

  test('el 3D recibe el sensor entero y la resolución del modo (UI.16)', () {
    final el = cam()..lens = '32mm';
    PlanLensCoverage.applyMode(el, body, 'S35 3.4K');
    final scene = PlanScene3d.build([el], metersPerUnit: 0.01);
    final q = (scene['cameras'] as List).single as Map;
    expect(q['sensorMode'], 'S35 3.4K');
    expect(q['sensorFull'], [36.7, 25.54]);
  });
}
