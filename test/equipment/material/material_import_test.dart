import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/material_queries.dart';
import 'package:iris_dp/features/equipment/material/material_gear.dart';
import 'package:iris_dp/features/equipment/material/material_import.dart';
import 'package:iris_dp/features/equipment/material/material_models.dart';
import 'package:iris_dp/features/equipment/material/material_picker.dart';
import 'package:iris_dp/shared/equipment/catalog_importer.dart';
import 'package:iris_dp/shared/equipment/catalog_models.dart';
import 'package:iris_dp/shared/equipment/light_optics.dart';

void main() {
  final lights = File('assets/catalog/lights.json').readAsStringSync();
  final real = File(
    'test/equipment/material/lista_caseta_v5.txt',
  ).readAsStringSync();
  late AppDatabase db;
  late int projectId;
  late List<MaterialLight> catalog;
  late MaterialListReader reader;

  setUp(() async {
    LightOpticsCatalog.load(lights);
    GearCatalog.load(File('assets/catalog/gear.json').readAsStringSync());
    db = AppDatabase.forTesting(NativeDatabase.memory());
    projectId = await db.insertProject(ProjectsCompanion.insert(name: 'P'));
    await upsertCatalogLights(db, parseLightCatalog(lights));
    catalog = [
      for (final l in await db.watchAllLights().first) MaterialLight(l),
    ];
    reader = MaterialListReader(allMaterialEntries(catalog));
  });
  tearDown(() => db.close());

  Future<({int added, int updated})> save(String text) =>
      db.importMaterial(projectId, [
        for (final l in reader.read(text).lines)
          (
            uid: l.uid,
            block: (l.entry?.block ?? l.block).code,
            kind: l.entry?.kind,
            catalogRef: l.entry?.ref,
            name: l.title,
            quantity: l.quantity,
            status: l.undecided ? 'undecided' : 'pending',
            notes: l.notes,
            specsJson: l.entry?.snapshot,
          ),
      ]);
  Future<List<MaterialLine>> saved() async => MaterialLine.resolve(
    await db.watchMaterialItems(projectId).first,
    catalog,
  );

  group('la lista real', () {
    late Map<String, ImportedLine> byRef;
    late List<ImportedLine> lines;
    setUp(() {
      final r = reader.read(real);
      lines = r.lines;
      byRef = {for (final l in lines) l.entry?.ref ?? l.name: l};
      expect(r.skipped, hasLength(2), reason: 'solo el título');
    });

    test('no se pierde ni una línea', () {
      final bullets = real
          .split('\n')
          .where((l) => l.startsWith('   * '))
          .length;
      // «Maleta de Titan + Astera Box» son dos.
      expect(lines.fold(0, (n, l) => n + l.raw.length), bullets + 1);
    });

    test('solo queda sin reconocer lo que no trae modelo', () {
      expect(
        [
          for (final l in lines)
            if (l.entry == null) l.name,
        ],
        ['Led con montura bowens 400w', 'Spot light'],
      );
      expect(byRef['Spot light']!.undecided, isTrue);
    });

    test('cada cosa es la que es, con su cantidad', () {
      const want = {
        'astera_titan': 8,
        'gear-astera_box': 0,
        'aputure_mc': 1,
        'arri_skypanel_s60': 2,
        'sunnyxiao_caster_c02p': 2,
        'sunnyxiao_caster_c04p': 2,
        'gear-octa_120': 1,
        'gear-octa_90': 2,
        'gear-combo': 8,
        'gear-combo_3': 2,
        'gear-century': 10,
        'gear-century_small': 4,
        'gear-cardellini': 10,
        'gear-cardellini_small': 10,
        'gear-ben_male_16': 0,
        'gear-ben_male_28': 0,
        'gear-ben_female_28': 0,
        'gear-magic_arm': 12,
        'gear-wd_half': 1,
        'gear-grid_full_6': 1,
        'gear-black_3': 1,
        'gear-black_4': 1,
        'gear-diff_frame_1': 2,
        'gear-diff_frame_2': 2,
        'gear-floppy': 4,
      };
      expect({for (final k in want.keys) k: byRef[k]?.quantity}, want);
    });

    test('lo que falta por decidir se marca y lo demás no', () {
      expect(byRef['gear-combo']!.undecided, isTrue, reason: 'el apartado');
      expect(byRef['gear-rope']!.undecided, isTrue, reason: 'la línea');
      expect(byRef['gear-apple_boxes']!.undecided, isTrue, reason: 'cantidad');
      expect(byRef['gear-bounce_3']!.undecided, isTrue, reason: 'pregunta');
      expect(byRef['gear-floppy']!.undecided, isFalse);
      expect(byRef['arri_skypanel_s60']!.undecided, isFalse);
    });

    test('las aclaraciones se guardan', () {
      expect(byRef['gear-bounce_3']!.notes, 'palio lo incluye?');
      expect(byRef['sunnyxiao_caster_c02p']!.notes, contains('pitocho gordo'));
      expect(byRef['gear-autopole']!.notes, contains('4m y 3m'));
      expect(byRef['gear-magic_arm']!.notes, contains('8 + 4'));
      expect(byRef['gear-practical_mix']!.notes, contains('filamento?'));
      expect(byRef['gear-ben_male_16']!.notes, isNull);
    });
  });

  test('otras formas de escribir la cantidad y los apartados', () {
    final r = reader.read(
      'Hierros:\n- 4 combos\n- Palio 3 x 3 x2\n– Superclamp x 6\n'
      '• Palio 5x5 x1\nGelatinas\n- 1/4 CTO x3\n- Cosa rara',
    );
    expect(
      [for (final l in r.lines) (l.entry?.ref ?? l.name, l.quantity)],
      [
        ('gear-combo', 4),
        ('gear-butterfly_3', 2),
        ('gear-superclamp', 6),
        // Una medida que no está no se cambia por otra parecida.
        ('Palio 5x5', 1),
        ('1/4 CTO', 3),
        ('Cosa rara', 0),
      ],
    );
    expect(r.lines[4].block, MaterialBlock.gels);
  });

  test('volver a pegarla no duplica ni pisa lo del gaffer', () async {
    final first = await save(real);
    expect(first.added, reader.read(real).lines.length);
    expect(await save(real), (added: 0, updated: 0));

    var combo = (await saved()).firstWhere(
      (l) => l.item.catalogRef == 'gear-combo',
    );
    await db.updateMaterialItem(
      combo.item,
      quantity: 8,
      status: 'ordered',
      house: 'La casa',
      notes: 'mía',
    );
    final v6 = await save(real.replaceFirst('Combo x8', 'Combo x6'));
    expect(v6, (added: 0, updated: 1));
    combo = (await saved()).firstWhere(
      (l) => l.item.catalogRef == 'gear-combo',
    );
    expect(combo.item.quantity, 6);
    expect(
      (combo.item.status, combo.item.house, combo.item.notes),
      ('ordered', 'La casa', 'mía'),
    );
  });

  test('un foco sin modelo se decide después y la v6 lo reconoce', () async {
    await save(real);
    final before = MaterialTotals.of(await saved());
    var line = (await saved()).firstWhere((l) => l.name.startsWith('Led con'));
    expect(line.undecided, isTrue);
    expect(before.unknownDraw, greaterThanOrEqualTo(2));

    final storm = MaterialEntry.light(
      catalog.firstWhere((l) => l.ref == 'aputure_storm_400x'),
    );
    await db.linkMaterialItem(
      line.item,
      block: storm.block.code,
      kind: storm.kind,
      catalogRef: storm.ref,
      name: storm.name,
      specsJson: storm.snapshot,
    );
    line = (await saved()).firstWhere((l) => l.light?.ref == storm.ref);
    expect(line.item.quantity, 2);
    expect(line.undecided, isFalse);
    expect(line.item.notes, 'Se pidió como: Led con montura bowens 400w');
    expect(
      MaterialTotals.of(await saved()).watts,
      before.watts + 2 * storm.light!.drawW,
    );
    expect((await save(real)).added, 0);
    // Y sumar otra desde el catálogo va a esa misma línea.
    await db.addCatalogMaterial(
      projectId,
      uid: storm.uid,
      block: storm.block.code,
      catalogRef: storm.ref,
      name: storm.name,
      kind: storm.kind,
    );
    expect(
      [
        for (final l in await saved())
          if (l.light?.ref == storm.ref) l.item.quantity,
      ],
      [3],
    );
  });

  test('el catálogo de utensilios es coherente', () {
    final ids = <String>{};
    for (final g in GearCatalog.all) {
      expect(ids.add(g.id), isTrue, reason: g.id);
      expect(g.block.kinds, contains(g.kind), reason: g.id);
      expect(g.aliases, isNotEmpty, reason: g.id);
      // Un dato con cifras siempre dice de dónde sale.
      if (g.payloadKg != null || g.weightKg != null || g.maxM != null) {
        expect(g.reference, isNotNull, reason: g.id);
        expect(g.origin, isNotNull, reason: g.id);
        expect(Uri.parse(g.sourceUrl!).scheme, 'https', reason: g.id);
      }
      for (final a in g.aliases) {
        expect(reader.match(a)?.ref, g.ref, reason: '${g.id}: «$a»');
      }
    }
  });
}
