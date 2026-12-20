import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/schema_guard.dart';
import 'package:iris_dp/core/utils/error_log.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

/// Una actualización a medias se termina al arrancar, sin tocar los datos.
void main() {
  const notebookTables = [
    'notebook_images',
    'notebook_pages',
    'notebook_sections',
    'notebooks',
  ];

  late Directory dir;
  late File file;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('iris_schema_guard');
    file = File('${dir.path}/iris_dp.db');
    ErrorLog.directoryOverride = dir;
    final db = AppDatabase.forTesting(NativeDatabase(file));
    await db.insertProject(ProjectsCompanion.insert(name: 'La caseta'));
    await db.close();
  });

  tearDown(() {
    ErrorLog.directoryOverride = null;
    dir.deleteSync(recursive: true);
  });

  /// Deja la base como la del 2026-12-20: con dos de las seis tablas nuevas.
  void leaveHalfway({required int version}) {
    final raw = sql.sqlite3.open(file.path);
    for (final table in notebookTables) {
      raw.execute('DROP TABLE $table');
    }
    raw.execute('PRAGMA user_version = $version');
    raw.dispose();
  }

  String log() {
    final f = File('${dir.path}/${ErrorLog.fileName}');
    return f.existsSync() ? f.readAsStringSync() : '';
  }

  Future<void> expectWhole(AppDatabase db) async {
    expect(await db.missingTables(), isEmpty);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), kSchemaVersion);
    expect((await db.select(db.projects).get()).single.name, 'La caseta');
    expect(await db.select(db.notebooks).get(), isEmpty);
  }

  test('la base quedó abierta a medias: se termina y se anota', () async {
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    // Abierta y dada por buena, pero sin terminar, como la encontró la app.
    for (final table in notebookTables) {
      await db.customStatement('DROP TABLE $table');
    }
    await db.customStatement('PRAGMA user_version = 66');
    await expectLater(db.select(db.notebooks).get(), throwsA(anything));

    expect(await SchemaGuard.ensure(db), SchemaState.repaired);
    await expectWhole(db);
    expect(log(), contains('esquema 66 de $kSchemaVersion'));
    expect(log(), contains('notebook_pages'));
    expect(log(), contains('Base completada'));

    // La siguiente vez no hay nada que hacer.
    expect(await SchemaGuard.ensure(db), SchemaState.complete);
  });

  test('la versión está al día pero faltan tablas: se crean', () async {
    leaveHalfway(version: kSchemaVersion);
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    expect(await SchemaGuard.ensure(db), SchemaState.complete);
    await expectWhole(db);
  });

  test('una base entera no se toca ni se anota nada', () async {
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    expect(await SchemaGuard.ensure(db), SchemaState.complete);
    expect(log(), isEmpty);
  });

  test('una base que no se puede abrir no deja la app en el logo', () async {
    file.writeAsStringSync('esto no es una base de datos' * 200);
    final db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(() => db.close().catchError((_) {}));
    expect(await SchemaGuard.ensure(db), SchemaState.incomplete);
    expect(log(), contains('Comprobar la base al arrancar'));
  });
}
