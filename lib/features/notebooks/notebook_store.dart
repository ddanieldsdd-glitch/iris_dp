import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/painting.dart'
    show FileImage, Size, decodeImageFromList;

import '../../core/database/app_database.dart';
import '../../core/database/tables.dart' show newEntityUid;
import '../../core/utils/media_storage.dart';
import '../../shared/annotations/annotation_boxes.dart';
import '../../shared/annotations/annotation_brush_catalog.dart';
import '../../shared/annotations/annotation_document.dart';
import '../../shared/annotations/annotation_raster.dart';
import '../../shared/annotations/sketch_pad.dart';
import 'notebook_models.dart';

/// Todo lo vivo de los cuadernos de un proyecto (son cientos de filas como
/// mucho y sin dibujos dentro: se leen de una vez y se filtran aquí).
class NotebookData {
  final List<NotebookRow> notebooks;
  final List<NotebookSectionRow> sections;
  final List<NotebookPageRow> pages;

  const NotebookData({
    this.notebooks = const [],
    this.sections = const [],
    this.pages = const [],
  });

  NotebookRow? notebook(String uid) =>
      notebooks.where((n) => n.uid == uid).firstOrNull;

  NotebookSectionRow? section(String? uid) =>
      sections.where((s) => s.uid == uid).firstOrNull;

  List<NotebookSectionRow> sectionsOf(String notebookUid) => [
    for (final s in sections)
      if (s.notebookUid == notebookUid) s,
  ];

  /// Páginas de un cuaderno en orden: primero las sueltas y luego cada
  /// apartado.
  List<NotebookPageRow> pagesOf(String notebookUid) {
    final own = [
      for (final p in pages)
        if (p.notebookUid == notebookUid) p,
    ];
    final ids = {for (final s in sectionsOf(notebookUid)) s.uid};
    return [
      ...own.where((p) => !ids.contains(p.sectionUid)),
      for (final s in sectionsOf(notebookUid))
        ...own.where((p) => p.sectionUid == s.uid),
    ];
  }

  /// Páginas vinculadas a cualquiera de [links].
  List<NotebookPageRow> linkedTo(List<NotebookLink> links) => [
    for (final page in pages)
      if (page.links.any(
        (l) => links.any(
          (o) =>
              l.uid == o.uid &&
              (l.type == o.type ||
                  // Un fragmento del guion es de su escena.
                  (l.type == NotebookLinkType.script &&
                      o.type == NotebookLinkType.scene)),
        ),
      ))
        page,
  ];
}

/// Lee y escribe los cuadernos: filas en la base y dibujos en archivos.
class NotebookStore {
  final AppDatabase db;

  const NotebookStore(this.db);

  static const portrait = 1 / 1.414;
  static const landscape = 1.414;

  /// Píxeles de ancho de la imagen de una página vertical.
  static const exportWidth = 1400.0;

  static String _now() => DateTime.now().toUtc().toIso8601String();

  // ─── Lectura ──────────────────────────────────────────────────────────────

  SimpleSelectStatement<$NotebooksTable, NotebookRow> _notebooks(int id) =>
      db.select(db.notebooks)
        ..where((r) => r.projectId.equals(id) & r.deletedAt.isNull())
        ..orderBy([
          (r) => OrderingTerm.asc(r.sortOrder),
          (r) => OrderingTerm.asc(r.id),
        ]);

  SimpleSelectStatement<$NotebookSectionsTable, NotebookSectionRow> _sections(
    int id,
  ) => db.select(db.notebookSections)
    ..where((r) => r.projectId.equals(id) & r.deletedAt.isNull())
    ..orderBy([
      (r) => OrderingTerm.asc(r.sortOrder),
      (r) => OrderingTerm.asc(r.id),
    ]);

  SimpleSelectStatement<$NotebookPagesTable, NotebookPageRow> _pages(int id) =>
      db.select(db.notebookPages)
        ..where((r) => r.projectId.equals(id) & r.deletedAt.isNull())
        ..orderBy([
          (r) => OrderingTerm.asc(r.sortOrder),
          (r) => OrderingTerm.asc(r.createdAt),
        ]);

