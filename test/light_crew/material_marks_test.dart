import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/cloud/project_role.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/database/material_mark_queries.dart';
import 'package:iris_dp/core/sync/material_marks_sync.dart';
import 'package:iris_dp/core/sync/project_content_bundle.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/light_crew/light_crew_data.dart';
import 'package:iris_dp/features/light_crew/material_marks_view.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../support/snapshot.dart';

/// La nube de mentira: guarda lo último de cada cosa, como la 024.
class _Cloud {
  final marks = <String, Map<String, dynamic>>{};
  final issues = <String, Map<String, dynamic>>{};
}

class _Session implements MaterialCloud {
  _Session(this.cloud, this.me);
  final _Cloud cloud;
  final String me;
  bool offline = false;
  bool forbidden = false;

  /// En solo consulta o con el acceso cerrado (026).
  bool paused = false;
  Future<void> Function()? duringPush;

  @override
  Future<void> push(
    String project,
    List<Map<String, dynamic>> marks,
    List<Map<String, dynamic>> issues,
  ) async {
    if (offline) throw TimeoutException('sin red');
    if (paused) {
      throw const PostgrestException(message: 'IRIS_ACCESS_PAUSED');
    }
    if (forbidden) {
      throw const PostgrestException(message: 'IRIS_MATERIAL_FORBIDDEN');
    }
    for (final m in marks) {
      final key = '${m['day_uid']}|${m['item_key']}|${m['step']}';
      final was = cloud.marks[key];
      if (was != null &&
          (was['marked_at'] as String).compareTo(m['marked_at'] as String) >
              0) {
        continue;
      }
      cloud.marks[key] = {...m, 'who': me};
    }
    for (final i in issues) {
      final was = cloud.issues[i['id']];
      cloud.issues[i['id'] as String] = {
        ...i,
        'photo_url': i['photo_url'] ?? was?['photo_url'],
        'who': was?['who'] ?? me,
      };
    }
    await duringPush?.call();
  }

  @override
  Future<Map<String, dynamic>> pull(String project) async {
    if (offline) throw TimeoutException('sin red');
    Map<String, dynamic> view(Map<String, dynamic> r) => {
      ...r,
      'name': r['who'],
      'mine': r['who'] == me,
      'resolved_name': null,
    };
    return {
      'marks': [for (final m in cloud.marks.values) view(m)],
      'issues': [for (final i in cloud.issues.values) view(i)],
    };
  }

  @override
  Future<String?> uploadPhoto(String project, String uid, String path) async {
    if (offline) throw TimeoutException('sin red');
    return 'https://res.cloudinary.com/x/$uid.jpg';
  }
}

