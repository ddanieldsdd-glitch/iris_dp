import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/light_beam.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_light_desk.dart';

/// La mesa de luces (UI.10): un canal por fila y los nombres repetidos
/// numerados.
void main() {
  PlanElement lamp(int id, String name) => PlanElement(
    id: id,
    type: ElementType.light,
    position: Offset(id * 50.0, 100),
    lightType: LightType.practical,
  )..customName = name;

  Future<void> pump(WidgetTester tester, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StageLightDesk(
              elements: [
                lamp(1, 'Practical Edison 60W'),
                lamp(2, 'Practical Edison 60W'),
                lamp(3, 'Skypanel S60'),
              ],
              selected: null,
              onSelect: (_) {},
              onPreview: () {},
              onSave: (_) {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('los nombres repetidos llevan su número', (tester) async {
    await pump(tester, 900);
    expect(find.text('Practical Edison 60W · 1'), findsOneWidget);
    expect(find.text('Practical Edison 60W · 2'), findsOneWidget);
    expect(find.text('Skypanel S60'), findsOneWidget);
  });

  testWidgets('con ancho, cada foco ocupa una sola fila', (tester) async {
    await pump(tester, 900);
    final a = tester.getRect(find.text('Practical Edison 60W · 1'));
    final b = tester.getRect(find.text('Practical Edison 60W · 2'));
    expect(b.top - a.top, lessThan(56));
    final slider = tester.getRect(find.byType(Slider).first);
    expect((slider.center.dy - a.center.dy).abs(), lessThan(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('estrecho, el nivel baja debajo sin desbordar', (tester) async {
    await pump(tester, 300);
    final a = tester.getRect(find.text('Practical Edison 60W · 1'));
    final slider = tester.getRect(find.byType(Slider).first);
    expect(slider.top, greaterThan(a.bottom - 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'con «Solo este plano», el aviso llega antes del cambio y el foco '
    'ajustado lleva su marca (UI.12)',
    (tester) async {
      final a = lamp(1, 'Skypanel S60');
      final events = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => StageLightDesk(
                elements: [a],
                selected: null,
                onSelect: (_) {},
                onPreview: () {},
                onBeforeEdit: (el) {
                  events.add('before:${LightBeam.of(el)!.off ? 'off' : 'on'}');
                  setState(() => el.shotOverride = true);
                },
                onSave: (_) => events.add('save'),
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('desk-shot-override')), findsNothing);
      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(events, ['before:on', 'save']);
      expect(find.byKey(const ValueKey('desk-shot-override')), findsOneWidget);
    },
  );
}
