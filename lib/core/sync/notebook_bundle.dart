import 'dart:io';

import 'package:drift/drift.dart';

import '../database/app_database.dart';

/// Los cuadernos en el bundle del proyecto. Como la lista de material: se
/// aplican por uid, se borran con `deletedAt` y una lista ausente (una
/// versión anterior de IRIS) no borra nada. Los dibujos y las imágenes no
/// van aquí: viajan como archivos (`kMediaSlots`).
abstract final class NotebookBundle {
  static const collections = [
    'notebooks',
    'notebookSections',
    'notebookPages',
    'notebookImages',
  ];

  static Future<Map<String, dynamic>> export(
    AppDatabase db,
    int projectId,
  ) async {
    final out = <String, dynamic>{};
    void add(String key, Iterable<DataClass> rows) {
      final list = [for (final r in rows) _portable(r.toJson())]
        ..sort((a, b) => '${a['uid']}'.compareTo('${b['uid']}'));
      if (list.isNotEmpty) out[key] = list;
    }

    add(
      'notebooks',
      await (db.select(
        db.notebooks,
      )..where((r) => r.projectId.equals(projectId))).get(),
    );
    add(
      'notebookSections',
      await (db.select(
        db.notebookSections,
      )..where((r) => r.projectId.equals(projectId))).get(),
    );
    add(
      'notebookPages',
      await (db.select(
        db.notebookPages,
      )..where((r) => r.projectId.equals(projectId))).get(),
    );
    add(
      'notebookImages',
      await (db.select(
        db.notebookImages,
      )..where((r) => r.projectId.equals(projectId))).get(),
    );
    return out;
  }

  static Map<String, dynamic> _portable(Map<String, dynamic> row) => {
    for (final e in row.entries)
      if (e.key != 'id' && e.key != 'projectId' && e.value != null)
        e.key: e.value,
  };

  static Iterable<Map<String, dynamic>> _rows(Object? list) => [
    if (list is List)
      for (final r in list)
        if (r is Map && r['uid'] is String) Map<String, dynamic>.from(r),
  ];

  /// La ruta es de cada equipo: si la que llega no existe aquí y la de aquí
  /// sí, se queda la de aquí (la descarga la cambia si hay versión nueva).
  static Object? _path(Object? incoming, String? here) =>
      here != null &&
          File(here).existsSync() &&
          (incoming is! String || !File(incoming).existsSync())
      ? here
      : incoming;

  static Future<void> import(
    AppDatabase db,
    int projectId,
    Map<String, dynamic> bundle,
  ) async {
    final books = {
      for (final r in await (db.select(
        db.notebooks,
      )..where((r) => r.projectId.equals(projectId))).get())
        r.uid: r.id,
    };
    for (final m in _rows(bundle['notebooks'])) {
      final id = books[m['uid']];
      final row = NotebookRow.fromJson({
        ...m,
        'id': id ?? 0,
        'projectId': projectId,
      });
      if (id != null) {
        await db.update(db.notebooks).replace(row);
      } else {
        await db
            .into(db.notebooks)
            .insert(row.toCompanion(true).copyWith(id: const Value.absent()));
      }
    }
    final sections = {
      for (final r in await (db.select(
        db.notebookSections,
      )..where((r) => r.projectId.equals(projectId))).get())
        r.uid: r.id,
    };
    for (final m in _rows(bundle['notebookSections'])) {
      final id = sections[m['uid']];
      final row = NotebookSectionRow.fromJson({
        ...m,
        'id': id ?? 0,
        'projectId': projectId,
      });
      if (id != null) {
        await db.update(db.notebookSections).replace(row);
      } else {
        await db
            .into(db.notebookSections)
            .insert(row.toCompanion(true).copyWith(id: const Value.absent()));
      }
    }
    final pages = {
      for (final r in await (db.select(
        db.notebookPages,
      )..where((r) => r.projectId.equals(projectId))).get())
        r.uid: r,
    };
    for (final m in _rows(bundle['notebookPages'])) {
      final here = pages[m['uid']];
      final row = NotebookPageRow.fromJson({
        ...m,
        'imagePath': _path(m['imagePath'], here?.imagePath),
        'id': here?.id ?? 0,
        'projectId': projectId,
      });
      if (here != null) {
        await db.update(db.notebookPages).replace(row);
      } else {
        await db
            .into(db.notebookPages)
            .insert(row.toCompanion(true).copyWith(id: const Value.absent()));
      }
    }
    final images = {
      for (final r in await (db.select(
        db.notebookImages,
      )..where((r) => r.projectId.equals(projectId))).get())
        r.uid: r,
    };
    for (final m in _rows(bundle['notebookImages'])) {
      final here = images[m['uid']];
      final row = NotebookImageRow.fromJson({
        ...m,
        'path': _path(m['path'], here?.path) ?? '',
        'id': here?.id ?? 0,
        'projectId': projectId,
      });
      if (here != null) {
        await db.update(db.notebookImages).replace(row);
      } else {
        await db
            .into(db.notebookImages)
            .insert(row.toCompanion(true).copyWith(id: const Value.absent()));
      }
    }
  }
}
