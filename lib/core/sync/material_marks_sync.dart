import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/cloudinary_config.dart';
import '../cloud/project_role.dart';
import '../database/app_database.dart';
import '../database/database_provider.dart';
import '../database/material_mark_queries.dart';
import '../utils/error_log.dart';
import 'cloud_media_service.dart';
import 'realtime_hub.dart';

/// Lo que hace falta de la nube (024). Aparte, para probar sin ella.
abstract class MaterialCloud {
  Future<void> push(
    String projectCloudId,
    List<Map<String, dynamic>> marks,
    List<Map<String, dynamic>> issues,
  );

  Future<Map<String, dynamic>> pull(String projectCloudId);

  /// Sube la foto de un problema y devuelve su dirección.
  Future<String?> uploadPhoto(String projectCloudId, String uid, String path);
}

class SupabaseMaterialCloud implements MaterialCloud {
  SupabaseMaterialCloud(this._client);

  final SupabaseClient _client;

  @override
  Future<void> push(
    String projectCloudId,
    List<Map<String, dynamic>> marks,
    List<Map<String, dynamic>> issues,
  ) => _client.rpc<void>(
    'iris_material_push',
    params: {'p_project': projectCloudId, 'p_marks': marks, 'p_issues': issues},
  );

  @override
  Future<Map<String, dynamic>> pull(String projectCloudId) async =>
      Map<String, dynamic>.from(
        await _client.rpc<dynamic>(
              'iris_material_pull',
              params: {'p_project': projectCloudId},
            )
            as Map,
      );

  @override
  Future<String?> uploadPhoto(String projectCloudId, String uid, String path) =>
      CloudMediaService(_client).uploadLoosePhoto(
        localPath: path,
        publicId:
            '${CloudinaryConfig.rootFolder}/material/$projectCloudId/$uid',
      );
}

/// Un problema que acaba de llegar de otra persona.
typedef MaterialAlert = ({
  int projectId,
  String itemName,
  String note,
  String? by,
});

/// Lleva y trae las marcas del material (B.5): sube lo pendiente, baja lo de
/// los demás y se queda con lo último de cada cosa.
class MaterialMarksSync {
  MaterialMarksSync(this._db, this._cloud, {this.announce});

  final AppDatabase _db;
  final MaterialCloud? _cloud;

  /// Avisa en vivo a los demás equipos de que hay algo nuevo.
  final Future<void> Function(String projectCloudId)? announce;

  static const maxMarksPerPush = 500;
  static const maxIssuesPerPush = 100;

  /// Un problema de hace más no es novedad: al abrir un aparato nuevo no
  /// salta un aviso por cada uno.
  static const alertWindow = Duration(days: 2);

  final _alerts = StreamController<MaterialAlert>.broadcast();
  Stream<MaterialAlert> get alerts => _alerts.stream;

  final Map<int, Future<bool>> _running = {};
  final Set<int> _again = {};

  void dispose() => unawaited(_alerts.close());

  /// Todos los proyectos ([all]) o solo los que tienen algo por subir. Nunca
  /// lanza.
  Future<void> syncAll({required bool all}) async {
    if (_cloud == null) return;
    final ids = all
        ? {
            for (final p in await _db.select(_db.projects).get())
              if (p.cloudId != null) p.id,
          }
        : await _db.projectsWithPendingMaterial();
    for (final id in ids) {
      await sync(id);
    }
  }

  Future<void> syncCloudId(String cloudId) async {
    final row = await (_db.select(
      _db.projects,
    )..where((p) => p.cloudId.equals(cloudId))).getSingleOrNull();
    if (row != null) await sync(row.id);
  }

  /// Sube y baja lo de un proyecto. Devuelve si se pudo; nunca lanza. Una
  /// sola a la vez: lo marcado entre medias sale en la siguiente vuelta.
  Future<bool> sync(int projectId) {
    final running = _running[projectId];
    if (running != null) {
      _again.add(projectId);
      return running;
    }
    return _running[projectId] = () async {
      try {
        var ok = await _once(projectId);
        while (ok && _again.remove(projectId)) {
          ok = await _once(projectId);
        }
        return ok;
      } finally {
        _again.remove(projectId);
        unawaited(_running.remove(projectId));
      }
    }();
  }

