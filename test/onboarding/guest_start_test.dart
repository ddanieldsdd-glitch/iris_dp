import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/access/guest_welcome_store.dart';
import 'package:iris_dp/core/cloud/cloud_providers.dart';
import 'package:iris_dp/core/cloud/cloud_runtime_config.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/light_crew/light_crew_screen.dart';
import 'package:iris_dp/features/onboarding/guest_welcome_flow.dart';
import 'package:iris_dp/features/onboarding/initial_tutorial_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Source implements GuestWelcomeSource {
  _Source(this.project);
  final Project project;

  @override
  Future<void> prepare() async {}
  @override
  Future<GuestInvitation?> invitation(List<String> ids) async =>
      (project: project.name, role: project.memberRole, inviter: null);
  @override
  Future<void> download() async {}
  @override
  Future<Project?> localProject(List<String> ids) async => project;
}

/// El arranque de la app: con una invitación recién usada no pasa por el
/// recorrido de quien instala IRIS para sí.
void main() {
  late AppDatabase db;
  late SupabaseClient client;
  late Project project;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'iris_cloud_enabled': true,
      'iris_cloud_url': 'http://127.0.0.1:1',
      'iris_cloud_anon_key': 'clave',
    });
    await CloudRuntimeConfig.load();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final id = await db.insertProject(
      ProjectsCompanion.insert(
        name: 'Corto de prueba',
        cloudId: const Value('nube-1'),
        memberRole: const Value('best_boy'),
      ),
    );
    project = await (db.select(
      db.projects,
    )..where((p) => p.id.equals(id))).getSingle();
    client = SupabaseClient(
      'http://127.0.0.1:1',
      'clave',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    String part(Map<String, dynamic> m) =>
        base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
    final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    await client.auth.recoverSession(
      jsonEncode({
        'access_token':
            '${part({'alg': 'HS256'})}.${part({'sub': 'ana', 'exp': exp})}.f',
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
  });

  tearDown(() async {
    // Sin esperar: con el reloj de las pruebas, el cierre no termina nunca.
    unawaited(db.close());
    unawaited(client.dispose());
    SharedPreferences.setMockInitialValues({});
    await CloudRuntimeConfig.load();
  });

  Widget app() => ProviderScope(
    overrides: [
      databaseProvider.overrideWithValue(db),
      supabaseClientProvider.overrideWithValue(client),
    ],
    child: MaterialApp(
      theme: AppTheme.dark,
      home: InitialTutorialFlow(
        homeContentBuilder: (_) => const Scaffold(body: Text('portada')),
        guestSource: _Source(project),
      ),
    ),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('invitado: sus pantallas y, al acabar, el material', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 2000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await GuestWelcomeStore.add('ana', ['nube-1']);
    await tester.pumpWidget(app());
    await settle(tester);
    expect(find.text('Te han invitado como best boy'), findsOneWidget);

    await tester.tap(find.text('Continuar'));
    await settle(tester);
    await tester.tap(find.text('Ver el material de hoy'));
    await settle(tester);
    final screen = tester.widget<LightCrewScreen>(find.byType(LightCrewScreen));
    expect(screen.projectId, project.id);
    expect(screen.material, isTrue);
    // No vuelve a salir la próxima vez.
    expect(await GuestWelcomeStore.projects('ana'), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('sin invitación, el recorrido de siempre', (tester) async {
    tester.view.physicalSize = const Size(1600, 2000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await settle(tester);
    expect(find.byType(GuestWelcomeFlow), findsNothing);
    expect(find.textContaining('Paso '), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
}
