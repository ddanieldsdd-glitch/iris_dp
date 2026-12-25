import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/floor_plan_json.dart';
import 'package:iris_dp/features/camera_plan/floor_plan_repository.dart';
import 'package:iris_dp/features/camera_plan/floor_plan_scope.dart';
import 'package:iris_dp/features/camera_plan/light/ambient.dart';
import 'package:iris_dp/features/camera_plan/light/light_scene.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';
import 'package:iris_dp/features/camera_plan/set_environment.dart';
import 'package:iris_dp/features/unreal_link/unreal_stage_payload.dart';

/// Plató, interior o exterior (F6.21.1).
void main() {
  const mpu = 0.01;
  const day = PlanAmbient(day: true);
  const studio = SetEnvironment(kind: SetEnvironmentKind.studio);
  const outside = SetEnvironment(
    kind: SetEnvironmentKind.exterior,
    ground: SetGround.asphalt,
  );

  PlanElement fresnel() => PlanElement(
    id: 1,
    type: ElementType.light,
    position: Offset.zero,
    lightType: LightType.fresnelMedium,
    props: {'uid': 'L', 'intensity': 100},
  );

  test('sin entorno guardado es interior, y se lee lo que se guarda', () {
    expect(FloorPlanRepository.environmentOf(null), const SetEnvironment());
    final json = FloorPlanJson.encodeDocument(
      FloorPlanDocument(environment: outside.toJson()),
    );
    expect(FloorPlanRepository.environmentOf(json), outside);
    // Lo que no se entiende vale interior.
    expect(
      SetEnvironment.fromJson({'kind': 'luna'}).kind,
      SetEnvironmentKind.interior,
    );
  });

  test('el suelo mojado se guarda y llega al 3D; seco no deja rastro', () {
    final wet = outside.copyWith(wet: SetWet.puddles);
    expect(SetEnvironment.fromJson(wet.toJson()), wet);
    expect(wet, isNot(outside));
    expect(outside.toJson().containsKey('wet'), isFalse);
    Map scene(SetEnvironment e) => PlanScene3d.build(
      [fresnel()],
      metersPerUnit: mpu,
      ambient: day,
      environment: e,
    );
    expect(scene(wet)['environment']['wet'], 'puddles');
    expect(scene(outside)['environment'].containsKey('wet'), isFalse);
    // El suelo de fuera lleva su material, con textura; dentro no hay.
    for (final g in SetGround.values) {
      final out = scene(outside.copyWith(ground: g));
      expect(out['environment']['groundMat'], g.mat);
      expect(out['materials'][g.mat]['tex'], isNotNull, reason: g.name);
    }
    expect(scene(studio)['environment'].containsKey('groundMat'), isFalse);
  });

  test('el desgaste se guarda y llega al 3D; nuevo no deja rastro', () {
    final old = outside.copyWith(wear: SetWear.old);
    expect(SetEnvironment.fromJson(old.toJson()), old);
    expect(old, isNot(outside));
    expect(old.toScene()['wear'], 'old');
    expect(outside.toJson().containsKey('wear'), isFalse);
    expect(outside.toScene().containsKey('wear'), isFalse);
  });

  test('guardar los elementos o el entorno no borra lo otro', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final projectId = await db.insertProject(
      ProjectsCompanion.insert(name: 'Rodaje'),
    );
    final setId = await db.insertLocation(
      LocationBasePlansCompanion.insert(
        projectId: projectId,
        locationName: 'Plató 2',
      ),
    );
    final repo = FloorPlanRepository(db);
    await repo.saveEnvironment(studio, setId: setId);
    await repo.saveElements(
      scope: FloorPlanScope.set,
      setId: setId,
      elements: [fresnel()],
    );
    final set = await db.getLocationById(setId);
    expect(FloorPlanRepository.environmentOf(set!.floorPlanJson), studio);
    expect(FloorPlanJson.decode(set.floorPlanJson), hasLength(1));
  });

  test('en un plató el fotómetro no cuenta ni el sol ni el cielo', () {
    final effective = studio.effective(day);
    expect(effective.hasSun, isFalse);
    expect(effective.hasSky, isFalse);
    expect(outside.effective(day).hasSun, isTrue);
    // De día en plató da lo mismo que de noche: solo el foco.
    double lux(PlanAmbient a) => LightScene.from(
      [fresnel()],
      metersPerUnit: mpu,
      ambient: a,
    ).luxAt(const Offset(0, -200));
    expect(
      lux(effective),
      closeTo(lux(const PlanAmbient().copyWith(skyOn: false)), 1e-6),
    );
  });

  test('la escena y Unreal llevan el entorno; en plató sin sol ni cielo', () {
    final scene = PlanScene3d.build(
      [fresnel()],
      metersPerUnit: mpu,
      ambient: day,
      environment: studio,
    );
    expect(scene['environment']['kind'], 'studio');
    expect(scene.containsKey('sun'), isFalse);
    final payload = UnrealStagePayload.build(scene);
    expect(payload['environment']['kind'], 'studio');
    expect(payload['sky'], isNull);

    final out = UnrealStagePayload.build(
      PlanScene3d.build(
        [fresnel()],
        metersPerUnit: mpu,
        ambient: day,
        environment: outside,
      ),
    );
    expect(out['environment']['groundRgb'], SetGround.asphalt.rgb);
    expect(out['sun'], isNotNull);
    // Cambiar el entorno se manda solo, con el sol y el cielo nuevos.
    final diff = UnrealStagePayload.diff(payload, out)!;
    expect(diff['environment']['kind'], 'exterior');
    expect(diff['sun'], isNotNull);
    expect(UnrealStagePayload.diff(out, out), isNull);
  });

  test('el set sin entorno propio usa el de su localización', () {
    final site = FloorPlanJson.encodeDocument(
      FloorPlanDocument(
        environment: const SetEnvironment(
          kind: SetEnvironmentKind.exterior,
        ).toJson(),
      ),
    );
    final setPlan = FloorPlanJson.encodeDocument(
      const FloorPlanDocument(elements: []),
    );
    expect(
      FloorPlanRepository.environmentOfSet(setPlan, site).kind,
      SetEnvironmentKind.exterior,
    );
    final ownStudio = FloorPlanJson.encodeDocument(
      FloorPlanDocument(
        environment: const SetEnvironment(
          kind: SetEnvironmentKind.studio,
        ).toJson(),
      ),
    );
    expect(
      FloorPlanRepository.environmentOfSet(ownStudio, site).kind,
      SetEnvironmentKind.studio,
    );
    expect(
      FloorPlanRepository.environmentOfSet(null, null).kind,
      SetEnvironmentKind.interior,
    );
  });

  var ids = 100;
  PlanElement wall(double x1, double y1, double x2, double y2) =>
      PlanSegment.create(start: Offset(x1, y1), end: Offset(x2, y2))
        ..id = ids++;

  test('el cielo va al 3D con los lux del fotómetro (N.2)', () {
    Map<String, dynamic> build(PlanAmbient a, [SetEnvironment? env]) =>
        PlanScene3d.build(
          [fresnel()],
          metersPerUnit: mpu,
          ambient: a,
          environment: env,
        );
    for (final c in SkyCondition.values) {
      expect(build(PlanAmbient(day: true, condition: c))['sky'], {
        'day': true,
        'kind': c.name,
        'lux': c.skyLux,
      });
    }
    expect(build(const PlanAmbient(night: NightSky.city))['sky'], {
      'day': false,
      'kind': 'city',
      'lux': NightSky.city.lux,
    });
    // En un plató no hay cielo; sin rebote en paredes, tampoco en el 3D.
    expect(build(day, studio)['sky'], isNull);
    expect(build(day)['bounce'], isNull);
    expect(build(day.copyWith(wallBounce: false))['bounce'], isFalse);
  });

  test('el cielo de noche se guarda y se lee', () {
    const a = PlanAmbient(night: NightSky.city, condition: SkyCondition.storm);
    expect(PlanAmbient.fromJson(a.toJson()), a);
    // Lo guardado antes sigue siendo luna.
    expect(PlanAmbient.fromJson(const {'day': false}).night, NightSky.moon);
  });

  test('una sala cerrada lleva su techo al 3D; un patio y un plató, no', () {
    final room = [
      wall(0, 0, 400, 0),
      wall(400, 0, 400, 400),
      wall(400, 400, 0, 400),
      wall(0, 400, 0, 0),
    ];
    List ceilings(PlanAmbient a, [SetEnvironment? env]) =>
        PlanScene3d.build(
              room,
              metersPerUnit: mpu,
              ambient: a,
              environment: env,
            )['ceilings']
            as List? ??
        const [];
    final one = ceilings(day).single as Map;
    expect(one['outline'], hasLength(greaterThanOrEqualTo(4)));
    expect(one['z'], greaterThan(2));
    expect(ceilings(day, studio), isEmpty);
    expect(
      ceilings(
        day.copyWith(rooms: const [RoomSetting(x: 200, y: 200, openSky: true)]),
      ),
      isEmpty,
    );
  });

  test('las salas van al 3D aunque no lleven techo, para el rebote (R.3)', () {
    // Dos salas con una pared en común.
    final two = [
      wall(0, 0, 800, 0),
      wall(800, 0, 800, 400),
      wall(800, 400, 0, 400),
      wall(0, 400, 0, 0),
      wall(400, 0, 400, 400),
    ];
    List rooms(PlanAmbient a, [SetEnvironment? env]) =>
        PlanScene3d.build(
              two,
              metersPerUnit: mpu,
              ambient: a,
              environment: env,
            )['rooms']
            as List;
    expect(rooms(day), hasLength(2));
    for (final room in rooms(day)) {
      expect((room as Map)['roofed'], isTrue);
      expect(room['floor'], 0);
      expect(room['z'], greaterThan(2));
    }
    expect(rooms(day, studio), hasLength(2));
    final open = rooms(
      day.copyWith(rooms: const [RoomSetting(x: 200, y: 200, openSky: true)]),
    );
    expect(open.where((r) => (r as Map)['roofed'] == false), hasLength(1));
  });
}
