import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/features/equipment/material/material_export.dart';
import 'package:iris_dp/features/equipment/material/material_gear.dart';
import 'package:iris_dp/features/equipment/material/material_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => GearCatalog.load(File('assets/catalog/gear.json').readAsStringSync()),
  );

  MaterialLine line(
    String name, {
    String block = 'rigging',
    String? kind = 'clamps',
    int quantity = 1,
    String status = 'pending',
    String? ref,
    String? notes,
  }) => MaterialLine(
    MaterialItem(
      id: 1,
      uid: name,
      projectId: 1,
      block: block,
      kind: kind,
      catalogRef: ref,
      name: name,
      quantity: quantity,
      status: status,
      notes: notes,
      sortOrder: 0,
    ),
    gear: GearCatalog.of(ref),
  );

  late final lines = [
    line('Saco', block: 'grip', kind: 'sandbags', quantity: 12),
    line('Big ben', quantity: 8, ref: 'gear-ben_male_28'),
    line('Tela *rara* <6x6>', block: 'diffusion', kind: 'futuro', quantity: 0),
  ];

  test('por bloques, sin perder ninguna línea y marcando lo que falta', () {
    final doc = MaterialExport.document(
      project: 'P',
      lines: lines,
      date: DateTime(2027, 2, 12),
    );
    expect(doc.sections.map((s) => s.title), [
      'HIERROS · PINZAS Y GARRAS',
      'GRIP · SACOS',
      'DIFUSIÓN Y TELAS',
    ]);
    expect(doc.sections.expand((s) => s.rows), hasLength(3));
    final cloth = doc.sections.last.rows.single;
    expect(cloth.cells['qty'], '?');
    expect(cloth.cells['status'], 'Por definir');
    expect(cloth.fill, isNotNull);
    expect(doc.subtitle, contains('12/02/2027'));
    // Sin casas apuntadas no hay una columna vacía.
    expect(doc.columns.map((c) => c.key), isNot(contains('house')));
  });

  test('solo lo que falta por definir', () {
    final doc = MaterialExport.document(
      project: 'P',
      lines: lines,
      date: DateTime(2027, 2, 12),
      onlyUndecided: true,
    );
    expect(doc.sections.expand((s) => s.rows), hasLength(1));
  });

  test('PDF y Word válidos, con los nombres tal cual', () async {
    final doc = MaterialExport.document(
      project: 'P',
      lines: lines,
      date: DateTime(2027, 2, 12),
    );
    final pdf = await MaterialExport.build(doc, word: false);
    expect(ascii.decode(pdf.sublist(0, 4)), '%PDF');
    final word = await MaterialExport.build(doc, word: true);
    final xml = utf8.decode(
      ZipDecoder().decodeBytes(word).findFile('word/document.xml')!.content
          as List<int>,
    );
    expect(xml, contains('Tela *rara* &lt;6x6&gt;'));
    expect(xml, contains('Big ben macho de 28'));
  });
}
