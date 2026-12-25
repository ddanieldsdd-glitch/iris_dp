import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../access/shared_edit_pause.dart';
import '../utils/error_log.dart';
import '../cloud/project_role.dart';
import '../database/app_database.dart';
import '../database/local_database_backup.dart';
import 'bundle_changes.dart';
import 'content_sync_base_store.dart';
import 'device_label.dart';
import 'sync_merge_store.dart';
import 'project_activity_service.dart';
import 'project_content_bundle.dart';

/// La tabla `cloud_project_snapshots` aún no está en Supabase (migración 007).
class SnapshotsTableMissing implements Exception {
  const SnapshotsTableMissing();
}

/// La nube ya no tiene la versión con la que se decidió subir: otro
/// dispositivo ha subido entretanto. No se sube; la próxima sincronización lo
/// presenta como conflicto.
class CloudContentChanged implements Exception {
  const CloudContentChanged();
}

/// La columna `updated_device` aún no está en Supabase (migración 011).
bool isMissingDeviceColumn(PostgrestException error) =>
    error.message.contains('updated_device');

/// La nube rechaza la subida: su copia es de un formato más nuevo que el que
/// manda este equipo (migración 018).
bool isOlderSnapshotVersion(PostgrestException error) =>
    error.message.contains('IRIS_SNAPSHOT_OLDER_VERSION');

/// Se deja de enviar `updated_device` al ver que falta la columna.
bool hasDeviceColumn = true;

bool isMissingSnapshotsTable(Object error) {
  if (error is! PostgrestException) return false;
  return error.code == 'PGRST205' ||
      error.message.contains('cloud_project_snapshots');
}

/// Sube y descarga snapshots de contenido del proyecto en Supabase.
class ProjectContentSyncService {
  final AppDatabase _db;
  final SupabaseClient _client;

  ProjectContentSyncService(this._db, this._client);

  /// Tras cada subida: el canal en vivo lo avisa a los otros equipos (ver
  /// `RealtimeHub`). Sin canal, no hace nada.
  static Future<void> Function(String projectCloudId, String hash)? onUploaded;

  /// Sube el contenido local solo si la nube sigue en [expectedCloudHash], la
  /// huella que se vio al decidir subir (`null`: no había copia en la nube).
  /// Si ha cambiado, lanza [CloudContentChanged] y no escribe nada.
  Future<void> upload(
    int localProjectId,
    String projectCloudId, {
    required String? expectedCloudHash,
  }) async {
    final bundle = await ProjectContentBundle.export(_db, localProjectId);
    final before = await _lastSynced(localProjectId);
    final hash = await uploadBundle(
      projectCloudId,
      bundle,
      expectedCloudHash: expectedCloudHash,
    );
    // Autoría: lo que este equipo cambió desde la última sincronización.
    if (before != null) {
      unawaited(
        ProjectActivityService(
          _client,
        ).record(projectCloudId, BundleChanges.between(before, bundle)),
      );
    }

    final syncedAt = DateTime.now().toUtc();
    await (_db.update(_db.projects)..where((p) => p.id.equals(localProjectId)))
        .write(ProjectsCompanion(contentSyncUpdatedAt: Value(syncedAt)));
    // Este dispositivo y la nube quedan iguales: punto de partida para
    // saber quién cambia después.
    await ContentSyncBaseStore.save(
      _db,
      localProjectId,
      ContentSyncBase(localHash: hash, cloudHash: hash),
    );
    // Lo subido es la base para mezclar la próxima vez.
    await ContentBaseBundleStore.save(
      _db,
      localProjectId,
      local: bundle,
      cloud: bundle,
    );
  }

  /// Lo que este equipo tenía en la última sincronización, si se guardó.
  Future<Map<String, dynamic>?> _lastSynced(int localProjectId) async {
    try {
      final base = await ContentSyncBaseStore.load(_db, localProjectId);
      if (base == null) return null;
      return (await ContentBaseBundleStore.load(
        _db,
        localProjectId,
        localHash: base.localHash,
        cloudHash: base.cloudHash,
      ))?.local;
    } catch (_) {
      // Sin base no hay autoría de esta subida; subir sigue igual.
      return null;
    }
  }

