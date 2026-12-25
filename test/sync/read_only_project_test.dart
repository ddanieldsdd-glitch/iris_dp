import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/cloud/read_only_project.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/sync/live_editing.dart';
import 'package:iris_dp/core/sync/project_content_bundle.dart';
import 'package:iris_dp/core/sync/realtime_hub.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/technical_script/scene_form_sheet.dart';
import 'package:iris_dp/features/technical_script/technical_script_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Quien solo consulta un proyecto (su puesto, o porque el dueño se lo puso)
/// no lo cambia por error, y si lo hace se entera al momento.
void main() {
  late AppDatabase db;
  late int projectId;
  late int shotId;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Future<void> seed(String? role) async {
    projectId = await db.insertProject(ProjectsCompanion.insert(name: 'Corto'));
    final siteId = await db.insertSite(
      LocationSitesCompanion.insert(projectId: projectId, name: 'Bar'),
    );
    final setId = await db.insertSetUnderSite(
      projectId: projectId,
      siteId: siteId,
      name: 'Barra',
    );
    final sceneId = await db.insertScene(
      ScenesCompanion.insert(
        projectId: projectId,
        number: 2,
        name: 'Bar',
        locationCanonical: 'INT. BAR - NOCHE',
        locationPureName: 'BAR',
        locationSiteId: Value(siteId),
        locationId: Value(setId),
      ),
    );
    shotId = await db.insertShot(
      ShotsCompanion.insert(
        sceneId: sceneId,
        projectId: projectId,
        number: 1,
        lens: const Value('35mm'),
      ),
    );
    await db.setProjectMemberRole(projectId, role);
  }

  Future<void> edit() =>
      db.updateShotFields(shotId, const ShotsCompanion(lens: Value('50mm')));

  test('avisa al editar, no al bajar de la nube', () async {
    await seed('gaffer+view');
    final seen = <String>[];
    db.readOnlyEdits.listen((p) => seen.add(p.name));

    final bundle = await ProjectContentBundle.export(db, projectId);
    await ProjectContentBundle.importBundle(db, projectId, bundle);
    await pumpEventQueue();
    expect(seen, isEmpty);

    shotId = (await db.select(db.shots).getSingle()).id;
    await edit();
    await pumpEventQueue();
    expect(seen, ['Corto']);

    // Con permiso para editar, o en lo propio, no.
    for (final role in ['best_boy+edit', null]) {
      await db.setProjectMemberRole(projectId, role);
      await edit();
    }
    await pumpEventQueue();
    expect(seen, hasLength(1));
  });

  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          liveEditingProvider.overrideWith(
            (ref) => LiveEditing(
              installId: 'mac',
              publishEditing: (_, _) {},
              publishTyping: (_, _, _) {},
            ),
          ),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: child),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('la ficha de escena no deja guardar, y al dar permiso sí', (
    tester,
  ) async {
    await tester.runAsync(() => seed('viewer'));
    await show(
      tester,
      Scaffold(
        body: SceneFormSheet(projectId: projectId),
      ),
    );
    expect(find.text(readOnlyLabel), findsOneWidget);

    await tester.runAsync(() => db.setProjectMemberRole(projectId, 'gaffer'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(readOnlyLabel), findsNothing);
    await close(tester);
  });

  testWidgets('las filas del guion técnico se leen pero no se tocan', (
    tester,
  ) async {
    await tester.runAsync(() => seed('director+view'));
    await show(tester, TechnicalScriptScreen(projectId: projectId));
    expect(find.byTooltip(readOnlyLabel), findsOneWidget);
    await tester.tap(find.text('35mm').first, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(readOnlyHint), findsOneWidget);
    await close(tester);
  });
}
