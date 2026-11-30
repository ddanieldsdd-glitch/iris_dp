import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/plan_palette.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_workspace.dart';

/// Herramientas en cada modo (UI.9): en Cámara y luz, las luces antes que
/// el reparto; el reparto largo, plegado; el fotómetro junto a Medir.
void main() {
  Widget host(StageWorkspace mode, {int cast = 14}) => MaterialApp(
    theme: AppTheme.dark,
    home: Scaffold(
      body: SizedBox(
        width: 288,
        height: 2400,
        child: PlanPalette(
          mode: mode,
          tool: PlanTool.select,
          onTool: (_) {},
          onAddCamera: () {},
          onAddActor: () {},
          cast: [for (var i = 0; i < cast; i++) ('P$i', Colors.red)],
          onAddCast: (_, _) {},
          onManageCast: () {},
          onAddLight: (_) {},
          onAddProp: (_) {},
          onAddMeter: () {},
          onAddArchitecture: (_) {},
        ),
      ),
    ),
  );

  testWidgets('Cámara y luz: LUCES antes de SUJETOS, el reparto de 14 '
      'plegado y el fotómetro sin sección propia', (tester) async {
    await tester.pumpWidget(host(StageWorkspace.cameraLight));
    expect(
      tester.getTopLeft(find.text('LUCES')).dy,
      lessThan(tester.getTopLeft(find.text('SUJETOS')).dy),
    );
    expect(find.text('MEDICIÓN'), findsNothing);
    expect(find.text('Fotómetro'), findsOneWidget);
    expect(find.text('Reparto · 14'), findsOneWidget);
    expect(find.text('P0'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('palette-cast-toggle')));
    await tester.pump();
    expect(find.text('P13'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('con poco reparto, abierto', (tester) async {
    await tester.pumpWidget(host(StageWorkspace.cameraLight, cast: 3));
    expect(find.text('P2'), findsOneWidget);
  });

  testWidgets('Arquitectura: la puerta abierta y las rejas van a la '
      'Biblioteca', (tester) async {
    await tester.pumpWidget(host(StageWorkspace.architecture));
    expect(find.text(ArchitectureType.doorOpen.label), findsNothing);
    expect(find.text(ArchitectureType.prisonBars.label), findsNothing);
    expect(find.text('LUCES'), findsNothing);
    expect(
      PlanPalette.libraryArchitecture,
      containsAll([ArchitectureType.doorOpen, ArchitectureType.prisonBars]),
    );
  });
}