  /// Escribe [bundle] en la nube con la misma condición que [upload], sin
  /// tocar nada de aquí. Devuelve su huella.
  Future<String> uploadBundle(
    String projectCloudId,
    Map<String, dynamic> bundle, {
    required String? expectedCloudHash,
  }) async {
    final hash = ProjectContentBundle.hashBundle(bundle);
    final summary = ProjectContentBundle.summarize(bundle);
    final row = {
      'project_id': projectCloudId,
      'content': bundle,
      'content_hash': hash,
      'scene_count': summary.sceneCount,
      'shot_count': summary.shotCount,
      // `updated_at` lo pone el servidor: el reloj de este equipo no cuenta.
      if (hasDeviceColumn) 'updated_device': deviceLabel(),
    };

    try {
      await _write(projectCloudId, expectedCloudHash, row);
    } on PostgrestException catch (e) {
      // Supabase sin la migración 011: se sube igual, sin decir el equipo.
      if (!isMissingDeviceColumn(e)) rethrow;
      hasDeviceColumn = false;
      row.remove('updated_device');
      await _write(projectCloudId, expectedCloudHash, row);
    }
    unawaited(onUploaded?.call(projectCloudId, hash));
    return hash;
  }

  /// Inserta (no había copia) o actualiza solo si la nube sigue igual.
  Future<void> _write(
    String projectCloudId,
    String? expectedCloudHash,
    Map<String, dynamic> row,
  ) async {
    try {
      if (expectedCloudHash == null) {
        // Sin copia en la nube: si alguien la ha creado entretanto, el insert
        // choca con la clave y no se pisa.
        await _client.from('cloud_project_snapshots').insert(row);
      } else if (!await _updateIfUnchanged(
        projectCloudId,
        expectedCloudHash,
        row,
      )) {
        throw const CloudContentChanged();
      }
    } on PostgrestException catch (e) {
      // La nube tiene el proyecto en un formato más nuevo (migración 018).
      if (isOlderSnapshotVersion(e)) throw const BundleTooNewException();
      // El aviso de columna que falta también nombra la tabla.
      if (isMissingDeviceColumn(e)) rethrow;
      if (isMissingSnapshotsTable(e)) throw const SnapshotsTableMissing();
      if (e.code == '23505') throw const CloudContentChanged();
      rethrow;
    }
  }

  /// Escribe [row] solo si la copia de la nube tiene la huella [expected].
  /// Devuelve si se escribió.
  Future<bool> _updateIfUnchanged(
    String projectCloudId,
    String expected,
    Map<String, dynamic> row,
  ) async {
    final updated = await _client
        .from('cloud_project_snapshots')
        .update(row)
        .eq('project_id', projectCloudId)
        .eq('content_hash', expected)
        .select('project_id');
    if (updated.isNotEmpty) return true;

    // Copias antiguas sin `content_hash`: la huella se calcula del contenido,
    // como hace el plan.
    final current = await fetchSnapshotRow(projectCloudId);
    if (current == null || current['content_hash'] != null) return false;
    final content = current['content'];
    if (content is! Map ||
        !ProjectContentBundle.bundleMatchesHash(
          Map<String, dynamic>.from(content),
          expected,
        )) {
      return false;
    }
    final legacy = await _client
        .from('cloud_project_snapshots')
        .update(row)
        .eq('project_id', projectCloudId)
        .isFilter('content_hash', null)
        .select('project_id');
    return legacy.isNotEmpty;
  }

