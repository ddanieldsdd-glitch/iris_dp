import 'package:drift/drift.dart';

import '../database/app_database.dart';

/// La lista de material y los montajes por pasos en el bundle del proyecto.
/// Como las reservas: viajan solo si hay filas y se aplican por uid, así que
/// una lista ausente (una versión anterior de IRIS) no borra nada.
abstract final class MaterialBundle {
  static Future<Map<String, dynamic>> export(
    AppDatabase db,
    int projectId,
  ) async {
    final items =
        await (db.select(db.materialItems)
              ..where((r) => r.projectId.equals(projectId))
              ..orderBy([(r) => OrderingTerm.asc(r.uid)]))
            .get();
    final rigs =
        await (db.select(db.rigPlans)
              ..where((r) => r.projectId.equals(projectId))
              ..orderBy([(r) => OrderingTerm.asc(r.uid)]))
            .get();
    return {
      if (items.isNotEmpty)
        'materialItems': [for (final r in items) _portable(r.toJson())],
      if (rigs.isNotEmpty)
        'rigPlans': [for (final r in rigs) _portable(r.toJson())],
    };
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

  static Future<void> import(
    AppDatabase db,
    int projectId,
    Map<String, dynamic> bundle,
  ) async {
    for (final m in _rows(bundle['materialItems'])) {
      final existing =
          await (db.select(db.materialItems)..where(
                (r) => r.projectId.equals(projectId) & r.uid.equals(m['uid']),
              ))
              .getSingleOrNull();
      final row = MaterialItem.fromJson({
        ...m,
        'id': existing?.id ?? 0,
        'projectId': projectId,
      });
      if (existing != null) {
        await db.update(db.materialItems).replace(row);
      } else {
        await db
            .into(db.materialItems)
            .insert(row.toCompanion(true).copyWith(id: const Value.absent()));
      }
    }
    for (final m in _rows(bundle['rigPlans'])) {
      final existing =
          await (db.select(db.rigPlans)..where(
                (r) => r.projectId.equals(projectId) & r.uid.equals(m['uid']),
              ))
              .getSingleOrNull();
      final row = RigPlanRow.fromJson({
        ...m,
        'id': existing?.id ?? 0,
        'projectId': projectId,
      });
      if (existing != null) {
        await db.update(db.rigPlans).replace(row);
      } else {
        await db
            .into(db.rigPlans)
            .insert(row.toCompanion(true).copyWith(id: const Value.absent()));
      }
    }
  }
}
