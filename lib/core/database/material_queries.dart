import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';

/// Una línea por escribir en la lista. [quantity] 0 = sin decidir.
typedef MaterialDraft = ({
  String uid,
  String block,
  String? kind,
  String? catalogRef,
  String name,
  int quantity,
  String status,
  String? notes,
  String? specsJson,
});

/// La lista de material del proyecto. Se borra con [MaterialItems.deletedAt]:
/// una fila no puede desaparecer sin que los demás aparatos se enteren.
extension MaterialQueries on AppDatabase {
  Stream<List<MaterialItem>> watchMaterialItems(int projectId) =>
      (select(materialItems)
            ..where((r) => r.projectId.equals(projectId) & r.deletedAt.isNull())
            ..orderBy([
              (r) => OrderingTerm.asc(r.sortOrder),
              (r) => OrderingTerm.asc(r.id),
            ]))
          .watch();

  Future<MaterialItem?> _materialByUid(int projectId, String uid) =>
      (select(materialItems)
            ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
          .getSingleOrNull();

  Future<int> _nextMaterialOrder(int projectId) async {
    final last = materialItems.sortOrder.max();
    final row =
        await (selectOnly(materialItems)
              ..addColumns([last])
              ..where(materialItems.projectId.equals(projectId)))
            .getSingle();
    return (row.read(last) ?? 0) + 1;
  }

  /// La línea viva de algo del catálogo. Puede no ser la de su uid: lo
  /// apuntado a mano se enlaza después con [linkMaterialItem].
  Future<MaterialItem?> _materialByRef(int projectId, String ref) async {
    final rows =
        await (select(materialItems)
              ..where(
                (r) =>
                    r.projectId.equals(projectId) &
                    r.catalogRef.equals(ref) &
                    r.deletedAt.isNull(),
              )
              ..orderBy([(r) => OrderingTerm.asc(r.id)])
              ..limit(1))
            .get();
    return rows.firstOrNull;
  }

  /// Escribe una línea nueva o, si su uid estaba quitado, la devuelve limpia.
  Future<void> _putMaterial(int projectId, MaterialDraft d) async {
    final old = await _materialByUid(projectId, d.uid);
    final row = MaterialItemsCompanion.insert(
      uid: d.uid,
      projectId: projectId,
      block: d.block,
      kind: Value(d.kind),
      catalogRef: Value(d.catalogRef),
      name: d.name,
      quantity: Value(d.quantity),
      house: const Value(null),
      status: Value(d.status),
      notes: Value(d.notes),
      specsJson: Value(d.specsJson),
      sortOrder: Value(await _nextMaterialOrder(projectId)),
      deletedAt: const Value(null),
    );
    if (old == null) {
      await into(materialItems).insert(row);
    } else {
      await (update(
        materialItems,
      )..where((r) => r.id.equals(old.id))).write(row);
    }
  }

  /// Suma [by] unidades de algo del catálogo. Si ya estaba en la lista, a su
  /// línea; si se había quitado, vuelve limpia.
  Future<void> addCatalogMaterial(
    int projectId, {
    required String uid,
    required String block,
    required String catalogRef,
    required String name,
    required String kind,
    String? specsJson,
    int by = 1,
  }) async {
    await transaction(() async {
      final existing = await _materialByRef(projectId, catalogRef);
      if (existing != null) {
        await (update(
          materialItems,
        )..where((r) => r.id.equals(existing.id))).write(
          MaterialItemsCompanion(quantity: Value(existing.quantity + by)),
        );
        return;
      }
      await _putMaterial(projectId, (
        uid: uid,
        block: block,
        kind: kind,
        catalogRef: catalogRef,
        name: name,
        quantity: by,
        status: 'pending',
        notes: null,
        specsJson: specsJson,
      ));
    });
    await touchProjectContent(projectId);
  }

  /// Vuelca una lista pegada. De lo que ya estaba solo cambia la cantidad, si
  /// la lista la trae: el estado, la casa y las notas son del gaffer.
  Future<({int added, int updated})> importMaterial(
    int projectId,
    List<MaterialDraft> drafts,
  ) async {
    var added = 0, updated = 0;
    await transaction(() async {
      for (final d in drafts) {
        final existing = await findImported(
          projectId,
          uid: d.uid,
          catalogRef: d.catalogRef,
        );
        if (existing == null) {
          await _putMaterial(projectId, d);
          added++;
        } else if (d.quantity > 0 && d.quantity != existing.quantity) {
          await (update(materialItems)..where((r) => r.id.equals(existing.id)))
              .write(MaterialItemsCompanion(quantity: Value(d.quantity)));
          updated++;
        }
      }
    });
    if (added + updated > 0) await touchProjectContent(projectId);
    return (added: added, updated: updated);
  }

  Future<MaterialItem?> findImported(
    int projectId, {
    required String uid,
    required String? catalogRef,
  }) async {
    final own = await _materialByUid(projectId, uid);
    if (own != null && own.deletedAt == null) return own;
    return catalogRef == null ? null : _materialByRef(projectId, catalogRef);
  }

  /// Algo apuntado a mano pasa a ser un modelo del catálogo. Conserva su
  /// cantidad, casa y notas, y cómo se había pedido.
  Future<void> linkMaterialItem(
    MaterialItem item, {
    required String block,
    required String kind,
    required String catalogRef,
    required String name,
    String? specsJson,
  }) async {
    await transaction(() async {
      final now = await _materialByUid(item.projectId, item.uid);
      if (now == null) return;
      await (update(materialItems)..where((r) => r.id.equals(now.id))).write(
        MaterialItemsCompanion(
          block: Value(block),
          kind: Value(kind),
          catalogRef: Value(catalogRef),
          name: Value(name),
          specsJson: Value(specsJson),
          status: Value(
            now.status == 'undecided' && now.quantity > 0
                ? 'pending'
                : now.status,
          ),
          notes: Value(
            [
              ?now.notes,
              if (now.catalogRef == null) 'Se pidió como: ${now.name}',
            ].join(' · '),
          ),
        ),
      );
    });
    await touchProjectContent(item.projectId);
  }

  /// Algo escrito a mano: un trípode, un rollo de gelatina…
  Future<void> addManualMaterial(
    int projectId, {
    required String block,
    required String name,
    String? kind,
    int quantity = 1,
  }) async {
    await transaction(() async {
      await into(materialItems).insert(
        MaterialItemsCompanion.insert(
          uid: const Uuid().v4(),
          projectId: projectId,
          block: block,
          kind: Value(kind),
          name: name.trim(),
          quantity: Value(quantity),
          status: Value(quantity == 0 ? 'undecided' : 'pending'),
          sortOrder: Value(await _nextMaterialOrder(projectId)),
        ),
      );
    });
    await touchProjectContent(projectId);
  }

  /// Suma o resta unidades a una línea. Nunca baja de una: quitarla es
  /// [softDeleteMaterialItem], y dejarla sin decidir (0), [updateMaterialItem].
  Future<void> changeMaterialQuantity(MaterialItem item, int by) async {
    await transaction(() async {
      // Se relee: dos toques seguidos llegan con la misma fila en pantalla.
      final now = await _materialByUid(item.projectId, item.uid);
      if (now == null) return;
      await (update(materialItems)..where((r) => r.id.equals(now.id))).write(
        MaterialItemsCompanion(
          quantity: Value((now.quantity + by).clamp(1, 9999)),
        ),
      );
    });
    await touchProjectContent(item.projectId);
  }

  Future<void> updateMaterialItem(
    MaterialItem item, {
    String? name,
    required int quantity,
    required String status,
    required String? house,
    required String? notes,
  }) async {
    String? clean(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
    await (update(materialItems)..where((r) => r.id.equals(item.id))).write(
      MaterialItemsCompanion(
        name: Value(clean(name) ?? item.name),
        quantity: Value(quantity.clamp(0, 9999)),
        status: Value(status),
        house: Value(clean(house)),
        notes: Value(clean(notes)),
      ),
    );
    await touchProjectContent(item.projectId);
  }

  Future<void> setMaterialStatus(MaterialItem item, String status) async {
    await (update(materialItems)..where((r) => r.id.equals(item.id))).write(
      MaterialItemsCompanion(status: Value(status)),
    );
    await touchProjectContent(item.projectId);
  }

  /// [at] = `null` la devuelve a la lista (Deshacer).
  Future<void> softDeleteMaterialItem(MaterialItem item, String? at) async {
    await (update(materialItems)..where((r) => r.id.equals(item.id))).write(
      MaterialItemsCompanion(deletedAt: Value(at)),
    );
    await touchProjectContent(item.projectId);
  }
}