  Future<bool> _once(int projectId) async {
    final cloud = _cloud;
    if (cloud == null) return false;
    final project = await _db.getProject(projectId);
    final cloudId = project?.cloudId;
    if (project == null || cloudId == null) return false;
    try {
      try {
        await _push(cloud, projectId, cloudId);
      } on PostgrestException catch (e) {
        // En pausa (026): lo pendiente se guarda para cuando se abra.
        if (!e.message.contains('IRIS_ACCESS_PAUSED')) {
          if (!e.message.contains('IRIS_MATERIAL_FORBIDDEN')) rethrow;
          // Ya no puede marcar aquí (cambió de puesto): lo suyo no va a
          // subir nunca, y vuelve a verse lo que hay en la nube.
          await _dropPending(projectId);
        }
      }
      await _apply(
        project,
        await cloud.pull(cloudId),
        notify: ProjectRole.canMarkMaterial(project.memberRole),
      );
      return true;
    } on PostgrestException catch (e, st) {
      // Sin la 024 en la nube se queda guardado aquí hasta que esté; sin
      // acceso al proyecto no hay nada que traer.
      if (e.code == 'PGRST202' ||
          e.message.contains('IRIS_MATERIAL_FORBIDDEN')) {
        return false;
      }
      unawaited(ErrorLog.record(e, st, context: 'Marcas del material'));
      return false;
    } catch (e, st) {
      unawaited(
        ErrorLog.recordUnlessOffline(e, st, context: 'Marcas del material'),
      );
      return false;
    }
  }

  Future<void> _push(MaterialCloud cloud, int projectId, String cloudId) async {
    final marks =
        await (_db.select(_db.materialMarks)..where(
              (m) => m.projectId.equals(projectId) & m.pending.equals(true),
            ))
            .get();
    final issues =
        await (_db.select(_db.materialIssues)..where(
              (i) => i.projectId.equals(projectId) & i.pending.equals(true),
            ))
            .get();
    if (marks.isEmpty && issues.isEmpty) return;

    // El problema se avisa ya; la foto, que pesa, después.
    final withPhoto = <MaterialIssue>[];
    for (final issue in issues) {
      if (issue.photoPath != null && issue.photoUrl == null) {
        withPhoto.add(issue);
      }
    }
    for (var at = 0; at < marks.length; at += maxMarksPerPush) {
      final part = marks.skip(at).take(maxMarksPerPush).toList();
      await cloud.push(cloudId, [for (final m in part) _markJson(m)], const []);
      await _db.transaction(() async {
        for (final m in part) {
          // Si se volvió a marcar mientras subía, sigue pendiente.
          await (_db.update(_db.materialMarks)..where(
                (r) => r.id.equals(m.id) & r.markedAt.equals(m.markedAt),
              ))
              .write(const MaterialMarksCompanion(pending: Value(false)));
        }
      });
    }
    for (var at = 0; at < issues.length; at += maxIssuesPerPush) {
      final part = issues.skip(at).take(maxIssuesPerPush).toList();
      await cloud.push(cloudId, const [], [
        for (final i in part) _issueJson(i),
      ]);
      await _settleIssues([
        for (final i in part)
          if (!withPhoto.contains(i)) i,
      ]);
    }
    unawaited(announce?.call(cloudId));

    for (final issue in withPhoto) {
      final url = await cloud.uploadPhoto(cloudId, issue.uid, issue.photoPath!);
      // Sin foto que subir (se borró, o no hay dónde), el aviso vale igual.
      if (url == null) {
        await _settleIssues([issue]);
        continue;
      }
      await (_db.update(_db.materialIssues)
            ..where((i) => i.id.equals(issue.id)))
          .write(MaterialIssuesCompanion(photoUrl: Value(url)));
      final now = await (_db.select(
        _db.materialIssues,
      )..where((i) => i.id.equals(issue.id))).getSingleOrNull();
      if (now == null) continue;
      await cloud.push(cloudId, const [], [_issueJson(now)]);
      await _settleIssues([now]);
    }
    if (withPhoto.isNotEmpty) unawaited(announce?.call(cloudId));
  }

  Future<void> _settleIssues(List<MaterialIssue> issues) async {
    for (final i in issues) {
      await (_db.update(_db.materialIssues)
            ..where((r) => r.id.equals(i.id) & r.changedAt.equals(i.changedAt)))
          .write(const MaterialIssuesCompanion(pending: Value(false)));
    }
  }

  Future<void> _dropPending(int projectId) => _db.transaction(() async {
    await (_db.delete(
          _db.materialMarks,
        )..where((m) => m.projectId.equals(projectId) & m.pending.equals(true)))
        .go();
    await (_db.delete(
          _db.materialIssues,
        )..where((i) => i.projectId.equals(projectId) & i.pending.equals(true)))
        .go();
  });

