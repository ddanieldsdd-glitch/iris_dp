import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/notebooks/notebook_export_screen.dart';
import 'package:iris_dp/features/notebooks/notebook_models.dart';
import 'package:iris_dp/features/notebooks/notebook_store.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _TempDocs extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String root;
  _TempDocs(this.root);

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

void main() {
  late AppDatabase db;
  late int project;
  late Directory docs;
  late List<String> uids;

  setUp(() async {
    docs = Directory.systemTemp.createTempSync('cuadernos_elegir');
    final own = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TempDocs(docs.path);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    project = await db
        .into(db.projects)
        .insert(ProjectsCompanion.insert(name: 'La caseta'));
    final store = NotebookStore(db);
    NotebookPlace set(String name) => NotebookPlace(
      area: NotebookArea.site,
      siteUid: 'caseta',
      notebookName: 'CASETA',
      sectionFor: NotebookLink(
        type: NotebookLinkType.set,
        uid: name,
        label: name,
      ),
    );
    uids = [
      for (final (title, place) in [
        ('General 1', const NotebookPlace(area: NotebookArea.general)),
        ('Cocina 1', set('COCINA')),
        ('Cocina 2', set('COCINA')),
        ('Patio 1', set('PATIO')),
      ])
        (await store.createPage(project, title: title, place: place)).uid,
    ];
    // Solo para crear las hojas: con él puesto, las fuentes saldrían a la red.
    PathProviderPlatform.instance = own;
  });
  tearDown(() async {
    await db.close();
    docs.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester,
    NotebookExportScreen screen, [
    Size size = const Size(1000, 1100),
  ]) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(theme: AppTheme.dark, home: screen),
      ),
    );
    for (var i = 0; i < 40; i++) {
      if (find.byType(CustomScrollView).evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  bool enabled(WidgetTester tester) =>
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: find.text('Exportar'),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
          )
          .onPressed !=
      null;

  testWidgets('todo marcado; se quita una hoja, un apartado o todo', (
    tester,
  ) async {
    await open(tester, NotebookExportScreen(projectId: project));
    expect(find.text('4 hojas'), findsOneWidget);
    expect(find.text('CASETA'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('export-${uids[1]}')));
    await tester.pump();
    expect(find.text('3 hojas'), findsOneWidget);
    expect(find.text('1 de 2'), findsOneWidget);
    // A medias, tocar el apartado lo completa; completo, lo vacía.
    await tester.tap(find.text('COCINA'));
    await tester.pump();
    expect(find.text('4 hojas'), findsOneWidget);
    await tester.tap(find.text('COCINA'));
    await tester.pump();
    expect(find.text('2 hojas'), findsOneWidget);
    await tester.tap(find.text('Todas'));
    await tester.pump();
    await tester.tap(find.text('Ninguna'));
    await tester.pump();
    expect(find.text('0 hojas'), findsOneWidget);
    expect(enabled(tester), isFalse);
  });

  testWidgets('desde un cuaderno, un apartado o una búsqueda', (tester) async {
    await open(
      tester,
      NotebookExportScreen(
        projectId: project,
        notebookUid: 'nb-site-caseta',
        chosen: {uids[3]},
      ),
    );
    expect(find.text('1 hoja'), findsOneWidget);
    expect(find.text('General 1'), findsNothing);
    expect(find.text('0 de 2'), findsOneWidget);
    expect(enabled(tester), isTrue);

    await tester.pumpWidget(const SizedBox());
    await open(
      tester,
      NotebookExportScreen(projectId: project, among: {uids[0], uids[2]}),
    );
    expect(find.text('2 hojas'), findsOneWidget);
    expect(find.text('Cocina 1'), findsNothing);
  });

  testWidgets('cabe en el iPhone', (tester) async {
    await open(
      tester,
      NotebookExportScreen(projectId: project),
      const Size(375, 780),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Exportar'), findsOneWidget);
  });
}
