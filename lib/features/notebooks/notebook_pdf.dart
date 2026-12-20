import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/database/app_database.dart';
import '../../core/utils/export_cancel.dart';
import '../../core/utils/pdf_export_fonts.dart';
import '../../core/utils/pdf_safe_image.dart';
import '../../shared/annotations/annotation_boxes.dart';
import '../../shared/annotations/annotation_document.dart';
import '../../shared/annotations/annotation_raster.dart';
import '../../shared/pdf_export/pdf_page_count.dart';
import 'notebook_models.dart';
import 'notebook_store.dart';

/// Una hoja del PDF con su sitio en los cuadernos.
class _Sheet {
  final NotebookPageRow page;
  final String book;
  final String? section;

  const _Sheet(this.page, this.book, this.section);

  String get where => [book, ?section].join(' · ');
}

/// Los cuadernos en PDF (docs/PLAN_BLOC.md, CC.3): una hoja por página en A4,
/// con índice. El dibujo va como imagen; lo escrito a teclado, además, como
/// texto invisible encima, para poder buscarlo y copiarlo.
class NotebookPdf {
  final NotebookStore store;
  final NotebookData data;
  final String projectName;

  const NotebookPdf(this.store, this.data, this.projectName);

  /// Píxeles del lado corto: unos 200 por pulgada en A4.
  static const _shortSide = 1654.0;
  static const _footer = 26.0;
  static const _soft = PdfColor.fromInt(0xFF6E6E73);
  static const _line = PdfColor.fromInt(0xFFD1D1D6);

  /// [uids] en el orden de los cuadernos.
  static List<NotebookPageRow> ordered(NotebookData data, Set<String> uids) => [
    for (final book in data.notebooks)
      for (final page in data.pagesOf(book.uid))
        if (uids.contains(page.uid)) page,
  ];

  Future<Uint8List> build(
    Set<String> uids, {
    bool index = true,
    bool footer = true,
    void Function(int done, int total)? onProgress,
  }) async {
    final sheets = [
      for (final page in ordered(data, uids))
        _Sheet(
          page,
          data.notebook(page.notebookUid)?.name ?? 'Cuaderno',
          data.section(page.sectionUid)?.name,
        ),
    ];
    if (sheets.isEmpty) throw StateError('No hay hojas que exportar');
    final fonts = await PdfExportFonts.load();
    final theme = PdfExportFonts.theme(
      regular: fonts.regular,
      bold: fonts.bold,
    );

    // El índice se monta dos veces: la primera, para saber cuánto ocupa.
    final withIndex = index && sheets.length > 1;
    var first = 1;
    if (withIndex) {
      final draft = pw.Document();
      _addIndex(draft, theme, sheets, first: 1);
      first = countPdfPages(await draft.save()) + 1;
    }
    final doc = pw.Document(
      title: '$projectName · ${_title(sheets)}',
      creator: 'IRIS',
    );
    if (withIndex) _addIndex(doc, theme, sheets, first: first);

    _Sheet? previous;
    for (final (i, sheet) in sheets.indexed) {
      ExportCancel.check();
      onProgress?.call(i, sheets.length);
      await _addSheet(
        doc,
        theme,
        sheet,
        previous: previous,
        several: sheets.any((s) => s.book != sheets.first.book),
        footer: footer,
        number: first + i,
      );
      previous = sheet;
    }
    onProgress?.call(sheets.length, sheets.length);
    ExportCancel.check();
    return doc.save();
  }

  static String _title(List<_Sheet> sheets) {
    final books = {for (final s in sheets) s.book};
    if (books.length > 1) return 'Cuadernos';
    final sections = {for (final s in sheets) s.section};
    return sections.length == 1 ? sheets.first.where : books.single;
  }

  static List<String> _notes(NotebookPageRow page) => [
    for (final link in page.links)
      if (link.type == NotebookLinkType.script && link.text != null)
        '${link.label}: «${_short(link.text!)}»'
      else
        link.label,
  ];

  static String _short(String text) {
    final line = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    return line.length > 70 ? '${line.substring(0, 70)}…' : line;
  }