  /// Deja aquí lo que hay en la nube, salvo lo que aún no ha subido.
  Future<void> _apply(
    Project project,
    Map<String, dynamic> cloud, {
    required bool notify,
  }) async {
    final projectId = project.id;
    final fresh = <MaterialAlert>[];
    await _db.transaction(() async {
      final here = await (_db.select(
        _db.materialMarks,
      )..where((m) => m.projectId.equals(projectId))).get();
      final issuesHere = {
        for (final i in await (_db.select(
          _db.materialIssues,
        )..where((i) => i.projectId.equals(projectId))).get())
          i.uid: i,
      };
      final kept = {
        for (final m in here)
          if (m.pending) (m.dayUid, m.itemKey, m.step),
      };
      await (_db.delete(_db.materialMarks)..where(
            (m) => m.projectId.equals(projectId) & m.pending.equals(false),
          ))
          .go();
      for (final r in _rows(cloud['marks'])) {
        final key = (
          r['day_uid'] as String,
          r['item_key'] as String,
          r['step'] as String,
        );
        if (kept.contains(key)) continue;
        await _db
            .into(_db.materialMarks)
            .insert(
              MaterialMarksCompanion.insert(
                projectId: projectId,
                dayUid: key.$1,
                itemKey: key.$2,
                itemName: r['item_name'] as String,
                step: key.$3,
                count: (r['count'] as num).toInt(),
                markedAt: r['marked_at'] as String,
                byName: Value(_who(r['name'], r['mine'])),
                pending: const Value(false),
              ),
            );
      }

      await (_db.delete(_db.materialIssues)..where(
            (i) => i.projectId.equals(projectId) & i.pending.equals(false),
          ))
          .go();
      for (final r in _rows(cloud['issues'])) {
        final uid = r['id'] as String;
        final was = issuesHere[uid];
        if (was != null && was.pending) continue;
        final by = _who(r['name'], r['mine']);
        final created = r['created_at'] as String;
        await _db
            .into(_db.materialIssues)
            .insert(
              MaterialIssuesCompanion.insert(
                uid: uid,
                projectId: projectId,
                dayUid: r['day_uid'] as String,
                itemKey: r['item_key'] as String,
                itemName: r['item_name'] as String,
                note: r['note'] as String,
                photoPath: Value(was?.photoPath),
                photoUrl: Value(r['photo_url'] as String?),
                createdAt: created,
                byName: Value(by),
                resolvedAt: Value(r['resolved_at'] as String?),
                resolvedBy: Value(r['resolved_name'] as String?),
                changedAt: r['changed_at'] as String,
                pending: const Value(false),
              ),
            );
        final age = DateTime.now().difference(DateTime.parse(created));
        if (was == null &&
            by != null &&
            r['resolved_at'] == null &&
            age < alertWindow) {
          fresh.add((
            projectId: projectId,
            itemName: r['item_name'] as String,
            note: r['note'] as String,
            by: by,
          ));
        }
      }
    });
    if (notify) fresh.forEach(_alerts.add);
  }

  static List<Map<String, dynamic>> _rows(Object? raw) => [
    for (final r in raw as List? ?? const [])
      Map<String, dynamic>.from(r as Map),
  ];

  /// Nulo: esta cuenta.
  static String? _who(Object? name, Object? mine) {
    if (mine == true) return null;
    final n = (name as String?)?.trim() ?? '';
    return n.isEmpty ? 'Alguien del equipo' : n;
  }

  static Map<String, dynamic> _markJson(MaterialMark m) => {
    'day_uid': m.dayUid,
    'item_key': m.itemKey,
    'item_name': m.itemName,
    'step': m.step,
    'count': m.count,
    'marked_at': m.markedAt,
  };

  static Map<String, dynamic> _issueJson(MaterialIssue i) => {
    'id': i.uid,
    'day_uid': i.dayUid,
    'item_key': i.itemKey,
    'item_name': i.itemName,
    'note': i.note,
    'photo_url': i.photoUrl,
    'created_at': i.createdAt,
    'resolved_at': i.resolvedAt,
    'changed_at': i.changedAt,
  };
}

final materialMarksSyncProvider = Provider<MaterialMarksSync>((ref) {
  final client = ref.watch(supabaseClientProvider);
  final hub = ref.watch(realtimeHubProvider);
  final sync = MaterialMarksSync(
    ref.watch(databaseProvider),
    client == null ? null : SupabaseMaterialCloud(client),
    announce: hub?.announceMaterial,
  );
  ref.onDispose(sync.dispose);
  return sync;
});
