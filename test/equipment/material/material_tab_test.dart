import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/equipment/material/material_catalog_panel.dart';
import 'package:iris_dp/features/equipment/material/material_gear.dart';
import 'package:iris_dp/features/equipment/material/material_import_page.dart';
import 'package:iris_dp/features/equipment/material/material_item_sheet.dart';
import 'package:iris_dp/features/equipment/material/material_models.dart';
import 'package:iris_dp/features/equipment/material/material_tab.dart';
import 'package:iris_dp/shared/equipment/catalog_models.dart';
import 'package:iris_dp/shared/equipment/light_optics.dart';

/// Las vistas con sus datos puestos, sin base: la base la prueba
/// material_list_test.
void main() {
  final json = File('assets/catalog/lights.json').readAsStringSync();
  late List<MaterialLight> catalog;

  setUpAll(() {
    LightOpticsCatalog.load(json);
    GearCatalog.load(File('assets/catalog/gear.json').readAsStringSync());
    var id = 0;
    catalog = [
      for (final e in parseLightCatalog(json))
        MaterialLight(
          Light(
            id: ++id,
            brand: e.brand,
            model: e.model,
            lightType: e.lightType,
            powerW: e.powerW,
            colorTempMin: e.colorTempMin,
            colorTempMax: e.colorTempMax,
            isLukaCompatible: e.lukaCompatible,
            lukaFixtureId: e.lukaFixtureId,
            beamAngleDeg: e.beamAngleDeg,
            photometryLux: e.photometryLux,
            photometryDistanceM: e.photometryDistanceM,
            cri: e.cri,
            tlci: e.tlci,
            externalId: e.externalId,
            isCustom: false,
            vintage: false,
            dataStatus: e.provenance?.status.label,
            sourceLabel: e.provenance?.sourceLabel,
            sourceUrl: e.provenance?.sourceUrl,
          ),
        ),
    ];
  });

  MaterialItem item(
    String uid, {
    String block = 'lights',
    String? kind = 'led',
    String? ref,
    String name = 'X',
    int quantity = 1,
    String? house,
  }) => MaterialItem(
    id: uid.hashCode,
    uid: uid,
    projectId: 1,
    block: block,
    kind: kind,
    catalogRef: ref,
    name: name,
    quantity: quantity,
    house: house,
    status: 'pending',
    sortOrder: 0,
  );

  List<MaterialLine> sample() => MaterialLine.resolve([
    item(
      'light-arri_skypanel_s60',
      ref: 'arri_skypanel_s60',
      quantity: 4,
      house: 'Una casa de alquiler con el nombre bastante largo',
    ),
    item('light-aputure_storm_1200x', ref: 'aputure_storm_1200x', quantity: 2),
    item('a', block: 'rigging', kind: 'stands', name: 'Combo', quantity: 6),
    item('b', block: 'futuro', kind: 'raro', name: 'De otra versión'),
  ], catalog);

  Future<void> pump(WidgetTester tester, Widget child, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pump();
  }

  for (final size in const [Size(375, 812), Size(700, 1000)]) {
    testWidgets('la lista cabe a ${size.width.round()} y suma', (tester) async {
      await pump(
        tester,
        MaterialListView(
          projectId: 1,
          catalog: catalog,
          lines: sample(),
          onAdd: (_) {},
        ),
        size,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('13'), findsOneWidget);
      expect(find.text('Fuentes de luz'), findsOneWidget);
      expect(find.text('LED'), findsOneWidget);
      expect(find.text('Hierros'), findsOneWidget);
      expect(find.text('De otra versión', skipOffstage: false), findsOneWidget);
    });
  }

  testWidgets('el buscador filtra y enseña lo que ya está', (tester) async {
    await pump(
      tester,
      MaterialCatalogPanel(projectId: 1, catalog: catalog, lines: sample()),
      const Size(375, 812),
    );
    await tester.enterText(find.byKey(const Key('material-search')), 's60c');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('SkyPanel S60-C'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.byTooltip('Una menos de ARRI SkyPanel S60-C'), findsOneWidget);
    expect(find.text('LUKA'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('material-search')), 'zzz');
    await tester.pump();
    expect(find.text('Ninguna luz con esos filtros.'), findsOneWidget);
    expect(find.text('Crear una luz'), findsOneWidget);
  });

  testWidgets('los demás bloques se apuntan a mano', (tester) async {
    await pump(
      tester,
      MaterialCatalogPanel(
        projectId: 1,
        catalog: catalog,
        lines: const [],
        initialBlock: MaterialBlock.gels,
      ),
      const Size(375, 812),
    );
    expect(find.text('CTO'), findsOneWidget);
    expect(find.byKey(const Key('material-manual-name')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la ficha dice de dónde sale cada dato', (tester) async {
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showMaterialItemSheet(
            context,
            line: sample()[1],
            all: sample(),
            catalog: catalog,
          ),
          child: const Text('abrir'),
        ),
      ),
      const Size(375, 812),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('1450 W'), findsOneWidget);
    expect(find.text('Fabricante', skipOffstage: false), findsWidgets);
    expect(find.text('Estimado', skipOffstage: false), findsOneWidget);
    // Las casas ya escritas se eligen con un toque.
    await tester.tap(find.byType(ActionChip));
    await tester.pump();
    final house = tester.widget<TextField>(
      find.byKey(const Key('material-house')),
    );
    expect(house.controller!.text, startsWith('Una casa'));
  });

  testWidgets('los hierros se buscan y enseñan su ficha', (tester) async {
    await pump(
      tester,
      MaterialCatalogPanel(
        projectId: 1,
        catalog: catalog,
        lines: const [],
        initialBlock: MaterialBlock.rigging,
      ),
      const Size(375, 812),
    );
    await tester.enterText(find.byKey(const Key('material-search')), 'jumbo');
    await tester.pump();
    await tester.tap(find.text('Rótula jumbo'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('2,35 kg'), findsOneWidget);
    expect(find.textContaining('Datos de Avenger D400'), findsOneWidget);
  });

  testWidgets('lo por definir se ve y se filtra', (tester) async {
    await pump(
      tester,
      MaterialListView(
        projectId: 1,
        catalog: catalog,
        lines: MaterialLine.resolve([
          item('light-aputure_mc', ref: 'aputure_mc'),
          item(
            'gear-combo',
            block: 'rigging',
            kind: 'stands',
            quantity: 8,
            ref: 'gear-combo',
          ),
          item(
            'gear-rope',
            block: 'grip',
            kind: 'rope',
            quantity: 0,
            ref: 'gear-rope',
          ),
        ], catalog),
        onAdd: (_) {},
      ),
      const Size(375, 812),
    );
    expect(find.text('?'), findsOneWidget);
    expect(find.text('Combo'), findsOneWidget);
    await tester.tap(find.text('1 por definir'));
    await tester.pump();
    expect(find.text('Combo'), findsNothing);
    expect(find.text('Cuerda'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(375, 812), Size(1180, 820)]) {
    testWidgets('pegar y revisar la lista a ${size.width.round()}', (
      tester,
    ) async {
      await pump(
        tester,
        MaterialImportView(projectId: 1, catalog: catalog, existing: const []),
        size,
      );
      await tester.enterText(
        find.byKey(const Key('material-import-text')),
        File('test/equipment/material/lista_caseta_v5.txt').readAsStringSync(),
      );
      await tester.pump();
      await tester.tap(find.text('Leer la lista'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('y 2 apuntadas tal cual'), findsOneWidget);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      expect(find.textContaining(RegExp(r'^Guardar \d+ en')), findsOneWidget);
      // Todas las filas caben, hasta el final.
      await tester.fling(find.byType(ListView), const Offset(0, -9000), 9000);
      await tester.pumpAndSettle();
      expect(find.text('Otros'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
