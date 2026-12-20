import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/templates/user_settings_sync_service.dart';
import 'package:iris_dp/core/templates/user_template_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// La fila de `user_settings`, con la hora puesta por el servidor.
class _Cloud {
  Map<String, dynamic>? row;
  int writes = 0;
  int _clock = 0;

  /// Otro aparato escribe justo antes de la siguiente escritura.
  void Function()? beforeWrite;

  void store(Map<String, dynamic> values) {
    _clock++;
    row = {
      ...?row,
      ...values,
      // Siempre después de la hora del aparato, como pasa de verdad.
      'updated_at': DateTime.now()
          .toUtc()
          .add(Duration(seconds: 5 + _clock))
          .toIso8601String(),
    };
  }

  List<String> get names =>
      [for (final t in row!['templates_json'] as List) t['name'] as String]
        ..sort();

  Future<SupabaseClient> signIn() async {
    final client = SupabaseClient(
      'http://127.0.0.1:9',
      'clave',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((r) async {
        http.Response ok(Object? body) => http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        );
        if (r.url.path.contains('/auth/')) return ok(_session());
        if (r.method == 'GET') return ok([?row]);
        beforeWrite?.call();
        beforeWrite = null;
        if (r.method == 'PATCH' &&
            r.url.queryParameters['updated_at'] != 'eq.${row!['updated_at']}') {
          return ok([]);
        }
        writes++;
        store(jsonDecode(r.body) as Map<String, dynamic>);
        return ok([row]);
      }),
    );
    await client.auth.signInWithPassword(email: 'a@b.test', password: 'x');
    return client;
  }

  static Map<String, dynamic> _session() {
    final exp =
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
        1000;
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'sub': 'yo', 'exp': exp})))
        .replaceAll('=', '');
    return {
      'access_token': 'e30.$payload.x',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'r',
      'user': {
        'id': 'yo',
        'aud': 'a',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    };
  }
}

/// Un aparato: su base y sus preferencias (globales en la prueba).
class _Device {
  _Device(this.client, [AppDatabase? db])
    : db = db ?? AppDatabase.forTesting(NativeDatabase.memory());

  final SupabaseClient client;
  final AppDatabase db;
  Map<String, Object> prefs = {};

  Future<void> put(String id, {String payload = '{}', int at = 0}) => db
      .into(db.userTemplates)
      .insertOnConflictUpdate(
        UserTemplatesCompanion.insert(
          id: id,
          type: 'shoot_document',
          name: id,
          payloadJson: payload,
          updatedAt: Value(DateTime.utc(2026, 12, 20, 10, at)),
        ),
      );

  Future<void> remove(String id) =>
      (db.delete(db.userTemplates)..where((t) => t.id.equals(id))).go();

  Future<Map<String, String>> all() async => {
    for (final t in await db.select(db.userTemplates).get())
      t.id: t.payloadJson,
  };

  Future<T> run<T>(Future<T> Function() body) async {
    SharedPreferences.setMockInitialValues(prefs);
    final result = await body();
    final p = await SharedPreferences.getInstance();
    prefs = {for (final k in p.getKeys()) k: p.get(k)!};
    return result;
  }

  Future<({bool pulled, bool pushed})> sync() =>
      run(() => UserSettingsSyncService.sync(db: db, client: client));
}

