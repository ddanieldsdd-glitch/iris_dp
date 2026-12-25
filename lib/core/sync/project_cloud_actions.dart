import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/cloud_session.dart';
import '../cloud/cloud_runtime_config.dart';
import '../database/app_database.dart';
import '../database/database_provider.dart';
import '../database/local_database_backup.dart';
import '../sync/project_sync_service.dart';

/// Operaciones de proyecto vinculadas a Supabase (crear / editar / eliminar).
abstract final class ProjectCloudActions {
  ProjectCloudActions._();

  static ProjectSyncService? _service(WidgetRef ref) {
    final client = ref.read(supabaseClientProvider);
    if (client == null) return null;
    return ProjectSyncService(ref.read(databaseProvider), client);
  }

  static Future<void> deleteProject(WidgetRef ref, Project project) async {
    final db = ref.read(databaseProvider);
    final sync = _service(ref);

    if (sync != null &&
        CloudRuntimeConfig.isActive &&
        ref.read(supabaseClientProvider)?.auth.currentUser != null) {
      await sync.deleteProject(project);
      return;
    }

    if (project.cloudId != null) {
      await CloudSessionStore.tombstoneCloudProject(project.cloudId!);
    }
    await db.deleteProjectFully(project.id);
  }

  /// Salir de un proyecto de otra persona (necesita conexión).
  static Future<void> leaveProject(WidgetRef ref, Project project) async {
    final sync = _service(ref);
    if (sync == null || !CloudRuntimeConfig.isActive) {
      throw StateError('Hace falta conexión para salir del proyecto.');
    }
    // Copia antes de borrar nada de este aparato.
    await LocalDatabaseBackup.create(
      ref.read(databaseProvider),
      label: 'antes-de-salir',
    );
    await sync.leaveProject(project);
  }

  static Future<int> createProject(
    WidgetRef ref, {
    required String name,
    String? director,
    String status = 'preproduction',
    int iconCode = 0xe3f4,
    int? groupId,
  }) async {
    final db = ref.read(databaseProvider);
    final sync = _service(ref);
    final workspaceId = await CloudSessionStore.workspaceId();
    final loggedIn = ref.read(supabaseClientProvider)?.auth.currentUser != null;

    if (sync != null &&
        CloudRuntimeConfig.isActive &&
        loggedIn &&
        workspaceId != null) {
      try {
        return await sync.createProject(
          workspaceId: workspaceId,
          name: name,
          directorDisplay: director,
          status: status,
          iconCode: iconCode,
        );
      } catch (e, st) {
        debugPrint(
          'Cloud createProject failed; falling back to local-only: $e\n$st',
        );
      }
    }

    return db.insertProject(
      ProjectsCompanion.insert(
        name: name,
        director: Value(director),
        status: Value(status),
        iconCode: Value(iconCode),
        groupId: Value(groupId),
      ),
    );
  }

  static Future<void> saveProject(WidgetRef ref, Project project) async {
    final db = ref.read(databaseProvider);
    await db.updateProject(project);

    final sync = _service(ref);
    if (sync == null ||
        !CloudRuntimeConfig.isActive ||
        ref.read(supabaseClientProvider)?.auth.currentUser == null) {
      return;
    }

    if (project.cloudId != null) {
      await sync.updateProject(project);
      return;
    }

    final workspaceId = await CloudSessionStore.workspaceId();
    if (workspaceId != null) {
      await sync.pushLocalProjects(workspaceId);
    }
  }
}
