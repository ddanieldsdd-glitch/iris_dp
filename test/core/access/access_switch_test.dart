import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iris_dp/core/access/access_blocked_screen.dart';
import 'package:iris_dp/core/access/access_switch.dart';
import 'package:iris_dp/core/access/admin_guests_section.dart';
import 'package:iris_dp/core/access/admin_service.dart';
import 'package:iris_dp/core/access/app_access.dart';
import 'package:iris_dp/core/access/app_access_service.dart';
import 'package:iris_dp/core/access/shared_edit_pause.dart';
import 'package:iris_dp/core/access/view_only_banner.dart';
import 'package:iris_dp/core/cloud/cloud_providers.dart';
import 'package:iris_dp/core/sync/realtime_hub.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/snapshot.dart';

/// La nube del administrador, con una cuenta que obedece al interruptor.
class _Cloud {
  final sent = <Map<String, dynamic>>[];
  bool has026 = true;
  Map<String, dynamic> ana = {
    'user_id': 'ana',
    'email': 'ana@ejemplo.com',
    'display_name': 'Ana',
    'role': 'guest',
    'status': 'active',
    'project_count': 0,
    'view_only': false,
    'project_roles': ['best_boy'],
    'last_seen_at': DateTime.now().toUtc().toIso8601String(),
    'app_version': '1.20.0',
    'app_platform': 'windows',
  };

  late final client = SupabaseClient(
    'http://127.0.0.1:9',
    'clave',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      http.Response reply(Object? body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      switch (request.url.path.split('/').last) {
        case 'iris_admin_accounts':
          return reply([ana]);
        case 'iris_admin_set_gate':
          if (!has026) {
            return reply({'code': 'PGRST202', 'message': 'no está'}, 404);
          }
          final b = jsonDecode(request.body) as Map<String, dynamic>;
          sent.add(b);
          ana = {
            ...ana,
            'status': b['p_mode'] == 'closed' ? 'suspended' : 'active',
            'view_only': b['p_mode'] == 'view',
            'message': b['p_mode'] == 'open' ? null : b['p_message'],
            'reopen_at': b['p_mode'] == 'open' ? null : b['p_reopen_at'],
          };
          return reply(null);
      }
      return reply([]);
    }),
  );
}

void main() {
  setUpAll(loadSnapshotFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => SharedEditPause.active.value = false);

  void phone(WidgetTester tester) {
    // La letra de las pruebas es mucho más ancha que la real.
    tester.view.physicalSize = snapshotDir == null
        ? const Size(1600, 2800)
        : const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  Widget app(Widget body, {List<Override> overrides = const []}) =>
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          home: RepaintBoundary(child: Scaffold(body: body)),
        ),
      );

  List<Override> admin(_Cloud cloud) => [
    supabaseClientProvider.overrideWithValue(cloud.client),
    realtimeHubProvider.overrideWithValue(null),
  ];

  testWidgets('cerrar con mensaje y hora, y volver a abrir', (tester) async {
    phone(tester);
    final cloud = _Cloud();
    await tester.pumpWidget(
      app(
        const SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: AdminGuestsSection(),
        ),
        overrides: admin(cloud),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('best boy · conexión reciente · Windows · versión 1.20.0'),
      findsOneWidget,
    );
    // Sin cambios no hay nada que aplicar.
    expect(find.text('Aplicar'), findsNothing);

    await tester.tap(find.text('Cerrado'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Mensaje que verá (opcional)'),
      'Estoy cambiando la planta',
    );
    await tester.tap(find.text('Cuando yo lo abra'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mañana a las 7:00').last);
    await tester.pumpAndSettle();
    expect(cloud.sent, isEmpty);
    await saveSnapshot(tester, 'interruptor');
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    final sent = cloud.sent.single;
    expect(sent['p_user'], 'ana');
    expect(sent['p_mode'], 'closed');
    expect(sent['p_message'], 'Estoy cambiando la planta');
    expect(
      DateTime.parse(sent['p_reopen_at'] as String).toLocal(),
      DateTime(now.year, now.month, now.day + 1, 7),
    );
    expect(find.text('Cerrada'), findsOneWidget);
    expect(find.text('Aplicar'), findsNothing);

    await tester.tap(find.text('Abierto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(cloud.sent.last['p_mode'], 'open');
    expect(find.text('Abierta'), findsWidgets);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('sin la 026 lo dice y no da nada por hecho', (tester) async {
    phone(tester);
    final cloud = _Cloud()..has026 = false;
    await tester.pumpWidget(
      app(const AccessSwitchDialog(userId: 'ana'), overrides: admin(cloud)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Consulta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('migración 026'), findsOneWidget);
    expect(find.text('Aplicar'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  test('una cuenta sin aprobar no aparece como abierta', () {
    AdminAccount of(Map<String, dynamic> j) =>
        AdminAccount.fromJson({'user_id': 'x', ...j});
    expect(accessModeOf(of({'status': 'pending'})), isNull);
    expect(accessModeOf(of({'status': 'suspended'})), AccessMode.closed);
    expect(
      accessModeOf(of({'status': 'active', 'view_only': true})),
      AccessMode.view,
    );
    // Una nube sin la 026 no manda los datos nuevos.
    expect(accountSummary(of({'status': 'active'}), now: DateTime.now()), '');
  });

  testWidgets('la persona ve por qué está cerrado y cuándo vuelve', (
    tester,
  ) async {
    phone(tester);
    final now = DateTime.now();
    await tester.pumpWidget(
      app(
        AccessBlockedScreen(
          verdict: AccessVerdict.suspended,
          check: AccessCheck(
            userId: 'ana',
            status: AccessStatus.suspended,
            isAdmin: false,
            checkedAt: now,
            message: 'Estoy cambiando la planta',
            reopenAt: DateTime(now.year, now.month, now.day + 1, 7),
          ),
          checking: false,
          onRetry: () async {},
          onSignIn: () async {},
          onSignOut: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('«Estoy cambiando la planta»'), findsOneWidget);
    expect(find.textContaining('mañana a las 7:00'), findsOneWidget);
    expect(find.textContaining('siguen guardados'), findsOneWidget);
    await saveSnapshot(tester, 'cerrado');
  });

  testWidgets('el aviso de consulta sale y se quita solo', (tester) async {
    await tester.pumpWidget(
      app(
        const ViewOnlyBanner(),
        overrides: [
          accessCheckProvider.overrideWith(
            (ref) => AccessCheck(
              userId: 'ana',
              status: AccessStatus.active,
              isAdmin: false,
              checkedAt: DateTime.now(),
              viewOnly: true,
              message: 'Un momento',
            ),
          ),
        ],
      ),
    );
    expect(find.byType(Text), findsNothing);
    SharedEditPause.active.value = true;
    await tester.pumpAndSettle();
    expect(find.textContaining('«Un momento»'), findsOneWidget);
    SharedEditPause.active.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
  });
}
