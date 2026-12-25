import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iris_dp/core/access/update_mode_card.dart';
import 'package:iris_dp/core/cloud/cloud_providers.dart';
import 'package:iris_dp/core/sync/realtime_hub.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/snapshot.dart';

void main() {
  setUpAll(loadSnapshotFonts);

  late Map<String, dynamic> state;
  late Map<String, Map<String, dynamic>> releases;
  late List<Map<String, dynamic>> sent;
  final start = DateTime.utc(2026, 12, 26, 10);

  void publish(String platform, String version, int build, DateTime at) =>
      releases[platform] = {
        'platform': platform,
        'version': version,
        'build_number': build,
        'published_at': at.toIso8601String(),
      };

  setUp(() {
    sent = [];
    releases = {};
    state = {'maintenance': false, 'message': null, 'min_build': 60};
    final before = start.subtract(const Duration(days: 5));
    publish('macos', '1.19.2', 70, before);
    publish('windows', '1.19.2', 70, before);
  });

  late SupabaseClient client;
  setUp(
    () => client = SupabaseClient(
      'http://127.0.0.1:9',
      'clave',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        Object? body;
        switch (request.url.path.split('/').last) {
          case 'app_state':
            body = [state];
          case 'app_releases':
            final p = request.url.queryParameters['platform']!.substring(3);
            body = [?releases[p]];
          case 'iris_admin_set_state':
            final b = jsonDecode(request.body) as Map<String, dynamic>;
            sent.add(b);
            state = {
              'maintenance': b['p_maintenance'],
              'message': b['p_message'],
              'min_build': b['p_min_build'] ?? state['min_build'],
              'updated_at': start.toIso8601String(),
            };
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = snapshotDir == null
        ? const Size(1600, 2000)
        : const Size(780, 1200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseClientProvider.overrideWithValue(client),
          realtimeHubProvider.overrideWithValue(null),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          home: const RepaintBoundary(
            child: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: UpdateModeCard(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> begin(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), 'Volvemos en media hora');
    await tester.tap(find.text('Empezar actualización'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(find.text('Empezar'));
    await tester.pumpAndSettle();
  }

  bool checked(WidgetTester tester) =>
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value!;

  Future<void> close(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('empezar, esperar a los dos sistemas y abrir exigiéndola', (
    tester,
  ) async {
    await open(tester);
    await begin(tester);
    expect(sent.single['p_maintenance'], isTrue);
    expect(sent.single['p_message'], 'Volvemos en media hora');
    expect(find.text('1.19.2'), findsNWidgets(2));
    // La de antes no se exige sola.
    expect(checked(tester), isFalse);

    publish('macos', '1.20.0', 71, start.add(const Duration(minutes: 9)));
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('1.20.0 lista'), findsOneWidget);
    expect(find.text('aún en 1.19.2'), findsOneWidget);
    expect(find.textContaining('Falta la de Windows'), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).onChanged,
      isNull,
    );

    publish('windows', '1.20.0', 71, start.add(const Duration(minutes: 20)));
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('1.20.0 lista'), findsNWidgets(2));
    expect(checked(tester), isTrue);
    await saveSnapshot(tester, 'actualizando');

    await tester.tap(find.text('Terminar y abrir'));
    await tester.pumpAndSettle();
    expect(sent.last, {
      'p_maintenance': false,
      'p_message': null,
      'p_min_build': 71,
    });
    expect(find.text('Empezar actualización'), findsOneWidget);
    await close(tester);
  });

  testWidgets('con Windows sin publicar se abre sin exigir nada', (
    tester,
  ) async {
    await open(tester);
    await begin(tester);
    publish('macos', '1.20.0', 71, start.add(const Duration(minutes: 9)));
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminar y abrir'));
    await tester.pumpAndSettle();
    expect(sent.last['p_maintenance'], isFalse);
    expect(sent.last['p_min_build'], isNull);
    expect(state['min_build'], 60);
    await close(tester);
  });

  testWidgets('se puede desmarcar, y la mínima nunca baja', (tester) async {
    state['min_build'] = 90;
    await open(tester);
    await begin(tester);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(checked(tester), isTrue);
    await tester.tap(find.text('Terminar y abrir'));
    await tester.pumpAndSettle();
    expect(sent.last['p_min_build'], isNull);
    await close(tester);
  });
}
