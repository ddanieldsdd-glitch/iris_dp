import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' show Offset, Rect, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/utils/export_cancel.dart';
import 'package:iris_dp/features/notebooks/notebook_models.dart';
import 'package:iris_dp/features/notebooks/notebook_page_editor.dart';
import 'package:iris_dp/features/notebooks/notebook_pdf.dart';
import 'package:iris_dp/features/notebooks/notebook_store.dart';
import 'package:iris_dp/shared/annotations/annotation_boxes.dart';
import 'package:iris_dp/shared/annotations/annotation_document.dart';
import 'package:iris_dp/shared/annotations/sketch_pad.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:pdfrx/pdfrx.dart' as rx;
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

class _TempDocs extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String root;
  _TempDocs(this.root);

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// Los cuadernos en PDF: qué hojas, en qué orden, con qué índice y con el
/// texto que se busca en su sitio.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late NotebookStore store;
  late int project;

  setUp(() async {
    final docs = Directory.systemTemp.createTempSync('cuadernos_pdf');
    addTearDown(() => docs.deleteSync(recursive: true));
    PathProviderPlatform.instance = _TempDocs(docs.path);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    project = await db
        .into(db.projects)
        .insert(ProjectsCompanion.insert(name: 'La caseta'));
    store = NotebookStore(db);
  });

  NotebookPlace site(String set) => NotebookPlace(
    area: NotebookArea.site,
    siteUid: 'caseta',
    notebookName: 'CASETA',
    sectionFor: NotebookLink(
      type: NotebookLinkType.set,
      uid: set,
      label: set.toUpperCase(),
    ),
  );

  Future<sf.PdfDocument> build(
    Set<String> uids, {
    bool index = true,
    bool footer = true,
  }) async {
    await store.registerImages(project);
    final data = await store.load(project);
    final bytes = await NotebookPdf(
      store,
      data,
      'La caseta',
    ).build(uids, index: index, footer: footer);
    final out = Platform.environment['PDF_DIR'];
    if (out != null) {
      File('$out/cuaderno_${uids.length}.pdf').writeAsBytesSync(bytes);
    }
    final doc = sf.PdfDocument(inputBytes: bytes);
    addTearDown(doc.dispose);
    return doc;
  }

  String text(sf.PdfDocument doc, int page) => sf.PdfTextExtractor(doc)
      .extractText(startPageIndex: page, endPageIndex: page)
      .replaceAll(RegExp(r'\s+'), ' ');

  test(
    'índice, orden de los cuadernos, número de página y apaisadas',
    () async {
      final general = await store.createPage(
        project,
        place: const NotebookPlace(area: NotebookArea.general),
        title: 'Ideas sueltas',
      );
      final a = await store.createPage(
        project,
        place: site('cocina'),
        title: 'Top light',
        document: notebookTextDocument(
          'Entrar con el 1200 por la ventana, rebotado.\nComprobar el andamio.',
        ),
      );
      final b = await store.createPage(
        project,
        place: site('patio'),
        title: 'Noche americana',
        aspectRatio: NotebookStore.landscape,
      );
      await store.updatePage(project, b.uid, question: true);

      final doc = await build({b.uid, a.uid, general.uid});
      expect(doc.pages.count, 4);
      final index = text(doc, 0);
      expect(index, contains('Cuadernos'));
      expect(index, contains('3 hojas'));
      for (final (title, page) in [
        ('Ideas sueltas', 2),
        ('Top light', 3),
        ('Noche americana', 4),
      ]) {
        expect(index, contains(title));
        // Lo que dice el índice está en esa página.
        expect(text(doc, page - 1), contains(title));
        expect(text(doc, page - 1).trim(), contains('$page'));
      }
      expect(index, contains('Duda'));
      final wide = doc.pages[3].size;
      expect(wide.width, greaterThan(wide.height));
      // Con sus marcadores: cuaderno › apartado › hoja.
      expect(doc.bookmarks.count, 2);

      final section = await build({a.uid});
      expect(section.pages.count, 1, reason: 'una hoja sola no lleva índice');
      expect((await build({a.uid, b.uid}, index: false)).pages.count, 2);
    },
  );

  test('lo escrito a teclado se busca y cae en su renglón', () async {
    const size = Size(1654, 2339);
    final page = await store.createPage(
      project,
      title: 'Nota',
      document: NotebookStore.blankDocument().copyWith(
        boxes: const [
          AnnotationBox(
            id: 't',
            text: 'Señal a contar tres.\nApagado del fluorescente',
            x: 0.5,
            y: 0.5,
            width: 0.6,
          ),
        ],
      ),
    );
    final doc = await build({page.uid}, footer: false);
    expect(text(doc, 0), contains('Señal a contar tres.'));
    final found = sf.PdfTextExtractor(doc).findText(['fluorescente']);
    expect(found, hasLength(1));
    final box = store.readDocument(page)!.boxes.single;
    final lines = AnnotationBoxes.textLines(box, size);
    expect(lines.map((l) => l.$1), [
      'Señal a contar tres.',
      'Apagado del fluorescente',
    ]);
    final s = AnnotationBoxes.boxSize(box, size);
    final corner = Offset(
      box.x * size.width - s.width / 2,
      box.y * size.height - s.height / 2,
    );
    final line = lines.last.$2.shift(corner);
    final k = doc.pages[0].size.width / size.width;
    final expected = Rect.fromLTRB(
      line.left * k,
      line.top * k,
      line.right * k,
      line.bottom * k,
    );
    expect(expected.inflate(6).contains(found.single.bounds.center), isTrue);
  });

  test(
    'un apartado largo: el índice ocupa varias páginas y cuadra',
    () async {
      final uids = <String>{};
      late NotebookPageRow last;
      final tiny = await store.createPage(project, title: 'Hoja 0');
      uids.add(tiny.uid);
      last = tiny;
      for (var i = 1; i < 45; i++) {
        final uid = 'h$i';
        await db
            .into(db.notebookPages)
            .insert(
              last
                  .toCompanion(false)
                  .copyWith(
                    id: const Value.absent(),
                    uid: Value(uid),
                    title: Value('Hoja $i'),
                    sortOrder: Value(i),
                  ),
            );
        uids.add(uid);
      }
      final doc = await build(uids);
      final first = doc.pages.count - 45;
      expect(first, greaterThan(1));
      expect(text(doc, first), contains('Hoja 0'));
      expect(text(doc, doc.pages.count - 1), contains('Hoja 44'));
      expect(text(doc, first - 1), contains('${doc.pages.count}'));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('sin los trazos sale la imagen guardada; sin nada, lo dice', () async {
    final a = await store.createPage(project, title: 'Con imagen');
    final b = await store.createPage(project, title: 'Sin bajar');
    File(sketchSidecarPath(a.imagePath!)).deleteSync();
    File(sketchSidecarPath(b.imagePath!)).deleteSync();
    File(b.imagePath!).deleteSync();
    final doc = await build({a.uid, b.uid}, index: false);
    expect(text(doc, 0), isNot(contains('aún no ha llegado')));
    expect(text(doc, 1), contains('aún no ha llegado'));
  });

  test('se puede cortar a medias', () async {
    final a = await store.createPage(project);
    final b = await store.createPage(project);
    final data = await store.load(project);
    var done = 0;
    await expectLater(
      ExportCancel.run(
        () => done > 0,
        () => NotebookPdf(
          store,
          data,
          '',
        ).build({a.uid, b.uid}, onProgress: (n, _) => done = n),
      ),
      throwsA(isA<ExportCancelled>()),
    );
  });

  test('con una imagen colocada girada y un trazo', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 300, 200),
      ui.Paint()..color = const ui.Color(0xFF22506E),
    );
    final image = await recorder.endRecording().toImage(300, 200);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final page = await store.createPage(project, title: 'Esquema');
    final box = (await store.addImage(
      project,
      ownerUid: page.uid,
      bytes: png!.buffer.asUint8List(),
      extension: 'png',
    ))!;
    await store.registerImages(project);
    await store.saveDrawing(
      page,
      NotebookStore.blankDocument(AnnotationRuling.grid).copyWith(
        boxes: [
          box.copyWith(rotation: 0.2, y: 0.3),
          const AnnotationBox(
            id: 't',
            text: 'Texto girado\nen dos renglones',
            rotation: 0.3,
            y: 0.65,
            fontSize: 0.04,
          ),
        ],
      ),
    );
    final other = await store.createPage(project, after: page, title: 'Otra');
    final doc = await build({page.uid, other.uid, 'x', 'y'});
    expect(text(doc, 1), contains('Texto girado'));

    // Y se ve: el PDF pintado tiene el azul de la imagen en su sitio.
    await store.registerImages(project);
    final bytes = await NotebookPdf(
      store,
      await store.load(project),
      '',
    ).build({page.uid}, footer: false);
    await rx.pdfrxInitialize();
    final painted = await rx.PdfDocument.openData(bytes);
    final render = (await painted.pages.single.render(
      fullWidth: 300,
      fullHeight: 424,
    ))!;
    final at = ((424 * 0.3).round() * render.width + 150) * 4;
    final bgra = render.pixels.sublist(at, at + 3);
    expect(bgra[0], closeTo(0x6E, 12));
    expect(bgra[1], closeTo(0x50, 12));
    expect(bgra[2], closeTo(0x22, 12));
    render.dispose();
    await painted.dispose();
  });
}
