import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/iris_stage/studio/stage_dock.dart';
import 'package:iris_dp/features/iris_stage/studio/stage_dock_view.dart';

/// UI.1: el dock del estudio, con divisiones y pestañas.
void main() {
  StageDockLayout three() => StageDockLayout(
    DockSplit(Axis.horizontal, [
      DockTabs(['tools']),
      DockTabs(['plan', 'view3d']),
      DockSplit(Axis.vertical, [
        DockTabs(['scene']),
        DockTabs(['details']),
      ]),
    ], [1, 3, 1]),
  );

  test('ida y vuelta en JSON', () {
    final l = three();
    final back = StageDockLayout.decode(l.encode(), StageDockLayout(DockTabs(['x'])));
    expect(back.tabs, ['tools', 'plan', 'view3d', 'scene', 'details']);
    expect((back.root as DockSplit).weights, [1, 3, 1]);
    // Uno roto vuelve al de partida.
    expect(
      StageDockLayout.decode('{no', StageDockLayout(DockTabs(['x']))).tabs,
      ['x'],
    );
  });

  test('partir: una pestaña al borde de su grupo', () {
    final l = three();
    expect(l.move('view3d', 'plan', DockEdge.right), isTrue);
    final root = l.root as DockSplit;
    // El padre ya es horizontal: queda como hermana, con la mitad.
    expect(root.children, hasLength(4));
    expect((root.children[1] as DockTabs).tabs, ['plan']);
    expect((root.children[2] as DockTabs).tabs, ['view3d']);
    expect(root.weights[1], closeTo(1.5, 1e-9));
    expect(root.weights[2], closeTo(1.5, 1e-9));
  });

  test('partir abajo crea una división vertical', () {
    final l = three();
    l.move('view3d', 'plan', DockEdge.bottom);
    final mid = (l.root as DockSplit).children[1] as DockSplit;
    expect(mid.axis, Axis.vertical);
    expect(l.groupOf('view3d'), same(mid.children[1]));
  });

  test('mover al centro de otro grupo y cerrar recogen lo vacío', () {
    final l = three();
    expect(l.move('scene', 'details', DockEdge.center), isTrue);
    // La división de la derecha se queda con una hija: se sustituye por ella.
    final root = l.root as DockSplit;
    expect(root.children, hasLength(3));
    expect((root.children[2] as DockTabs).tabs, ['details', 'scene']);
    expect((root.children[2] as DockTabs).current, 'scene');

    expect(l.close('tools'), isTrue);
    expect((l.root as DockSplit).children, hasLength(2));
    // Su sitio pasa a la vecina.
    expect((l.root as DockSplit).weights.first, closeTo(4, 1e-9));
  });

  test('aplanar: una división dentro de otra del mismo sentido', () {
    final l = StageDockLayout(
      DockSplit(Axis.horizontal, [
        DockTabs(['a']),
        DockSplit(Axis.vertical, [
          DockTabs(['b']),
          DockSplit(Axis.horizontal, [DockTabs(['c']), DockTabs(['d'])]),
        ]),
      ]),
    );
    l.close('b');
    final root = l.root as DockSplit;
    expect([for (final c in root.children) (c as DockTabs).tabs.single], [
      'a',
      'c',
      'd',
    ]);
    expect(root.weights.fold<double>(0, (a, b) => a + b), closeTo(2, 1e-9));
  });

  test('abrir y la última pestaña no se cierra', () {
    final l = StageDockLayout(DockTabs(['plan']));
    l.open('view3d', near: 'plan');
    expect(l.tabs, ['plan', 'view3d']);
    expect((l.root as DockTabs).current, 'view3d');
    l.open('scene');
    expect(l.root, isA<DockSplit>());
    expect(l.close('plan'), isTrue);
    expect(l.close('view3d'), isTrue);
    expect(l.close('scene'), isFalse);
  });

  test('el divisor respeta el mínimo', () {
    final s = DockSplit(Axis.horizontal, [DockTabs(['a']), DockTabs(['b'])]);
    StageDockLayout.resize(s, 0, 0.9);
    expect(s.weights[1] / 2, closeTo(StageDockLayout.minShare, 1e-9));
    StageDockLayout.resize(s, 0, -0.3);
    expect(s.weights[0] / 2, closeTo(0.92 - 0.3, 1e-9));
  });

  testWidgets('el divisor se arrastra y las pestañas cambian', (tester) async {
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final l = StageDockLayout(
      DockSplit(Axis.horizontal, [
        DockTabs(['plan', 'view3d']),
        DockTabs(['details']),
      ]),
    );
    var saved = 0;
    StageDockTab tab(String id) => StageDockTab(
      id: id,
      title: id.toUpperCase(),
      icon: Icons.square_outlined,
      builder: (_) => Center(child: Text('cuerpo $id')),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: StageDockView(
            layout: l,
            tabs: {for (final id in ['plan', 'view3d', 'details']) id: tab(id)},
            onChanged: (_) => saved++,
          ),
        ),
      ),
    );
    expect(find.text('cuerpo plan'), findsOneWidget);
    // La 3D no se construye hasta verla.
    expect(find.text('cuerpo view3d', skipOffstage: false), findsNothing);
    await tester.tap(find.byKey(const ValueKey('dock-tab-view3d')));
    await tester.pump();
    expect(find.text('cuerpo view3d'), findsOneWidget);
    expect(saved, 1);

    final before = tester.getSize(find.text('cuerpo details').hitTestable());
    expect(before, isNotNull);
    final w0 = tester.getTopLeft(find.byKey(const ValueKey('dock-divider-plan')));
    await tester.drag(
      find.byKey(const ValueKey('dock-divider-plan')),
      const Offset(-200, 0),
    );
    await tester.pump();
    final w1 = tester.getTopLeft(find.byKey(const ValueKey('dock-divider-plan')));
    expect(w1.dx, lessThan(w0.dx - 150));
    expect(saved, 2);

    await tester.tap(find.byKey(const ValueKey('dock-close-view3d')));
    await tester.pump();
    expect(l.tabs, ['plan', 'details']);
  });
}
