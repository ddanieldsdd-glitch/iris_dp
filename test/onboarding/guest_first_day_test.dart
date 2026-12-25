import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/access/access_blocked_screen.dart';
import 'package:iris_dp/core/access/app_access.dart';
import 'package:iris_dp/core/access/guest_welcome_store.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/sync/cloud_account_setup.dart';
import 'package:iris_dp/core/sync/sync_engine.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/onboarding/guest_welcome_flow.dart';
import 'package:iris_dp/features/onboarding/invite_entry_form.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/snapshot.dart';

class _Account implements InviteAccount {
  bool confirmEmail = false;
  bool exists = false;
  final calls = <String>[];
  VoidCallback? onEntered;

  @override
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    calls.add('crear $name $email');
    if (exists) throw const InviteAccountExists();
    if (confirmEmail) return false;
    onEntered?.call();
    return true;
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    calls.add('entrar $email');
    onEntered?.call();
  }
}

class _Source implements GuestWelcomeSource {
  _Source({this.role = 'best_boy'});

  final String role;
  final gate = Completer<void>();
  bool arrives = true;
  bool offline = false;
  int downloads = 0;
  bool prepared = false;

  @override
  Future<void> prepare() async => prepared = true;

  @override
  Future<GuestInvitation?> invitation(List<String> ids) async =>
      (project: 'Corto de prueba', role: role, inviter: 'Daniel');

  @override
  Future<void> download() async {
    downloads++;
    if (offline) throw TimeoutException('sin red');
    await gate.future;
  }

  @override
  Future<Project?> localProject(List<String> ids) async => arrives
      ? Project(
          id: 7,
          name: 'Corto de prueba',
          cloudId: ids.first,
          memberRole: role,
          status: 'active',
          iconCode: 0,
          sortOrder: 0,
          createdAt: DateTime(2026, 12, 25),
          updatedAt: DateTime(2026, 12, 25),
        )
      : null;
}

Widget _app(Widget home) => ProviderScope(
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.dark,
    home: RepaintBoundary(child: home),
  ),
);

