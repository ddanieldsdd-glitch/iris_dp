import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/unreal_link/unreal_library.dart';
import '../database/app_database.dart';
import '../sync/user_sync_base.dart';
import 'user_template_models.dart';
import 'user_template_preferences.dart';

/// Sincroniza plantillas y preferencias de usuario con Supabase `user_settings`.
///
/// Se mezcla plantilla a plantilla contra lo que había la última vez que este
/// aparato y la nube coincidieron. Hasta el 2026-12-20 se decidía por horas y
/// la nube sustituía todo lo de aquí: como su hora la pone el servidor, algo
/// después, una plantilla recién creada se borraba en la siguiente pasada.
abstract final class UserSettingsSyncService {
  UserSettingsSyncService._();

  static String _baseKey(String userId) => 'user_settings:$userId';

  /// [pulled]: cambió algo aquí; [pushed]: cambió algo en la nube.
  static Future<({bool pulled, bool pushed})> sync({
    required AppDatabase db,
    required SupabaseClient client,
  }) async {
    const nothing = (pulled: false, pushed: false);
    final userId = client.auth.currentUser?.id;
    if (userId == null) return nothing;

    final row = await client
        .from('user_settings')
        .select()
        .eq('user_id', userId)
        .maybeSingle();
    final cloudTemplates = _templatesById(row?['templates_json']);
    final rawPrefs = row?['preferences_json'];
    final cloudPrefs = rawPrefs is Map
        ? Map<String, dynamic>.from(rawPrefs)
        : <String, dynamic>{};
    final base = await _loadBase(db, userId);

    var pulled = false;
    final templates = await db.transaction(() async {
      final local = {
        for (final t in await db.select(db.userTemplates).get())
          t.id: _toJson(t),
      };
      final merged = mergeTemplates(
        local: local,
        cloud: cloudTemplates,
        base: base.templates,
      );
      for (final id in local.keys) {
        if (merged.containsKey(id)) continue;
        await (db.delete(db.userTemplates)..where((t) => t.id.equals(id))).go();
        pulled = true;
      }
      for (final MapEntry(key: id, value: json) in merged.entries) {
        if (_same(local[id], json)) continue;
        await db.into(db.userTemplates).insertOnConflictUpdate(_fromJson(json));
        pulled = true;
      }
      return merged;
    });

    final localPrefs = _prefsJson(await UserTemplatePreferences.load());
    final prefs = {
      for (final key in localPrefs.keys)
        key: _mergePreference(
          local: localPrefs[key],
          cloud: cloudPrefs[key],
          base: base.preferences?[key],
          hasBase: base.preferences != null,
        ),
    };
    if (!_equal(prefs, localPrefs)) {
      await _prefsFromJson(prefs).save();
      pulled = true;
    }

    // La biblioteca de Unreal ya sabe mezclarse sola (F6.20 B5).
    await UnrealLibrary.instance.load();
    if (cloudPrefs['unrealLibrary'] case final String library) {
      UnrealLibrary.instance.importJson(library);
    }

    final newPrefs = {
      // Lo que otros guardan en la misma fila (p. ej. tu papel en cada
      // proyecto, ProjectMyRoleSync) se conserva.
      ...cloudPrefs,
      ...prefs,
      'unrealLibrary': UnrealLibrary.instance.encode(),
    };
    final toPush =
        row == null ||
        !_equal(newPrefs, cloudPrefs) ||
        templates.length != cloudTemplates.length ||
        templates.entries.any((e) => !_same(e.value, cloudTemplates[e.key]));
    if (toPush) {
      final values = {
        'templates_json': templates.values.toList(),
        'preferences_json': newPrefs,
      };
      if (row == null) {
        await client.from('user_settings').upsert({
          'user_id': userId,
          ...values,
        });
      } else {
        final written = await client
            .from('user_settings')
            .update(values)
            .eq('user_id', userId)
            .eq('updated_at', row['updated_at'] as String)
            .select('updated_at');
        // Otro aparato escribió entretanto: se mezcla en la próxima pasada.
        if (written.isEmpty) return (pulled: pulled, pushed: false);
      }
    }
    await _saveBase(db, userId, templates, prefs);
    return (pulled: pulled, pushed: toPush);
  }

  /// Mezcla por id. [base] es la huella de cada plantilla la última vez que
  /// los dos lados coincidieron: dice quién la cambió, y si la que falta en un
  /// lado se borró o es nueva. Cambiada en los dos, gana la más reciente;
  /// borrada en uno y cambiada en el otro, se queda.
  static Map<String, Map<String, dynamic>> mergeTemplates({
    required Map<String, Map<String, dynamic>> local,
    required Map<String, Map<String, dynamic>> cloud,
    required Map<String, String> base,
  }) {
    final merged = <String, Map<String, dynamic>>{};
    for (final id in {...cloud.keys, ...local.keys}) {
      final mine = local[id];
      final theirs = cloud[id];
      final known = base[id];
      final mineChanged = mine != null && _fingerprint(mine) != known;
      final theirsChanged = theirs != null && _fingerprint(theirs) != known;
      if (mine == null || theirs == null) {
        // Sin cambios desde que coincidieron: el otro lado la borró.
        if (mineChanged || theirsChanged) merged[id] = (mine ?? theirs)!;
      } else if (mineChanged && theirsChanged && !_same(mine, theirs)) {
        merged[id] = _updatedAt(mine).isAfter(_updatedAt(theirs))
            ? mine
            : theirs;
      } else {
        merged[id] = mineChanged && !theirsChanged ? mine : theirs;
      }
    }
    return merged;
  }

