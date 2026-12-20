import 'dart:convert';

import 'package:drift/drift.dart' show Variable;

import '../database/app_database.dart';

/// Lo que la nube y este aparato tenían en común la última vez, para saber
/// después quién cambió o borró algo (plantillas, papel en los proyectos).
///
/// Va dentro de la base y no en las preferencias del aparato: al restaurar una
/// copia o cambiar de carpeta vuelve la que le corresponde. Con una más nueva
/// que los datos, lo que falta parecería borrado y se borraría de la nube.
///
/// En SQL directo, como las tablas de la mezcla: no cambia el esquema.
abstract final class UserSyncBase {
  UserSyncBase._();

  static Future<void> _create(AppDatabase db) => db.customStatement(
    'CREATE TABLE IF NOT EXISTS user_sync_bases '
    '(name TEXT NOT NULL PRIMARY KEY, json TEXT NOT NULL)',
  );

  /// Nulo si no hay o no se puede leer: cuenta como la primera vez.
  static Future<Map<String, dynamic>?> load(AppDatabase db, String name) async {
    await _create(db);
    final row = await db
        .customSelect(
          'SELECT json FROM user_sync_bases WHERE name = ?',
          variables: [Variable.withString(name)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    try {
      final raw = jsonDecode(row.read<String>('json'));
      return raw is Map ? Map<String, dynamic>.from(raw) : null;
    } on FormatException {
      return null;
    }
  }

  static Future<void> save(
    AppDatabase db,
    String name,
    Map<String, dynamic> value,
  ) async {
    await _create(db);
    await db.customStatement(
      'INSERT OR REPLACE INTO user_sync_bases (name, json) VALUES (?, ?)',
      [name, jsonEncode(value)],
    );
  }
}
