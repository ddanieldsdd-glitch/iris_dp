import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/sync/realtime_hub.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Un servidor en vivo de mentira: apunta quién quiere entrar y dónde, y
/// deja pasar o no.
class _LiveServer {
  _LiveServer(this._http);

  final HttpServer _http;
  final joins = <(String topic, Map<String, dynamic> payload)>[];
  bool allow = true;

  String get url => 'http://127.0.0.1:${_http.port}';

  static Future<_LiveServer> start() async {
    final server = _LiveServer(await HttpServer.bind('127.0.0.1', 0));
    server._http.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        if (raw is! String) return;
        final decoded = jsonDecode(raw);
        final list = decoded is List;
        final m = decoded is Map ? decoded : const {};
        final (joinRef, ref, topic, event, payload) = list
            ? (decoded[0], decoded[1], decoded[2], decoded[3], decoded[4])
            : (m['join_ref'], m['ref'], m['topic'], m['event'], m['payload']);
        if (event == 'phx_join') {
          server.joins.add((
            topic as String,
            Map<String, dynamic>.from(payload as Map),
          ));
        }
        final ok = event != 'phx_join' || server.allow;
        final reply = {
          'status': ok ? 'ok' : 'error',
          'response': ok ? <String, dynamic>{} : {'reason': 'Unauthorized'},
        };
        socket.add(
          jsonEncode(
            list
                ? [joinRef, ref, topic, 'phx_reply', reply]
                : {
                    'topic': topic,
                    'event': 'phx_reply',
                    'payload': reply,
                    'ref': ref,
                    'join_ref': joinRef,
                  },
          ),
        );
      });
    });
    return server;
  }

  Future<void> stop() => _http.close(force: true);
}

String _part(Map<String, dynamic> m) =>
    base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: 'no llegó a tiempo');
}

void main() {
  late _LiveServer server;
  late SupabaseClient client;
  late RealtimeHub hub;
  late String token;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = await _LiveServer.start();
    client = SupabaseClient(
      server.url,
      'clave-publica',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    final exp =
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
        1000;
    token =
        '${_part({'alg': 'HS256', 'typ': 'JWT'})}.'
        '${_part({'sub': 'ana', 'exp': exp})}.firma';
    await client.auth.recoverSession(
      jsonEncode({
        'access_token': token,
        'token_type': 'bearer',
        'refresh_token': 'r',
        'expires_in': 3600,
        'expires_at': exp,
        'user': {
          'id': 'ana',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-12-25T10:00:00Z',
        },
      }),
    );
    hub = RealtimeHub(client);
  });

  tearDown(() async {
    await hub.dispose();
    await client.dispose();
    await server.stop();
  });

  test('entra en canales privados y con la sesión de la persona', () async {
    await hub.connect('espacio');
    await hub.joinProjects({'peli': 'best boy'});
    await _until(() => server.joins.length >= 2);

    expect(
      {for (final (topic, _) in server.joins) topic},
      {'realtime:iris-ws-espacio', 'realtime:iris-proj-peli'},
    );
    for (final (topic, payload) in server.joins) {
      expect((payload['config'] as Map)['private'], isTrue, reason: topic);
      expect(payload['access_token'], token, reason: topic);
    }
    expect(hub.isLive, isTrue);
  });

  test(
    'si la nube no deja entrar, no se da por conectado y reintenta',
    () async {
      server.allow = false;
      await hub.connect('espacio');
      await _until(() => server.joins.isNotEmpty && !hub.isLive);
      // Avisar sin estar dentro no rompe nada.
      await hub.announceMaterial('peli');

      server.allow = true;
      final before = server.joins.length;
      await hub.connect('espacio');
      await _until(() => server.joins.length > before && hub.isLive);
      // Nunca vuelve a un canal abierto.
      expect(
        server.joins.every((j) => (j.$2['config'] as Map)['private'] == true),
        isTrue,
      );
    },
  );
}
