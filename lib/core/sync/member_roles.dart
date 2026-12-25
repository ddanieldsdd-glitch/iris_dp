import 'package:supabase_flutter/supabase_flutter.dart';

import '../cloud/project_role.dart';
import '../database/app_database.dart';

/// Los proyectos de otros espacios a los que esta cuenta está invitada, con
/// su papel en cada uno (id en la nube → [ProjectRole.localCode]).
Future<Map<String, String?>> fetchMemberRoles(
  SupabaseClient client,
  String userId,
) async {
  final rows = await client
      .from('project_members')
      .select('project_id, role, can_edit')
      .eq('user_id', userId);
  return {
    for (final row in rows)
      if (row['project_id'] case final String id)
        id: ProjectRole.localCode(
          row['role'] as String?,
          canEdit: row['can_edit'] as bool?,
        ),
  };
}

/// Apunta en cada proyecto al que te invitaron tu papel en él (LZ.3), y
/// lo pone en la página que le toca si aún no elegiste una (LZ.2): los
/// eléctricos, en la de gaffer. Un papel sin página no elige ninguna.
Future<void> fillMyRolesFromMembers(
  AppDatabase db,
  Map<String, String> roleByCloudId,
) async {
  const pageOf = {
    'dp': 'dp',
    'gaffer': 'gaffer',
    'first_ac': 'first_ac',
    'camera_assistant': 'first_ac',
    'best_boy': 'gaffer',
    'electrician': 'gaffer',
  };
  for (final p in await db.select(db.projects).get()) {
    final code = roleByCloudId[p.cloudId];
    if (code == null) continue;
    if (p.memberRole != code) await db.setProjectMemberRole(p.id, code);
    if (p.myRole != null) continue;
    final page = pageOf[ProjectRole.fromCode(code)?.code];
    if (page != null) await db.setProjectMyRole(p.id, page);
  }
}
