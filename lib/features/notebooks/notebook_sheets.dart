import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/error_log.dart';
import '../../shared/annotations/annotation_document.dart';
import '../../shared/annotations/notebook_sheet.dart';
import 'notebook_export_screen.dart';
import 'notebook_models.dart';
import 'notebook_page_editor.dart';
import 'notebook_store.dart';
import 'notebooks_screen.dart';

/// El dibujo de una página. Al guardar se reescribe el mismo archivo: la
/// fecha entra en la clave para que no se quede en memoria el de antes.
class NotebookThumb extends FileImage {
  final DateTime stamp;

  NotebookThumb(super.file) : stamp = file.lastModifiedSync();

  @override
  bool operator ==(Object other) =>
      super == other && other is NotebookThumb && other.stamp == stamp;

  @override
  int get hashCode => Object.hash(super.hashCode, stamp);
}

/// Las hojas de un cuaderno abierto, vivas: lo que cambie en la base (aquí o
/// al sincronizar) llega al folio.
class NotebookSheets extends ChangeNotifier implements NotebookPages {
  final AppDatabase db;
  final int projectId;
  final String notebookUid;
  final NotebookStore _store;

  NotebookSheets(this.db, this.projectId, this.notebookUid)
    : _store = NotebookStore(db);

  StreamSubscription<NotebookData>? _sub;
  bool _closed = false;
  NotebookData _data = const NotebookData();
  List<NotebookPageRow> _rows = const [];
  List<NotebookSheetPage> _pages = const [];

  @override
  Future<bool> Function()? flush;

  Future<void> start() async {
    await _store.registerImages(projectId);
    _take(await _store.load(projectId));
    _sub = _store.watch(projectId).listen((data) async {
      // Puede haber llegado alguna imagen con lo nuevo.
      await _store.registerImages(projectId);
      _take(data);
    });
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _take(NotebookData data) {
    if (_closed) return;
    _data = data;
    _rows = data.pagesOf(notebookUid);
    _pages = [
      for (final row in _rows)
        NotebookSheetPage(
          uid: row.uid,
          title: row.displayTitle,
          aspectRatio: row.aspectRatio,
          revision: row.updatedAt,
          section: data.section(row.sectionUid)?.name,
          toClean: row.toClean,
          question: row.question,
        ),
    ];
    notifyListeners();
  }

  /// Lo recién escrito, sin esperar a que avise la base.
  Future<void> _refresh() async => _take(await _store.load(projectId));

  NotebookPageRow? _row(String uid) =>
      _rows.where((r) => r.uid == uid).firstOrNull;

  @override
  String get name => _data.notebook(notebookUid)?.name ?? 'Cuaderno';

  @override
  List<NotebookSheetPage> get pages => _pages;

  @override
  AnnotationDocument? read(String uid) {
    final row = _row(uid);
    return row == null ? null : _store.readDocument(row);
  }

  @override
  ImageProvider? thumbnail(String uid) {
    final path = _row(uid)?.imagePath;
    if (path == null || !File(path).existsSync()) return null;
    return ResizeImage(NotebookThumb(File(path)), width: 900);
  }

  @override
  Future<void> autosave(String uid, AnnotationDocument document) async {
    final row = _row(uid);
    if (row != null) await _store.autosave(row, document);
  }

  @override
  Future<String> save(String uid, AnnotationDocument document) async {
    // Recién traída de la papelera o movida, su fila puede no estar aquí.
    final row = _row(uid) ?? await _store.page(projectId, uid);
    if (row == null) throw StateError('La hoja ya no existe');
    try {
      return await _store.saveDrawing(row, document);
    } catch (e, st) {
      await ErrorLog.record(e, st, context: 'Guardar hoja de cuaderno');
      rethrow;
    }
  }

  @override
  Future<String> addAfter(String uid) async {
    // De la base, no de memoria: el orden puede haber cambiado.
    final page = await _store.createPage(
      projectId,
      after: await _store.page(projectId, uid),
      place: NotebookPlace(area: NotebookArea.custom, notebookUid: notebookUid),
    );
    await _refresh();
    return page.uid;
  }

  @override
  Future<String> duplicate(String uid) async {
    final row = await _store.page(projectId, uid);
    final document = row == null ? null : _store.readDocument(row);
    if (row == null || document == null) throw StateError('Hoja sin dibujo');
    final page = await _store.createPage(
      projectId,
      after: row,
      title: row.title,
      document: document,
    );
    await _refresh();
    return page.uid;
  }

  @override
  Future<void> delete(String uid) async {
    await _store.deletePage(projectId, uid);
    await _refresh();
  }

  @override
  Future<void> restore(String uid) async {
    // Se puede deshacer con el cuaderno ya cerrado.
    await _store.restorePage(projectId, uid);
    await _refresh();
  }

  @override
  Future<void> move(String uid, {String? before}) async {
    final next = [
      for (final row in _rows)
        if (row.uid != uid) row,
    ];
    if (next.isEmpty) return;
    if (before == null) {
      await _store.movePage(
        projectId,
        uid,
        notebookUid: notebookUid,
        sectionUid: next.last.sectionUid,
      );
    } else {
      await _store.placeBefore(projectId, uid, before);
    }
    await _refresh();
  }

  @override
  Widget header(BuildContext context, String uid) {
    final row = _row(uid);
    return row == null
        ? const SizedBox.shrink()
        : NotebookPageHeader(
            db: db,
            page: row,
            beforeLeaving: () async => await flush?.call() ?? true,
          );
  }

  @override
  SheetImagePicker picker(String uid) =>
      notebookImagePicker(db, projectId, ownerUid: uid);

  @override
  Future<void> export(BuildContext context) => NotebookExportScreen.open(
    context,
    projectId: projectId,
    notebookUid: notebookUid,
  );

  @override
  Future<String?> organize(BuildContext context) {
    final book = _data.notebook(notebookUid);
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => NotebookScreen(
          projectId: projectId,
          notebookUid: notebookUid,
          place: NotebookPlace(
            area: book?.kind ?? NotebookArea.custom,
            notebookUid: notebookUid,
            siteUid: book?.siteUid,
          ),
          name: name,
          picking: true,
        ),
      ),
    );
  }
}
