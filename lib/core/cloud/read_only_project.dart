import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../access/shared_edit_pause.dart';
import '../database/database_provider.dart';
import 'project_role.dart';

/// Cómo se dice, corto, junto a lo que no se puede tocar.
const readOnlyLabel = 'Solo consulta';

/// Al tocar algo cerrado porque el proyecto solo se consulta.
const readOnlyHint =
    'Solo puedes ver este proyecto. Para cambiar algo, pide permiso a su '
    'dueño.';

/// Si esta cuenta solo consulta el proyecto. Cambia sola cuando el dueño da o
/// quita permiso.
final readOnlyProjectProvider = StreamProvider.autoDispose.family<bool, int>((
  ref,
  projectId,
) {
  final db = ref.watch(databaseProvider);
  final paused = ref.watch(sharedEditPauseProvider);
  final role = db.projects.memberRole;
  final query = db.selectOnly(db.projects)
    ..addColumns([role])
    ..where(db.projects.id.equals(projectId));
  return query
      .watchSingleOrNull()
      .map((row) => row?.read(role))
      .map((code) => ProjectRole.isReadOnly(code) || (paused && code != null))
      .distinct();
});

extension ReadOnlyProjectRef on WidgetRef {
  /// Mientras se carga, se puede editar: lo normal es un proyecto propio.
  bool watchReadOnly(int projectId) =>
      watch(readOnlyProjectProvider(projectId)).valueOrNull ?? false;
}