  static List<String> _marks(NotebookPageRow page) => [
    if (page.question) 'Duda',
    if (page.toClean) 'Por pasar a limpio',
  ];

  // ─── Índice ───────────────────────────────────────────────────────────────

  void _addIndex(
    pw.Document doc,
    pw.ThemeData theme,
    List<_Sheet> sheets, {
    required int first,
  }) {
    const soft = pw.TextStyle(fontSize: 8.5, color: _soft);
    final rows = <pw.Widget>[];
    final books = {for (final s in sheets) s.book};
    _Sheet? previous;
    for (final (i, sheet) in sheets.indexed) {
      if (books.length > 1 &&
          sheet.page.notebookUid != previous?.page.notebookUid) {
        rows.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 16, bottom: 2),
            child: pw.Text(
              sheet.book,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
          ),
        );
      }
      if (sheet.section != null &&
          (sheet.page.sectionUid != previous?.page.sectionUid ||
              sheet.page.notebookUid != previous?.page.notebookUid)) {
        rows.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 10, bottom: 2),
            child: pw.Text(
              sheet.section!,
              style: pw.TextStyle(
                fontSize: 10.5,
                fontWeight: pw.FontWeight.bold,
                color: _soft,
              ),
            ),
          ),
        );
      }
      final detail = [..._marks(sheet.page), ..._notes(sheet.page)];
      rows.add(
        pw.Link(
          destination: 'hoja-${sheet.page.uid}',
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(vertical: 5),
            decoration: const pw.BoxDecoration(
              border: pw.Border(bottom: pw.BorderSide(color: _line, width: .5)),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        sheet.page.displayTitle,
                        style: const pw.TextStyle(fontSize: 10.5),
                      ),
                      if (detail.isNotEmpty)
                        pw.Text(detail.join('  ·  '), style: soft),
                    ],
                  ),
                ),
                pw.SizedBox(width: 16),
                pw.Text(
                  '${first + i}',
                  style: const pw.TextStyle(fontSize: 10.5),
                ),
              ],
            ),
          ),
        ),
      );
      previous = sheet;
    }
    final now = DateTime.now();
    doc.addPage(
      pw.MultiPage(
        theme: theme,
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(44, 44, 44, 36),
        maxPages: 1000,
        build: (_) => [
          pw.Text(projectName.toUpperCase(), style: soft),
          pw.SizedBox(height: 4),
          pw.Text(
            _title(sheets),
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            '${sheets.length} hojas  ·  '
            '${now.day}/${now.month}/${now.year}',
            style: soft,
          ),
          pw.SizedBox(height: 14),
          ...rows,
        ],
      ),
    );
  }

  // ─── Hojas ────────────────────────────────────────────────────────────────

  Future<void> _addSheet(
    pw.Document doc,
    pw.ThemeData theme,
    _Sheet sheet, {
    required _Sheet? previous,
    required bool several,
    required bool footer,
    required int number,
  }) async {
    final page = sheet.page;
    final aspect = page.aspectRatio;
    final format = aspect > 1
        ? PdfPageFormat.a4.landscape
        : PdfPageFormat.a4.portrait;
    final band = footer ? _footer : 0.0;
    final fit = math.min(format.width, (format.height - band) * aspect);
    final size = PdfPoint(fit, fit / aspect);

    final document = store.readDocument(page);
    final pixels = aspect > 1
        ? Size((_shortSide * aspect).roundToDouble(), _shortSide)
        : Size(_shortSide, (_shortSide / aspect).roundToDouble());
    final image = document != null
        ? await AnnotationRaster.toJpeg(document, size: pixels)
        // Sin sus trazos, al menos la imagen guardada.
        : await PdfSafeImage.loadFromPathMaxEdge(page.imagePath, maxEdge: 2400);

    final newBook = previous?.page.notebookUid != page.notebookUid;
    final newSection = newBook || previous?.page.sectionUid != page.sectionUid;
    final deep = several ? 1 : 0;
    doc.addPage(
      pw.Page(
        theme: theme,
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            // Da su tamaño a la pila: sin él, recorta todo lo demás.
            pw.SizedBox(width: format.width, height: format.height),
            if (several && newBook)
              pw.Outline(name: 'cuaderno-${page.uid}', title: sheet.book),
            if (sheet.section != null && newSection)
              pw.Outline(
                name: 'apartado-${page.uid}',
                title: sheet.section!,
                level: deep,
              ),
            pw.Outline(
              name: 'hoja-${page.uid}',
              title: page.displayTitle,
              level: deep + (sheet.section == null ? 0 : 1),
            ),
            pw.Positioned(
              left: (format.width - size.x) / 2,
              top: (format.height - band - size.y) / 2,
              child: pw.SizedBox(
                width: size.x,
                height: size.y,
                child: image == null
                    ? pw.Center(
                        child: pw.Text(
                          'Esta hoja aún no ha llegado a este equipo.',
                          style: const pw.TextStyle(color: _soft),
                        ),
                      )
                    : pw.Stack(
                        children: [
                          pw.Positioned.fill(
                            child: pw.Image(
                              pw.MemoryImage(image),
                              fit: pw.BoxFit.fill,
                            ),
                          ),
                          if (document != null)
                            ..._hiddenText(document, size, pixels),
                        ],
                      ),
              ),
            ),
            if (footer)
              pw.Positioned(
                left: 24,
                right: 24,
                bottom: 0,
                child: pw.SizedBox(
                  height: _footer,
                  child: _footerRow(sheet, number),
                ),
              ),
          ],
        ),
      ),
    );
  }

  pw.Widget _footerRow(_Sheet sheet, int number) {
    const style = pw.TextStyle(fontSize: 7.5, color: _soft);
    final parts = {
      sheet.page.displayTitle,
      sheet.where,
      ..._marks(sheet.page),
      // El apartado de un set ya dice el set.
      for (final link in sheet.page.links)
        if (link.label != sheet.section && link.label != sheet.book) link.label,
    };
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Expanded(
          child: pw.Text(
            parts.join('  ·  '),
            maxLines: 1,
            overflow: pw.TextOverflow.clip,
            style: style,
          ),
        ),
        pw.SizedBox(width: 16),
        pw.Text('$number', style: style),
      ],
    );
  }

  /// Lo escrito a teclado, renglón a renglón sobre el suyo, sin que se vea.
  static List<pw.Widget> _hiddenText(
    AnnotationDocument document,
    PdfPoint size,
    Size pixels,
  ) {
    final k = size.x / pixels.width;
    pw.Widget text(String value, double width, double height) => pw.SizedBox(
      width: width,
      height: height,
      child: pw.FittedBox(
        fit: pw.BoxFit.fill,
        child: pw.Text(
          value,
          maxLines: 1,
          softWrap: false,
          style: const pw.TextStyle(
            fontSize: 10,
            renderingMode: PdfTextRenderingMode.invisible,
          ),
        ),
      ),
    );
    return [
      for (final box in document.boxes)
        if (box.isText && box.text.trim().isNotEmpty)
          () {
            final s = AnnotationBoxes.boxSize(box, pixels);
            final c = AnnotationBoxes.center(box, pixels);
            return pw.Positioned(
              left: (c.dx - s.width / 2) * k,
              top: (c.dy - s.height / 2) * k,
              child: pw.Transform.rotate(
                // El PDF gira al revés que la pantalla.
                angle: -box.rotation,
                child: pw.SizedBox(
                  width: s.width * k,
                  height: s.height * k,
                  child: pw.Stack(
                    children: [
                      for (final (line, rect) in AnnotationBoxes.textLines(
                        box,
                        pixels,
                      ))
                        pw.Positioned(
                          left: rect.left * k,
                          top: rect.top * k,
                          child: text(line, rect.width * k, rect.height * k),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }(),
      for (final stamp in document.stamps)
        if ((stamp.label ?? '').trim().isNotEmpty)
          pw.Positioned(
            left: stamp.x * size.x,
            top: stamp.y * size.y,
            child: text(
              stamp.label!.trim(),
              stamp.label!.trim().length * 4.0,
              8,
            ),
          ),
    ];
  }
}
