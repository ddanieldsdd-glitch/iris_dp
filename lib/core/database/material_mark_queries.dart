import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';

/// Los pasos del material de una jornada, en orden.
enum MaterialStep {
  loaded('loaded', 'Cargado'),
  rigged('rigged', 'Montado'),
  tested('tested', 'Probado'),
  returned('returned', 'Recogido');

  const MaterialStep(this.code, this.label);

  /// Como se guarda.
  final String code;
  final String label;
}

/// Marcas y problemas del material (B.5). No pasan por
/// [AppDatabase.touchProjectContent]: no son contenido del proyecto y las
/// hace también quien solo lo consulta.
extension MaterialMarkQueries on AppDatabase {
  Stream<List<MaterialMark>> watchMaterialMarks(int projectId, String dayUid) =>
      (select(materialMarks)..where(
            (m) => m.projectId.equals(projectId) & m.dayUid.equals(dayUid),
          ))
          .watch();

  Stream<List<MaterialIssue>> watchMaterialIssues(
    int projectId,
    String dayUid,
  ) =>
      (select(materialIssues)
            ..where(
              (i) => i.projectId.equals(projectId) & i.dayUid.equals(dayUid),
            )
            ..orderBy([(i) => OrderingTerm.asc(i.createdAt)]))
          .watch();

  /// Deja en [count] las unidades de [itemKey] en ese paso.
  Future<void> setMaterialMark({
    required int projectId,
    required String dayUid,
    required String itemKey,
    required String itemName,
    required MaterialStep step,
    required int count,
    required DateTime now,
  }) async {
    final row = MaterialMarksCompanion.insert(
      projectId: projectId,
      dayUid: dayUid,
      itemKey: itemKey,
      itemName: itemName,
      step: step.code,
      count: count,
      markedAt: now.toUtc().toIso8601String(),
      byName: const Value(null),
      pending: const Value(true),
    );
    await into(materialMarks).insert(
      row,
      onConflict: DoUpdate(
        (_) => row,
        target: [
          materialMarks.projectId,
          materialMarks.dayUid,
          materialMarks.itemKey,
          materialMarks.step,
        ],
      ),
    );
  }

  Future<void> addMaterialIssue({
    required int projectId,
    required String dayUid,
    required String itemKey,
    required String itemName,
    required String note,
    required DateTime now,
    String? photoPath,
  }) {
    final at = now.toUtc().toIso8601String();
    return into(materialIssues).insert(
      MaterialIssuesCompanion.insert(
        uid: const Uuid().v4(),
        projectId: projectId,
        dayUid: dayUid,
        itemKey: itemKey,
        itemName: itemName,
        note: note,
        photoPath: Value(photoPath),
        createdAt: at,
        changedAt: at,
      ),
    );
  }

  /// Lo da por resuelto, o lo vuelve a abrir.
  Future<void> setMaterialIssueResolved(
    MaterialIssue issue, {
    required bool resolved,
    required DateTime now,
  }) {
    final at = now.toUtc().toIso8601String();
    return (update(materialIssues)..where((i) => i.id.equals(issue.id))).write(
      MaterialIssuesCompanion(
        resolvedAt: Value(resolved ? at : null),
        resolvedBy: const Value(null),
        changedAt: Value(at),
        pending: const Value(true),
      ),
    );
  }

  /// Cuántas marcas y problemas de este proyecto faltan por subir. Cero si no
  /// está en la nube: no hay adónde.
  Stream<int> watchPendingMaterial(int projectId) => customSelect(
    'SELECT CASE WHEN (SELECT cloud_id FROM projects WHERE id = ?1) IS NULL '
    'THEN 0 ELSE (SELECT COUNT(*) FROM material_marks WHERE project_id = ?1 '
    'AND pending = 1) + (SELECT COUNT(*) FROM material_issues WHERE '
    'project_id = ?1 AND pending = 1) END AS n',
    variables: [Variable.withInt(projectId)],
    readsFrom: {projects, materialMarks, materialIssues},
  ).watchSingle().map((r) => r.read<int>('n'));

  /// Los proyectos con algo por subir.
  Future<Set<int>> projectsWithPendingMaterial() async {
    final rows = await customSelect(
      'SELECT project_id AS p FROM material_marks WHERE pending = 1 UNION '
      'SELECT project_id FROM material_issues WHERE pending = 1',
      readsFrom: {materialMarks, materialIssues},
    ).get();
    return {for (final r in rows) r.read<int>('p')};
  }
}
