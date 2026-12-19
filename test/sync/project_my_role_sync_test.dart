import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/sync/project_my_role_sync.dart';
import 'package:iris_dp/core/templates/user_settings_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// La fila de `user_settings` de una cuenta, como la serviría PostgREST.
class _Cloud {
  Map<String, dynamic>? prefs = {'bibleAutoApply': 'ask'};
  int version = 1;
  int writes = 0;
  bool failWrites = false;

  /// Otro aparato escribe justo antes de la siguiente escritura.
  void Function()? beforeWrite;

  String get updatedAt => '2026-12-19T20:00:${'$version'.padLeft(2, '0')}Z';
  Map<String, dynamic> get roles =>
      (prefs?[ProjectMyRoleSync.cloudKey] as Map?)?.cast<String, dynamic>() ??
      {};

  late final client = SupabaseClient(
    'http://127.0.0.1:9',
    'clave',
    httpClient: MockClient((request) async {
      http.Response reply(Object? body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      expect(request.url.path, endsWith('user_settings'));
      expect(request.url.queryParameters['user_id'], 'eq.yo');
      if (request.method == 'PATCH') {
        if (failWrites) return reply({'message': 'caída'}, 500);
        beforeWrite?.call();
        beforeWrite = null;
        if (request.url.queryParameters['updated_at'] != 'eq.$updatedAt') {
          return reply([]);
        }
        prefs =
            (jsonDecode(request.body) as Map)['preferences_json']
                as Map<String, dynamic>;
        writes++;
        version++;
        return reply([
          {'updated_at': updatedAt},
        ]);
      }
      if (prefs == null) return reply([]);
      return reply([
        {
          'updated_at': updatedAt,
          'preferences_json': prefs,
          'roles': prefs![ProjectMyRoleSync.cloudKey],
        },
      ]);
    }),
  );
}

/// Un aparato: su base y sus preferencias, que en la prueba son globales.
class _Device {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  Map<String, Object> _prefs = {};

  Future<int> project(String cloudId, [String? role]) async {
    final id = await db.insertProject(
      ProjectsCompanion.insert(name: cloudId, cloudId: Value(cloudId)),
    );
    if (role != null) await db.setProjectMyRole(id, role);
    return id;
  }

  Future<String?> role(int id) async => (await db.getProject(id))!.myRole;

