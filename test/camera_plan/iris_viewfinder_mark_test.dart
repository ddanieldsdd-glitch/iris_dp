import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/features/camera_plan/rig/iris_viewfinder_mark.dart';

/// El logo de IRIS Viewfinder (UI.14).
void main() {
  test('la palabra cabe en su caja y el hueco de la R queda vacío', () {
    final word = IrisMark.word();
    final b = word.getBounds();
    expect(b.left, 0);
    expect(b.right, 276);
    expect(b.top, -100);
    expect(b.bottom, 0);
    expect(word.contains(const Offset(13, -50)), isTrue); // la I
    expect(word.contains(const Offset(85, -70)), isFalse); // hueco de la R
    expect(word.contains(const Offset(231, -87)), isTrue); // la S, arriba
  });

  testWidgets('se pinta con su nombre', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: IrisViewfinderMark(height: 30))),
      ),
    );
    expect(find.text('VIEWFINDER'), findsOneWidget);
    expect(find.bySemanticsLabel('IRIS Viewfinder'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // El objetivo de la app es redondo, no ovalado.
    final medal = tester.getSize(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is IrisLensPainter,
      ),
    );
    expect(medal.width, medal.height);
  });
}
