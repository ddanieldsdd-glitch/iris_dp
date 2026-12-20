import 'package:drift/drift.dart';

import '../utils/error_log.dart';
import 'app_database.dart';

/// Cómo quedó la base tras [SchemaGuard.ensure].
enum SchemaState {
  /// Ya estaba entera.
  complete,

  /// Estaba a medias y se ha terminado.
  repaired,

  /// Sigue a medias: queda anotado en el registro de errores.
  incomplete,
}

/// Comprueba al arrancar que la base se actualizó entera, antes de que la use
/// ninguna pantalla ni la sincronización.
///
/// El 2026-12-20, al pasar al esquema 67, la base de un Mac se quedó en el 66
/// con solo dos de las seis tablas nuevas, sin ningún error, y la app siguió
/// abierta sobre ella. No se pudo reproducir. Terminar la actualización es
/// seguro: cada paso mira si lo suyo ya está hecho.
abstract final class SchemaGuard {
  static Future<SchemaState> ensure(AppDatabase db) async {
    try {
      final before = await _read(db);
      // Una base de una versión posterior de la app no se toca.
      if (before.version > kSchemaVersion) return SchemaState.complete;
      if (before.isComplete) return SchemaState.complete;

      await ErrorLog.record(
        'Base a medias: $before. Se termina la actualización.',
        null,
        context: 'Comprobar la base al arrancar',
      );
      await db.finishUpgrade(before.version);

      final after = await _read(db);
      await ErrorLog.record(
        after.isComplete
            ? 'Base completada: $after.'
            : 'La base sigue a medias: $after.',
        null,
        context: 'Comprobar la base al arrancar',
      );
      return after.isComplete ? SchemaState.repaired : SchemaState.incomplete;
    } catch (e, st) {
      // La app se abre igual: sin esto, un fallo aquí la dejaría en el logo.
      await ErrorLog.record(e, st, context: 'Comprobar la base al arrancar');
      return SchemaState.incomplete;
    }
  }

  static Future<_SchemaReading> _read(AppDatabase db) async {
    final row = await db.customSelect('PRAGMA user_version').getSingle();
    return _SchemaReading(
      row.read<int>('user_version'),
      await db.missingTables(),
    );
  }
}

class _SchemaReading {
  final int version;
  final List<TableInfo> missing;

  const _SchemaReading(this.version, this.missing);

  bool get isComplete => version == kSchemaVersion && missing.isEmpty;

  @override
  String toString() =>
      'esquema $version de $kSchemaVersion'
      '${missing.isEmpty ? ', todas las tablas' : ', faltan ${missing.map((t) => t.actualTableName).join(', ')}'}';
}
