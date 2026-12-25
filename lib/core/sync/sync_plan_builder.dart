import 'dart:isolate';

import '../access/shared_edit_pause.dart';
import '../database/app_database.dart';
import '../cloud/cloud_session.dart';
import '../cloud/project_role.dart';
import 'content_sync_base_store.dart';
import 'member_roles.dart';
import 'project_content_bundle.dart';
import 'project_content_sync_service.dart';
import 'sync_merge_store.dart';
import 'sync_plan.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Construye un [SyncPlan] comparando local vs nube sin aplicar cambios.
class SyncPlanBuilder {
  /// Con qué clave viaja en la fila del proyecto el papel de esta cuenta. No
  /// es una columna: la pone este equipo.
  static const memberRoleKey = 'iris_member_role';

  /// Lo que guarda `AuthScreen` como espacio de una cuenta de dirección.
  static const directorWorkspace = 'director';

  final AppDatabase _db;
  final SupabaseClient _client;

  SyncPlanBuilder(this._db, this._client);

  /// Lo que se pide a la nube: lo del espacio propio y lo compartido con esta
  /// cuenta. No basta con lo que la nube deje leer: la del administrador lee
  /// los proyectos de todos. Nulo: no hay nada que pedir.
  static String? projectsFilter(String workspaceId, Iterable<String> shared) {
    // Las cuentas de dirección no tienen espacio propio.
    final own = workspaceId == directorWorkspace
        ? null
        : 'workspace_id.eq.$workspaceId';
    final parts = [?own, if (shared.isNotEmpty) 'id.in.(${shared.join(',')})'];
    return parts.isEmpty ? null : parts.join(',');
  }

