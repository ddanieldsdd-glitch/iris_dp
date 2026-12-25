import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/notebooks/notebook_entry.dart';
import 'package:iris_dp/features/notebooks/notebook_store.dart';
import 'package:iris_dp/features/notebooks/notebooks_screen.dart';
import 'package:drift/native.dart';

NotebookPageRow _page(int i, {bool question = false, String body = ''}) =>
    NotebookPageRow(
      id: i,
      uid: 'p$i',
      projectId: 1,
      notebookUid: 'nb-plan',
      title: 'Página $i',
      aspectRatio: 0.7072,
      bodyText: body,
      linksJson: '[]',
      toClean: false,
      question: question,
      sortOrder: i,
      createdAt: '2026-12-19T10:00:0$i',
      updatedAt: '2026-12-19T10:00:0$i',
    );

void main() {
  late AppDatabase db;

  // Abierta y cerrada fuera del reloj falso de testWidgets.
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.select(db.projects).get();
  });
  tearDown(() => db.close());

  test('la miniatura cambia cuando se reescribe el dibujo', () {
    final dir = Directory.systemTemp.createTempSync('mini');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.png')..writeAsStringSync('x');
    file.setLastModifiedSync(DateTime(2026));
    final before = NotebookThumb(file);
    expect(NotebookThumb(file), before);
    file.setLastModifiedSync(DateTime(2027));
    expect(NotebookThumb(file), isNot(before));
  });

  for (final size in const [Size(375, 812), Size(1194, 834)]) {
    testWidgets('la estantería busca y filtra a ${size.width.round()}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            notebookDataProvider.overrideWith(
              (ref, _) => Stream.value(
                NotebookData(
                  pages: [
                    _page(1, body: 'Rebotar en el techo'),
                    _page(2, question: true),
                  ],
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const NotebooksScreen(projectId: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // De entrada, cuadernos: las hojas sueltas solo al buscar.
      expect(find.text('Página 1'), findsNothing);
      expect(find.text('Dudas · 1'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('notebook-search')),
        'TECHO',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 página'), findsOneWidget);
      expect(find.text('Página 1'), findsOneWidget);
      expect(find.text('Página 2'), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('notebook-search')), '');
      await tester.tap(find.text('Dudas · 1'));
      await tester.pumpAndSettle();
      expect(find.text('Página 2'), findsOneWidget);
      expect(find.text('Página 1'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