  Stream<NotebookData> watch(int projectId) {
    final notebooks = _notebooks(projectId).watch();
    final sections = _sections(projectId).watch();
    final pages = _pages(projectId).watch();
    late StreamController<NotebookData> out;
    final subs = <StreamSubscription<void>>[];
    List<NotebookRow>? n;
    List<NotebookSectionRow>? s;
    List<NotebookPageRow>? p;
    void emit() {
      if (n == null || s == null || p == null) return;
      out.add(NotebookData(notebooks: n!, sections: s!, pages: p!));
    }

    out = StreamController<NotebookData>(
      onListen: () {
        subs
          ..add(
            notebooks.listen((v) {
              n = v;
              emit();
            }, onError: out.addError),
          )
          ..add(
            sections.listen((v) {
              s = v;
              emit();
            }, onError: out.addError),
          )
          ..add(
            pages.listen((v) {
              p = v;
              emit();
            }, onError: out.addError),
          );
      },
      // Todas a la vez: si se esperan una a una, la pantalla ya cerrada deja
      // consultas vivas.
      onCancel: () {
        for (final sub in subs) {
          unawaited(sub.cancel());
        }
      },
    );
    return out.stream;
  }

  Future<NotebookData> load(int projectId) async => NotebookData(
    notebooks: await _notebooks(projectId).get(),
    sections: await _sections(projectId).get(),
    pages: await _pages(projectId).get(),
  );

  Future<NotebookPageRow?> page(int projectId, String uid) =>
      (db.select(db.notebookPages)
            ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
          .getSingleOrNull();

  /// Dice al folio dónde están aquí las imágenes colocadas del proyecto.
  Future<void> registerImages(int projectId) async {
    final rows = await (db.select(
      db.notebookImages,
    )..where((r) => r.projectId.equals(projectId))).get();
    AnnotationImageFiles.register({
      for (final r in rows)
        if (r.path.isNotEmpty && File(r.path).existsSync()) r.uid: r.path,
    });
  }

  /// El dibujo de una página, o nulo si aún no ha llegado a este equipo
  /// (abrirlo en blanco y guardarlo borraría el de los demás).
  AnnotationDocument? readDocument(NotebookPageRow page) {
    final path = page.imagePath;
    if (path == null) return blankDocument();
    if (!isEditableSketch(path)) return null;
    final document = readSketchDocument(path);
    // Un archivo a medias o dañado no es una página en blanco.
    if (document.layers.isEmpty && document.isEmpty) return null;
    return document;
  }

  static AnnotationDocument blankDocument([
    AnnotationRuling ruling = AnnotationRuling.dots,
  ]) => AnnotationDocument(
    layers: BrushCatalog.notebookStyle.layers,
    paper: BrushCatalog.notebookStyle.paper,
    ruling: ruling,
  );

  // ─── Cuadernos y apartados ────────────────────────────────────────────────

  /// El cuaderno de [place], creado (o sacado de la papelera) si hace falta.
  Future<String> ensureNotebook(int projectId, NotebookPlace place) async {
    final uid =
        place.notebookUid ??
        place.area.uid(siteUid: place.siteUid) ??
        newEntityUid();
    final existing =
        await (db.select(db.notebooks)
              ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
            .getSingleOrNull();
    if (existing != null) {
      if (existing.deletedAt != null) {
        await (db.update(db.notebooks)..where((r) => r.id.equals(existing.id)))
            .write(const NotebooksCompanion(deletedAt: Value(null)));
      }
      return uid;
    }
    final order = place.area == NotebookArea.custom
        ? 100 + await _count(db.notebooks, projectId)
        : place.area.index;
    await db
        .into(db.notebooks)
        .insert(
          NotebooksCompanion.insert(
            uid: uid,
            projectId: projectId,
            area: place.area.name,
            siteUid: Value(place.siteUid),
            name: place.notebookName ?? place.area.label,
            sortOrder: Value(order),
          ),
        );
    return uid;
  }

  Future<int> _count(TableInfo<Table, dynamic> table, int projectId) async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM ${table.actualTableName} '
          'WHERE project_id = ?',
          variables: [Variable.withInt(projectId)],
        )
        .getSingle();
    return row.read<int>('n');
  }