void main() {
  final cloud = _Cloud();
  final dbs = <AppDatabase>[];

  setUp(() {
    cloud.marks.clear();
    cloud.issues.clear();
  });
  tearDown(() async {
    for (final db in dbs) {
      await db.close();
    }
    dbs.clear();
  });

  Future<
    ({AppDatabase db, int project, _Session session, MaterialMarksSync sync})
  >
  device(String who, String? role) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    dbs.add(db);
    final project = await db.insertProject(
      ProjectsCompanion.insert(name: 'Caseta', cloudId: const Value('nube-1')),
    );
    await db.setProjectMemberRole(project, role);
    final session = _Session(cloud, who);
    return (
      db: db,
      project: project,
      session: session,
      sync: MaterialMarksSync(db, session),
    );
  }

  final t = DateTime.now().toUtc().subtract(const Duration(hours: 1));

  Future<void> mark(AppDatabase db, int project, int n, int minute) =>
      db.setMaterialMark(
        projectId: project,
        dayUid: 'd1',
        itemKey: 'luz:astera',
        itemName: 'Astera',
        step: MaterialStep.loaded,
        count: n,
        now: t.add(Duration(minutes: minute)),
      );

  Future<MaterialMark> only(AppDatabase db) =>
      db.select(db.materialMarks).getSingle();

  test('el best boy marca sin red, y luego le llega al gaffer', () async {
    final ana = await device('Ana', 'best_boy');
    final boss = await device('Leo', null);
    final warned = <Project>[];
    ana.db.readOnlyEdits.listen(warned.add);

    ana.session.offline = true;
    await mark(ana.db, ana.project, 6, 1);
    expect(await ana.sync.sync(ana.project), isFalse);
    expect((await only(ana.db)).pending, isTrue);
    expect(await ana.db.projectsWithPendingMaterial(), {ana.project});

    ana.session.offline = false;
    expect(await ana.sync.sync(ana.project), isTrue);
    expect((await only(ana.db)).pending, isFalse);
    expect((await only(ana.db)).byName, isNull);

    await boss.sync.sync(boss.project);
    final seen = await only(boss.db);
    expect((seen.count, seen.byName), (6, 'Ana'));
    // Marcar no es editar el proyecto.
    expect(warned, isEmpty);
  });

  test('si dos marcan lo mismo, los dos acaban con lo último', () async {
    final ana = await device('Ana', 'best_boy');
    final boss = await device('Leo', null);
    await mark(ana.db, ana.project, 8, 5);
    await mark(boss.db, boss.project, 2, 1);
    await ana.sync.sync(ana.project);
    await boss.sync.sync(boss.project);
    await ana.sync.sync(ana.project);
    expect((await only(ana.db)).count, 8);
    expect((await only(boss.db)).count, 8);
  });

  test('lo marcado mientras sube no se pierde', () async {
    final ana = await device('Ana', 'best_boy');
    await mark(ana.db, ana.project, 1, 1);
    ana.session.duringPush = () async {
      ana.session.duringPush = null;
      await mark(ana.db, ana.project, 2, 2);
    };
    await ana.sync.sync(ana.project);
    expect((await only(ana.db)).count, 2);
    expect((await only(ana.db)).pending, isTrue);
    await ana.sync.sync(ana.project);
    expect(cloud.marks.values.single['count'], 2);
    expect((await only(ana.db)).pending, isFalse);
  });

  test('quien ya no puede marcar ve lo de la nube', () async {
    final boss = await device('Leo', null);
    await mark(boss.db, boss.project, 4, 1);
    await boss.sync.sync(boss.project);
    final ana = await device('Ana', 'best_boy');
    ana.session.forbidden = true;
    await mark(ana.db, ana.project, 7, 9);
    await ana.sync.sync(ana.project);
    expect((await only(ana.db)).count, 4);
  });

  test(
    'en pausa lo marcado espera, se ve lo de los demás y luego sube',
    () async {
      final boss = await device('Leo', null);
      await boss.db.setMaterialMark(
        projectId: boss.project,
        dayUid: 'd1',
        itemKey: 'luz:hmi',
        itemName: 'HMI',
        step: MaterialStep.loaded,
        count: 3,
        now: t,
      );
      await boss.sync.sync(boss.project);
      final ana = await device('Ana', 'best_boy');
      await mark(ana.db, ana.project, 7, 9);
      ana.session.paused = true;
      expect(await ana.sync.sync(ana.project), isTrue);
      final here = await ana.db.select(ana.db.materialMarks).get();
      expect(
        {for (final m in here) m.itemKey: (m.count, m.pending)},
        {'luz:astera': (7, true), 'luz:hmi': (3, false)},
      );
      ana.session.paused = false;
      await ana.sync.sync(ana.project);
      expect(cloud.marks['d1|luz:astera|loaded']?['count'], 7);
    },
  );

  test('un problema avisa una vez, con su foto, y se resuelve', () async {
    final ana = await device('Ana', 'best_boy');
    final boss = await device('Leo', null);
    final alerts = <MaterialAlert>[];
    boss.sync.alerts.listen(alerts.add);

    await ana.db.addMaterialIssue(
      projectId: ana.project,
      dayUid: 'd1',
      itemKey: 'luz:astera',
      itemName: 'Astera',
      note: 'Un tubo no enciende',
      photoPath: '/tmp/no-hace-falta.jpg',
      now: t,
    );
    await ana.sync.sync(ana.project);
    final mine = await ana.db.select(ana.db.materialIssues).getSingle();
    expect(mine.photoUrl, startsWith('https://res.cloudinary.com/'));
    expect(mine.pending, isFalse);

    await boss.sync.sync(boss.project);
    await boss.sync.sync(boss.project);
    await pumpEventQueue();
    expect(alerts, hasLength(1));
    expect(alerts.single.by, 'Ana');

    final there = await boss.db.select(boss.db.materialIssues).getSingle();
    expect(there.photoUrl, mine.photoUrl);
    await boss.db.setMaterialIssueResolved(
      there,
      resolved: true,
      now: t.add(const Duration(minutes: 5)),
    );
    await boss.sync.sync(boss.project);
    await ana.sync.sync(ana.project);
    expect(
      (await ana.db.select(ana.db.materialIssues).getSingle()).resolvedAt,
      isNotNull,
    );
  });

  test('bajar el proyecto no borra lo marcado; borrarlo, sí', () async {
    final ana = await device('Ana', 'best_boy');
    await ana.db.insertScene(
      ScenesCompanion.insert(
        projectId: ana.project,
        number: 1,
        name: 'Feria',
        locationCanonical: 'EXT. FERIA - NOCHE',
        locationPureName: 'FERIA',
      ),
    );
    await mark(ana.db, ana.project, 3, 1);
    final bundle = await ProjectContentBundle.export(ana.db, ana.project);
    await ProjectContentBundle.importBundle(ana.db, ana.project, bundle);
    expect((await only(ana.db)).count, 3);
    await ana.db.deleteProjectFully(ana.project);
    expect(await ana.db.select(ana.db.materialMarks).get(), isEmpty);
  });

  test('marcan el dueño y el equipo de luz', () {
    for (final code in [
      null,
      'gaffer',
      'gaffer+view',
      'best_boy',
      'electrician',
    ]) {
      expect(ProjectRole.canMarkMaterial(code), isTrue, reason: '$code');
    }
    for (final code in ['viewer', 'director', 'first_ac', 'dp', 'raro']) {
      expect(ProjectRole.canMarkMaterial(code), isFalse, reason: code);
    }
  });

  const lines = [
    CrewMaterialLine(key: 'luz:1200', name: 'Aputure 1200d', quantity: 2),
    CrewMaterialLine(
      key: 'luz:astera',
      name: 'Astera Titan Tube',
      quantity: 8,
      detail: 'Caseta 8 · Calle 4',
      stockWarning: 'Falta alguno por reservar',
    ),
    CrewMaterialLine(
      key: 'lista:c',
      name: 'Distribución 63 A',
      quantity: 1,
      fromList: true,
    ),
  ];

  Future<void> show(
    WidgetTester tester,
    AppDatabase db,
    int project, {
    required bool canMark,
    double width = 390,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          materialMarksSyncProvider.overrideWithValue(
            MaterialMarksSync(db, null),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                MaterialMarksView(
                  projectId: project,
                  dayUid: 'd1',
                  lines: lines,
                  canMark: canMark,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('se marca por unidades, se avisa y se resuelve', (tester) async {
    await tester.runAsync(loadSnapshotFonts);
    final d = (await tester.runAsync(() => device('Ana', 'best_boy')))!;
    await show(tester, d.db, d.project, canMark: true);

    await tester.tap(find.byTooltip('Todos: Astera Titan Tube'));
    await settle(tester);
    await tester.tap(find.byTooltip('Quitar uno: Astera Titan Tube'));
    await settle(tester);
    expect(find.text('7 / 8'), findsOneWidget);
    expect(find.text('7 de 11 · cargado'), findsOneWidget);
    expect(find.textContaining('por enviar'), findsOneWidget);

    await tester.tap(find.text('Montado'));
    await settle(tester);
    expect(find.text('0 / 8'), findsOneWidget);
    await tester.tap(find.text('Cargado'));
    await settle(tester);

    await tester.tap(find.text('Avisar de un problema').at(1));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Un tubo no enciende');
    await tester.pump();
    await tester.tap(find.text('Avisar'));
    await settle(tester);
    expect(find.textContaining('Un tubo no enciende'), findsOneWidget);
    expect(find.text('7 de 11 · cargado · 1 problema'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await saveSnapshot(tester, 'material_best_boy');

    await tester.tap(find.text('Resuelto'));
    await settle(tester);
    expect(find.textContaining('Un tubo no enciende'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('quien no marca solo ve cómo va', (tester) async {
    final d = (await tester.runAsync(() => device('Eva', 'viewer')))!;
    await tester.runAsync(() => mark(d.db, d.project, 6, 1));
    await show(tester, d.db, d.project, canMark: false, width: 320);
    expect(find.text('6 / 8'), findsOneWidget);
    expect(find.text('Avisar de un problema'), findsNothing);
    expect(find.byIcon(Icons.add), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
