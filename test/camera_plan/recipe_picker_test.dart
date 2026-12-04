import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/arch/arch_recipe.dart';
import 'package:iris_dp/features/camera_plan/arch/recipe_controls.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart'
    show defaultMetersPerUnit;
import 'package:iris_dp/features/camera_plan/plan_thumbnail.dart';

/// Lugar tipo en una hoja con miniaturas (UI.8).
void main() {
  test('cada lugar tipo trae piezas para su miniatura', () {
    for (final k in RecipeKind.values) {
      final recipe = ArchRecipe.create(k, Offset.zero);
      final els = [recipe];
      ArchRecipe.regenerate(els, recipe, defaultMetersPerUnit);
      expect(els.length, greaterThan(1), reason: k.name);
    }
  });

  for (final s in const [Size(1180, 820), Size(390, 844)]) {
    testWidgets('a ${s.width.round()}: cada lugar con su miniatura y un toque '
        'lo elige', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = s;
      addTearDown(tester.view.reset);
      RecipeKind? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => picked = await showRecipePicker(context),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(find.text('Lugar tipo'), findsOneWidget);
      expect(find.byType(PlanThumbnail), findsWidgets);
      final first = RecipeKind.values.first;
      expect(find.byKey(ValueKey('recipe-pick-${first.name}')), findsOneWidget);

      // Todas las piezas de muestra se hacen sin fallar.
      final last = RecipeKind.values.last;
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('recipe-pick-${last.name}')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('recipe-pick-${last.name}')));
      await tester.pumpAndSettle();
      expect(picked, last);
      expect(tester.takeException(), isNull);
    });
  }
}