  Future<bool> download(int localProjectId, String projectCloudId) async {
    Map<String, dynamic>? row;
    try {
      row = await _client
          .from('cloud_project_snapshots')
          .select()
          .eq('project_id', projectCloudId)
          .maybeSingle();
    } catch (e) {
      if (isMissingSnapshotsTable(e)) return false;
      rethrow;
    }

    if (row == null) return false;

    final content = row['content'];
    if (content is! Map) return false;

    final bundle = Map<String, dynamic>.from(content);
    if (!ProjectContentBundle.hasMeaningfulContent(bundle)) return false;

    // La descarga reemplaza el contenido local: antes se guarda una copia de
    // la base de datos por si hay que volver atrás.
    final local = await ProjectContentBundle.export(_db, localProjectId);
    if (ProjectContentBundle.hasMeaningfulContent(local)) {
      await LocalDatabaseBackup.create(_db, label: 'antes-de-descargar');
    }

    await ProjectContentBundle.importBundle(_db, localProjectId, bundle);
    final imported = await ProjectContentBundle.export(_db, localProjectId);
    await ContentSyncBaseStore.save(
      _db,
      localProjectId,
      ContentSyncBase(
        localHash: ProjectContentBundle.hashBundle(imported),
        cloudHash:
            row['content_hash'] as String? ??
            ProjectContentBundle.hashBundle(bundle),
      ),
    );
    await ContentBaseBundleStore.save(
      _db,
      localProjectId,
      local: imported,
      cloud: bundle,
    );

    final cloudUpdated =
        DateTime.tryParse(row['updated_at'] as String? ?? '') ?? DateTime.now();
    await (_db.update(_db.projects)..where((p) => p.id.equals(localProjectId)))
        .write(ProjectsCompanion(contentSyncUpdatedAt: Value(cloudUpdated)));
    return true;
  }

  Future<Map<String, dynamic>?> fetchSnapshotRow(String projectCloudId) async {
    try {
      final row = await _client
          .from('cloud_project_snapshots')
          .select()
          .eq('project_id', projectCloudId)
          .maybeSingle();
      if (row == null) return null;
      return Map<String, dynamic>.from(row);
    } catch (e) {
      if (isMissingSnapshotsTable(e)) return null;
      rethrow;
    }
  }

  Future<Map<String, Map<String, dynamic>>> fetchAllSnapshots(
    List<String> projectCloudIds,
  ) async {
    if (projectCloudIds.isEmpty) return {};
    try {
      final rows = await _client
          .from('cloud_project_snapshots')
          .select()
          .inFilter('project_id', projectCloudIds);
      return {
        for (final row in rows as List)
          row['project_id'] as String: Map<String, dynamic>.from(row),
      };
    } catch (e) {
      if (isMissingSnapshotsTable(e)) throw const SnapshotsTableMissing();
      rethrow;
    }
  }

  Future<void> deleteSnapshot(String projectCloudId) async {
    try {
      await _client
          .from('cloud_project_snapshots')
          .delete()
          .eq('project_id', projectCloudId);
    } catch (e, st) {
      await ErrorLog.recordUnlessOffline(e, st, context: 'Borrar de la nube');
    }
  }

  /// Solo la huella de cada copia, sin el contenido: basta para saber si
  /// algo ha cambiado.
  Future<Map<String, String?>> fetchSnapshotHashes(
    List<String> projectCloudIds,
  ) async {
    if (projectCloudIds.isEmpty) return {};
    try {
      final rows = await _client
          .from('cloud_project_snapshots')
          .select('project_id, content_hash')
          .inFilter('project_id', projectCloudIds);
      return {
        for (final row in rows as List)
          row['project_id'] as String: row['content_hash'] as String?,
      };
    } catch (e) {
      if (isMissingSnapshotsTable(e)) throw const SnapshotsTableMissing();
      rethrow;
    }
  }

  /// Versiones guardadas de un proyecto, de la más nueva a la más antigua.
  /// `null` si Supabase aún no tiene la migración 013.
  Future<List<CloudVersion>?> listVersions(String projectCloudId) async {
    try {
      final rows = await _client
          .from('cloud_project_snapshot_history')
          .select('id, saved_at, scene_count, shot_count, updated_device')
          .eq('project_id', projectCloudId)
          .order('saved_at', ascending: false);
      return [
        for (final row in rows as List)
          CloudVersion(
            id: row['id'] as int,
            savedAt: DateTime.parse(row['saved_at'] as String).toLocal(),
            sceneCount: row['scene_count'] as int? ?? 0,
            shotCount: row['shot_count'] as int? ?? 0,
            device: row['updated_device'] as String?,
          ),
      ];
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' || e.code == '42P01') return null;
      rethrow;
    }
  }

  /// Vuelve la nube a [versionId] y lo trae a este equipo (antes de bajarlo
  /// se guarda una copia local). Lo que había en la nube queda en el
  /// historial.
  Future<bool> restoreVersion(
    int localProjectId,
    String projectCloudId,
    int versionId,
  ) async {
    await _client.rpc(
      'iris_restore_snapshot',
      params: {'p_version': versionId},
    );
    return download(localProjectId, projectCloudId);
  }
}

