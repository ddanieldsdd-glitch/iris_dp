import 'dart:typed_data';

import '../../../shared/pdf_export/technical_script_pdf.dart';
import '../../../shared/technical_script_export/technical_script_doc.dart';
import '../../../shared/technical_script_export/technical_script_docx.dart';
import '../../camera_plan/plan_gear_list.dart';
import 'material_models.dart';
import 'material_widgets.dart';

/// La lista de material en papel, para mandarla a la casa de alquiler o a
/// producción: una tabla por apartado, con lo que falta por definir marcado.
abstract final class MaterialExport {
  static const _headerFill = 0xE3E6E9;
  static const _undecidedFill = 0xFFF1C9;

  static TechnicalScriptDoc document({
    required String project,
    required List<MaterialLine> lines,
    required DateTime date,
    bool onlyUndecided = false,
  }) {
    final shown = onlyUndecided
        ? lines.where((l) => l.undecided).toList()
        : lines;
    final totals = MaterialTotals.of(shown);
    final houses = shown.any((l) => (l.item.house ?? '').trim().isNotEmpty);
    final byPart = <(MaterialBlock, String?), List<MaterialLine>>{};
    for (final block in MaterialBlock.values) {
      final own = shown.where((l) => l.block == block);
      for (final kind in [...block.kinds.keys, null]) {
        final part = [
          for (final l in own)
            // Un apartado que no se conoce va con los que no tienen.
            if ((block.kinds.containsKey(l.item.kind) ? l.item.kind : null) ==
                kind)
              l,
        ];
        if (part.isNotEmpty) byPart[(block, kind)] = part;
      }
    }
    String two(int n) => n.toString().padLeft(2, '0');
    return TechnicalScriptDoc(
      title: 'Lista de material · $project',
      subtitle: [
        '${two(date.day)}/${two(date.month)}/${date.year}',
        if (onlyUndecided) 'Solo lo que falta por definir',
        '${totals.units} unidades',
        if (totals.watts > 0)
          '${formatWatts(totals.watts)} (${formatAmps(totals.watts)} a 230 V)',
        if (totals.undecided > 0) '${totals.undecided} por definir (amarillo)',
        if (totals.unknownDraw > 0)
          '${totals.unknownDraw} luces sin modelo: su consumo no está sumado',
        if (totals.nominal > 0)
          '${totals.nominal} ud. contadas con su potencia nominal',
      ].join('  ·  '),
      includeIndex: false,
      landscape: false,
      markup: false,
      columns: [
        const ScriptDocColumn('qty', 'UD.', 520, centered: true),
        const ScriptDocColumn('name', 'MATERIAL', 3300),
        const ScriptDocColumn('notes', 'NOTAS', 2600),
        if (houses) const ScriptDocColumn('house', 'CASA', 1300),
        const ScriptDocColumn('draw', 'CONSUMO', 1050, centered: true),
        const ScriptDocColumn('status', 'ESTADO', 1150, centered: true),
      ],
      sections: [
        for (final MapEntry(key: (block, kind), value: part) in byPart.entries)
          ScriptDocSection(
            title: [
              block.label,
              if (kind != null) block.kinds[kind]!,
            ].join(' · ').toUpperCase(),
            headerFill: _headerFill,
            rows: [
              for (final l in part)
                ScriptDocRow(
                  fill: l.undecided ? _undecidedFill : null,
                  cells: {
                    'qty': quantityLabel(l.item.quantity),
                    'name': [l.name, ?l.summary].join('\n'),
                    'notes': l.item.notes ?? '',
                    'house': l.item.house ?? '',
                    'draw': l.unitDrawW == null || l.unitDrawW == 0
                        ? ''
                        : formatWatts(
                            l.unitDrawW! *
                                (l.item.quantity == 0 ? 1 : l.item.quantity),
                          ),
                    'status': l.undecided
                        ? MaterialStatus.undecided.label
                        : l.status.label,
                  },
                ),
            ],
          ),
      ],
    );
  }

  static Future<Uint8List> build(
    TechnicalScriptDoc doc, {
    required bool word,
  }) async => word
      ? TechnicalScriptDocxExporter.buildBytes(
          doc,
          fonts: await DocxFontFiles.load(doc.fontFamily),
        )
      : TechnicalScriptPdfExporter.buildBytes(doc);
}
