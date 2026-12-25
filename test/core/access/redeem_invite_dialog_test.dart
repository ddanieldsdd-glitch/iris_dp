import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/access/app_invite.dart';
import 'package:iris_dp/core/access/redeem_invite_dialog.dart';

void main() {
  Future<void> open(WidgetTester tester, InviteRedeemer redeem) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RedeemInviteDialog(redeem: redeem)),
        ),
      );

  Future<void> write(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
  }

  testWidgets('limpia el código y solo lo manda si está bien escrito', (
    tester,
  ) async {
    final sent = <String>[];
    await open(tester, (code) async {
      sent.add(code);
      throw Exception('IRIS_INVITE_USED');
    });
    await write(tester, 'k7m2');
    expect(sent, isEmpty);
    expect(find.textContaining('10 letras y números'), findsOneWidget);

    await write(tester, 'k7m2-qx9p 4c');
    expect(sent, ['K7M2QX9P4C']);
    expect(find.textContaining('ya se ha usado'), findsOneWidget);
    expect(find.text('Entrar'), findsOneWidget);
  });

  test('cuenta qué ha pasado', () {
    expect(
      redemptionText(
        const InviteRedemption(redeemed: 1, access: false, projects: ['p']),
      ),
      contains('descargando'),
    );
    expect(redemptionText(InviteRedemption.none), contains('Ya habías usado'));
  });
}
