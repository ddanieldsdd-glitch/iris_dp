import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:iris_dp/core/settings/app_prefs.dart';
import 'package:iris_dp/features/camera_plan/rig/vf_guides.dart';

/// Las guías del visor de IRIS Viewfinder (UI.15).
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.reloadForTest();
  });

  test('de fábrica: fuera del marco al 45 % y sin guías', () {
    final g = VfGuides.of(AppPrefs.instance);
    expect(g.shade, 0.45);
    expect(g.thirds || g.crossLarge || g.crossSmall || g.dot, isFalse);
    expect(g.toJson()['dotColor'], '#FF3B30');
  });

  testWidgets('el panel enciende guías y cambia colores y opacidad', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: VfGuidesSection())),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('vf-thirds')));
    await tester.tap(find.byKey(const ValueKey('vf-cross-small')));
    await tester.tap(find.byKey(const ValueKey('vf-dot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('vf-cross-color-#34C759')));
    await tester.tap(find.byKey(const ValueKey('vf-dot-color-#2997FF')));
    await tester.drag(
      find.byKey(const ValueKey('vf-shade')),
      const Offset(-400, 0),
    );
    await tester.pumpAndSettle();
    final g = VfGuides.of(AppPrefs.instance);
    expect(g.thirds, isTrue);
    expect(g.crossSmall, isTrue);
    expect(g.crossLarge, isFalse);
    expect(g.dot, isTrue);
    expect(g.crossColor, '#34C759');
    expect(g.dotColor, '#2997FF');
    expect(g.shade, lessThan(0.45));
  });
}