  Future<String> addSection(
    int projectId,
    String notebookUid, {
    required String name,
    NotebookLink? link,
  }) async {
    // El apartado de un set o una escena tiene uid fijo en su cuaderno.
    final uid = link == null
        ? newEntityUid()
        : 'sec-$notebookUid-${link.type.name}-${link.uid}';
    final existing =
        await (db.select(db.notebookSections)
              ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
            .getSingleOrNull();
    if (existing != null) {
      if (existing.deletedAt != null) {
        await (db.update(db.notebookSections)
              ..where((r) => r.id.equals(existing.id)))
            .write(const NotebookSectionsCompanion(deletedAt: Value(null)));
      }
      return uid;
    }
    await db
        .into(db.notebookSections)
        .insert(
          NotebookSectionsCompanion.insert(
            uid: uid,
            projectId: projectId,
            notebookUid: notebookUid,
            name: name,
            linkType: Value(link?.type.name),
            linkUid: Value(link?.uid),
            sortOrder: Value(await _count(db.notebookSections, projectId)),
          ),
        );
    return uid;
  }

  Future<void> renameNotebook(int projectId, String uid, String name) =>
      (db.update(db.notebooks)
            ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
          .write(NotebooksCompanion(name: Value(name)));

  Future<void> renameSection(int projectId, String uid, String name) =>
      (db.update(db.notebookSections)
            ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
          .write(NotebookSectionsCompanion(name: Value(name)));

  /// Quita un cuaderno. Sus páginas no se pierden: van a «Sin ordenar».
  Future<void> deleteNotebook(int projectId, String uid) =>
      db.transaction(() async {
        final pages =
            await (db.select(db.notebookPages)..where(
                  (r) =>
                      r.projectId.equals(projectId) &
                      r.notebookUid.equals(uid) &
                      r.deletedAt.isNull(),
                ))
                .get();
        if (pages.isNotEmpty) {
          final inbox = await ensureNotebook(projectId, NotebookPlace.inbox);
          for (final page in pages) {
            await movePage(projectId, page.uid, notebookUid: inbox);
          }
        }
        await (db.update(db.notebookSections)..where(
              (r) => r.projectId.equals(projectId) & r.notebookUid.equals(uid),
            ))
            .write(NotebookSectionsCompanion(deletedAt: Value(_now())));
        await (db.update(db.notebooks)
              ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
            .write(NotebooksCompanion(deletedAt: Value(_now())));
      });

  /// Quita un apartado; sus páginas quedan sueltas en el mismo cuaderno.
  Future<void> deleteSection(int projectId, String uid) =>
      db.transaction(() async {
        await (db.update(db.notebookPages)..where(
              (r) => r.projectId.equals(projectId) & r.sectionUid.equals(uid),
            ))
            .write(const NotebookPagesCompanion(sectionUid: Value(null)));
        await (db.update(db.notebookSections)
              ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
            .write(NotebookSectionsCompanion(deletedAt: Value(_now())));
      });

  // ─── Páginas ──────────────────────────────────────────────────────────────

  /// Crea una página en [place]. Con [after], justo detrás de esa página y
  /// con su mismo papel.
  Future<NotebookPageRow> createPage(
    int projectId, {
    NotebookPlace place = NotebookPlace.inbox,
    NotebookPageRow? after,
    String title = '',
    AnnotationDocument? document,
    double? aspectRatio,
  }) async {
    final uid = newEntityUid();
    final aspect = aspectRatio ?? after?.aspectRatio ?? portrait;
    final previous = after == null ? null : readDocument(after);
    final blank = blankDocument(previous?.ruling ?? AnnotationRuling.dots);
    final doc =
        document ??
        AnnotationDocument(
          layers: blank.layers,
          paper: previous?.paper ?? blank.paper,
          paperImage: previous?.paperImage,
          ruling: blank.ruling,
        );
    // El dibujo se escribe antes que la fila: nunca hay una página sin él.
    final path = await _writeFiles(projectId, uid, doc, aspect: aspect);
    final now = _now();
    await db.transaction(() async {
      final notebookUid =
          after?.notebookUid ?? await ensureNotebook(projectId, place);
      final sectionFor = place.sectionFor;
      final sectionUid = after != null
          ? after.sectionUid
          : place.sectionUid ??
                (sectionFor == null
                    ? null
                    : await addSection(
                        projectId,
                        notebookUid,
                        name: sectionFor.label,
                        link: sectionFor,
                      ));
      final siblings =
          await (db.select(db.notebookPages)
                ..where(
                  (r) =>
                      r.projectId.equals(projectId) &
                      r.notebookUid.equals(notebookUid) &
                      r.deletedAt.isNull(),
                )
                ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]))
              .get();
      var order = siblings.isEmpty ? 0 : siblings.last.sortOrder + 1;
      if (after != null) {
        order = after.sortOrder + 1;
        for (final s in siblings) {
          if (s.sortOrder < order || s.uid == after.uid) continue;
          await (db.update(db.notebookPages)..where((r) => r.id.equals(s.id)))
              .write(NotebookPagesCompanion(sortOrder: Value(s.sortOrder + 1)));
        }
      }
      await db
          .into(db.notebookPages)
          .insert(
            NotebookPagesCompanion.insert(
              uid: uid,
              projectId: projectId,
              notebookUid: notebookUid,
              sectionUid: Value(sectionUid),
              title: Value(title),
              aspectRatio: Value(aspect),
              imagePath: Value(path),
              bodyText: Value(notebookBodyText(doc)),
              linksJson: Value(
                after?.linksJson ?? NotebookLink.encode(place.links),
              ),
              sortOrder: Value(order),
              createdAt: now,
              updatedAt: now,
            ),
          );
    });
    return (await page(projectId, uid))!;
  }

  /// Guarda el dibujo: la imagen, sus trazos y el texto que se busca.
  /// Devuelve la fecha con la que queda.
  Future<String> saveDrawing(
    NotebookPageRow page,
    AnnotationDocument document, {
    Uint8List? png,
  }) async {
    final path = await _writeFiles(
      page.projectId,
      page.uid,
      document,
      aspect: page.aspectRatio,
      png: png,
    );
    final now = _now();
    await _writePage(
      page.projectId,
      page.uid,
      NotebookPagesCompanion(
        imagePath: Value(path),
        bodyText: Value(notebookBodyText(document)),
        updatedAt: Value(now),
      ),
    );
    return now;
  }

  /// Guarda solo los trazos, mientras se dibuja (por si la app se cierra).
  Future<void> autosave(
    NotebookPageRow page,
    AnnotationDocument document,
  ) async {
    final path = page.imagePath;
    if (path == null) return;
    await _writeSafely(sketchSidecarPath(path), document.encode());
  }

  static String _fileName(String uid) => 'pagina_$uid.png';

  Future<String> _writeFiles(
    int projectId,
    String uid,
    AnnotationDocument document, {
    required double aspect,
    Uint8List? png,
  }) async {
    final path = await MediaStorage.writeProjectFileBytes(
      projectId: projectId,
      subfolder: 'notebooks',
      bytes:
          png ??
          await AnnotationRaster.toPng(document, size: exportSize(aspect)),
      fileName: _fileName(uid),
    );
    await _writeSafely(sketchSidecarPath(path), document.encode());
    await FileImage(File(path)).evict();
    return path;
  }

  /// Escribe al lado y cambia el nombre: si la app se corta a medias, queda
  /// el archivo de antes entero.
  static Future<void> _writeSafely(String path, String text) async {
    final temp = File('$path.tmp');
    await temp.writeAsString(text, flush: true);
    await temp.rename(path);
  }

  static Size exportSize(double aspect) {
    final width = exportWidthFor(aspect);
    return Size(width, (width / aspect).roundToDouble());
  }

  static double exportWidthFor(double aspect) =>
      aspect > 1 ? exportWidth * 1.4 : exportWidth;

  Future<void> _writePage(
    int projectId,
    String uid,
    NotebookPagesCompanion values,
  ) =>
      (db.update(db.notebookPages)
            ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
          .write(values);

  Future<void> updatePage(
    int projectId,
    String uid, {
    String? title,
    List<NotebookLink>? links,
    bool? toClean,
    bool? question,
  }) => _writePage(
    projectId,
    uid,
    NotebookPagesCompanion(
      title: title == null ? const Value.absent() : Value(title),
      linksJson: links == null
          ? const Value.absent()
          : Value(NotebookLink.encode(links)),
      toClean: toClean == null ? const Value.absent() : Value(toClean),
      question: question == null ? const Value.absent() : Value(question),
    ),
  );

  /// Lleva una página a otro cuaderno o apartado, al final.
  Future<void> movePage(
    int projectId,
    String uid, {
    required String notebookUid,
    String? sectionUid,
  }) async {
    final max = db.notebookPages.sortOrder.max();
    final last =
        await (db.selectOnly(db.notebookPages)
              ..addColumns([max])
              ..where(
                db.notebookPages.projectId.equals(projectId) &
                    db.notebookPages.notebookUid.equals(notebookUid),
              ))
            .getSingle();
    await _writePage(
      projectId,
      uid,
      NotebookPagesCompanion(
        notebookUid: Value(notebookUid),
        sectionUid: Value(sectionUid),
        sortOrder: Value((last.read(max) ?? -1) + 1),
      ),
    );
  }

  /// Pone una página justo delante de [beforeUid], en su mismo apartado.
  Future<void> placeBefore(int projectId, String uid, String beforeUid) =>
      db.transaction(() async {
        final target = await page(projectId, beforeUid);
        if (target == null || uid == beforeUid) return;
        final data = await load(projectId);
        final order = [
          for (final p in data.pagesOf(target.notebookUid))
            if (p.uid != uid) p.uid,
        ];
        final at = order.indexOf(beforeUid);
        if (at < 0) return;
        order.insert(at, uid);
        final current = {for (final p in data.pages) p.uid: p.sortOrder};
        for (var i = 0; i < order.length; i++) {
          if (order[i] != uid && current[order[i]] == i) continue;
          await _writePage(
            projectId,
            order[i],
            order[i] == uid
                ? NotebookPagesCompanion(
                    notebookUid: Value(target.notebookUid),
                    sectionUid: Value(target.sectionUid),
                    sortOrder: Value(i),
                  )
                : NotebookPagesCompanion(sortOrder: Value(i)),
          );
        }
      });

  Future<void> deletePage(int projectId, String uid) => _writePage(
    projectId,
    uid,
    NotebookPagesCompanion(deletedAt: Value(_now())),
  );

  Future<void> restorePage(int projectId, String uid) => _writePage(
    projectId,
    uid,
    const NotebookPagesCompanion(deletedAt: Value(null)),
  );

  // ─── Imágenes ─────────────────────────────────────────────────────────────

  /// Copia una imagen al proyecto y la devuelve lista para colocar. Nulo si
  /// no es una imagen que se pueda leer.
  Future<AnnotationBox?> addImage(
    int projectId, {
    required String ownerUid,
    required Uint8List bytes,
    required String extension,
    String? source,
  }) async {
    final double ratio;
    try {
      final image = await decodeImageFromList(bytes);
      ratio = image.height / image.width;
      image.dispose();
    } catch (_) {
      return null;
    }
    final uid = newEntityUid();
    var ext = extension.isEmpty ? '.jpg' : extension.toLowerCase();
    if (!ext.startsWith('.')) ext = '.$ext';
    final path = await MediaStorage.writeProjectFileBytes(
      projectId: projectId,
      subfolder: 'notebooks/images',
      bytes: bytes,
      fileName: 'imagen_$uid$ext',
    );
    await db
        .into(db.notebookImages)
        .insert(
          NotebookImagesCompanion.insert(
            uid: uid,
            projectId: projectId,
            ownerUid: ownerUid,
            path: path,
            source: Value(source),
          ),
        );
    AnnotationImageFiles.register({uid: path});
    await AnnotationImageFiles.load(uid);
    return AnnotationBox(
      id: uid,
      imageRef: uid,
      width: ratio > 1.4 ? 0.4 : 0.6,
      ratio: ratio,
    );
  }
}