void main() {
  setUpAll(loadSnapshotFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void phone(WidgetTester tester) {
    // La letra de las pruebas es mucho más ancha que la real: el tamaño de
    // un móvil solo vale para las capturas.
    tester.view.physicalSize = snapshotDir == null
        ? const Size(800 * 2, 1000 * 2)
        : const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  group('código y cuenta', () {
    late _Account account;
    late ValueNotifier<AccessVerdict> verdict;
    late List<String> redeemed;
    String? codeError;

    Widget screen() => _app(
      ValueListenableBuilder(
        valueListenable: verdict,
        builder: (_, v, _) => v == AccessVerdict.open
            ? const Text('dentro')
            : AccessBlockedScreen(
                verdict: v,
                check: null,
                checking: false,
                account: account,
                onRetry: () async {},
                onSignIn: () async {},
                onSignOut: () async =>
                    verdict.value = AccessVerdict.needsSignIn,
                onRedeem: (code) async {
                  redeemed.add(code);
                  if (codeError == null) verdict.value = AccessVerdict.open;
                  return codeError;
                },
              ),
      ),
    );

    setUp(() {
      account = _Account();
      verdict = ValueNotifier(AccessVerdict.needsSignIn);
      // Como la app: al haber sesión, la cuenta nueva pasa a pendiente.
      account.onEntered = () => verdict.value = AccessVerdict.pending;
      redeemed = [];
      codeError = null;
    });

    Future<void> fill(WidgetTester tester) async {
      await tester.enterText(field('Código o enlace'), 'k7m2 qx9p 4c');
      await tester.enterText(field('Tu nombre'), 'Ana');
      await tester.enterText(field('Correo'), 'ana@ejemplo.com');
      await tester.enterText(field('Contraseña'), 'secreta1');
    }

    testWidgets('de una vez: cuenta, código y dentro', (tester) async {
      phone(tester);
      await tester.pumpWidget(screen());
      await tester.tap(find.text('Tengo una invitación'));
      await tester.pumpAndSettle();
      await fill(tester);
      await tester.pumpAndSettle();
      await saveSnapshot(tester, 'primer_dia_1');
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(account.calls, ['crear Ana ana@ejemplo.com']);
      expect(redeemed, ['K7M2QX9P4C']);
      expect(find.text('dentro'), findsOneWidget);
    });

    testWidgets('sin datos no llama a la nube y dice qué falta', (
      tester,
    ) async {
      phone(tester);
      await tester.pumpWidget(screen());
      await tester.tap(find.text('Tengo una invitación'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(find.textContaining('10 letras y números'), findsOneWidget);
      expect(find.text('Escribe tu correo.'), findsOneWidget);
      expect(account.calls, isEmpty);
    });

    testWidgets('código malo: la cuenta queda y solo se corrige el código', (
      tester,
    ) async {
      phone(tester);
      codeError = 'Ese código no existe.';
      await tester.pumpWidget(screen());
      await tester.tap(find.text('Tengo una invitación'));
      await tester.pumpAndSettle();
      await fill(tester);
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(find.text('Ese código no existe.'), findsOneWidget);
      expect(field('Correo'), findsNothing);
      codeError = null;
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(account.calls, hasLength(1));
      expect(find.text('dentro'), findsOneWidget);
    });

    testWidgets('el correo ya tenía cuenta: pasa a entrar con ella', (
      tester,
    ) async {
      phone(tester);
      account.exists = true;
      await tester.pumpWidget(screen());
      await tester.tap(find.text('Tengo una invitación'));
      await tester.pumpAndSettle();
      await fill(tester);
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ya hay una cuenta'), findsOneWidget);
      expect(field('Tu nombre'), findsNothing);
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(account.calls.last, 'entrar ana@ejemplo.com');
      expect(find.text('dentro'), findsOneWidget);
    });

    testWidgets('confirmar el correo: el código no se pierde al cerrar', (
      tester,
    ) async {
      phone(tester);
      account.confirmEmail = true;
      await tester.pumpWidget(screen());
      await tester.tap(find.text('Tengo una invitación'));
      await tester.pumpAndSettle();
      await fill(tester);
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(find.text('Confirma tu correo'), findsOneWidget);
      expect(redeemed, isEmpty);

      // Cierra la app y vuelve a abrirla.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field('Código o enlace')).controller!.text,
        'K7M2-QX9P-4C',
      );
      await tester.enterText(field('Correo'), 'ana@ejemplo.com');
      await tester.enterText(field('Contraseña'), 'secreta1');
      await tester.tap(find.text('Entrar en el equipo'));
      await tester.pumpAndSettle();
      expect(account.calls.last, 'entrar ana@ejemplo.com');
      expect(find.text('dentro'), findsOneWidget);
    });
  });

  group('proyecto', () {
    Project? opened;
    var done = false;
    Widget flow(_Source source) => _app(
      GuestWelcomeFlow(
        projectCloudIds: const ['nube-1'],
        source: source,
        onDone: (p) async {
          opened = p;
          done = true;
        },
      ),
    );
    setUp(() {
      opened = null;
      done = false;
    });

    testWidgets('best boy: permisos, cómo se marca y su material', (
      tester,
    ) async {
      phone(tester);
      final source = _Source();
      await tester.pumpWidget(flow(source));
      await tester.pump();
      await tester.pump();
      expect(source.prepared, isTrue);
      expect(find.text('Corto de prueba'), findsOneWidget);
      expect(find.text('Te ha invitado Daniel como best boy'), findsOneWidget);
      expect(find.text('Paso 2 de 3'), findsOneWidget);
      expect(find.text('Descargando el proyecto…'), findsOneWidget);
      await saveSnapshot(tester, 'primer_dia_2');

      // Se puede seguir sin esperar a la descarga.
      await tester.tap(find.text('Continuar'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('8 / 8'), findsOneWidget);
      await tester.tap(find.text('Montado'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('6 / 8'), findsOneWidget);
      await tester.tap(find.byTooltip('Todos: Tubos LED'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('8 / 8'), findsOneWidget);
      expect(find.text('Avisar de un problema'), findsNothing);
      expect(done, isFalse);

      source.gate.complete();
      await tester.pumpAndSettle();
      await saveSnapshot(tester, 'primer_dia_3');
      await tester.tap(find.text('Ver el material de hoy'));
      await tester.pump();
      await tester.pump();
      expect(opened?.id, 7);
    });

    testWidgets('otro puesto: dos pantallas y el proyecto', (tester) async {
      phone(tester);
      final source = _Source(role: 'gaffer+view')..gate.complete();
      await tester.pumpWidget(flow(source));
      await tester.pumpAndSettle();
      expect(find.text('Paso 2 de 2'), findsOneWidget);
      expect(find.text('Ver el proyecto entero'), findsOneWidget);
      expect(
        find.text('Marcar material y avisar de problemas'),
        findsOneWidget,
      );
      expect(find.text('Lo demás es solo para consultar'), findsOneWidget);
      expect(find.text('Continuar'), findsNothing);
      await tester.tap(find.text('Abrir el proyecto'));
      await tester.pump();
      await tester.pump();
      expect(opened?.id, 7);
    });

    testWidgets('con las imágenes a medias ya se puede entrar', (tester) async {
      phone(tester);
      final source = _Source(role: 'director');
      await tester.pumpWidget(flow(source));
      await tester.pump();
      await tester.pump();
      ProviderScope.containerOf(tester.element(find.byType(GuestWelcomeFlow)))
          .read(mediaDownloadProgressProvider.notifier)
          .state = const MediaDownloadProgress(
        projectName: 'Corto de prueba',
        downloaded: 3,
        checked: 14,
        total: 20,
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Proyecto listo. Bajando imágenes, 14 de 20.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Abrir el proyecto'));
      await tester.pump();
      await tester.pump();
      expect(opened?.id, 7);
      source.gate.complete();
      await tester.pump();
    });

    testWidgets('sin red lo dice, deja reintentar y entrar sin él', (
      tester,
    ) async {
      phone(tester);
      final source = _Source()
        ..offline = true
        ..arrives = false;
      await tester.pumpWidget(flow(source));
      await tester.pumpAndSettle();
      expect(find.textContaining('no ha llegado'), findsOneWidget);
      source
        ..offline = false
        ..arrives = true
        ..gate.complete();
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('Proyecto descargado'), findsOneWidget);
      expect(find.text('Continuar'), findsOneWidget);
    });

    testWidgets('si la primera pasada no lo trae, insiste y luego avisa', (
      tester,
    ) async {
      phone(tester);
      final source = _Source()
        ..arrives = false
        ..gate.complete();
      await tester.pumpWidget(flow(source));
      await tester.pumpAndSettle();
      expect(source.downloads, 3);
      await tester.tap(find.text('Entrar en IRIS sin él'));
      await tester.pump();
      await tester.pump();
      expect(done, isTrue);
      expect(opened, isNull);
    });
  });

  test('la bienvenida pendiente es de cada cuenta y se junta', () async {
    await GuestWelcomeStore.add('ana', ['a']);
    await GuestWelcomeStore.add('ana', ['a', 'b']);
    await GuestWelcomeStore.add('leo', []);
    expect(await GuestWelcomeStore.projects('ana'), ['a', 'b']);
    expect(await GuestWelcomeStore.projects('leo'), isEmpty);
    await GuestWelcomeStore.clear('ana');
    expect(await GuestWelcomeStore.projects('ana'), isEmpty);
  });

  test('la cuenta se prepara una vez aunque la pidan dos a la vez', () async {
    var runs = 0;
    final gate = Completer<void>();
    Future<void> work() {
      runs++;
      return gate.future;
    }

    final both = Future.wait([
      onceAtATime('ana', work),
      onceAtATime('ana', work),
    ]);
    gate.complete();
    await both;
    expect(runs, 1);
    await onceAtATime('ana', () async => runs++);
    expect(runs, 2);
  });
}