  Future<bool> sync(_Cloud cloud) async {
    SharedPreferences.setMockInitialValues(_prefs);
    try {
      return await ProjectMyRoleSync.sync(
        db: db,
        client: cloud.client,
        userId: 'yo',
      );
    } finally {
      final p = await SharedPreferences.getInstance();
      _prefs = {for (final k in p.getKeys()) k: p.get(k)!};
    }
  }
}

void main() {
  late _Cloud cloud;
  late _Device mac;
  late _Device ipad;

  setUp(() {
    cloud = _Cloud();
    mac = _Device();
    ipad = _Device();
  });
  tearDown(() async {
    await mac.db.close();
    await ipad.db.close();
  });

  test('un proyecto de gaffer del Mac llega como gaffer al iPad', () async {
    await mac.project('caseta', 'gaffer');
    final id = await ipad.project('caseta');
    final before = (await ipad.db.getProject(id))!.updatedAt;
    await mac.sync(cloud);
    await ipad.sync(cloud);
    expect(await ipad.role(id), 'gaffer');
    expect((await ipad.db.getProject(id))!.updatedAt, before);
    // Los demás ajustes de la cuenta siguen ahí.
    expect(cloud.prefs!['bibleAutoApply'], 'ask');
  });

  test(
    'si el iPad lo baja antes de que suba el papel, llega después',
    () async {
      await mac.project('caseta', 'gaffer');
      final id = await ipad.project('caseta');
      await ipad.sync(cloud);
      expect(await ipad.role(id), isNull);
      expect(cloud.writes, 0);
      await mac.sync(cloud);
      await ipad.sync(cloud);
      expect(await ipad.role(id), 'gaffer');
    },
  );

  test(
    'cambiarlo en un aparato lo cambia en el otro, y sin cambios no escribe',
    () async {
      final a = await mac.project('caseta', 'gaffer');
      final b = await ipad.project('caseta');
      await mac.sync(cloud);
      await ipad.sync(cloud);
      await ipad.db.setProjectMyRole(b, 'first_ac');
      await ipad.sync(cloud);
      await mac.sync(cloud);
      expect(await mac.role(a), 'first_ac');
      final writes = cloud.writes;
      expect(await mac.sync(cloud), isFalse);
      expect(await ipad.sync(cloud), isFalse);
      expect(cloud.writes, writes);
    },
  );

  test(
    'conserva los papeles de proyectos que no están en este aparato',
    () async {
      cloud.prefs![ProjectMyRoleSync.cloudKey] = {'otro': 'dp'};
      await mac.project('caseta', 'gaffer');
      await mac.sync(cloud);
      expect(cloud.roles, {'otro': 'dp', 'caseta': 'gaffer'});
    },
  );

  test('un proyecto vuelto a bajar recupera su papel', () async {
    final id = await mac.project('caseta', 'gaffer');
    await mac.sync(cloud);
    await mac.db.setProjectMyRole(id, null);
    await mac.sync(cloud);
    expect(await mac.role(id), 'gaffer');
  });

  test('si la subida falla, lo cambiado aquí no se pierde', () async {
    final id = await mac.project('caseta', 'gaffer');
    await mac.sync(cloud);
    await mac.db.setProjectMyRole(id, 'dp');
    cloud.failWrites = true;
    await expectLater(mac.sync(cloud), throwsA(isA<PostgrestException>()));
    cloud.failWrites = false;
    await mac.sync(cloud);
    expect(await mac.role(id), 'dp');
    expect(cloud.roles['caseta'], 'dp');
  });

  test('si otro aparato escribe a la vez, no lo pisa y lo repite', () async {
    await mac.project('caseta', 'gaffer');
    cloud.beforeWrite = () {
      cloud.prefs![ProjectMyRoleSync.cloudKey] = {'otro': 'first_ac'};
      cloud.version++;
    };
    await mac.sync(cloud);
    expect(cloud.roles, {'otro': 'first_ac'});
    await mac.sync(cloud);
    expect(cloud.roles, {'otro': 'first_ac', 'caseta': 'gaffer'});
  });

  test('sin la fila de ajustes no la crea a medias', () async {
    cloud.prefs = null;
    final id = await mac.project('caseta', 'gaffer');
    await mac.sync(cloud);
    expect(cloud.writes, 0);
    expect(await mac.role(id), 'gaffer');
    cloud.prefs = {};
    await mac.sync(cloud);
    expect(cloud.roles, {'caseta': 'gaffer'});
  });

  test('escribir el papel no hace volver a bajar las plantillas', () async {
    await mac.project('caseta', 'gaffer');
    // Al día con lo que hay en la nube.
    mac._prefs = {'iris_user_settings_last_sync': cloud.updatedAt};
    await mac.sync(cloud);
    expect(
      await UserSettingsSyncService.lastSyncAt(),
      DateTime.parse(cloud.updatedAt),
    );
    // Con algo de otro aparato por bajar, se sigue bajando.
    await mac.project('otra', 'dp');
    mac._prefs['iris_user_settings_last_sync'] = '2026-12-01T00:00:00Z';
    await mac.sync(cloud);
    expect(
      await UserSettingsSyncService.lastSyncAt(),
      DateTime.parse('2026-12-01T00:00:00Z'),
    );
  });

  test('los proyectos sin nube no suben papel', () async {
    final id = await mac.db.insertProject(
      ProjectsCompanion.insert(name: 'local'),
    );
    await mac.db.setProjectMyRole(id, 'gaffer');
    await mac.sync(cloud);
    expect(cloud.writes, 0);
  });
}
