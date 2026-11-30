import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_editor.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_painter.dart';
import 'package:iris_dp/features/camera_plan/plan_palette.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_view.dart';
import 'package:iris_dp/features/iris_stage/studio/stage_dock_view.dart';
import 'package:iris_dp/features/iris_stage/studio/stage_rail.dart';

/// El estudio en todos los anchos (UI.8): el dock en el Mac, el raíl y el
/// inspector en el iPad, y el raíl abajo en vertical y en el iPhone.
void main() {
  late AppDatabase db;
  late int projectId;
  late int shotId;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  void size(WidgetTester tester, Size s) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = s;
    addTearDown(tester.view.reset);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      projectId = await db.insertProject(ProjectsCompanion.insert(name: 'P'));
      final scene = await db.insertScene(
        ScenesCompanion.insert(
          projectId: projectId,
          number: 1,
          name: 'E',
          locationCanonical: 'INT. SALA - DÍA',
          locationPureName: 'SALA',
        ),
      );
      shotId = await db.insertShot(
        ShotsCompanion.insert(sceneId: scene, projectId: projectId, number: 1),
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  final canvas = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is CameraPlanPainter,
  );

  for (final s in const [
    Size(1440, 900),
    Size(1180, 820),
    Size(1080, 810),
    Size(820, 1180),
    Size(390, 844),
  ]) {
    // El Mac a 1440; lo demás, el iPad y el iPhone.
    final mac = s.width >= 1400;
    testWidgets(
      'a ${s.width.round()}×${s.height.round()}: cabecera de una '
      'fila, Herramientas al alcance y el gizmo a la vista',
      variant: mac
          ? TargetPlatformVariant.only(TargetPlatform.android)
          : TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        size(tester, s);
        await open(tester);
        expect(tester.takeException(), isNull, reason: 'sin desbordes');
        expect(find.byKey(const ValueKey('plan-save')), findsOneWidget);
        expect(find.byKey(const ValueKey('plan-undo')), findsOneWidget);
        expect(find.byKey(const ValueKey('stage-mode')), findsOneWidget);
        expect(canvas, findsOneWidget);

        if (mac) {
          expect(find.byType(StageDockView), findsOneWidget);
          expect(find.byType(StageRail), findsNothing);
        } else {
          expect(find.byType(StageDockView), findsNothing);
          expect(find.byType(StageRail), findsOneWidget);
          expect(find.byType(PlanPalette), findsNothing);
          await tester.tap(find.byKey(const ValueKey('stage-rail-tools')));
          await settle(tester);
        }
        // Las herramientas de dibujo se tocan en cualquier ancho.
        expect(find.byType(PlanPalette), findsOneWidget);
        expect(find.byKey(const ValueKey('plan-gizmo-bar')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await unmount(tester);
      },
    );
  }

  testWidgets(
    'iPad en horizontal: el 3D se abre al lado con un divisor, '
    'Herramientas se fija y 1 y 2 cambian de modo',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      size(tester, const Size(1180, 820));
      await open(tester);

      await tester.tap(find.byKey(const ValueKey('stage-view-view3d')));
      await settle(tester);
      expect(find.byType(StageSplitHandle), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stage-view-plan')));
      await settle(tester);
      expect(find.byType(StageSplitHandle), findsNothing);

      // Herramientas fijado deja de flotar sobre la planta.
      await tester.tap(find.byKey(const ValueKey('stage-rail-tools')));
      await settle(tester);
      final floating = tester.getRect(find.byType(PlanPalette));
      await tester.tap(find.byKey(const ValueKey('stage-panel-pin-tools')));
      await settle(tester);
      final planLeft = tester.getTopLeft(canvas).dx;
      expect(planLeft, greaterThan(floating.left + 200));

      // Por teclado: 1 Arquitectura (con Biblioteca), 2 Cámara y luz.
      await tester.tapAt(tester.getCenter(canvas));
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await settle(tester);
      expect(find.byKey(const ValueKey('stage-rail-library')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await settle(tester);
      expect(find.byKey(const ValueKey('stage-rail-lights')), findsOneWidget);
      expect(find.byKey(const ValueKey('stage-rail-library')), findsNothing);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );

  testWidgets(
    'Biblioteca › Escaneos: importar y sacar la planta, y pedirlo abre el 3D',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      size(tester, const Size(1180, 820));
      await open(tester);
      await tester.tapAt(tester.getCenter(canvas));
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('stage-rail-library')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('library-group-Escaneos')));
      await settle(tester);
      expect(find.byKey(const ValueKey('library-scan-import')), findsOneWidget);
      expect(find.byType(StageSplitHandle), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('library-scan-plan-from-capture')),
      );
      await settle(tester);
      expect(find.byType(StageSplitHandle), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );

  testWidgets(
    'en el Mac, estrechar la ventana no cambia de disposición ni rehace '
    'el 3D (WebKit se caía)',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      size(tester, const Size(1440, 900));
      await open(tester);
      expect(find.byType(StageDockView), findsOneWidget);
      final view3d = find.byType(Plan3dView);
      final before = view3d.evaluate().isEmpty
          ? null
          : tester.state(view3d.first);
      for (final s in const [
        Size(1080, 800),
        Size(820, 700),
        Size(1300, 860),
      ]) {
        size(tester, s);
        await settle(tester);
        expect(find.byType(StageDockView), findsOneWidget, reason: '$s');
        expect(find.byType(StageRail), findsNothing, reason: '$s');
        expect(tester.takeException(), isNull, reason: '$s');
      }
      if (before != null) expect(tester.state(view3d.first), same(before));
      await unmount(tester);
    },
  );

  testWidgets(
    'en la planta: el pellizco hace zoom, dos dedos mueven la vista '
    'y el toque largo abre el menú',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      size(tester, const Size(1180, 820));
      await open(tester);
      final state = tester.state(find.byType(CameraPlanEditor));
      ({Offset offset, double scale}) view() =>
          // ignore: avoid_dynamic_calls
          (state as dynamic).debugView as ({Offset offset, double scale});

      final before = view();
      final c = tester.getCenter(canvas);
      final a = await tester.startGesture(c - const Offset(40, 0));
      final b = await tester.startGesture(c + const Offset(40, 0));
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(-8, 0));
        await b.moveBy(const Offset(8, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await settle(tester);
      expect(view().scale, greaterThan(before.scale * 1.5));

      // Dos dedos que van juntos mueven la vista sin cambiar el zoom.
      final zoomed = view();
      final p = await tester.startGesture(c - const Offset(30, 0));
      final q = await tester.startGesture(c + const Offset(30, 0));
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await p.moveBy(const Offset(0, 6));
        await q.moveBy(const Offset(0, 6));
        await tester.pump();
      }
      await p.up();
      await q.up();
      await settle(tester);
      expect(view().scale, closeTo(zoomed.scale, zoomed.scale * 0.02));
      expect(view().offset.dy, greaterThan(zoomed.offset.dy + 30));

      await tester.longPressAt(c + const Offset(120, 80));
      await settle(tester);
      expect(find.textContaining('Seleccionar todo'), findsOneWidget);
      expect(find.textContaining('Borrar'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );
}
