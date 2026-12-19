import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/material_queries.dart';
import 'package:iris_dp/core/sync/bundle_merge.dart';
import 'package:iris_dp/core/sync/material_bundle.dart';
import 'package:iris_dp/core/sync/project_content_bundle.dart';
import 'package:iris_dp/features/equipment/material/material_gear.dart';
import 'package:iris_dp/features/equipment/material/material_models.dart';
import 'package:iris_dp/shared/equipment/catalog_importer.dart';
import 'package:iris_dp/shared/equipment/catalog_models.dart';
import 'package:iris_dp/shared/equipment/catalog_light_retirement.dart';
import 'package:iris_dp/shared/equipment/light_optics.dart';
import 'package:iris_dp/shared/equipment/light_quick_add.dart';

void main() {
  final json = File('assets/catalog/lights.json').readAsStringSync();
  late AppDatabase db;
  late int projectId;
  late List<MaterialLight> catalog;

  setUp(() async {
    LightOpticsCatalog.load(json);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    projectId = await db.insertProject(ProjectsCompanion.insert(name: 'P'));
    await upsertCatalogLights(db, parseLightCatalog(json));
    await retireCatalogLights(
      db,
      Map<String, String>.from(
        (jsonDecode(File('assets/catalog/retired.json').readAsStringSync())
                as Map)['lights']
            as Map,
      ),
    );
    catalog = [
      for (final l in await db.watchAllLights().first) MaterialLight(l),
    ];
  });
  tearDown(() => db.close());

  MaterialLight light(String ref) => catalog.firstWhere((l) => l.ref == ref);
  Future<void> add(String ref, {int by = 1}) {
    final e = MaterialEntry.light(light(ref));
    return db.addCatalogMaterial(
      projectId,
      uid: e.uid,
      block: e.block.code,
      catalogRef: e.ref,
      name: e.name,
      kind: e.kind,
      specsJson: e.snapshot,
      by: by,
    );
  }

  Future<List<MaterialLine>> lines() async => MaterialLine.resolve(
    await db.watchMaterialItems(projectId).first,
    catalog,
  );

  group('lista', () {
    test(
      'sumar la misma luz sube su línea; los totales, con consumo',
      () async {
        await add('aputure_storm_1200x');
        await add('aputure_storm_1200x');
        await add('nanlite_forza500');
        final all = await lines();
        expect(all, hasLength(2));
        expect(all.first.item.quantity, 2);
        final totals = MaterialTotals.of(all);
        expect(totals.units, 3);
        // Dos STORM a 1450 W de red y una Forza 500 con su potencia nominal.
        final forza = light('nanlite_forza500');
        expect(forza.drawKnown, isFalse);
        expect(totals.watts, 2 * 1450 + forza.light.powerW);
        expect(totals.nominal, 1);
      },
    );

    test('restar no baja de una, y dos toques seguidos cuentan dos', () async {
      await add('astera_titan');
      final item = (await lines()).single.item;
      await Future.wait([
        db.changeMaterialQuantity(item, 1),
        db.changeMaterialQuantity(item, 1),
      ]);
      expect((await lines()).single.item.quantity, 3);
      await db.changeMaterialQuantity(item, -50);
      expect((await lines()).single.item.quantity, 1);
    });

    test('quitar se deshace; volver a añadir empieza de cero', () async {
      await add('astera_titan', by: 4);
      var item = (await lines()).single.item;
      await db.updateMaterialItem(
        item,
        quantity: 4,
        status: 'confirmed',
        house: ' Casa ',
        notes: ' ',
      );
      item = (await lines()).single.item;
      expect(item.house, 'Casa');
      expect(item.notes, isNull);
      await db.softDeleteMaterialItem(item, 'X');
      expect(await lines(), isEmpty);
      await db.softDeleteMaterialItem(item, null);
      expect((await lines()).single.status, MaterialStatus.confirmed);
      await db.softDeleteMaterialItem(item, 'X');
      await add('astera_titan');
      final again = (await lines()).single;
      expect(again.item.quantity, 1);
      expect(again.item.house, isNull);
      expect(again.status, MaterialStatus.pending);
    });

    test('lo escrito a mano no se junta y no inventa consumo', () async {
      for (var i = 0; i < 2; i++) {
        await db.addManualMaterial(
          projectId,
          block: 'rigging',
          name: 'Trípode',
          kind: 'stands',
          quantity: 3,
        );
      }
      final all = await lines();
      expect(all, hasLength(2));
      expect(all.first.unitDrawW, isNull);
      expect(MaterialTotals.of(all).units, 6);
      expect(MaterialTotals.of(all).watts, 0);
    });

    test('borrar el proyecto borra su lista', () async {
      await add('astera_titan');
      await db.deleteProject(projectId);
      expect(await db.select(db.materialItems).get(), isEmpty);
    });
  });

  group('sincronización', () {
    test('sin material, el bundle no cambia', () async {
      expect(await MaterialBundle.export(db, projectId), isEmpty);
    });

    test('ida y vuelta, también lo borrado; ausente no borra', () async {
      await add('astera_titan', by: 8);
      await db.addManualMaterial(projectId, block: 'gels', name: 'CTO 1/2');
      final gel = (await lines()).last.item;
      await db.softDeleteMaterialItem(gel, 'X');
      final bundle = await ProjectContentBundle.export(db, projectId);
      expect(bundle['materialItems'], hasLength(2));

      final other = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(other.close);
      final pid = await other.insertProject(
        ProjectsCompanion.insert(name: 'P'),
      );
      await MaterialBundle.import(other, pid, bundle);
      await MaterialBundle.import(other, pid, bundle);
      final rows = await other.select(other.materialItems).get();
      expect(rows, hasLength(2));
      final titan = (await other.watchMaterialItems(pid).first).single;
      expect(titan.quantity, 8);
      // Sin la ficha en este aparato, el consumo sale de lo guardado.
      expect(MaterialLine(titan).unitDrawW, 48);

      await MaterialBundle.import(other, pid, const {});
      expect(await other.watchMaterialItems(pid).first, hasLength(1));
    });

    test('la mezcla no pierde líneas si sube una versión anterior', () {
      expect(BundleMerge.additiveCollections, contains('materialItems'));
    });
  });

  group('catálogo LED', () {
    test('toda ficha LED nueva trae color, potencia y fuente', () {
      final known = catalog.where((l) => l.specs.color != null).toList();
      expect(known.length, greaterThanOrEqualTo(90));
      for (final l in known) {
        expect(l.light.powerW, greaterThan(0), reason: l.ref);
        expect(l.light.sourceUrl, startsWith('https://'), reason: l.ref);
        // La del AX9 no cuadra entre fuentes: sin contrastar.
        if (l.originOf('potencia_w') == DataOrigin.unverified) {
          expect(l.ref, 'astera_ax9_powerpar');
          continue;
        }
        // Nadie gasta de la red menos de lo que da la lámpara.
        expect(l.drawW, greaterThanOrEqualTo(l.light.powerW), reason: l.ref);
      }
    });

    test('las fichas equivocadas quedan corregidas', () {
      expect(light('creamsource_vortex4').light.powerW, 325);
      expect(light('astera_hyperion').light.powerW, 92);
      expect(light('kinoflo_celestial').light.powerW, 575);
      expect(light('arri_skypanel_s60').light.powerW, 400);
      expect(light('arri_skypanel_s360').light.powerW, 1500);
      expect(light('arri_orbiter').drawW, 500);
      expect(light('nanlite_forza500').summary, endsWith('sin contrastar'));
      expect(light('aputure_storm_1200x').color, LightColorMode.bicolor);
      expect(light('aputure_storm_1000c').color, LightColorMode.rgb);
    });

    test('los lúmenes dicen si son publicados o calculados', () {
      expect(light('astera_titan').lumens, (value: 2900.0, published: true));
      final storm = light('aputure_storm_700x');
      expect(storm.lumens.published, isFalse);
      expect(storm.lumens.value, greaterThan(10000));
      final row = storm.facts.firstWhere((f) => f.label == 'Lúmenes');
      expect(row.origin, DataOrigin.estimated);
      expect(row.value, startsWith('≈'));
    });
  });

  group('buscador', () {
    List<String> find(MaterialFilter f) => [
      for (final l in catalog.where(f.matches)) l.ref,
    ];

    test('por texto, en cualquier orden y con o sin guiones', () {
      expect(find(const MaterialFilter(query: 's60c')), ['arri_skypanel_s60']);
      expect(
        find(const MaterialFilter(query: 'skypanel ARRI')),
        contains('arri_skypanel_x23'),
      );
      expect(find(const MaterialFilter(query: 'no existe')), isEmpty);
    });

    test('por bloque, color, potencia y LUKA', () {
      for (final l in catalog.where(
        const MaterialFilter(
          kind: 'led',
          color: LightColorMode.bicolor,
          power: PowerRange.huge,
        ).matches,
      )) {
        expect(l.light.powerW, greaterThan(1200));
        expect(l.color, LightColorMode.bicolor);
      }
      expect(find(const MaterialFilter(kind: 'hmi')), contains('arri_m18'));
      final luka = find(const MaterialFilter(lukaOnly: true));
      expect(luka, contains('arri_skypanel_s60'));
      // Un modelo parecido no cuenta como suyo.
      expect(luka, isNot(contains('arri_skypanel_s60_pro')));
      expect(luka, isNot(contains('arri_skypanel_x23')));
    });
  });

  test('números con miles y coma', () {
    expect(formatNumber(30500), '30\u202f500');
    expect(formatNumber(1.96), '1,96');
    expect(formatNumber(4800), '4800');
    expect(formatAmps(2300), '10,0 A');
  });
}
