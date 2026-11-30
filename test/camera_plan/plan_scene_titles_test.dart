import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/features/camera_plan/plan_scene_titles.dart';

/// Los nombres cortos del índice de plantas: lo que distingue cada escena
/// de las demás de su localización.
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<Scene> scene({
    required String name,
    String dayNight = 'NOCHE',
    String? description,
    String? action,
  }) async {
    final p = await db.insertProject(ProjectsCompanion.insert(name: 'P'));
    final id = await db.insertScene(
      ScenesCompanion.insert(
        projectId: p,
        number: 1,
        name: name,
        locationCanonical: 'EXT. CALLE RAVAL - NOCHE',
        locationPureName: 'CALLE RAVAL',
        dayNight: Value(dayNight),
        description: Value(description),
        actionText: Value(action),
      ),
    );
    return (await db.getSceneById(id))!;
  }

  test(
    'un encabezado se cambia por el momento y el arranque de la acción',
    () async {
      final s = await scene(
        name: 'EXT. CALLE RAVAL - NOCHE',
        action: 'EXT. CALLE RAVAL - NOCHE 1 1 ALI (25) conduce serio su moto',
      );
      expect(
        PlanSceneTitles.short(s),
        'Noche · ALI (25) conduce serio su moto',
      );
    },
  );

  test('la descripción manda sobre la acción', () async {
    final s = await scene(
      name: 'EXT. CALLE RAVAL - NOCHE',
      description: 'Persecución\nmás texto',
      action: 'otra cosa',
    );
    expect(PlanSceneTitles.short(s), 'Noche · Persecución');
  });

  test('un nombre libre se deja tal cual', () async {
    final s = await scene(name: 'Escena 1');
    expect(PlanSceneTitles.short(s), 'Escena 1');
  });
}
