import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../database/app_database.dart';
import '../templates/user_settings_sync_service.dart';

/// Lleva «Tu papel» de cada proyecto entre los aparatos de la misma cuenta.
///
/// Viaja en `user_settings`, que es de cada persona, y no en el proyecto: ahí
/// cambiaría también el de los invitados. Se mezcla proyecto a proyecto: lo
/// que cambió aquí desde la última vez se sube; lo demás se toma de la nube.
abstract final class ProjectMyRoleSync {
  ProjectMyRoleSync._();

  /// Clave dentro de `preferences_json`: id del proyecto en la nube → papel.
  static const cloudKey = 'projectMyRoles';

  static String _baseKey(String userId) => 'iris_project_my_roles_$userId';

  /// Pasada completa y ligera: una lectura pequeña, y solo escribe en la nube
  /// si aquí se ha cambiado algún papel. Devuelve si algo se movió.
  static Future<bool> sync({
    required AppDatabase db,
    required SupabaseClient client,
    required String userId,
  }) async {
    final row = await client
        .from('user_settings')
        .select('updated_at, roles:preferences_json->$cloudKey')
        .eq('user_id', userId)
        .maybeSingle();
    final cloud = decode(row?['roles']);

    final prefs = await SharedPreferences.getInstance();
    final base = _loadBase(prefs, userId);
    final merged = {...cloud};
    var adopted = false;
    for (final p in await db.select(db.projects).get()) {
      final id = p.cloudId;
      if (id == null) continue;
      final local = p.myRole;
      final known = base[id];
      // Sin papel no es una elección: es un proyecto recién bajado.
      final changedHere = known != null && local != null && local != known;
      final remote = cloud[id];
      if (local != null && (remote == null || changedHere)) {
        merged[id] = local;
      } else if (remote != null && remote != local) {
        await db.setProjectMyRole(p.id, remote);
        adopted = true;
      }
    }

    final toPush = !_same(merged, cloud);
    if (toPush) {
      // Sin fila todavía: la crea la pasada completa, con las plantillas.
      if (row == null) return adopted;
      if (!await _write(client, userId, merged, row['updated_at'])) {
        // Otro aparato escribió entretanto: se repite en la próxima pasada.
        return adopted;
      }
    }
    // Solo cuando la nube ya lo tiene: si la subida falla, lo cambiado aquí
    // sigue contando como cambiado.
    if (!_same(merged, base)) {
      await prefs.setString(_baseKey(userId), jsonEncode(merged));
    }
    return adopted || toPush;
  }

  static Future<bool> _write(
    SupabaseClient client,
    String userId,
    Map<String, String> roles,
    Object? seenAt,
  ) async {
    final row = await client
        .from('user_settings')
        .select('preferences_json')
        .eq('user_id', userId)
        .maybeSingle();
    if (row == null || seenAt is! String) return false;
    final settings = row['preferences_json'];
    final written = await client
        .from('user_settings')
        .update({
          'preferences_json': {
            if (settings is Map) ...Map<String, dynamic>.from(settings),
            cloudKey: roles,
          },
        })
        .eq('user_id', userId)
        .eq('updated_at', seenAt)
        .select('updated_at');
    if (written.isEmpty) return false;
    await UserSettingsSyncService.noteOwnWrite(
      seen: DateTime.tryParse(seenAt),
      written: DateTime.tryParse(written.first['updated_at'] as String? ?? ''),
    );
    return true;
  }

  static Map<String, String> decode(Object? raw) => {
    if (raw is Map)
      for (final e in raw.entries)
        if (e.value case final String role when role.isNotEmpty)
          e.key.toString(): role,
  };

  static Map<String, String> _loadBase(SharedPreferences prefs, String userId) {
    final raw = prefs.getString(_baseKey(userId));
    if (raw == null) return const {};
    try {
      return decode(jsonDecode(raw));
    } on FormatException {
      return const {};
    }
  }

  static bool _same(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}