/// Una versión anterior del contenido de un proyecto en la nube.
class CloudVersion {
  final int id;
  final DateTime savedAt;
  final int sceneCount;
  final int shotCount;
  final String? device;

  const CloudVersion({
    required this.id,
    required this.savedAt,
    required this.sceneCount,
    required this.shotCount,
    this.device,
  });
}

/// Cola offline de subidas de contenido pendientes.
class CloudSyncQueueService {
  final AppDatabase _db;
  final SupabaseClient? _client;

  CloudSyncQueueService(this._db, [this._client]);

  Future<void> enqueueContentUpload(int localProjectId, String cloudId) async {
    final pending =
        await (_db.select(_db.cloudSyncQueue)..where(
              (q) =>
                  q.entityType.equals('project_content') &
                  q.localEntityId.equals('$localProjectId') &
                  q.processed.equals(false),
            ))
            .get();
    if (pending.isNotEmpty) return;

    await _db
        .into(_db.cloudSyncQueue)
        .insert(
          CloudSyncQueueCompanion.insert(
            entityType: 'project_content',
            localEntityId: '$localProjectId',
            operation: 'upsert',
            payloadJson: Value(jsonEncode({'cloudId': cloudId})),
          ),
        );
  }

  Future<int> processPending({SupabaseClient? client}) async {
    final supa = client ?? _client;
    if (supa == null) return 0;

    final sync = ProjectContentSyncService(_db, supa);
    final pending =
        await (_db.select(_db.cloudSyncQueue)
              ..where((q) => q.processed.equals(false))
              ..orderBy([(q) => OrderingTerm.asc(q.createdAt)]))
            .get();

    var processed = 0;
    for (final item in pending) {
      if (item.entityType != 'project_content') continue;
      try {
        final payload = item.payloadJson != null
            ? jsonDecode(item.payloadJson!) as Map<String, dynamic>
            : <String, dynamic>{};
        final cloudId = payload['cloudId'] as String?;
        final localId = int.tryParse(item.localEntityId);
        if (cloudId == null || localId == null) continue;

        // En un proyecto que solo se consulta no se sube nada: la próxima
        // pasada deja aquí lo de la nube.
        final project = await _db.getProject(localId);
        // En pausa (026) se queda en la cola hasta que se abra.
        if (SharedEditPause.appliesTo(project?.memberRole) &&
            !ProjectRole.isReadOnly(project?.memberRole)) {
          continue;
        }
        if (ProjectRole.isReadOnly(project?.memberRole)) {
          await (_db.update(_db.cloudSyncQueue)
                ..where((q) => q.id.equals(item.id)))
              .write(const CloudSyncQueueCompanion(processed: Value(true)));
          continue;
        }

        // Sin sincronización previa no se sabe quién tiene la buena: lo
        // decide el usuario en el plan.
        final base = await ContentSyncBaseStore.load(_db, localId);
        if (base == null) continue;
        final local = await ProjectContentBundle.export(_db, localId);
        if (!ProjectContentBundle.bundleMatchesHash(local, base.localHash)) {
          // Solo si la nube no ha cambiado desde entonces; si ha cambiado
          // es un conflicto y queda pendiente para revisarlo.
          await sync.upload(
            localId,
            cloudId,
            expectedCloudHash: base.cloudHash,
          );
        }
        await (_db.update(_db.cloudSyncQueue)
              ..where((q) => q.id.equals(item.id)))
            .write(const CloudSyncQueueCompanion(processed: Value(true)));
        processed++;
      } catch (e, st) {
        if (e is CloudContentChanged) continue;
        if (e is SnapshotsTableMissing || isMissingSnapshotsTable(e)) {
          // Migración 007 pendiente en Supabase; se reintentará luego.
          break;
        }
        // Se reintentará en la próxima pasada, pero queda constancia.
        await ErrorLog.recordUnlessOffline(
          e,
          st,
          context: 'Subir el proyecto ${item.localEntityId}',
        );
      }
    }
    return processed;
  }
}
