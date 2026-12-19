import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/rig_plan_queries.dart';
import 'package:iris_dp/core/sync/material_bundle.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/equipment/material/material_gear.dart';
import 'package:iris_dp/features/equipment/rigging/rig_adjust_sheet.dart';
import 'package:iris_dp/features/equipment/rigging/rig_plan.dart';
import 'package:iris_dp/features/equipment/rigging/rig_plan_export.dart';
import 'package:iris_dp/features/equipment/rigging/rig_steps_panel.dart';
import 'package:iris_dp/features/export_center/export_runner.dart';

const _lamp = RigFixture(
  ref: 'x',
  name: 'ARRI SkyPanel S60-C',
  weightKg: 11.7,
  drawW: 400,
);

String _docx(List<int> bytes) => utf8.decode(
  ZipDecoder().decodeBytes(bytes).findFile('word/document.xml')!.content
      as List<int>,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => GearCatalog.load(File('assets/catalog/gear.json').readAsStringSync()),
  );

  test('el top light sigue el orden del gaffer, con el cableado abajo', () {
    expect(RigPlan.topLightSteps.map((s) => s.kind), [
      RigStepKind.lower,
      RigStepKind.fixtures,
      RigStepKind.power,
      RigStepKind.dmx,
      RigStepKind.test,
      RigStepKind.hoists,
      RigStepKind.lift,
      RigStepKind.skirt,
      RigStepKind.cloth,
      RigStepKind.raise,
    ]);
  });

  test('el visor sabe dibujar todos los pasos y trae el montaje', () {
    final js = File('assets/viewer3d/rigging.js').readAsStringSync();
    final effect = js.substring(
      js.indexOf('const EFFECT'),
      js.indexOf('// El estado al empezar'),
    );
    for (final k in RigStepKind.values) {
      expect(effect, contains('${k.code}: '), reason: k.code);
    }
    expect(js, contains('window.irisRig = { load, go, play, still, clear }'));
    // El aviso va después de publicar `irisRig`: antes se perdía la orden.
    expect(
      js.indexOf("type: 'rigReady' });"),
      greaterThan(js.indexOf('window.irisRig = {')),
    );
  });

  test('el nombre del archivo conserva la medida', () {
    expect(exportFileName(['Peli', 'Top light 6×6']), 'Peli_Top light 6x6');
  });

  test('guardar y leer no pierde nada', () {
    const plan = RigPlan(
      name: 'A',
      sizeM: 4.5,
      liftM: 2,
      highM: 7,
      count: 12,
      fixture: _lamp,
      cloth: 'Half Grid',
      setupUid: 's1',
      atX: 1.5,
      atY: -2,
      rotDeg: 45,
      steps: [RigStep(RigStepKind.note, title: 'Ojo', text: 'Viento')],
    );
    final back = RigPlan.parse('A', plan.encode());
    expect(back.encode(), plan.encode());
    expect(RigPlan.parse('B', 'roto').steps, hasLength(10));
  });

  test('pesos y vatios salen del foco y las cantidades', () {
    const plan = RigPlan(name: 'A', fixture: _lamp);
    expect(plan.watts, 3200);
    expect(plan.knownKg, closeTo(8 * (11.7 + 0.52) + 32.6, 0.001));
    expect(const RigPlan(name: 'A').knownKg, isNull);
    final power = plan.steps.firstWhere((s) => s.kind == RigStepKind.power);
    expect(plan.checkOf(power), contains('3,2 kW'));
  });

  test('viaja en el bundle por uid y lo quitado sigue quitado', () async {
    final a = AppDatabase.forTesting(NativeDatabase.memory());
    final b = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(a.close);
    addTearDown(b.close);
    for (final db in [a, b]) {
      await db.customStatement('PRAGMA foreign_keys = OFF');
    }
    await a.saveRigPlan(1, uid: 'u', name: 'Uno', dataJson: '{}');
    await a.saveRigPlan(1, uid: 'u', name: 'Dos', dataJson: '{"count":3}');
    await MaterialBundle.import(b, 2, await MaterialBundle.export(a, 1));
    final row = (await b.watchRigPlans(2).first).single;
    expect((row.name, row.dataJson), ('Dos', '{"count":3}'));
    // Un bundle sin montajes (una versión anterior) no borra nada.
    await MaterialBundle.import(b, 2, {});
    expect(await b.watchRigPlans(2).first, hasLength(1));
    await a.softDeleteRigPlan(1, 'u');
    await MaterialBundle.import(b, 2, await MaterialBundle.export(a, 1));
    expect(await b.watchRigPlans(2).first, isEmpty);
  });

  test('PDF y Word llevan todos los pasos con su imagen', () async {
    const plan = RigPlan(name: 'Top light', fixture: _lamp);
    final jpg = img.encodeJpg(img.Image(width: 120, height: 80));
    final stills = [for (final _ in plan.steps) jpg];
    final pdf = await RigPlanExport.pdf(
      project: 'P',
      plan: plan,
      stills: stills,
    );
    expect(ascii.decode(pdf.sublist(0, 4)), '%PDF');
    final word = await RigPlanExport.word(
      project: 'P',
      plan: plan,
      stills: stills,
    );
    final xml = _docx(word);
    for (final s in plan.steps) {
      expect(xml, contains(plan.titleOf(s)));
    }
    expect('<w:drawing>'.allMatches(xml), hasLength(10));
  });

  testWidgets('el panel explica el paso y deja saltar a otro', (tester) async {
    final went = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: RigStepsPanel(
            plan: const RigPlan(name: 'A', fixture: _lamp),
            playhead: (step: 1, t: 0.5, playing: false),
            onStep: went.add,
            onPlay: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Paso 2 de 10'), findsOneWidget);
    expect(find.textContaining('big ben con pitocho de 28'), findsOneWidget);
    expect(find.textContaining('Cable de seguridad'), findsOneWidget);
    await tester.tap(find.byTooltip('Paso siguiente'));
    expect(went, [2]);
  });

  testWidgets('al editar un paso solo se guarda lo que cambia', (tester) async {
    tester.view.physicalSize = const Size(500, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    RigPlan? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: RigAdjustPanel(
            plan: const RigPlan(name: 'A', fixture: _lamp),
            catalog: const [],
            lines: const [],
            onChanged: (p) => saved = p,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Focos: más'));
    await tester.pump();
    expect(saved!.count, 9);
    await tester.tap(find.text('1. Bajar el truss'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rig-step-text')), 'Despacio');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(saved!.steps.first.text, 'Despacio');
    expect(saved!.steps.first.title, isNull);
  });
}
