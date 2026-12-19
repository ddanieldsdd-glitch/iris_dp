import 'package:drift/drift.dart';

import 'app_database.dart';

/// Los montajes por pasos del proyecto. Se borran con [RigPlans.deletedAt].
extension RigPlanQueries on AppDatabase {
  Stream<List<RigPlanRow>> watchRigPlans(int projectId) =>
      (select(rigPlans)
            ..where((r) => r.projectId.equals(projectId) & r.deletedAt.isNull())
            ..orderBy([
              (r) => OrderingTerm.asc(r.sortOrder),
              (r) => OrderingTerm.asc(r.id),
            ]))
          .watch();

  /// Crea un montaje o escribe encima del que ya tiene ese [uid].
  Future<void> saveRigPlan(
    int projectId, {
    required String uid,
    required String name,
    required String dataJson,
  }) => transaction(() async {
    final changed =
        await (update(rigPlans)
              ..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid)))
            .write(
              RigPlansCompanion(name: Value(name), dataJson: Value(dataJson)),
            );
    if (changed > 0) return;
    final last = rigPlans.sortOrder.max();
    final row =
        await (selectOnly(rigPlans)
              ..addColumns([last])
              ..where(rigPlans.projectId.equals(projectId)))
            .getSingle();
    await into(rigPlans).insert(
      RigPlansCompanion.insert(
        uid: uid,
        projectId: projectId,
        name: name,
        dataJson: dataJson,
        sortOrder: Value((row.read(last) ?? 0) + 1),
      ),
    );
  });

  Future<void> softDeleteRigPlan(int projectId, String uid) =>
      (update(
        rigPlans,
      )..where((r) => r.projectId.equals(projectId) & r.uid.equals(uid))).write(
        RigPlansCompanion(
          deletedAt: Value(DateTime.now().toUtc().toIso8601String()),
        ),
      );
}
