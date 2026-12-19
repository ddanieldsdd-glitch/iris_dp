import 'package:drift/drift.dart';

import '../database/app_database.dart';

/// La lista de material en el bundle del proyecto. Como las reservas: viaja
/// solo si hay filas y se aplica por uid, así que una lista ausente (una
/// versión anterior de IRIS) no borra nada.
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
    return {
      if (items.isNotEmpty)
        'materialItems': [
          for (final r in items)
            {
              for (final e in r.toJson().entries)
                if (e.key != 'id' && e.key != 'projectId' && e.value != null)
                  e.key: e.value,
            },
        ],
    };
  }

  static Future<void> import(
    AppDatabase db,
    int projectId,
    Map<String, dynamic> bundle,
  ) async {
    final list = bundle['materialItems'];
    if (list is! List) return;
    for (final r in list) {
      if (r is! Map || r['uid'] is! String) continue;
      final m = Map<String, dynamic>.from(r);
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
  }
}
