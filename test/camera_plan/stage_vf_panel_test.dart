import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light/exposure.dart';
import 'package:iris_dp/features/camera_plan/light/meter.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_vf_panel.dart';

/// El VF de IRIS Stage (UI.13): diafragma con ND automático, quitable o a
/// mano, y la óptica de la cámara.
void main() {
  PlanElement camera() => PlanElement(
    id: 1,
    type: ElementType.camera,
    position: Offset.zero,
    cameraLetter: 'A',
    lens: '50mm',
    props: {CameraExposure.stopKey: 2.8},
  );

  test('el ND recomendado son los stops enteros que sobran', () {
    // La luz pide T8 y se rueda a T2.8: sobran 3 stops → ND 0.9.
    expect(VfExposure.recommendedNd(8, 2.8), 3);
    expect(VfExposure.recommendedNd(2, 2.8), 0, reason: 'falta luz');
    expect(VfExposure.ndLabel(3), 'ND 0.9 · 3 stops');
    expect(VfExposure.ndLabel(0), 'Sin ND');

    final cam = camera();
    expect(VfExposure.modeOf(cam), VfNdMode.auto);
    expect(VfExposure.syncAuto(cam, 8), isTrue);
    expect(VfExposure.ndOf(cam), 3);
    expect(VfExposure.syncAuto(cam, 8), isFalse, reason: 'ya está');

    VfExposure.applyMode(cam, VfNdMode.none, 8);
    expect(VfExposure.ndOf(cam), 0);
    expect(VfExposure.syncAuto(cam, 8), isFalse, reason: 'sin ND');
  });

  testWidgets('cerrar el diafragma con ND automático lo quita; a mano se '
      'sube y se baja', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.reset);
    final cam = camera();
    VfExposure.syncAuto(cam, 8);
    var saves = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => StageVfPanel(
                camera: cam,
                elements: [cam],
                metersPerUnit: 0.02,
                neededStop: 8,
                dof: true,
                onDof: () {},
                onPreview: () => setState(() {}),
                onSave: () => setState(() => saves++),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('ND 0.9 · 3 stops'), findsOneWidget);
    expect(find.textContaining('Bien expuesto'), findsOneWidget);

    // A T8 ya no sobra luz: el ND automático se va.
    final slider = tester.widget<Slider>(find.byKey(const ValueKey('vf-stop')));
    slider.onChangeEnd!(kThirdStops.indexOf(8).toDouble());
    await tester.pump();
    expect(CameraExposure.stopOf(cam), 8);
    expect(VfExposure.ndOf(cam), 0);
    expect(saves, 1);

    await tester.tap(find.text('A mano'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('vf-nd-more')));
    await tester.pump();
    expect(VfExposure.ndOf(cam), 1);
    expect(find.textContaining('Falta 1,0 stops'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vf-lens-35')));
    await tester.pump();
    expect(cam.lens, '35mm');
    expect(tester.takeException(), isNull);
  });

  test('el ISO sale del equipo del proyecto o de Ajustes, y se puede '
      'cambiar en la cámara', () {
    const equipo = (settings: 800.0, native: 800, body: 'ARRI Alexa 35');
    const ajustes = (settings: 400.0, native: null, body: null);
    final cam = camera();

    expect(VfIso.of(cam, equipo), 800);
    expect(VfIso.sourceOf(cam, equipo), contains('ARRI Alexa 35'));
    expect(VfIso.of(cam, ajustes), 400);
    expect(VfIso.sourceOf(cam, ajustes), 'El de Ajustes de planta');

    VfIso.set(cam, 1600, equipo);
    expect(VfIso.of(cam, equipo), 1600);
    expect(VfIso.sourceOf(cam, equipo), contains('esta cámara'));

    // Volver al de Ajustes deja la cámara sin ISO propio.
    VfIso.set(cam, 400, ajustes);
    expect(cam.props.containsKey(CameraExposure.isoKey), isFalse);
  });

  testWidgets('en el panel, el ISO se elige y vuelve al nativo', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1100);
    addTearDown(tester.view.reset);
    final cam = camera();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => StageVfPanel(
                camera: cam,
                elements: [cam],
                metersPerUnit: 0.02,
                neededStop: 8,
                isoBase: (settings: 800, native: 800, body: 'ARRI Alexa 35'),
                dof: false,
                onDof: () {},
                onPreview: () => setState(() {}),
                onSave: () => setState(() {}),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('ISO 800'), findsOneWidget);
    expect(find.text('800 · nativo'), findsOneWidget);
    expect(find.byKey(const ValueKey('vf-iso-reset')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('vf-iso-1600')));
    await tester.pump();
    expect(cam.props[CameraExposure.isoKey], 1600);
    expect(find.text('ISO 1600'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vf-iso-reset')));
    await tester.pump();
    expect(VfIso.of(cam, (settings: 800, native: 800, body: null)), 800);
    expect(find.textContaining('Nativo de la ARRI Alexa 35'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
