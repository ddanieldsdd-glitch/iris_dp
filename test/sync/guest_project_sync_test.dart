import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iris_dp/core/access/shared_edit_pause.dart';
import 'package:iris_dp/core/cloud/project_role.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/sync/content_sync_base_store.dart';
import 'package:iris_dp/core/sync/project_content_bundle.dart';
import 'package:iris_dp/core/sync/project_content_sync_service.dart';
import 'package:iris_dp/core/sync/project_sync_service.dart';
import 'package:iris_dp/core/sync/sync_plan.dart';
import 'package:iris_dp/core/sync/sync_plan_applier.dart';
import 'package:iris_dp/core/sync/sync_plan_builder.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _shared = '11111111-1111-4111-8111-111111111111';
const _ws = '22222222-2222-4222-8222-222222222222';
const _dpWs = '33333333-3333-4333-8333-333333333333';

ScenesCompanion _scene(int projectId, int number) => ScenesCompanion.insert(
  projectId: projectId,
  number: number,
  name: 'Bar',
  locationCanonical: 'BAR',
  locationPureName: 'BAR',
);

/// Lo que ve en la nube una cuenta invitada (`gaffer` de otro espacio).
void main() {
  late AppDatabase db;
  late List<http.Request> requests;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    requests = [];
  });
  tearDown(() {
    SharedEditPause.active.value = false;
    return db.close();
  });

  Map<String, dynamic> row({String workspace = _dpWs, String name = 'Kiosco'}) {
    return {
      'id': _shared,
      'workspace_id': workspace,
      'name': name,
      'status': 'preproduction',
      'icon_code': 0xe3f4,
      'sort_order': 0,
      'updated_at': '2026-12-20T10:00:00.000Z',
    };
  }

  SupabaseClient client({
    required String role,
    Map<String, dynamic>? project,
    Map<String, dynamic>? snapshot,
    int memberStatus = 200,
    bool? canEdit,
  }) => SupabaseClient(
    'http://127.0.0.1:9',
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSJ9.test',
    httpClient: MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      Object body = const [];
      var status = 200;
      if (path.endsWith('/project_members')) {
        status = memberStatus;
        body = [
          {'project_id': _shared, 'role': role, 'can_edit': ?canEdit},
        ];
      } else if (path.endsWith('/cloud_projects')) {
        // La nube solo devuelve lo que se pide.
        final asked = request.url.queryParameters['or'] ?? '';
        final p = project ?? row();
        body = [
          if (asked.contains(_shared) || asked.contains('${p['workspace_id']}'))
            p,
        ];
      } else if (path.endsWith('/cloud_project_snapshots')) {
        final single = request.headers['Accept']?.contains('object') ?? false;
        body = snapshot == null
            ? const []
            : single
            ? snapshot
            : [snapshot];
      }
      return http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }),
  );

  Future<int> localProject(String role) => db
      .into(db.projects)
      .insert(
        ProjectsCompanion.insert(
          name: 'Kiosco',
          cloudId: const Value(_shared),
          memberRole: Value(role),
          syncUpdatedAt: Value(DateTime.utc(2026, 12, 20, 10)),
        ),
      );

  test('el proyecto compartido llega, ya con su papel', () async {
    final c = client(role: 'best_boy');
    final plan = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
    expect(plan.items.single.action, SyncPlanAction.importFromCloud);

    await SyncPlanApplier(db, c).apply(plan, _ws);
    final p = (await db.select(db.projects).get()).single;
    expect(p.name, 'Kiosco');
    expect(p.memberRole, 'best_boy');
    expect(p.myRole, 'gaffer');
  });

  test('un best boy al que dejan editar, edita; y al revés', () async {
    final id = await localProject('best_boy');
    Future<String?> after(String role, bool canEdit) async {
      await SyncPlanBuilder(
        db,
        client(role: role, canEdit: canEdit),
      ).build(_ws, userId: 'yo');
      return (await db.getProject(id))!.memberRole;
    }

    expect(ProjectRole.isReadOnly(await after('best_boy', true)), isFalse);
    expect(ProjectRole.isReadOnly(await after('gaffer', false)), isTrue);
    expect(await after('gaffer', true), 'gaffer');
  });

  test('una cuenta de dirección, sin espacio propio, también lo recibe', () {
    expect(
      SyncPlanBuilder.projectsFilter('director', [_shared]),
      'id.in.($_shared)',
    );
    expect(SyncPlanBuilder.projectsFilter('director', const []), isNull);
    expect(
      SyncPlanBuilder.projectsFilter(_ws, const []),
      'workspace_id.eq.$_ws',
    );
  });

  test('si no se sabe qué hay compartido, no se da nada por borrado', () async {
    await localProject('best_boy');
    final c = client(role: 'best_boy', memberStatus: 500);
    await expectLater(
      SyncPlanBuilder(db, c).build(_ws, userId: 'yo'),
      throwsA(isA<PostgrestException>()),
    );
  });

  test('el dueño nunca queda en solo consulta en lo suyo', () async {
    await localProject('viewer');
    final c = client(
      role: 'viewer',
      project: row(workspace: _ws),
    );
    await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
    expect((await db.select(db.projects).get()).single.memberRole, isNull);
  });

  group('salir del proyecto', () {
    SupabaseClient cloud({required bool lets, bool offline = false}) {
      var member = true;
      return SupabaseClient(
        'http://127.0.0.1:9',
        'clave',
        httpClient: MockClient((request) async {
          requests.add(request);
          if (offline) throw http.ClientException('sin red');
          expect(request.url.path, endsWith('/project_members'));
          if (request.method == 'DELETE') {
            expect(request.url.queryParameters['project_id'], 'eq.$_shared');
            expect(request.url.queryParameters['user_id'], 'eq.yo');
            if (lets) member = false;
          }
          return http.Response(
            jsonEncode([
              if (member) {'project_id': _shared, 'role': 'gaffer'},
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
    }

    Future<Project> mine(String? role) async {
      final id = await localProject('gaffer');
      if (role == null) await db.setProjectMemberRole(id, null);
      return (await db.select(db.projects).get()).single;
    }

    test('quita mi sitio y la copia de aquí, no el proyecto', () async {
      final p = await mine('gaffer');
      await ProjectSyncService(
        db,
        cloud(lets: true),
      ).leaveProject(p, userId: 'yo');
      expect(await db.select(db.projects).get(), isEmpty);
      expect(requests.where((r) => r.method == 'DELETE'), hasLength(1));
    });

    test('si la nube no deja, o no hay red, aquí no se borra nada', () async {
      final p = await mine('gaffer');
      for (final c in [cloud(lets: false), cloud(lets: true, offline: true)]) {
        await expectLater(
          ProjectSyncService(db, c).leaveProject(p, userId: 'yo'),
          throwsA(anything),
        );
      }
      expect(await db.select(db.projects).get(), hasLength(1));
    });

    test('ni se elimina lo ajeno ni se sale de lo propio', () async {
      final guest = await mine('gaffer');
      final service = ProjectSyncService(db, cloud(lets: true));
      await expectLater(service.deleteProject(guest), throwsStateError);
      await db.setProjectMemberRole(guest.id, null);
      final own = (await db.select(db.projects).get()).single;
      await expectLater(
        service.leaveProject(own, userId: 'yo'),
        throwsStateError,
      );
      expect(requests, isEmpty);
    });
  });

  group('lo cambiado aquí', () {
    /// Un proyecto igual que en la nube al que luego se añade una escena.
    Future<(int, SupabaseClient)> edited(String role) async {
      final id = await localProject(role);
      await db.into(db.scenes).insert(_scene(id, 1));
      final bundle = await ProjectContentBundle.export(db, id);
      final hash = ProjectContentBundle.hashBundle(bundle);
      await ContentSyncBaseStore.save(
        db,
        id,
        ContentSyncBase(localHash: hash, cloudHash: hash),
      );
      await db.into(db.scenes).insert(_scene(id, 99));
      return (
        id,
        client(
          role: role,
          snapshot: {
            'project_id': _shared,
            'content_hash': hash,
            'content': bundle,
            'scene_count': 1,
            'shot_count': 0,
          },
        ),
      );
    }

    test('el gaffer lo sube', () async {
      final (_, c) = await edited('gaffer');
      final plan = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
      expect(plan.items.single.action, SyncPlanAction.pushContentLocal);
    });

    test('el best boy vuelve a la versión de la nube, sin bucle', () async {
      final (id, c) = await edited('best_boy');
      final plan = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
      expect(plan.items.single.action, SyncPlanAction.pullContentCloud);
      await SyncPlanApplier(db, c).apply(plan, _ws);
      final scenes = await (db.select(
        db.scenes,
      )..where((s) => s.projectId.equals(id))).get();
      expect(scenes.map((s) => s.number), [1]);

      final again = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
      expect(again.items, isEmpty);
    });

    test(
      'en pausa, lo del gaffer ni sube ni se pierde; al abrir, sube',
      () async {
        final (id, c) = await edited('gaffer');
        final warned = <Project>[];
        db.readOnlyEdits.listen(warned.add);
        SharedEditPause.active.value = true;
        await db.touchProjectContent(id);
        await pumpEventQueue();
        expect(warned, hasLength(1));

        final plan = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
        expect(plan.items, isEmpty);
        await CloudSyncQueueService(db, c).processPending();
        expect(requests.where((r) => r.method != 'GET'), isEmpty);
        expect(
          (await db.select(db.cloudSyncQueue).get()).single.processed,
          isFalse,
        );
        expect(await db.select(db.scenes).get(), hasLength(2));

        SharedEditPause.active.value = false;
        final after = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
        expect(after.items.single.action, SyncPlanAction.pushContentLocal);
      },
    );

    test('en pausa sigue bajando lo nuevo del equipo', () async {
      final id = await localProject('gaffer');
      await db.into(db.scenes).insert(_scene(id, 1));
      final before = await ProjectContentBundle.export(db, id);
      final was = ProjectContentBundle.hashBundle(before);
      await db.into(db.scenes).insert(_scene(id, 2));
      final next = await ProjectContentBundle.export(db, id);
      await (db.delete(db.scenes)..where((s) => s.number.equals(2))).go();
      await ContentSyncBaseStore.save(
        db,
        id,
        ContentSyncBase(localHash: was, cloudHash: was),
      );
      SharedEditPause.active.value = true;
      final c = client(
        role: 'gaffer',
        snapshot: {
          'project_id': _shared,
          'content_hash': ProjectContentBundle.hashBundle(next),
          'content': next,
          'scene_count': 2,
          'shot_count': 0,
        },
      );
      final plan = await SyncPlanBuilder(db, c).build(_ws, userId: 'yo');
      expect(plan.items.single.action, SyncPlanAction.pullContentCloud);
    });

    test('la cola no intenta subir lo del best boy', () async {
      final (id, c) = await edited('best_boy');
      await db.touchProjectContent(id);
      await CloudSyncQueueService(db, c).processPending();
      expect(requests.where((r) => r.method != 'GET'), isEmpty);
      final queue = await db.select(db.cloudSyncQueue).get();
      expect(queue.every((q) => q.processed), isTrue);
    });
  });
}
