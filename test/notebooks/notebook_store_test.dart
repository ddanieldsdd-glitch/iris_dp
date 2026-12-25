import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/sync/bundle_merge.dart';
import 'package:iris_dp/core/sync/media_entity_types.dart';
import 'package:iris_dp/core/sync/media_slots.dart';
import 'package:iris_dp/core/sync/notebook_bundle.dart';
import 'package:iris_dp/core/sync/project_content_bundle.dart';
import 'package:iris_dp/features/notebooks/notebook_models.dart';
import 'package:iris_dp/features/notebooks/notebook_page_editor.dart';
import 'package:iris_dp/features/notebooks/notebook_sheets.dart';
import 'package:iris_dp/features/notebooks/notebook_store.dart';
import 'package:iris_dp/features/notebooks/notebooks_screen.dart';
import 'package:iris_dp/shared/annotations/annotation_boxes.dart';
import 'package:iris_dp/shared/annotations/sketch_pad.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _TempDocs extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String root;
  _TempDocs(this.root);

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// Cuadernos: crear, ordenar, buscar, y que viajen a otro equipo sin perder
/// nada.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  late AppDatabase db;
  late NotebookStore store;
  late int project;

  Future<(AppDatabase, int)> open() async {
    final base = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(base.close);
    final id = await base
        .into(base.projects)
        .insert(ProjectsCompanion.insert(name: 'Prueba'));
    return (base, id);
  }

  setUp(() async {
    docs = Directory.systemTemp.createTempSync('cuadernos');
    addTearDown(() => docs.deleteSync(recursive: true));
    PathProviderPlatform.instance = _TempDocs(docs.path);
    (db, project) = await open();
    store = NotebookStore(db);
  });

  const site = NotebookPlace(
    area: NotebookArea.site,
    siteUid: 'caseta',
    notebookName: 'CASETA',
    sectionFor: NotebookLink(
      type: NotebookLinkType.set,
      uid: 'cocina',
      label: 'COCINA',
    ),
    links: [
      NotebookLink(type: NotebookLinkType.set, uid: 'cocina', label: 'COCINA'),
    ],
  );

  /// PNG de 1 × 2 px.
  Uint8List png() => base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFwAAAADklEQVR4nGP4zwAE'
    '/xkACP8B/0AhLC4AAAAASUVORK5CYII=',
  );

  test(
    'el cuaderno y el apartado nacen con la primera página, una vez',
    () async {
      expect((await store.load(project)).notebooks, isEmpty);
      final a = await store.createPage(project, place: site);
      final b = await store.createPage(project, place: site);
      final data = await store.load(project);
      expect(data.notebooks.single.uid, 'nb-site-caseta');
      expect(data.notebooks.single.name, 'CASETA');
      expect(data.sections.single.name, 'COCINA');
      expect(data.pagesOf('nb-site-caseta').map((p) => p.uid), [a.uid, b.uid]);
      expect(data.linkedTo(site.links), hasLength(2));
      // Con su dibujo en disco desde el principio.
      expect(File(a.imagePath!).existsSync(), isTrue);
      expect(store.readDocument(a), isNotNull);
    },
  );

  test('el cuaderno abierto: añadir, duplicar, mover, eliminar y recuperar, '
      'y se entera de lo que cambia fuera', () async {
    final a = await store.createPage(
      project,
      place: site,
      document: notebookTextDocument('Rebote al techo'),
    );
    final book = NotebookSheets(db, project, a.notebookUid);
    await book.start();
    List<String> order() => [for (final p in book.pages) p.uid];
    expect(book.name, 'CASETA');
    expect(book.pages.single.section, 'COCINA');

    final b = await book.addAfter(a.uid);
    final copy = await book.duplicate(a.uid);
    expect(order(), [a.uid, copy, b]);
    expect(book.read(copy)!.boxes.single.text, 'Rebote al techo');

    // Lo que se guarda en la copia no toca la original.
    final before = book.pages[1].revision;
    final revision = await book.save(copy, NotebookStore.blankDocument());
    expect(revision, isNot(before));
    expect(book.read(a.uid)!.boxes, hasLength(1));
    expect(book.read(copy)!.boxes, isEmpty);

    await book.move(a.uid);
    expect(order(), [copy, b, a.uid]);
    await book.move(a.uid, before: copy);
    expect(order(), [a.uid, copy, b]);

    await book.delete(copy);
    expect(order(), [a.uid, b]);
    await book.restore(copy);
    expect(order(), [a.uid, copy, b]);

    // Otra pantalla, o la sincronización, cambia un título.
    await store.updatePage(project, b, title: 'Desde fuera');
    for (var i = 0; i < 50 && book.pages.last.title != 'Desde fuera'; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(book.pages.last.title, 'Desde fuera');

    // «Deshacer» puede llegar con el cuaderno ya cerrado.
    await book.delete(b);
    book.dispose();
    await book.restore(b);
    expect((await store.load(project)).pages, hasLength(3));
  });

  test(
    'lo último son cuadernos, uno por bloc aunque tenga muchas hojas',
    () async {
      for (var i = 0; i < 3; i++) {
        await store.createPage(project, place: site);
      }
      final note = await store.createPage(project, place: NotebookPlace.inbox);
      await store.updatePage(project, note.uid, title: 'Lo más nuevo');
      final books = recentNotebooks(await store.load(project));
      expect(books.map((b) => b.pages.length), [1, 3]);
      expect(lastNotebookPage(books.first).uid, note.uid);
    },
  );

  test('una página detrás de otra hereda sitio, papel y vínculos', () async {
    final a = await store.createPage(project, place: site);
    final c = await store.createPage(project, place: site);
    final b = await store.createPage(project, after: a);
    final data = await store.load(project);
    expect(data.pagesOf(a.notebookUid).map((p) => p.uid), [
      a.uid,
      b.uid,
      c.uid,
    ]);
    expect(b.sectionUid, a.sectionUid);
    expect(b.linksJson, a.linksJson);
  });

  test(
    'arrastrar delante, llevar a otro cuaderno y eliminar sin perder',
    () async {
      final a = await store.createPage(project, place: site);
      final b = await store.createPage(project, place: site);
      final c = await store.createPage(project, place: site);
      await store.placeBefore(project, c.uid, a.uid);
      var data = await store.load(project);
      expect(data.pagesOf(a.notebookUid).map((p) => p.uid), [
        c.uid,
        a.uid,
        b.uid,
      ]);

      final own = await store.ensureNotebook(
        project,
        const NotebookPlace(area: NotebookArea.custom, notebookName: 'Ideas'),
      );
      await store.movePage(project, b.uid, notebookUid: own);
      await store.deleteNotebook(project, own);
      data = await store.load(project);
      expect(data.pagesOf('nb-inbox').single.uid, b.uid);

      await store.deleteSection(project, a.sectionUid!);
      data = await store.load(project);
      expect(data.pagesOf(a.notebookUid), hasLength(2));
      expect(data.sections, isEmpty);

      await store.deletePage(project, a.uid);
      expect((await store.load(project)).pages, hasLength(2));
      await store.restorePage(project, a.uid);
      expect((await store.load(project)).pages, hasLength(3));
    },
  );

  test('guardar escribe imagen, trazos y el texto que se busca', () async {
    final page = await store.createPage(project, place: site);
    await store.saveDrawing(
      page,
      notebookTextDocument('Rebotar el 1200x en el techo'),
    );
    final saved = (await store.page(project, page.uid))!;
    expect(saved.bodyText, 'Rebotar el 1200x en el techo');
    expect(saved.updatedAt, isNot(page.updatedAt));
    expect(store.readDocument(saved)!.boxes.single.text, contains('1200x'));
    // Sin restos del guardado.
    expect(
      File(
        saved.imagePath!,
      ).parent.listSync().where((f) => f.path.endsWith('.tmp')),
      isEmpty,
    );
  });

  test('sin sus trazos (aún por bajar) no se abre en blanco', () async {
    final page = await store.createPage(project, place: site);
    final strokes = File(sketchSidecarPath(page.imagePath!));
    strokes.writeAsStringSync('{"strokes":[');
    expect(store.readDocument(page), isNull);
    strokes.deleteSync();
    expect(store.readDocument(page), isNull);
  });

  test('busca sin acentos en títulos, textos, vínculos y apartados', () async {
    final a = await store.createPage(
      project,
      place: site,
      title: 'Persecución',
    );
    final b = await store.createPage(
      project,
      place: const NotebookPlace(
        area: NotebookArea.plan,
        links: [
          NotebookLink(
            type: NotebookLinkType.script,
            uid: 'e12',
            label: 'Esc 12 · HUIDA',
            text: 'Gala apaga la lámpara.',
          ),
        ],
      ),
      document: notebookTextDocument('Contra con el tubo'),
    );
    await store.updatePage(project, a.uid, question: true);
    final data = await store.load(project);
    List<String> find(String q) => [
      for (final p in searchNotebookPages(
        data.pages,
        q,
        notebooks: data.notebooks,
        sections: data.sections,
      ))
        p.uid,
    ];
    expect(find('persecucion'), [a.uid]);
    expect(find('LAMPARA gala'), [b.uid]);
    expect(find('tubo'), [b.uid]);
    expect(find('cocina'), [a.uid]);
    expect(find('duda'), [a.uid]);
    expect(find('12'), [b.uid]);
    expect(find('nada de esto'), isEmpty);
    // Un fragmento del guion sale también en su escena.
    expect(
      data
          .linkedTo(const [
            NotebookLink(type: NotebookLinkType.scene, uid: 'e12', label: ''),
          ])
          .single
          .uid,
      b.uid,
    );
  });

  test(
    'una imagen se copia al proyecto y se coloca por su referencia',
    () async {
      final page = await store.createPage(project, place: site);
      final box = (await store.addImage(
        project,
        ownerUid: page.uid,
        bytes: png(),
        extension: 'png',
      ))!;
      expect(box.ratio, 2);
      final row = await db.select(db.notebookImages).getSingle();
      expect(row.uid, box.imageRef);
      expect(row.path, endsWith('.png'));
      expect(AnnotationImageFiles.isMissing(box.imageRef!), isFalse);
      expect(
        await store.addImage(
          project,
          ownerUid: page.uid,
          bytes: Uint8List.fromList([1, 2, 3]),
          extension: 'png',
        ),
        isNull,
      );
    },
  );

  group('sincronización', () {
    test(
      'viaja entera; ausente no borra; volver a importar no cambia',
      () async {
        final page = await store.createPage(project, place: site, title: 'Uno');
        await store.addImage(
          project,
          ownerUid: page.uid,
          bytes: png(),
          extension: 'png',
        );
        final bundle = await NotebookBundle.export(db, project);
        expect(bundle.keys, unorderedEquals(NotebookBundle.collections));
        expect(jsonEncode(bundle), isNot(contains('"projectId"')));

        final (other, otherId) = await open();
        await NotebookBundle.import(other, otherId, bundle);
        await NotebookBundle.import(other, otherId, bundle);
        expect(await NotebookBundle.export(other, otherId), bundle);
        await NotebookBundle.import(other, otherId, {});
        expect(await NotebookBundle.export(other, otherId), bundle);

        await store.deletePage(project, page.uid);
        await NotebookBundle.import(
          other,
          otherId,
          await NotebookBundle.export(db, project),
        );
        expect((await NotebookStore(other).load(otherId)).pages, isEmpty);
      },
    );

    test(
      'la ruta de aquí se queda si la que llega es de otro equipo',
      () async {
        final page = await store.createPage(project, place: site);
        final bundle = await NotebookBundle.export(db, project);
        final pages = bundle['notebookPages'] as List;
        (pages.single as Map)['imagePath'] = '/otro/equipo/pagina.png';
        (pages.single as Map)['title'] = 'Desde el iPad';
        await NotebookBundle.import(db, project, bundle);
        final here = (await store.page(project, page.uid))!;
        expect(here.title, 'Desde el iPad');
        expect(here.imagePath, page.imagePath);
      },
    );

    test('va en el proyecto y cada equipo puede tocar otra página', () async {
      final a = await store.createPage(project, place: site, title: 'A');
      final b = await store.createPage(project, place: site, title: 'B');
      final base = await ProjectContentBundle.export(db, project);
      expect(base['notebookPages'], hasLength(2));

      Map<String, dynamic> edited(String uid, String title) {
        final copy = jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
        for (final p in copy['notebookPages'] as List) {
          if ((p as Map)['uid'] == uid) p['title'] = title;
        }
        return copy;
      }

      final merge = BundleMerge.merge(
        baseLocal: base,
        baseCloud: base,
        local: edited(a.uid, 'A del Mac'),
        newer: MergeSide.cloud,
        cloud: edited(b.uid, 'B del iPad'),
      );
      expect(merge.discards, isEmpty);
      expect(
        {for (final p in merge.merged['notebookPages'] as List) p['title']},
        {'A del Mac', 'B del iPad'},
      );
    });

    test('páginas e imágenes tienen su hueco para subir', () async {
      final page = await store.createPage(project, place: site);
      final slot = mediaSlotFor(MediaEntityType.notebookPage)!;
      Future<int> rows() async =>
          (await db
                  .customSelect(
                    slot.selectForProject,
                    variables: [Variable.withInt(project)],
                  )
                  .get())
              .length;
      expect(await rows(), 1);
      await store.deletePage(project, page.uid);
      expect(await rows(), 0);
      expect(mediaSlotFor(MediaEntityType.notebookImage), isNotNull);
    });
  });

  test('borrar el proyecto se lleva sus cuadernos', () async {
    await store.createPage(project, place: site);
    await db.deleteProjectFully(project);
    expect(await db.select(db.notebookPages).get(), isEmpty);
    expect(await db.select(db.notebooks).get(), isEmpty);
  });
}
