import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/utils/pdf_export_fonts.dart';
import '../../../shared/technical_script_export/technical_script_doc.dart';
import '../../../shared/technical_script_export/technical_script_docx.dart';
import '../../camera_plan/plan_gear_list.dart';
import '../material/material_models.dart';
import 'rig_plan.dart';

/// Los pasos de un montaje en papel, cada uno con su imagen, para repartirlos
/// a los eléctricos. [stills] va a la par que los pasos (JPEG); uno vacío
/// deja el paso sin imagen.
abstract final class RigPlanExport {
  static String facts(RigPlan plan) => [
    '${plan.size} m',
    '${plan.count} × ${plan.fixture.name}',
    'Altura final ${formatNumber(plan.highM)} m',
    if (plan.watts != null)
      '${formatWatts(plan.watts!)} (${formatAmps(plan.watts!)} a 230 V)',
  ].join('  ·  ');

  static Future<Uint8List> pdf({
    required String project,
    required RigPlan plan,
    required List<Uint8List?> stills,
  }) async {
    final fonts = await PdfExportFonts.loadFamily('Inter');
    final doc = pw.Document();
    const soft = PdfColor.fromInt(0xFF5B6168);
    doc.addPage(
      pw.MultiPage(
        theme: PdfExportFonts.familyTheme(fonts),
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            '${plan.name} · ${context.pageNumber} de ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: soft),
          ),
        ),
        build: (context) => [
          pw.Text(
            plan.name,
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            '$project  ·  ${facts(plan)}',
            style: const pw.TextStyle(fontSize: 9, color: soft),
          ),
          pw.SizedBox(height: 12),
          for (final (i, step) in plan.steps.indexed)
            // Un paso no se parte entre dos páginas.
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 8),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  top: pw.BorderSide(
                    color: PdfColor.fromInt(0xFFD5D9DD),
                    width: 0.7,
                  ),
                ),
              ),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (i < stills.length && stills[i] != null) ...[
                    pw.Image(pw.MemoryImage(stills[i]!), width: 232),
                    pw.SizedBox(width: 14),
                  ],
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          '${i + 1}. ${plan.titleOf(step)}',
                          style: pw.TextStyle(
                            fontSize: 13,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.SizedBox(height: 5),
                        pw.Text(
                          plan.textOf(step),
                          style: const pw.TextStyle(
                            fontSize: 10,
                            lineSpacing: 2,
                          ),
                        ),
                        if (plan.checkOf(step) case final check?) ...[
                          pw.SizedBox(height: 7),
                          pw.Text(
                            'Comprobar',
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              fontWeight: pw.FontWeight.bold,
                              color: const PdfColor.fromInt(0xFFB5520A),
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            check,
                            style: const pw.TextStyle(
                              fontSize: 9.5,
                              lineSpacing: 1.8,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> word({
    required String project,
    required RigPlan plan,
    required List<Uint8List?> stills,
  }) async => TechnicalScriptDocxExporter.buildBytes(
    TechnicalScriptDoc(
      title: plan.name,
      subtitle: '$project  ·  ${facts(plan)}',
      includeIndex: false,
      landscape: false,
      markup: false,
      fontSize: 10,
      columns: const [
        ScriptDocColumn('n', 'PASO', 620, centered: true),
        ScriptDocColumn('ref', 'IMAGEN', 4300, centered: true),
        ScriptDocColumn('what', 'QUÉ HACEMOS', 3000),
        ScriptDocColumn('check', 'COMPROBAR', 2100),
      ],
      sections: [
        ScriptDocSection(
          title: 'PASOS',
          headerFill: 0xE3E6E9,
          rows: [
            for (final (i, step) in plan.steps.indexed)
              ScriptDocRow(
                cells: {
                  'n': '${i + 1}',
                  'what': '${plan.titleOf(step)}\n${plan.textOf(step)}',
                  'check': plan.checkOf(step) ?? '',
                },
                images: [if (i < stills.length) ?stills[i]],
              ),
          ],
        ),
      ],
    ),
    fonts: await DocxFontFiles.load('Inter'),
  );
}
