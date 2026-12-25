import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:iris_dp/core/access/app_invite.dart';
import 'package:iris_dp/core/cloud/cloud_providers.dart';
import 'package:iris_dp/core/cloud/project_role.dart';
import 'package:iris_dp/core/sync/project_sync_service.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/auth/project_team_rows.dart';
import 'package:iris_dp/features/auth/project_team_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Lo que se manda a la nube.
typedef _Call = ({String method, String path, Map<String, dynamic> body});

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late List<_Call> calls;
  late bool has023;
  setUp(() {
    calls = [];
    has023 = true;
  });

  final client = SupabaseClient(
    'http://127.0.0.1:9',
    'clave',
    httpClient: MockClient((request) async {
      http.Response reply(Object? body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
        request: request,
      );
      final path = request.url.path.split('/').last;
      if (request.method == 'GET') {
        return reply([
          if (path == 'project_members')
            {
              'user_id': 'u-ana',
              'role': 'best_boy',
              'can_edit': false,
              'profiles': {'display_name': 'Ana'},
            },
        ]);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      calls.add((method: request.method, path: path, body: body));
      if (!has023 && body.containsKey('access')) {
        return reply({'code': 'PGRST204', 'message': 'access'}, 400);
      }
      if (path == 'iris_create_invite') {
        return reply({
          'id': 'i-${calls.length}',
          'code': 'K7M2QX9P4C',
          'grants_access': true,
          'expires_at': '2099-01-01T00:00:00Z',
        });
      }
      return reply([]);
    }),
  );

  Future<void> open(WidgetTester tester, {double width = 900}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [supabaseClientProvider.overrideWithValue(client)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: ProjectTeamSheet(projectCloudId: 'p', projectName: 'Corto'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [390.0, 900.0]) {
    testWidgets('varias personas con un permiso cambiado (a $width)', (
      tester,
    ) async {
      await open(tester, width: width);
      // Sin puesto no se invita a nadie.
      await tester.tap(find.text('Crear enlace'));
      await tester.pump();
      expect(calls, isEmpty);

      await tester.tap(find.byKey(const ValueKey('role-best_boy')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Solo ve la luz'), findsOneWidget);
      await tester.tap(find.text('Puede editar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cambiado a mano'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField),
        'leo@x.es, Eva@x.es; leo@x.es',
      );
      await tester.pump();
      await tester.tap(find.text('Invitar a 2 personas'));
      await tester.pumpAndSettle();
      expect(calls.map((c) => c.body['p_email']), ['leo@x.es', 'eva@x.es']);
      for (final c in calls) {
        expect(c.body['p_role'], 'best_boy');
        expect(c.body['p_access'], 'edit');
      }
    });
  }

  testWidgets('lo habitual del puesto no manda permiso aparte', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('role-gaffer')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'a@x.es b@x.es');
    await tester.pump();
    await tester.tap(find.text('Invitar a 2 personas'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    // Así sigue valiendo en una nube sin la 023.
    expect(calls.first.body.containsKey('p_access'), isFalse);
  });

  Future<void> letAnaEdit(WidgetTester tester) async {
    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puede editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
  }

  testWidgets('dejar editar al best boy sin cambiarle el puesto', (
    tester,
  ) async {
    await open(tester);
    await letAnaEdit(tester);
    expect(calls.single.method, 'PATCH');
    expect(calls.single.path, 'project_members');
    expect(calls.single.body, {'access': 'edit'});
  });

  testWidgets('sin la 023 lo dice', (tester) async {
    has023 = false;
    await open(tester);
    await letAnaEdit(tester);
    expect(find.textContaining('migración 023'), findsOneWidget);
  });

  test('en qué punto está cada uno', () {
    final now = DateTime(2027, 1, 10, 12);
    String status(DateTime? seen, {bool tracks = true}) => teamEntryStatus(
      ProjectTeamEntry(
        role: ProjectRole.gaffer,
        userId: 'u',
        lastSeenAt: seen,
        tracksSeen: tracks,
      ),
      now: now,
    );
    expect(status(null), contains('aún sin conectarse'));
    expect(status(null, tracks: false), 'En el equipo');
    expect(
      status(now.subtract(const Duration(minutes: 3))),
      contains('reciente'),
    );
    expect(
      status(now.subtract(const Duration(hours: 5))),
      contains('hace 5 h'),
    );
    expect(status(now.subtract(const Duration(days: 1))), contains('1 día'));
    expect(
      teamEntryStatus(
        const ProjectTeamEntry(role: ProjectRole.gaffer, email: 'a@x.es'),
        invite: AppInvite(
          id: 'i',
          code: 'K7M2QX9P4C',
          grantsAccess: true,
          maxUses: 1,
          uses: 0,
          expiresAt: now.add(const Duration(days: 27, hours: 1)),
        ),
        now: now,
      ),
      contains('caduca en 28 días'),
    );
  });
}
