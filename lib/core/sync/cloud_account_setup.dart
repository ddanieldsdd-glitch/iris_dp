import 'package:supabase_flutter/supabase_flutter.dart';

import '../cloud/cloud_session.dart';
import 'project_sync_service.dart';

final _running = <String, Future<void>>{};

/// Deja lista la cuenta que acaba de entrar: su perfil y su espacio de
/// trabajo, que se crea si no existe.
///
/// Al entrar por primera vez lo piden varias pantallas casi a la vez; si cada
/// una lo hiciera por su cuenta, se crearían dos espacios.
Future<void> setUpCloudAccount(SupabaseClient client) {
  final user = client.auth.currentUser!;
  return onceAtATime(user.id, () => _setUp(client, user));
}

/// Si ya hay una en marcha con esta [key], es la misma.
Future<void> onceAtATime(String key, Future<void> Function() action) =>
    _running[key] ??= action().whenComplete(() {
      // Sin devolverla: `whenComplete` esperaría a esta misma tarea.
      _running.remove(key);
    });

Future<void> _setUp(SupabaseClient client, User user) async {
  final meta = user.userMetadata ?? {};
  final role = meta['role'] as String? ?? 'dp';
  final displayName =
      meta['display_name'] as String? ??
      user.email?.split('@').first ??
      'Usuario';

  if (role == 'director') {
    await ProjectInviteService(client).acceptPendingInvitations();
    await CloudSessionStore.saveWorkspace(
      id: 'director',
      name: displayName,
      role: CloudUserRole.director,
    );
    return;
  }
  final workspace = await WorkspaceService(
    client,
  ).ensureOwnerWorkspace(displayName: displayName);
  await CloudSessionStore.saveWorkspace(
    id: workspace.id,
    name: workspace.name,
    role: CloudUserRole.dpOwner,
  );
}