void main() {
  late _Cloud cloud;
  late _Device mac;
  late _Device ipad;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cloud = _Cloud();
    final client = await cloud.signIn();
    mac = _Device(client);
    ipad = _Device(client);
  });
  tearDown(() async {
    await mac.db.close();
    await ipad.db.close();
  });

  Future<void> everyone() async {
    await mac.sync();
    await ipad.sync();
    await mac.sync();
  }

  test('una plantilla creada tras sincronizar sobrevive a la siguiente y llega '
      'al otro aparato', () async {
    await mac.put('a');
    await everyone();
    await mac.put('b');
    await everyone();
    expect((await mac.all()).keys, unorderedEquals(['a', 'b']));
    expect((await ipad.all()).keys, unorderedEquals(['a', 'b']));
    expect(cloud.names, ['a', 'b']);
  });

  test('cambiar una plantilla no se deshace', () async {
    await mac.put('a');
    await everyone();
    await mac.put('a', payload: '{"v":2}', at: 1);
    await everyone();
    expect(await mac.all(), {'a': '{"v":2}'});
    expect(await ipad.all(), {'a': '{"v":2}'});
  });

  test('una creada en cada aparato: se quedan las dos', () async {
    await mac.put('a');
    await ipad.put('b');
    await everyone();
    expect((await mac.all()).keys, unorderedEquals(['a', 'b']));
    expect((await ipad.all()).keys, unorderedEquals(['a', 'b']));
  });

  test('borrarla en uno la borra en el otro y no vuelve', () async {
    await mac.put('a');
    await mac.put('b');
    await everyone();
    await ipad.remove('a');
    await ipad.sync();
    await everyone();
    expect((await mac.all()).keys, ['b']);
    expect((await ipad.all()).keys, ['b']);
    expect(cloud.names, ['b']);
  });

  test('cambiada en los dos, gana la más reciente; borrada en uno y cambiada '
      'en otro, se queda', () async {
    await mac.put('a');
    await mac.put('b');
    await everyone();
    await mac.put('a', payload: '{"mac":1}', at: 2);
    await ipad.put('a', payload: '{"ipad":1}', at: 1);
    await mac.remove('b');
    await ipad.put('b', payload: '{"ipad":1}', at: 1);
    await everyone();
    await ipad.sync();
    expect(await mac.all(), {'a': '{"mac":1}', 'b': '{"ipad":1}'});
    expect(await ipad.all(), await mac.all());
  });

  test('restaurar una copia antigua no borra lo de después', () async {
    await mac.put('a');
    await everyone();
    final file = '${Directory.systemTemp.createTempSync('iris').path}/copia.db';
    addTearDown(() => File(file).parent.deleteSync(recursive: true));
    await mac.db.customStatement('VACUUM INTO ?', [file]);
    await mac.put('b');
    await mac.put('a', payload: '{"v":2}', at: 1);
    await everyone();
    final restored = _Device(
      mac.client,
      AppDatabase.forTesting(NativeDatabase(File(file))),
    )..prefs = mac.prefs;
    addTearDown(restored.db.close);
    await restored.sync();
    expect(await restored.all(), {'a': '{"v":2}', 'b': '{}'});
    expect(cloud.names, ['a', 'b']);
  });

  test(
    'una base vacía con las preferencias de antes no borra la nube',
    () async {
      await mac.put('a');
      await everyone();
      final fresh = _Device(
        mac.client,
        AppDatabase.forTesting(NativeDatabase.memory()),
      )..prefs = mac.prefs;
      addTearDown(fresh.db.close);
      await fresh.sync();
      expect((await fresh.all()).keys, ['a']);
      expect(cloud.names, ['a']);
    },
  );

  test('sin cambios no escribe en la nube', () async {
    await mac.put('a');
    await everyone();
    final writes = cloud.writes;
    expect(await mac.sync(), (pulled: false, pushed: false));
    expect(await ipad.sync(), (pulled: false, pushed: false));
    expect(cloud.writes, writes);
  });

  test('si otro aparato escribe a la vez, no se pierde nada', () async {
    await mac.put('a');
    await everyone();
    await mac.put('b');
    final other = {
      'id': 'c',
      'type': 'shoot_document',
      'name': 'c',
      'payloadJson': '{}',
      'updatedAt': '2026-12-20T10:00:00Z',
    };
    cloud.beforeWrite = () => cloud.store({
      'templates_json': [...cloud.row!['templates_json'] as List, other],
    });
    expect((await mac.sync()).pushed, isFalse);
    await everyone();
    expect(cloud.names, ['a', 'b', 'c']);
    expect((await mac.all()).keys, unorderedEquals(['a', 'b', 'c']));
  });

  test('una preferencia cambiada aquí viaja y no se deshace', () async {
    await everyone();
    await mac.run(() async {
      final p = await UserTemplatePreferences.load();
      p.defaultShootDocTemplateId = 'a';
      await p.save();
    });
    await everyone();
    for (final device in [mac, ipad]) {
      final p = await device.run(UserTemplatePreferences.load);
      expect(p.defaultShootDocTemplateId, 'a');
    }
  });

  group('plantilla de cada proyecto', () {
    Future<int> project(_Device device, String? cloudId) =>
        device.db.insertProject(
          ProjectsCompanion.insert(name: 'p', cloudId: Value(cloudId)),
        );
    Future<void> assign(_Device device, int id, String template) =>
        device.run(() async {
          final p = await UserTemplatePreferences.load();
          p.projectBibleTemplateIds[id] = template;
          p.projectShootDocTemplateIds[id] = template;
          await p.save();
        });
    Future<Map<int, String>> assigned(_Device device) async {
      final p = await device.run(UserTemplatePreferences.load);
      expect(p.projectShootDocTemplateIds, p.projectBibleTemplateIds);
      return p.projectBibleTemplateIds;
    }

    test('llega al mismo proyecto aunque tenga otro número', () async {
      // En el Mac «caseta» es el 1 y en el iPad, el 2.
      final onMac = await project(mac, 'caseta');
      final other = await project(ipad, 'bosque');
      final onIpad = await project(ipad, 'caseta');
      expect(onMac, other);
      await assign(mac, onMac, 'a');
      await everyone();
      expect(await assigned(mac), {onMac: 'a'});
      expect(await assigned(ipad), {onIpad: 'a'});

      await assign(ipad, onIpad, 'b');
      await ipad.sync();
      await everyone();
      expect(await assigned(mac), {onMac: 'b'});
      expect(await assigned(ipad), {onIpad: 'b'});
      final writes = cloud.writes;
      await everyone();
      expect(cloud.writes, writes);
    });

    test('un proyecto que aún no estaba la recibe al bajarlo', () async {
      await assign(mac, await project(mac, 'caseta'), 'a');
      await everyone();
      expect(await assigned(ipad), isEmpty);
      final id = await project(ipad, 'caseta');
      await ipad.sync();
      expect(await assigned(ipad), {id: 'a'});
    });

    test('lo que viajaba con el número local no se aplica', () async {
      cloud.store({
        'templates_json': <Object>[],
        'preferences_json': {
          'projectBibleTemplateIds': {'1': 'ajena'},
          'projectShootDocTemplateIds': {'1': 'ajena'},
        },
      });
      await project(ipad, 'bosque');
      await ipad.sync();
      expect(await assigned(ipad), isEmpty);
    });

    test('la de un proyecto sin nube se queda en su aparato', () async {
      final id = await project(mac, null);
      await assign(mac, id, 'a');
      await project(ipad, 'bosque');
      await everyone();
      expect(await assigned(mac), {id: 'a'});
      expect(await assigned(ipad), isEmpty);
    });
  });

  test('conserva tu papel en los proyectos, que va en la misma fila', () async {
    cloud.store({
      'templates_json': <Object>[],
      'preferences_json': {
        'projectMyRoles': {'caseta': 'gaffer'},
      },
    });
    await mac.put('a');
    await mac.sync();
    expect((cloud.row!['preferences_json'] as Map)['projectMyRoles'], {
      'caseta': 'gaffer',
    });
  });
}