  /// [userId]: la cuenta con sesión, si no es la del cliente (pruebas).
  Future<SyncPlan> build(String workspaceId, {String? userId}) async {
    final user = userId ?? _client.auth.currentUser?.id;
    // Si esto falla se corta la pasada: sin la lista, un proyecto compartido
    // parecería borrado de la nube.
    final roles = user == null
        ? const <String, String?>{}
        : await fetchMemberRoles(_client, user);
    final filter = projectsFilter(workspaceId, roles.keys);
    final rows = filter == null
        ? const <Map<String, dynamic>>[]
        : [
            for (final row
                in await _client
                    .from('cloud_projects')
                    .select()
                    .or(filter)
                    .order('sort_order'))
              {
                ...row,
                if (row['workspace_id'] != workspaceId)
                  memberRoleKey: roles[row['id']],
              },
          ];

    // En lo suyo manda siempre el dueño, aunque se invitara a sí mismo.
    final own = {
      for (final row in rows)
        if (row['workspace_id'] == workspaceId) row['id'],
    };
    await fillMyRolesFromMembers(_db, {
      for (final MapEntry(:key, :value) in roles.entries)
        if (!own.contains(key)) key: ?value,
    });
    for (final p in await _db.select(_db.projects).get()) {
      if (p.memberRole != null && own.contains(p.cloudId)) {
        await _db.setProjectMemberRole(p.id, null);
      }
    }

    final tombstones = await CloudSessionStore.tombstonedCloudProjectIds();
    final locals = await _db.select(_db.projects).get();
    final localsByCloudId = {
      for (final p in locals)
        if (p.cloudId != null) p.cloudId!: p,
    };
    final cloudIds = <String>{};
    final items = <SyncPlanItem>[];

    for (final local in locals) {
      // Las copias de consulta de invitados no se suben nunca.
      if (local.cloudId == null && local.mirrorCloudId == null) {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.pushNewLocal,
            title: local.name,
            description: 'Proyecto nuevo en este dispositivo — subir a la nube',
            localProjectId: local.id,
            localProject: local,
          ),
        );
      }
    }

    for (final row in rows) {
      final cloudId = row['id'] as String;
      cloudIds.add(cloudId);

      if (tombstones.contains(cloudId)) {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.deleteCloud,
            title: row['name'] as String? ?? 'Proyecto',
            description:
                'Eliminado en este dispositivo — borrar también en la nube',
            cloudId: cloudId,
            cloudRow: Map<String, dynamic>.from(row),
          ),
        );
        continue;
      }

      final local = localsByCloudId[cloudId];
      if (local == null) {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.importFromCloud,
            title: row['name'] as String? ?? 'Proyecto',
            description: 'Existe en la nube pero no en este dispositivo',
            cloudId: cloudId,
            cloudRow: Map<String, dynamic>.from(row),
          ),
        );
        continue;
      }

      final diffs = _diffProject(local, row);
      if (diffs.isEmpty) continue;

      final cloudUpdated = DateTime.tryParse(
        row['updated_at'] as String? ?? '',
      );

      if (cloudUpdated == null) {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.conflict,
            title: local.name,
            description: 'Datos distintos — elige qué versión conservar',
            localProjectId: local.id,
            cloudId: cloudId,
            localProject: local,
            cloudRow: Map<String, dynamic>.from(row),
            diffs: diffs,
          ),
        );
        continue;
      }

      final localUpdated = local.syncUpdatedAt ?? local.updatedAt;

      if (localUpdated.isAfter(cloudUpdated)) {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.updateCloudFromLocal,
            title: local.name,
            description: 'Cambios locales más recientes — subir a la nube',
            localProjectId: local.id,
            cloudId: cloudId,
            localProject: local,
            cloudRow: Map<String, dynamic>.from(row),
            diffs: diffs,
          ),
        );
      } else if (cloudUpdated.isAfter(localUpdated)) {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.updateLocalFromCloud,
            title: local.name,
            description: 'Cambios en la nube más recientes — descargar aquí',
            localProjectId: local.id,
            cloudId: cloudId,
            localProject: local,
            cloudRow: Map<String, dynamic>.from(row),
            diffs: diffs,
          ),
        );
      } else {
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.conflict,
            title: local.name,
            description:
                'Modificado en ambos sitios — elige qué versión conservar',
            localProjectId: local.id,
            cloudId: cloudId,
            localProject: local,
            cloudRow: Map<String, dynamic>.from(row),
            diffs: diffs,
          ),
        );
      }
    }

    for (final local in locals) {
      final cid = local.cloudId;
      if (cid == null || cloudIds.contains(cid)) continue;
      if (tombstones.contains(cid)) continue;

      items.add(
        SyncPlanItem(
          action: SyncPlanAction.deleteLocal,
          title: local.name,
          description: 'Ya no está en la nube (borrado en otro dispositivo)',
          localProjectId: local.id,
          cloudId: cid,
          localProject: local,
        ),
      );
    }

    await _appendContentItems(items, locals, tombstones);

    return SyncPlan(items: _followCloud(items, locals));
  }

  /// Cuándo se devolvió cada proyecto a la versión de la nube.
  static final _restored = Expando<Map<String, DateTime>>();
  static const _restoreEvery = Duration(minutes: 10);

  /// En un proyecto que solo se consulta manda siempre la nube: rechazaría
  /// la subida, y lo cambiado aquí dejaría una versión vieja a la vista. La
  /// descarga guarda antes una copia de la base.
  List<SyncPlanItem> _followCloud(
    List<SyncPlanItem> items,
    List<Project> locals,
  ) {
    final readOnly = {
      for (final p in locals)
        if (ProjectRole.isReadOnly(p.memberRole)) p.id,
    };
    // En pausa (026) sigue bajando lo nuevo, pero lo de aquí ni sube ni se
    // pisa: espera a que se abra.
    final paused = {
      for (final p in locals)
        if (SharedEditPause.appliesTo(p.memberRole) && !readOnly.contains(p.id))
          p.id,
    };
    if (readOnly.isEmpty && paused.isEmpty) return items;
    return [
      for (final item in items)
        if (paused.contains(item.localProjectId))
          ?_uploads.contains(item.action) ? null : item
        else if (!readOnly.contains(item.localProjectId))
          item
        else
          ?_fromCloud(item),
    ];
  }

  static const _uploads = {
    SyncPlanAction.updateCloudFromLocal,
    SyncPlanAction.conflict,
    SyncPlanAction.pushContentLocal,
    SyncPlanAction.contentConflict,
  };

  SyncPlanItem? _fromCloud(SyncPlanItem item) {
    final action = switch (item.action) {
      SyncPlanAction.updateCloudFromLocal ||
      SyncPlanAction.conflict => SyncPlanAction.updateLocalFromCloud,
      SyncPlanAction.pushContentLocal || SyncPlanAction.contentConflict =>
        // Sin copia en la nube no hay nada que bajar ni permiso para subir.
        item.cloudContentSummary == null
            ? null
            : SyncPlanAction.pullContentCloud,
      _ => item.action,
    };
    if (action == null) return null;
    if (action == item.action) return item;
    // Si algo de este equipo volviera a cambiar solo, sin esto se bajaría lo
    // mismo cada minuto.
    if (item.action == SyncPlanAction.pushContentLocal) {
      final once = '${item.cloudId}:${item.cloudContentHash}';
      final seen = _restored[_db] ??= {};
      final last = seen[once];
      final now = DateTime.now();
      if (last != null && now.difference(last) < _restoreEvery) return null;
      seen[once] = now;
    }
    return SyncPlanItem(
      action: action,
      title: item.title,
      description: 'Solo consulta: se queda la versión de la nube',
      localProjectId: item.localProjectId,
      cloudId: item.cloudId,
      localProject: item.localProject,
      cloudRow: item.cloudRow,
      diffs: item.diffs,
      localContentSummary: item.localContentSummary,
      cloudContentSummary: item.cloudContentSummary,
      cloudContentHash: item.cloudContentHash,
    );
  }

  /// Proyectos ya comparados entero con la nube en esta sesión, por huella.
  static final _verified = Expando<Set<String>>();

  /// El cálculo de la huella recorre todo el proyecto: fuera de la interfaz.
  static Future<String> _hashAside(Map<String, dynamic> bundle) =>
      Isolate.run(() => ProjectContentBundle.hashBundle(bundle));

  /// Ni aquí ni en la nube ha cambiado nada desde la última vez que
  /// coincidieron y se comprobó con el contenido delante.
  Future<bool> _isUnchanged(
    Project local,
    String localHash,
    String? cloudHash,
  ) async {
    if (cloudHash == null || cloudHash != localHash) return false;
    if (!(_verified[_db]?.contains('${local.cloudId}:$cloudHash') ?? false)) {
      return false;
    }
    final base = await ContentSyncBaseStore.load(_db, local.id);
    return base?.localHash == localHash &&
        base?.cloudHash == cloudHash &&
        await ContentBaseBundleStore.has(_db, local.id);
  }

  Future<void> _appendContentItems(
    List<SyncPlanItem> items,
    List<Project> locals,
    Set<String> tombstones,
  ) async {
    final linked = locals
        .where((p) => p.cloudId != null && !tombstones.contains(p.cloudId))
        .toList();
    if (linked.isEmpty) return;

    final contentSync = ProjectContentSyncService(_db, _client);
    final Map<String, Map<String, dynamic>> snapshots;
    final bundles = <int, Map<String, dynamic>>{};
    final hashes = <int, String>{};
    final unchanged = <String>{};
    try {
      // Primero solo las huellas: el contenido entero (varios MB por
      // proyecto) se baja únicamente de los que pueden haber cambiado.
      final cloudHashes = await contentSync.fetchSnapshotHashes(
        linked.map((p) => p.cloudId!).toList(),
      );
      for (final local in linked) {
        final bundle = await ProjectContentBundle.export(_db, local.id);
        final hash = await _hashAside(bundle);
        bundles[local.id] = bundle;
        hashes[local.id] = hash;
        if (await _isUnchanged(local, hash, cloudHashes[local.cloudId])) {
          unchanged.add(local.cloudId!);
        }
      }
      snapshots = await contentSync.fetchAllSnapshots([
        for (final p in linked)
          if (!unchanged.contains(p.cloudId)) p.cloudId!,
      ]);
    } on SnapshotsTableMissing {
      // Migración 007 no aplicada: sync de metadatos sigue funcionando.
      return;
    }

    for (final local in linked) {
      final cloudId = local.cloudId!;
      if (unchanged.contains(cloudId)) continue;
      final localSummary = await ProjectContentBundle.summarizeLocal(
        _db,
        local.id,
      );
      final localBundle = bundles[local.id]!;
      final localHash = hashes[local.id]!;
      final snap = snapshots[cloudId];

      if (snap == null) {
        // Un proyecto sin escenas puede tener biblia y moodboard.
        if (localSummary.isEmpty &&
            !await ProjectContentBundle.hasLocalContent(_db, local.id)) {
          continue;
        }
        items.add(
          SyncPlanItem(
            action: SyncPlanAction.pushContentLocal,
            title: '${local.name} — contenido',
            description:
                'Escenas, planos y datos del proyecto solo en este dispositivo',
            localProjectId: local.id,
            cloudId: cloudId,
            localProject: local,
            localContentSummary: localSummary,
          ),
        );
        continue;
      }

      final cloudHash = snap['content_hash'] as String?;
      final cloudContent = snap['content'];
      final cloudSummary = cloudContent is Map<String, dynamic>
          ? ProjectContentBundle.summarize(cloudContent)
          : ContentSyncSummary(
              sceneCount: bundleIntOr(snap['scene_count'], 0),
              shotCount: bundleIntOr(snap['shot_count'], 0),
            );

      if (cloudHash == localHash ||
          ProjectContentBundle.contentMatchesSnapshot(localHash, snap)) {
        // Iguales: este es el nuevo punto de partida. Guardarlo deja las
        // huellas en la base (y en SHA-256) aunque no haya nada que subir.
        final synced = ContentSyncBase(
          localHash: localHash,
          cloudHash: cloudHash ?? localHash,
        );
        final base = await ContentSyncBaseStore.load(_db, local.id);
        final baseMoved =
            base?.localHash != synced.localHash ||
            base?.cloudHash != synced.cloudHash;
        if (baseMoved) {
          await ContentSyncBaseStore.save(_db, local.id, synced);
        }
        // También es la base para mezclar si un día cambian los dos lados.
        if (cloudContent is Map &&
            (baseMoved || !await ContentBaseBundleStore.has(_db, local.id))) {
          await ContentBaseBundleStore.save(
            _db,
            local.id,
            local: localBundle,
            cloud: Map<String, dynamic>.from(cloudContent),
          );
        }
        // Mismo contenido, pero con uid distintos (este equipo bajó el
        // proyecto antes de que los uid viajaran): sus imágenes no encuentran
        // su fila. Descargar no cambia nada más y deja los uid de la nube.
        if (cloudContent is Map &&
            !ProjectContentBundle.uidsMatch(
              localBundle,
              Map<String, dynamic>.from(cloudContent),
            )) {
          items.add(
            SyncPlanItem(
              action: SyncPlanAction.pullContentCloud,
              title: '${local.name} — contenido',
              description:
                  'Mismo contenido; descargar para recibir las imágenes y '
                  'archivos de la nube',
              localProjectId: local.id,
              cloudId: cloudId,
              localProject: local,
              localContentSummary: localSummary,
              cloudContentSummary: ProjectContentBundle.summarize(
                Map<String, dynamic>.from(cloudContent),
              ),
              cloudContentHash: cloudHash,
            ),
          );
        } else if (cloudHash != null && cloudContent is Map) {
          // Comprobado con el contenido a mano: mientras no cambie, las
          // próximas pasadas no necesitan bajarlo.
          (_verified[_db] ??= <String>{}).add('$cloudId:$cloudHash');
        }
        continue;
      }

      final cloudNow =
          cloudHash ??
          (cloudContent is Map
              ? ProjectContentBundle.hashBundle(
                  Map<String, dynamic>.from(cloudContent),
                )
              : null);

      SyncPlanItem contentItem(SyncPlanAction action, String description) =>
          SyncPlanItem(
            action: action,
            title: '${local.name} — contenido',
            description: description,
            localProjectId: local.id,
            cloudId: cloudId,
            localProject: local,
            localContentSummary: localSummary,
            cloudContentSummary: cloudSummary,
            cloudContentHash: cloudNow,
            diffs: _contentDiffs(localSummary, cloudSummary),
          );

      // Quién ha cambiado desde la última sincronización se decide por las
      // huellas guardadas entonces, no por horas: una descarga reemplaza el
      // contenido local y no puede depender del reloj.
      final base = await ContentSyncBaseStore.load(_db, local.id);
      if (base == null) {
        if (localSummary.isEmpty &&
            !await ProjectContentBundle.hasLocalContent(_db, local.id)) {
          items.add(
            contentItem(
              SyncPlanAction.pullContentCloud,
              'Contenido en la nube — descargar a este dispositivo',
            ),
          );
        } else {
          items.add(
            contentItem(
              SyncPlanAction.contentConflict,
              'Contenido distinto aquí y en la nube — elige qué versión '
              'conservar',
            ),
          );
        }
        continue;
      }

      // La base puede ser de antes de SHA-256: se compara con su método.
      final localChanged = !ProjectContentBundle.bundleMatchesHash(
        localBundle,
        base.localHash,
      );
      // La huella de la nube sirve si está en el mismo formato que la base;
      // si no (subida ya con SHA-256), se calcula del contenido.
      final sameFormat =
          cloudHash != null &&
          ProjectContentBundle.isLegacyHash(cloudHash) ==
              ProjectContentBundle.isLegacyHash(base.cloudHash);
      // Con el contenido de la nube a mano se compara el contenido (vale la
      // huella con o sin rutas); si no, la huella guardada.
      final compareContent =
          cloudContent is Map &&
          !(sameFormat && ProjectContentBundle.isLegacyHash(base.cloudHash));
      final cloudChanged = compareContent
          ? !ProjectContentBundle.bundleMatchesHash(
              Map<String, dynamic>.from(cloudContent),
              base.cloudHash,
            )
          : cloudNow != base.cloudHash;

      if (localChanged && cloudChanged) {
        items.add(
          contentItem(
            SyncPlanAction.contentConflict,
            'Modificado aquí y en la nube — elige qué versión conservar',
          ),
        );
      } else if (localChanged) {
        items.add(
          contentItem(
            SyncPlanAction.pushContentLocal,
            'Cambios en este dispositivo — subir a la nube',
          ),
        );
      } else if (cloudChanged) {
        items.add(
          contentItem(
            SyncPlanAction.pullContentCloud,
            'Cambios en la nube — descargar a este dispositivo',
          ),
        );
      }
    }
  }

  List<SyncFieldDiff> _contentDiffs(
    ContentSyncSummary local,
    ContentSyncSummary cloud,
  ) {
    final diffs = <SyncFieldDiff>[];
    void cmp(String field, String label, int a, int b) {
      if (a != b) {
        diffs.add(
          SyncFieldDiff(
            field: field,
            label: label,
            localValue: '$a',
            cloudValue: '$b',
          ),
        );
      }
    }

    cmp('scenes', 'Escenas', local.sceneCount, cloud.sceneCount);
    cmp('shots', 'Planos', local.shotCount, cloud.shotCount);
    cmp(
      'sets',
      'Sets de rodaje',
      local.locationSetCount,
      cloud.locationSetCount,
    );
    cmp(
      'docs',
      'Docs. rodaje',
      local.shootDocumentCount,
      cloud.shootDocumentCount,
    );
    return diffs;
  }

  List<SyncFieldDiff> _diffProject(Project local, Map<String, dynamic> row) {
    final diffs = <SyncFieldDiff>[];

    void cmp(String field, String label, String? a, String? b) {
      final na = _norm(a);
      final nb = _norm(b);
      if (na != nb) {
        diffs.add(
          SyncFieldDiff(
            field: field,
            label: label,
            localValue: a?.isEmpty == true ? null : a,
            cloudValue: b?.isEmpty == true ? null : b,
          ),
        );
      }
    }

    cmp('name', 'Nombre', local.name, row['name'] as String?);
    cmp(
      'director',
      'Director',
      local.director,
      row['director_display'] as String?,
    );
    cmp(
      'description',
      'Descripción',
      local.description,
      row['description'] as String?,
    );
    cmp('client', 'Cliente', local.clientName, row['client_name'] as String?);
    cmp(
      'status',
      'Estado',
      _statusLabel(local.status),
      _statusLabel(row['status'] as String? ?? 'preproduction'),
    );
    cmp('sort', 'Orden', '${local.sortOrder}', '${row['sort_order'] ?? 0}');
    // icon_code: omitido (cosmético; defaults distintos local vs nube no deben bloquear sync)

    return diffs;
  }

  String? _norm(String? v) => v?.trim().isEmpty == true ? null : v?.trim();

  String _statusLabel(String status) => switch (status) {
    'shooting' => 'Rodaje',
    'post' => 'Post',
    _ => 'Preproducción',
  };
}