  /// Lo cambiado aquí desde la última vez gana; si no, lo de la nube.
  static Object? _mergePreference({
    required Object? local,
    required Object? cloud,
    required Object? base,
    required bool hasBase,
  }) {
    if (!hasBase) return cloud ?? local;
    return _equal(local, base) ? cloud : local;
  }

  /// Igualdad de valores JSON: la nube no conserva el orden de las claves.
  static bool _equal(Object? a, Object? b) => switch ((a, b)) {
    (final Map<dynamic, dynamic> x, final Map<dynamic, dynamic> y) =>
      x.length == y.length &&
          x.entries.every(
            (e) => y.containsKey(e.key) && _equal(e.value, y[e.key]),
          ),
    (final List<dynamic> x, final List<dynamic> y) =>
      x.length == y.length &&
          Iterable<int>.generate(x.length).every((i) => _equal(x[i], y[i])),
    _ => a == b,
  };

  static DateTime _updatedAt(Map<String, dynamic> t) =>
      DateTime.tryParse('${t['updatedAt']}') ??
      DateTime.fromMillisecondsSinceEpoch(0);

  /// Lo que hace distinta una plantilla: sin las fechas.
  static String _fingerprint(Map<String, dynamic> t) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            t['type'],
            t['name'],
            t['description'],
            t['payloadJson'],
            t['isDefault'] ?? false,
          ]),
        ),
      )
      .toString();

  static bool _same(Map<String, dynamic>? a, Map<String, dynamic>? b) =>
      a != null && b != null && _fingerprint(a) == _fingerprint(b);

  static Map<String, Map<String, dynamic>> _templatesById(Object? raw) => {
    if (raw is List)
      for (final item in raw)
        if (item is Map && item['id'] is String)
          item['id'] as String: Map<String, dynamic>.from(item),
  };

  static Map<String, dynamic> _toJson(UserTemplate t) => {
    'id': t.id,
    'type': t.type,
    'name': t.name,
    'description': t.description,
    'payloadJson': t.payloadJson,
    'isDefault': t.isDefault,
    'createdAt': t.createdAt.toUtc().toIso8601String(),
    'updatedAt': t.updatedAt.toUtc().toIso8601String(),
  };

  static UserTemplatesCompanion _fromJson(
    Map<String, dynamic> map,
  ) => UserTemplatesCompanion.insert(
    id: map['id'] as String,
    type: map['type'] as String,
    name: map['name'] as String,
    description: Value(map['description'] as String?),
    payloadJson: map['payloadJson'] as String,
    isDefault: Value(map['isDefault'] as bool? ?? false),
    createdAt: Value(
      DateTime.tryParse(map['createdAt'] as String? ?? '') ?? DateTime.now(),
    ),
    updatedAt: Value(
      DateTime.tryParse(map['updatedAt'] as String? ?? '') ?? DateTime.now(),
    ),
  );

  static Map<String, dynamic> _prefsJson(UserTemplatePreferences prefs) => {
    'defaultBibleLayoutTemplateId': prefs.defaultBibleLayoutTemplateId,
    'defaultShootDocTemplateId': prefs.defaultShootDocTemplateId,
    'bibleAutoApply': prefs.bibleAutoApply.storageKey,
    'shootDocAutoApply': prefs.shootDocAutoApply.storageKey,
    'projectBibleTemplateIds': prefs.projectBibleTemplateIds.map(
      (k, v) => MapEntry(k.toString(), v),
    ),
    'projectShootDocTemplateIds': prefs.projectShootDocTemplateIds.map(
      (k, v) => MapEntry(k.toString(), v),
    ),
  };

  static UserTemplatePreferences _prefsFromJson(Map<String, dynamic> map) =>
      UserTemplatePreferences(
        defaultBibleLayoutTemplateId:
            map['defaultBibleLayoutTemplateId'] as String?,
        defaultShootDocTemplateId: map['defaultShootDocTemplateId'] as String?,
        bibleAutoApply: TemplateAutoApplyModeX.fromStorageKey(
          map['bibleAutoApply'] as String?,
        ),
        shootDocAutoApply: TemplateAutoApplyModeX.fromStorageKey(
          map['shootDocAutoApply'] as String?,
        ),
        projectBibleTemplateIds: _decodeIntMap(map['projectBibleTemplateIds']),
        projectShootDocTemplateIds: _decodeIntMap(
          map['projectShootDocTemplateIds'],
        ),
      );

  static Map<int, String> _decodeIntMap(dynamic raw) => {
    if (raw is Map)
      for (final e in raw.entries) ?int.tryParse('${e.key}'): '${e.value}',
  };

  static Future<
    ({Map<String, String> templates, Map<String, dynamic>? preferences})
  >
  _loadBase(AppDatabase db, String userId) async {
    final raw = await UserSyncBase.load(db, _baseKey(userId));
    if (raw case {
      'templates': final Map<dynamic, dynamic> templates,
      'preferences': final Map<dynamic, dynamic> preferences,
    }) {
      return (
        templates: {
          for (final e in templates.entries) '${e.key}': '${e.value}',
        },
        preferences: Map<String, dynamic>.from(preferences),
      );
    }
    return (templates: const <String, String>{}, preferences: null);
  }

  static Future<void> _saveBase(
    AppDatabase db,
    String userId,
    Map<String, Map<String, dynamic>> templates,
    Map<String, dynamic> preferences,
  ) => UserSyncBase.save(db, _baseKey(userId), {
    'templates': {
      for (final e in templates.entries) e.key: _fingerprint(e.value),
    },
    'preferences': preferences,
  });
}
