import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/access/access_cover.dart';

void main() {
  Widget app(ValueNotifier<bool> blocked, {bool over = true}) => MaterialApp(
    home: ValueListenableBuilder(
      valueListenable: blocked,
      builder: (_, b, _) => AccessCover(
        blocked: b,
        overOpenScreens: over,
        cover: (_) => const Scaffold(body: Text('Acceso cerrado')),
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: TextField()),
              ),
            ),
            child: const Text('Abrir proyecto'),
          ),
        ),
      ),
    ),
  );

  testWidgets('tapa también un proyecto abierto y luego sigue donde estaba', (
    tester,
  ) async {
    final blocked = ValueNotifier(false);
    await tester.pumpWidget(app(blocked));
    await tester.tap(find.text('Abrir proyecto'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'a medias');

    blocked.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Acceso cerrado'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    // El gesto de volver no la quita.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Acceso cerrado'), findsOneWidget);

    blocked.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Acceso cerrado'), findsNothing);
    expect(find.text('a medias'), findsOneWidget);
  });

  testWidgets('si una pantalla se cierra sola, sigue tapado', (tester) async {
    final blocked = ValueNotifier(false);
    await tester.pumpWidget(app(blocked));
    await tester.tap(find.text('Abrir proyecto'));
    await tester.pumpAndSettle();
    blocked.value = true;
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Acceso cerrado'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('sin nada abierto basta con la raíz', (tester) async {
    final blocked = ValueNotifier(true);
    await tester.pumpWidget(app(blocked));
    await tester.pumpAndSettle();
    expect(find.text('Acceso cerrado'), findsOneWidget);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    expect(nav.canPop(), isFalse);
    blocked.value = false;
    await tester.pumpAndSettle();
    expect(find.text('Abrir proyecto'), findsOneWidget);
  });
}
