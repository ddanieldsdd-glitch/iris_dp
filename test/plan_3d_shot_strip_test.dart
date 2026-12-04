import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/plan_strip_link.dart';
import 'package:iris_dp/features/camera_plan/plan_target.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_shots.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_view.dart';

/// ED.3: tocar un plano en la tira del 3D mira por su cámara (y pasa a la
/// siguiente si tiene dos); sin cámara aquí, abre su planta.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  const nav = Plan3dNav(
    title: 'Set barra',
    shots: [
      Plan3dShot(
        target: PlanTarget.shot(1, 'Esc 4 · Plano 1'),
        tag: '4·1',
        letters: ['A', 'B'],
        cameraIds: ['camA', 'camB'],
        open: false,
      ),
      Plan3dShot(
        target: PlanTarget.shot(2, 'Esc 4 · Plano 2'),
        tag: '4·2',
        letters: [],
        cameraIds: [],
        open: false,
      ),
    ],
    sets: [
      Plan3dJump(
        PlanTarget.lightSetup(7, 'Set barra'),
        'Set barra',
        current: true,
      ),
      Plan3dJump(PlanTarget.lightSetup(8, 'Set terraza'), 'Set terraza'),
    ],
  );

  testWidgets('salta a las cámaras, abre plantas y cambia de set', (
    tester,
  ) async {
    var view = 'iso';
    final opened = <PlanTarget>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Plan3dShotStrip(
              nav: nav,
              view: view,
              onView: (v) => setState(() => view = v),
              onNavigate: opened.add,
            ),
          ),
        ),
      ),
    );
    expect(find.text('4·1'), findsOneWidget);

    await tester.tap(find.text('4·1'));
    await tester.pump();
    expect(view, 'cam:camA');
    await tester.tap(find.text('4·1'));
    await tester.pump();
    expect(view, 'cam:camB');

    await tester.tap(find.text('4·2'));
    await tester.pump();
    expect(opened.single, const PlanTarget.shot(2, ''));

    await tester.longPress(find.text('4·1'));
    await tester.pump();
    expect(opened.last, const PlanTarget.shot(1, ''));

    await tester.tap(find.byKey(const ValueKey('strip3d-jump')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<PlanTarget>, 'Set terraza'),
    );
    await tester.pumpAndSettle();
    expect(opened.last, const PlanTarget.lightSetup(8, ''));
  });

  testWidgets('◀ ▶ pasan de escena y lo de la derecha se ve (UI.12)', (
    tester,
  ) async {
    final opened = <PlanTarget>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Plan3dShotStrip(
            nav: const Plan3dNav(
              title: 'Esc 4',
              shots: [],
              nextScene: Plan3dJump(PlanTarget.shot(9, 'Esc 5'), 'Esc 5'),
            ),
            view: 'iso',
            onView: (_) {},
            onNavigate: opened.add,
            trailing: const [Text('EV 5.0', key: ValueKey('ev'))],
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('ev')), findsOneWidget);
    final prev = tester.widget<IconButton>(
      find.byKey(const ValueKey('strip3d-prev-scene')),
    );
    expect(prev.onPressed, isNull, reason: 'no hay escena anterior');
    await tester.tap(find.byKey(const ValueKey('strip3d-next-scene')));
    await tester.pump();
    expect(opened.single, const PlanTarget.shot(9, ''));
  });

  testWidgets('en un set, la cámara seleccionada se vincula desde la tarjeta '
      '(UI.16)', (tester) async {
    final link = PlanStripLink();
    addTearDown(link.dispose);
    final toggled = <int>[];
    final added = <int>[];
    link.attach(
      Object(),
      onToggle: (id) async => toggled.add(id),
      onAddCamera: (id) async => added.add(id),
    );
    link.show('C', {1});
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Plan3dShotStrip(
            nav: const Plan3dNav(
              title: 'Set barra',
              shots: [
                Plan3dShot(
                  target: PlanTarget.shot(1, 'Esc 4 · Plano 1'),
                  tag: '4·1',
                  letters: ['A'],
                  cameraIds: ['camA'],
                  open: false,
                  title: 'Lucía entra en el bar',
                  details: 'PM · 35mm',
                ),
                Plan3dShot(
                  target: PlanTarget.shot(2, 'Esc 4 · Plano 2'),
                  tag: '4·2',
                  letters: [],
                  cameraIds: [],
                  open: false,
                ),
              ],
            ),
            view: 'cam:camA',
            onView: (_) {},
            onNavigate: (_) {},
            link: link,
          ),
        ),
      ),
    );
    // La tarjeta: número, cámaras, lo que pasa y su tipo.
    expect(find.text('Lucía entra en el bar'), findsOneWidget);
    expect(find.text('PM · 35mm'), findsOneWidget);
    expect(find.text('CAM A'), findsOneWidget);
    expect(find.text('SIN CÁMARA'), findsOneWidget);
    // La cámara C ya va al 4·1: se puede quitar; al 4·2, poner.
    expect(find.text('Quitar C'), findsOneWidget);
    expect(find.text('Cámara C'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('strip3d-link-2')));
    await tester.tap(find.byKey(const ValueKey('strip3d-add-camera-2')));
    await tester.pump();
    expect(toggled, [2]);
    expect(added, [2]);
  });
}
