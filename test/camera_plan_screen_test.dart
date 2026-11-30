import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/sync/plan_library_store.dart';
import 'package:iris_dp/core/database/app_database.dart';
import 'package:iris_dp/core/database/database_provider.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_editor.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_painter.dart';
import 'package:iris_dp/features/camera_plan/floor_plan_json.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_screen.dart';
import 'package:iris_dp/features/camera_plan/plan_palette.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/floor_plan_repository.dart';
import 'package:iris_dp/features/camera_plan/light_overrides.dart';
import 'package:iris_dp/features/camera_plan/plan_item_actions.dart';
import 'package:iris_dp/features/camera_plan/plan_marks.dart';
import 'package:iris_dp/features/camera_plan/plan_segment.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_3d_view.dart';
import 'package:iris_dp/features/camera_plan/rig/plan_scene3d.dart';
import 'package:iris_dp/features/camera_plan/shot_route.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('proyecto sin escenas devuelve lista vacía', () async {
    final projectId = await db.insertProject(
      ProjectsCompanion.insert(name: 'Vacío'),
    );

    final scenes = await (db.select(
      db.scenes,
    )..where((s) => s.projectId.equals(projectId))).get();
    expect(scenes, isEmpty);
  });

  test('listado de planos y elementos de planta en base de datos', () async {
    final projectId = await db.insertProject(
      ProjectsCompanion.insert(name: 'Planta Test'),
    );
    final sceneId = await db.insertScene(
      ScenesCompanion.insert(
        projectId: projectId,
        number: 1,
        name: 'Escena 1',
        locationCanonical: 'INT. SALA - DÍA',
        locationPureName: 'SALA',
      ),
    );
    final shotId = await db.insertShot(
      ShotsCompanion.insert(sceneId: sceneId, projectId: projectId, number: 1),
    );

    final shots = await db.getShotsForScene(sceneId);
    expect(shots.single.id, shotId);

    await db.insertCameraPlanElement(
      CameraPlanElementsCompanion.insert(
        shotId: shotId,
        type: 'camera',
        cameraLetter: const Value('A'),
        cameraNumber: const Value(1),
      ),
    );

    final elements = await db.getCameraPlanElementsForShot(shotId);
    expect(elements, hasLength(1));
    expect(elements.first.type, 'camera');
  });

  Widget host(Widget child) => ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db)],
    child: MaterialApp(theme: AppTheme.dark, home: child),
  );

  /// Deja que Drift responda y la pantalla se repinte.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('sin escenas se pueden crear plantas', (tester) async {
    tester.view.physicalSize = const Size(2600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late int projectId;
    await tester.runAsync(() async {
      projectId = await db.insertProject(
        ProjectsCompanion.insert(name: 'Sin guion'),
      );
      final siteId = await db.insertSite(
        LocationSitesCompanion.insert(projectId: projectId, name: 'Bosque'),
      );
      final setId = await db.insertLocation(
        LocationBasePlansCompanion.insert(
          projectId: projectId,
          siteId: Value(siteId),
          locationName: 'Cabaña',
        ),
      );
      await FloorPlanRepository(
        db,
      ).createLightSetup(projectId: projectId, setId: setId);
    });

    await tester.pumpWidget(host(CameraPlanScreen(projectId: projectId)));
    await settle(tester);

    expect(find.text('Sin escenas todavía.'), findsNothing);
    expect(find.text('Bosque'), findsWidgets);
    expect(find.text('Cabaña'), findsWidgets);
    expect(find.text('Setup A'), findsOneWidget);
    expect(find.text('Plantas libres'), findsOneWidget);
    expect(find.text('Plano maestro'), findsOneWidget);
    expect(find.textContaining('Boceto'), findsWidgets);
    expect(find.text('Sin escenas en este set.'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Tocar una miniatura abre la pantalla de trabajo en esa planta.
    await tester.tap(find.text('Setup A'));
    await settle(tester);
    expect(find.text('Esquema de luz · Cabaña'), findsOneWidget);
    // Paleta a la izquierda y lista de material a la derecha.
    expect(find.text('LUCES'), findsOneWidget);
    // Las luces van por familias; al abrir una salen sus tipos.
    expect(find.text('LED'), findsOneWidget);
    expect(find.text('Tungsteno'), findsOneWidget);
    await tester.tap(find.text('LED'));
    await settle(tester);
    expect(find.text('Panel'), findsOneWidget);
    expect(find.text('Tubo'), findsOneWidget);
    // La paleta se desplaza: con las herramientas del motor (AM.6), el
    // grip queda más abajo.
    await tester.scrollUntilVisible(
      find.text('GRIP · CORTA'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(PlanPalette),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('GRIP · CORTA'), findsOneWidget);
    expect(find.text('Lista de material'), findsOneWidget);

    // El navegador de plantas entra plegado. Ya no enseña las zonas: la
    // localización y sus sets (SG.2).
    expect(find.text('Plano maestro'), findsNothing);
    await tester.tap(find.byTooltip('Mostrar plantas'));
    await settle(tester);
    expect(find.text('Plano maestro'), findsOneWidget);
    expect(find.text('Plano del set'), findsNothing);
    expect(find.text('Esquema siguiente'), findsNothing);
    expect(find.byTooltip('Esquema siguiente'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Desde el navegador se cambia de planta sin volver al mapa.
    await tester.tap(find.text('Plano maestro'));
    await settle(tester);
    expect(find.textContaining('Plano maestro'), findsWidgets);
    expect(find.text('Esquema de luz · Cabaña'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('el plano enseña su esquema de luz', (tester) async {
    tester.view.physicalSize = const Size(2600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late int projectId;
    late int shotId;
    await tester.runAsync(() async {
      projectId = await db.insertProject(
        ProjectsCompanion.insert(name: 'Capas'),
      );
      final sceneId = await db.insertScene(
        ScenesCompanion.insert(
          projectId: projectId,
          number: 1,
          name: 'Escena 1',
          locationCanonical: 'INT. SALA - DÍA',
          locationPureName: 'SALA',
        ),
      );
      shotId = await db.insertShot(
        ShotsCompanion.insert(
          sceneId: sceneId,
          projectId: projectId,
          number: 1,
        ),
      );
      final setup = await FloorPlanRepository(
        db,
      ).createLightSetup(projectId: projectId, name: 'Noche');
      await db.assignLightSetupToShot(shotId, setup.id);
    });

    await tester.pumpWidget(
      host(
        CameraPlanEditor.shot(
          projectId: projectId,
          shotId: shotId,
          shotLabel: 'Esc 1 · Plano 1',
        ),
      ),
    );
    await settle(tester);

    // La barra de capas dice qué luz y qué plano se están viendo.
    expect(find.text('Luz: Noche'), findsOneWidget);
    expect(find.text('Cámara: Esc 1 · Plano 1'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  });

  testWidgets('botón derecho: un clic abre el menú; arrastrar desplaza la '
      'vista sin abrirlo (F6.22.6)', (tester) async {
    tester.view.physicalSize = const Size(2600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late int projectId;
    late int shotId;
    await tester.runAsync(() async {
      projectId = await db.insertProject(
        ProjectsCompanion.insert(name: 'Ratón'),
      );
      final sceneId = await db.insertScene(
        ScenesCompanion.insert(
          projectId: projectId,
          number: 1,
          name: 'Escena 1',
          locationCanonical: 'INT. SALA - DÍA',
          locationPureName: 'SALA',
        ),
      );
      shotId = await db.insertShot(
        ShotsCompanion.insert(
          sceneId: sceneId,
          projectId: projectId,
          number: 1,
        ),
      );
    });
    await tester.pumpWidget(
      host(
        CameraPlanEditor.shot(
          projectId: projectId,
          shotId: shotId,
          shotLabel: 'Esc 1 · Plano 1',
        ),
      ),
    );
    await settle(tester);
    final centre = tester.getCenter(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      ),
    );

    // Arrastrar con el derecho: no hay menú.
    final drag = await tester.startGesture(
      centre,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await drag.moveBy(const Offset(60, 30));
    await drag.moveBy(const Offset(60, 30));
    await drag.up();
    await settle(tester);
    expect(find.textContaining('Pegar aquí'), findsNothing);

    // Un clic con el derecho: sale el menú.
    final click = await tester.startGesture(
      centre,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await click.up();
    await settle(tester);
    expect(find.textContaining('Pegar aquí'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  });

  group('un solo lienzo', () {
    late int projectId;
    late int siteId;
    late int setId;
    late int shotId;

    Future<void> seed(WidgetTester tester, {required String siteJson}) async {
      tester.view.physicalSize = const Size(2600, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        projectId = await db.insertProject(
          ProjectsCompanion.insert(name: 'Lienzo'),
        );
        siteId = await db.insertSite(
          LocationSitesCompanion.insert(
            projectId: projectId,
            name: 'Hospital',
            floorPlanJson: Value(siteJson),
          ),
        );
        setId = await db.insertLocation(
          LocationBasePlansCompanion.insert(
            projectId: projectId,
            siteId: Value(siteId),
            locationName: 'Urgencias',
          ),
        );
        final sceneId = await db.insertScene(
          ScenesCompanion.insert(
            projectId: projectId,
            number: 1,
            name: 'Escena 1',
            locationCanonical: 'INT. URGENCIAS - DÍA',
            locationPureName: 'URGENCIAS',
            locationSiteId: Value(siteId),
            locationId: Value(setId),
          ),
        );
        shotId = await db.insertShot(
          ShotsCompanion.insert(
            sceneId: sceneId,
            projectId: projectId,
            number: 1,
          ),
        );
      });
    }

    String element(String type, double x, double y, {String? lightType}) =>
        '{"type":"$type","x":$x,"y":$y,"rotation":0,"label":"$type",'
        '"lightType":${lightType == null ? 'null' : '"$lightType"'},'
        '"cameraLetter":"A","cameraNumber":1,"pathPoints":[]}';

    testWidgets('mover una pared del entorno desde un plano la guarda en '
        'la localización', (tester) async {
      await seed(
        tester,
        siteJson: '{"version":2,"elements":[${element('wall', 300, 300)}]}',
      );
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      final origin = tester.getTopLeft(canvas);

      // En Cámara y luz la arquitectura está fija: arrastrarla no la mueve.
      await tester.dragFrom(
        origin + const Offset(300, 300),
        const Offset(100, 50),
      );
      await settle(tester);
      expect(
        find.textContaining('Entorno · cambia en toda la localización'),
        findsNothing,
      );
      final still = await tester.runAsync(() => db.getSiteById(siteId));
      expect(
        FloorPlanJson.decode(still!.floorPlanJson).single.position,
        const Offset(300, 300),
      );

      // Con el candado abierto, sí. (Con el dedo, el arrastre de antes
      // movió la vista: la pared está 100 × 50 más allá.)
      await tester.tap(find.byKey(const ValueKey('stage-arch-lock')));
      await settle(tester);
      await tester.dragFrom(
        origin + const Offset(400, 350),
        const Offset(100, 50),
      );
      await settle(tester);

      // El aviso dice a qué afecta el cambio.
      expect(
        find.textContaining('Entorno · cambia en toda la localización'),
        findsOneWidget,
      );

      final site = await tester.runAsync(() => db.getSiteById(siteId));
      final moved = FloorPlanJson.decode(site!.floorPlanJson).single;
      expect(moved.position.dx, greaterThan(350));
      expect(moved.position.dy, greaterThan(320));
      final rows = await tester.runAsync(
        () => db.getCameraPlanElementsForShot(shotId),
      );
      expect(rows, isEmpty);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('candado de Cámara y luz: ni ⌘A ni el 3D cogen la '
        'arquitectura', (tester) async {
      await seed(
        tester,
        siteJson: '{"version":2,"elements":[${element('wall', 300, 300)}]}',
      );
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      // ⌘A y borrar: la pared sigue.
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(900, 900));
      await settle(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settle(tester);
      final site = await tester.runAsync(() => db.getSiteById(siteId));
      expect(FloorPlanJson.decode(site!.floorPlanJson), hasLength(1));

      // Tocarla en el 3D no la elige.
      Plan3dView view() => tester.widget<Plan3dView>(find.byType(Plan3dView));
      final wall = view().elements.single;
      final id = PlanScene3d.idOf(wall, 0);
      (tester.state(find.byType(Plan3dView)) as dynamic).debugMessage({
        'type': 'select',
        'id': id,
      });
      await settle(tester);
      expect(view().selected, isNull);

      // Con el candado abierto, sí.
      await tester.tap(find.byKey(const ValueKey('stage-arch-lock')));
      await settle(tester);
      (tester.state(find.byType(Plan3dView)) as dynamic).debugMessage({
        'type': 'select',
        'id': id,
      });
      await settle(tester);
      expect(view().selected, isNotNull);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('cada pantalla con lo suyo, sin repetir, y Ventana reabre '
        'lo cerrado (UI.7)', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');

      // Arquitectura (la localización): sin luces ni reparto a la izquierda;
      // los muebles, solo en la Biblioteca; el 3D sin su «Añadir».
      await tester.pumpWidget(
        host(
          CameraPlanEditor.site(
            projectId: projectId,
            siteId: siteId,
            siteName: 'Hospital',
          ),
        ),
      );
      await settle(tester);
      expect(find.text('LUCES'), findsNothing);
      expect(find.text('SUJETOS'), findsNothing);
      expect(find.text('Fotómetro'), findsNothing);
      expect(find.text('SALA'), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-tab-library')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('library-Atrezzo-Mesa')),
        findsOneWidget,
      );
      expect(find.text('Mesa'), findsOneWidget);
      expect(find.byKey(const ValueKey('edit3d-add')), findsNothing);

      // Cerrar «En la escena» y volver a abrirla desde Ventana.
      await tester.tap(find.byKey(const ValueKey('dock-close-scene')));
      await settle(tester);
      expect(find.byKey(const ValueKey('dock-tab-scene')), findsNothing);
      // Ventana está en «⋯» (en el Mac, en la barra de menús).
      await tester.tap(find.byKey(const ValueKey('stage-more')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('stage-menu-window')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('stage-window-scene')).first);
      await settle(tester);
      expect(find.byKey(const ValueKey('dock-tab-scene')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));

      // Cámara y luz (un plano): luces y reparto, sin sala ni Biblioteca;
      // abajo, la mesa de luces. La Biblioteca se abre si se quiere, solo
      // con atrezzo.
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);
      expect(find.text('LUCES'), findsOneWidget);
      expect(find.text('SUJETOS'), findsOneWidget);
      expect(find.text('SALA'), findsNothing);
      expect(find.byKey(const ValueKey('dock-tab-library')), findsNothing);
      // Los planos van en la tira de arriba; abajo, la mesa de luces, y a
      // la derecha En la escena y Detalles, como en Arquitectura (UI.9).
      expect(find.byKey(const ValueKey('dock-tab-shots')), findsNothing);
      expect(find.byKey(const ValueKey('dock-tab-lights')), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-tab-details')), findsOneWidget);
      expect(find.byKey(const ValueKey('dock-tab-camera')), findsOneWidget);
      // Ventana está en «⋯» (en el Mac, en la barra de menús).
      await tester.tap(find.byKey(const ValueKey('stage-more')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('stage-menu-window')));
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('stage-window-library')).first,
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('dock-tab-library')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('library-Atrezzo-Mesa')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('library-group-Huecos')), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('soltar con inercia también guarda, y marca el proyecto '
        'como modificado', (tester) async {
      await seed(
        tester,
        siteJson: '{"version":2,"elements":[${element('wall', 300, 300)}]}',
      );
      await tester.runAsync(
        () => (db.update(db.projects)..where((p) => p.id.equals(projectId)))
            .write(
              ProjectsCompanion(contentSyncUpdatedAt: Value(DateTime(2020))),
            ),
      );
      await tester.pumpWidget(
        host(
          CameraPlanEditor.site(
            projectId: projectId,
            siteId: siteId,
            siteName: 'Hospital',
          ),
        ),
      );
      await settle(tester);

      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      final origin = tester.getTopLeft(canvas);
      await tester.flingFrom(
        origin + const Offset(300, 300),
        const Offset(160, 0),
        2000,
      );
      await settle(tester);

      final site = await tester.runAsync(() => db.getSiteById(siteId));
      final moved = FloorPlanJson.decode(site!.floorPlanJson).single;
      expect(moved.position.dx, greaterThan(400));

      final after = await tester.runAsync(() => db.getProject(projectId));
      expect(after!.contentSyncUpdatedAt!.year, greaterThan(2020));

      // Arrastrar en vacío mueve el lienzo, no lo último seleccionado.
      await tester.dragFrom(
        origin + const Offset(900, 600),
        const Offset(-80, -40),
      );
      await settle(tester);
      final same = await tester.runAsync(() => db.getSiteById(siteId));
      expect(
        FloorPlanJson.decode(same!.floorPlanJson).single.position,
        moved.position,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    Future<void> dragTo(WidgetTester tester, Finder what, Finder where) async {
      final gesture = await tester.startGesture(tester.getCenter(what));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveBy(const Offset(12, 12));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.moveTo(tester.getCenter(where));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.up();
      await settle(tester);
    }

    Future<Shot> theShot(WidgetTester tester) async => (await tester.runAsync(
      () =>
          (db.select(db.shots)..where((s) => s.id.equals(shotId))).getSingle(),
    ))!;

    testWidgets('el inicio es el tablero de la escena: los planos se '
        'arrastran a un set nuevo y a otro set de la localización', (
      tester,
    ) async {
      // Sin canal de carpetas en la prueba: una biblioteca vacía y a mano.
      PlanLibraryStore.local = PlanLibraryStore(
        Directory('${Directory.systemTemp.path}/iris_sin_biblioteca'),
      );
      addTearDown(() => PlanLibraryStore.local = null);
      await seed(
        tester,
        siteJson: '{"version":2,"elements":[${element('wall', 300, 300)}]}',
      );
      late int otherSetupId;
      await tester.runAsync(() async {
        final repo = FloorPlanRepository(db);
        // Un set de otra zona de la misma localización: se ofrece igual.
        final zone = await db.insertLocation(
          LocationBasePlansCompanion.insert(
            projectId: projectId,
            siteId: Value(siteId),
            locationName: 'Quirófano',
          ),
        );
        otherSetupId = (await repo.createLightSetup(
          projectId: projectId,
          setId: zone,
          name: 'Luz quirófano',
        )).id;
        // Otra localización: sus sets no deben ofrecerse en el tablero.
        final other = await db.insertSite(
          LocationSitesCompanion.insert(projectId: projectId, name: 'Bosque'),
        );
        await repo.createLightSetup(
          projectId: projectId,
          siteId: other,
          name: 'Luz claro',
        );
      });
      await tester.pumpWidget(host(CameraPlanScreen(projectId: projectId)));
      await settle(tester);

      // El índice, a la izquierda: localización, sus sets y sus escenas,
      // sin zonas.
      expect(find.text('HOSPITAL'), findsWidgets);
      expect(find.text('Escena 1'), findsWidgets);
      expect(find.text('1 plano · 1 sin luz'), findsOneWidget);
      // El tablero de la primera escena, a la derecha.
      expect(find.text('Sin luz'), findsOneWidget);
      expect(find.text('P1'), findsOneWidget);
      expect(find.text('Luz quirófano'), findsOneWidget);
      expect(find.text('Luz claro'), findsNothing);

      // Soltar el plano en «Set nuevo» lo crea con el plano dentro.
      await dragTo(tester, find.text('P1'), find.byKey(const ValueKey('plan-add-set')));
      var shot = await theShot(tester);
      expect(shot.lightSetupId, isNotNull);
      expect(shot.locationBasePlanId, isNull);
      expect(find.text('Setup A'), findsOneWidget);
      expect(find.text('1 plano'), findsOneWidget);

      // Al set de la otra zona: cambia de set, no de entorno.
      await dragTo(
        tester,
        find.text('P1'),
        find.byKey(ValueKey('col_$otherSetupId')),
      );
      shot = await theShot(tester);
      expect(shot.lightSetupId, otherSetupId);
      expect(shot.locationBasePlanId, isNull);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('los sets se copian, se pegan, se duplican y se borran '
        'desde el tablero', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        final setup = await FloorPlanRepository(
          db,
        ).createLightSetup(projectId: projectId, setId: setId);
        await db.updateLightSetup(
          setup.copyWith(planJson: const Value('{"version":2,"elements":[]}')),
        );
        await db.moveShot(shotId, setId: null, lightSetupId: setup.id);
      });
      PlanBoardClipboard.current.value = null;
      await tester.pumpWidget(host(CameraPlanScreen(projectId: projectId)));
      await settle(tester);
      expect(find.text('Setup A'), findsOneWidget);

      Future<void> keys(Finder over, LogicalKeyboardKey key) async {
        final mouse = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(mouse.hover(tester.getCenter(over)));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await settle(tester);
        await tester.sendEventToBinding(mouse.removePointer());
      }

      Future<List<LightSetup>> setups() async => (await tester.runAsync(
        () => db.getLightSetupsForProject(projectId),
      ))!;

      // ⌘D con el ratón encima duplica el set, con su planta.
      await keys(find.text('Setup A'), LogicalKeyboardKey.keyD);
      expect(find.text('Setup A (copia)'), findsOneWidget);
      var all = await setups();
      expect(all, hasLength(2));
      expect(all.last.planJson, all.first.planJson);
      expect(all.last.locationBasePlanId, setId);

      // ⌘C lo copia; el menú de «Añadir set» ofrece «Pegar «Setup A»», que
      // lo pega en la localización.
      await keys(find.text('Setup A'), LogicalKeyboardKey.keyC);
      expect(PlanBoardClipboard.current.value?.name, 'Setup A');
      await tester.tap(find.byKey(const ValueKey('plan-add-set')));
      await settle(tester);
      await tester.tap(find.text('Pegar «Setup A»').last);
      await settle(tester);
      all = await setups();
      expect(all, hasLength(3));
      expect(all.where((s) => s.locationSiteId == siteId).map((s) => s.name), [
        'Setup A',
      ]);

      // Supr sobre la copia la borra, tras confirmar; el plano no se toca
      // porque no la usa.
      await tester.sendEventToBinding(
        TestPointer(
          1,
          PointerDeviceKind.mouse,
        ).hover(tester.getCenter(find.text('Setup A (copia)'))),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settle(tester);
      await tester.tap(find.text('Borrar'));
      await settle(tester);
      all = await setups();
      expect(all.map((s) => s.name), ['Setup A', 'Setup A']);
      expect((await theShot(tester)).lightSetupId, all.first.id);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('un plano secuencia enseña su recorrido y puede pasar por '
        'otra localización', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      late int farSetId;
      await tester.runAsync(() async {
        final other = await db.insertSite(
          LocationSitesCompanion.insert(projectId: projectId, name: 'Bosque'),
        );
        farSetId = await db.insertLocation(
          LocationBasePlansCompanion.insert(
            projectId: projectId,
            siteId: Value(other),
            locationName: 'Claro',
          ),
        );
      });
      await tester.pumpWidget(host(CameraPlanScreen(projectId: projectId)));
      await settle(tester);

      await tester.tap(find.byTooltip('Opciones del plano'));
      await settle(tester);
      await tester.tap(find.text('Es un plano secuencia'));
      await settle(tester);
      expect(find.text('P1 · PLANO SECUENCIA'), findsOneWidget);

      // El recorrido sí ofrece sets de otra localización.
      await tester.tap(find.byTooltip('Añadir un tramo'));
      await settle(tester);
      expect(find.text('BOSQUE'), findsWidgets);
      await tester.tap(find.text('Claro').last);
      await settle(tester);

      final shot = await theShot(tester);
      final route = ShotRoute.decode(shot.routeJson);
      expect(route.map((l) => l.setId), [setId, farSetId]);
      expect(find.text('en Bosque'), findsOneWidget);
      // En el índice, la escena avisa de que lleva una secuencia.
      expect(find.byTooltip('Tiene un plano secuencia'), findsOneWidget);

      await tester.tap(find.text('Deja de ser secuencia'));
      await settle(tester);
      expect((await theShot(tester)).routeJson, isNull);
      expect(find.text('P1 · PLANO SECUENCIA'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('«Ordenar capas» pasa la cámara al plano y deja la luz en el '
        'entorno', (tester) async {
      await seed(
        tester,
        siteJson:
            '{"version":2,"elements":['
            '${element('wall', 300, 300)},'
            '${element('light', 500, 200, lightType: 'hmi')},'
            '${element('camera', 600, 400)}]}',
      );
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Luz: sin esquema'), findsOneWidget);

      await tester.tap(find.text('Ordenar capas'));
      await settle(tester);

      final site = await tester.runAsync(() => db.getSiteById(siteId));
      // La luz es del entorno: se queda ahí y no hace falta ningún esquema.
      expect(FloorPlanJson.decode(site!.floorPlanJson).map((e) => e.type), [
        ElementType.wall,
        ElementType.light,
      ]);
      final setups = await tester.runAsync(
        () => db.getLightSetupsForProject(projectId),
      );
      expect(setups, isEmpty);
      final rows = await tester.runAsync(
        () => db.getCameraPlanElementsForShot(shotId),
      );
      expect(rows!.map((r) => r.type), ['camera']);
      expect(find.text('Ordenar capas'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('la zona del set se marca arrastrando y se ve en el mapa', (
      tester,
    ) async {
      await seed(
        tester,
        siteJson: '{"version":2,"elements":[${element('wall', 300, 300)}]}',
      );
      await tester.pumpWidget(
        host(
          CameraPlanEditor.set(
            projectId: projectId,
            setId: setId,
            setName: 'Urgencias',
          ),
        ),
      );
      await settle(tester);

      await tester.tap(find.text('Marcar zona'));
      await settle(tester);
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      final origin = tester.getTopLeft(canvas);
      await tester.dragFrom(
        origin + const Offset(100, 100),
        const Offset(300, 200),
      );
      await settle(tester);

      final set = await tester.runAsync(() => db.getLocationById(setId));
      final zone = SetZone.decode(set!.sitePlacementJson)!;
      expect(zone.width, greaterThan(200));
      expect(zone.height, greaterThan(120));
      expect(find.text('Marcar zona'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('paredes punto a punto, deshacer, rehacer, duplicar y '
        'borrar', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.pumpWidget(
        host(
          CameraPlanEditor.set(
            projectId: projectId,
            setId: setId,
            setName: 'Urgencias',
          ),
        ),
      );
      await settle(tester);

      Future<List<PlanElement>> setElements() async {
        final set = await tester.runAsync(() => db.getLocationById(setId));
        return FloorPlanJson.decode(set!.floorPlanJson);
      }

      // Herramienta Pared: tres toques encadenan dos tramos.
      await tester.tap(find.text('Pared').first);
      await settle(tester);
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      final origin = tester.getTopLeft(canvas);
      for (final point in const [
        Offset(200, 200),
        Offset(500, 200),
        Offset(500, 400),
      ]) {
        await tester.tapAt(origin + point);
        await settle(tester);
      }
      var walls = await setElements();
      expect(walls, hasLength(2));
      expect(walls.every(PlanSegment.isSegment), isTrue);
      expect(PlanSegment.start(walls[0]), const Offset(200, 200));
      expect(PlanSegment.end(walls[0]), const Offset(500, 200));
      // El segundo empieza donde acaba el primero.
      expect(PlanSegment.start(walls[1]), PlanSegment.end(walls[0]));
      expect(PlanSegment.end(walls[1]), const Offset(500, 400));

      await tester.tap(find.text('Terminar'));
      await settle(tester);

      // Deshacer quita el último tramo; rehacer lo devuelve.
      await tester.tap(find.byKey(const ValueKey('plan-undo')));
      await settle(tester);
      expect(await setElements(), hasLength(1));
      await tester.tap(find.byKey(const ValueKey('plan-redo')));
      await settle(tester);
      expect(await setElements(), hasLength(2));

      // Seleccionar el primer tramo, duplicarlo y borrar la copia.
      // Al terminar, el aviso de dibujo se va y la planta sube: se vuelve a
      // medir dónde está.
      final top = tester.getTopLeft(canvas);
      await tester.tapAt(top + const Offset(350, 200));
      await settle(tester);
      expect(find.textContaining('Longitud: 6.00 m'), findsOneWidget);
      await tester.tap(find.text('Duplicar'));
      await settle(tester);
      walls = await setElements();
      expect(walls, hasLength(3));
      expect(PlanSegment.start(walls[2]), const Offset(230, 230));
      await tester.tap(find.text('Borrar'));
      await settle(tester);
      expect(await setElements(), hasLength(2));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('la zona del set se mueve y se redimensiona con asas', (
      tester,
    ) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        final set = (await db.getLocationById(setId))!;
        await db.updateLocation(
          set.copyWith(
            sitePlacementJson: Value(
              SetZone.encode(const Rect.fromLTWH(200, 200, 300, 200)),
            ),
          ),
        );
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.site(
            projectId: projectId,
            siteId: siteId,
            siteName: 'Hospital',
          ),
        ),
      );
      await settle(tester);
      // Desde el plano maestro no hay set activo: la zona se ajusta desde el
      // set.
      expect(find.byTooltip('Zona del set'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));

      await tester.pumpWidget(
        host(
          CameraPlanEditor.set(
            projectId: projectId,
            setId: setId,
            setName: 'Urgencias',
          ),
        ),
      );
      await settle(tester);
      // La barra de capas se desplaza: en el estudio, la planta comparte
      // la pantalla con el 3D.
      await tester.scrollUntilVisible(
        find.byTooltip('Zona del set'),
        200,
        scrollable: find
            .ancestor(
              of: find.byKey(const ValueKey('plan-open-stage')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byTooltip('Zona del set'));
      await settle(tester);
      await tester.tap(find.text('Mover o redimensionar la zona'));
      await settle(tester);

      final state = tester.state(find.byType(CameraPlanEditor));
      // ignore: avoid_dynamic_calls
      final view =
          (state as dynamic).debugView as ({Offset offset, double scale});
      Offset onScreen(Offset p) =>
          tester.getTopLeft(
            find.byWidgetPredicate(
              (w) => w is CustomPaint && w.painter is CameraPlanPainter,
            ),
          ) +
          view.offset +
          p * view.scale;

      // Arrastrar la esquina inferior derecha la agranda.
      await tester.dragFrom(
        onScreen(const Offset(500, 400)),
        Offset(100 * view.scale, 100 * view.scale),
      );
      await settle(tester);
      // Arrastrar el interior la mueve.
      await tester.dragFrom(
        onScreen(const Offset(350, 350)),
        Offset(50 * view.scale, 0),
      );
      await settle(tester);
      await tester.tap(find.text('Listo'));
      await settle(tester);

      final set = await tester.runAsync(() => db.getLocationById(setId));
      final zone = SetZone.decode(set!.sitePlacementJson)!;
      expect(zone.width, closeTo(400, 25));
      expect(zone.height, closeTo(300, 25));
      expect(zone.left, closeTo(250, 25));
      expect(zone.top, closeTo(200, 25));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('fotómetro: al seleccionar un actor se lee su luz, y el '
        'mapa de exposición se pinta', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        final setup = await FloorPlanRepository(
          db,
        ).createLightSetup(projectId: projectId, setId: setId, name: 'Setup A');
        await db.updateLightSetup(
          setup.copyWith(
            planJson: Value(
              '{"version":2,"elements":['
              '{"type":"light","x":120,"y":300,"rotation":90,'
              '"lightType":"hmi","cameraLetter":"A","cameraNumber":1,'
              '"pathPoints":[],"props":{"intensity":100}}]}',
            ),
          ),
        );
        await db.assignLightSetupToShot(shotId, setup.id);
        await db.insertCameraPlanElement(
          CameraPlanElementsCompanion.insert(
            shotId: shotId,
            type: 'actor',
            x: const Value(400),
            y: const Value(300),
            label: const Value('Gala'),
          ),
        );
        await db.insertCameraPlanElement(
          CameraPlanElementsCompanion.insert(
            shotId: shotId,
            type: 'camera',
            x: const Value(400),
            y: const Value(500),
          ),
        );
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(400, 300));
      await settle(tester);

      expect(find.text('Qué aporta cada fuente'), findsOneWidget);
      expect(find.textContaining('Clave ('), findsOneWidget);
      expect(find.text('sin relleno'), findsOneWidget);
      expect(find.text('estimado'), findsOneWidget);
      expect(find.textContaining('para T2.8'), findsOneWidget);

      // La cámara lleva los ajustes de exposición.
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(400, 500));
      await settle(tester);
      expect(find.text('Exposición'), findsOneWidget);
      expect(find.text('Diafragma de trabajo'), findsOneWidget);

      // Falso color está en el menú Ver (UI.8).
      Future<void> openView() async {
        final more = find.byKey(const ValueKey('stage-more'));
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more);
          await settle(tester);
        }
        await tester.tap(find.byKey(const ValueKey('stage-menu-view')));
        await settle(tester);
      }

      await openView();
      await tester.tap(
        find.byKey(const ValueKey('stage-view-falsecolor')).first,
      );
      await settle(tester);
      await openView();
      expect(
        tester
            .widget<CheckboxMenuButton>(
              find.byKey(const ValueKey('stage-view-falsecolor')).first,
            )
            .value,
        isTrue,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('pulsar el asa de giro y arrastrar gira el elemento, aunque '
        'se tarde en empezar a arrastrar', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        await db.insertCameraPlanElement(
          CameraPlanElementsCompanion.insert(
            shotId: shotId,
            type: 'actor',
            x: const Value(400),
            y: const Value(300),
            label: const Value('Gala'),
          ),
        );
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      final state = tester.state(find.byType(CameraPlanEditor));
      // ignore: avoid_dynamic_calls
      final view =
          (state as dynamic).debugView as ({Offset offset, double scale});
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      Offset onScreen(Offset p) =>
          tester.getTopLeft(canvas) + view.offset + p * view.scale;

      await tester.tapAt(onScreen(const Offset(400, 300)));
      await settle(tester);

      final reach = CameraPlanPainter.rotationHandleDistance(view.scale);
      final gesture = await tester.startGesture(
        onScreen(Offset(400, 300 - reach)),
      );
      // Pulsación sostenida: antes esto deseleccionaba y ya no giraba.
      await tester.pump(const Duration(milliseconds: 200));
      for (final p in const [
        Offset(430, 270),
        Offset(450, 290),
        Offset(460, 300),
      ]) {
        await gesture.moveTo(onScreen(p));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await gesture.up();
      await settle(tester);

      final rows = await tester.runAsync(
        () => db.getCameraPlanElementsForShot(shotId),
      );
      expect(rows!.single.rotation, closeTo(90, 2));
      expect(rows.single.x, closeTo(400, 0.5));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('un actor tiene varias posiciones, cada una con su giro', (
      tester,
    ) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        await db.insertCameraPlanElement(
          CameraPlanElementsCompanion.insert(
            shotId: shotId,
            type: 'actor',
            x: const Value(400),
            y: const Value(300),
            label: const Value('Gala'),
          ),
        );
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      final state = tester.state(find.byType(CameraPlanEditor));
      // ignore: avoid_dynamic_calls
      final view =
          (state as dynamic).debugView as ({Offset offset, double scale});
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      Offset onScreen(Offset p) =>
          tester.getTopLeft(canvas) + view.offset + p * view.scale;

      await tester.tapAt(onScreen(const Offset(400, 300)));
      await settle(tester);
      expect(find.text('POSICIONES'), findsOneWidget);
      expect(find.text('Una sola posición'), findsOneWidget);

      // Nueva posición: aparece a un lado del actor, ya seleccionada.
      await tester.ensureVisible(find.text('Posición'));
      await tester.tap(find.text('Posición'));
      await settle(tester);
      expect(find.text('2 posiciones'), findsOneWidget);

      Future<PlanElement> actor() async {
        final row = (await db.getCameraPlanElementsForShot(shotId)).single;
        return PlanElement.fromDb(
          row,
          pathRows: await db.getPathPointsForElement(row.id),
        );
      }

      final mark = (await tester.runAsync(actor))!.pathPoints.single;
      expect((mark - const Offset(400, 300)).distance, closeTo(80, 1));

      // Se gira con su asa sin girar al actor.
      final reach = CameraPlanPainter.rotationHandleDistance(view.scale);
      final gesture = await tester.startGesture(
        onScreen(mark + Offset(0, -reach)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      for (final step in const [
        Offset(30, -30),
        Offset(50, -10),
        Offset(60, 0),
      ]) {
        await gesture.moveTo(onScreen(mark + step));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await gesture.up();
      await settle(tester);

      final saved = (await tester.runAsync(actor))!;
      expect(saved.rotation, 0);
      expect(PlanMarks.rotationAt(saved, 0), closeTo(90, 2));
      expect(saved.pathPoints.single, mark);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('⌥ arrastrar saca una posición nueva y el actor se queda', (
      tester,
    ) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        await db.insertCameraPlanElement(
          CameraPlanElementsCompanion.insert(
            shotId: shotId,
            type: 'actor',
            x: const Value(400),
            y: const Value(300),
            label: const Value('Gala'),
          ),
        );
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      final state = tester.state(find.byType(CameraPlanEditor));
      // ignore: avoid_dynamic_calls
      final view =
          (state as dynamic).debugView as ({Offset offset, double scale});
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      Offset onScreen(Offset p) =>
          tester.getTopLeft(canvas) + view.offset + p * view.scale;

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      final gesture = await tester.startGesture(
        onScreen(const Offset(400, 300)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 1; i <= 10; i++) {
        await gesture.moveTo(onScreen(Offset(400 + 15.0 * i, 300)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await gesture.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settle(tester);

      final row = (await tester.runAsync(
        () => db.getCameraPlanElementsForShot(shotId),
      ))!.single;
      final saved = PlanElement.fromDb(
        row,
        pathRows: (await tester.runAsync(
          () => db.getPathPointsForElement(row.id),
        ))!,
      );
      expect(saved.position, const Offset(400, 300));
      expect(saved.pathPoints, hasLength(1));
      expect(saved.pathPoints.single.dx, closeTo(550, 30));
      expect(saved.pathPoints.single.dy, closeTo(300, 5));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('ratón y teclado: marco de selección, copiar y pegar, '
        'flechas, y la rueda hace zoom hacia el cursor', (tester) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      await tester.runAsync(() async {
        for (final (x, name) in [(300.0, 'Adil'), (400.0, 'Juan')]) {
          await db.insertCameraPlanElement(
            CameraPlanElementsCompanion.insert(
              shotId: shotId,
              type: 'actor',
              x: Value(x),
              y: const Value(300),
              label: Value(name),
            ),
          );
        }
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);
      final state = tester.state(find.byType(CameraPlanEditor));
      ({Offset offset, double scale}) view() =>
          // ignore: avoid_dynamic_calls
          (state as dynamic).debugView as ({Offset offset, double scale});
      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      Offset onScreen(Offset p) =>
          tester.getTopLeft(canvas) + view().offset + p * view().scale;
      Future<List<CameraPlanElement>> rows() async => (await tester.runAsync(
        () => db.getCameraPlanElementsForShot(shotId),
      ))!;

      // Arrastrar con el ratón en vacío traza un marco: coge a los dos.
      final mouse = await tester.startGesture(
        onScreen(const Offset(240, 240)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      await mouse.moveTo(onScreen(const Offset(350, 330)));
      await tester.pump(const Duration(milliseconds: 50));
      await mouse.moveTo(onScreen(const Offset(460, 360)));
      await tester.pump(const Duration(milliseconds: 50));
      await mouse.up();
      await settle(tester);
      expect(find.textContaining('2 elementos seleccionados'), findsOneWidget);

      // Flecha derecha con Mayús: los dos se mueven 10 cm (5 unidades).
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);
      expect((await rows()).map((r) => r.x), [305, 405]);

      // Copiar y pegar: dos más, bajo el cursor.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);
      final all = await rows();
      expect(all, hasLength(4));
      expect(all.map((r) => r.label).toSet(), {'Adil', 'Juan'});
      // Las copias no están encima de los originales.
      expect(all[2].x, isNot(305));

      // Deshacer quita lo pegado.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);
      expect((await rows()).length, lessThan(4));

      // La rueda acerca, y el punto bajo el cursor no se mueve.
      final before = view();
      final anchor = onScreen(const Offset(300, 300));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(anchor));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, -200)));
      await settle(tester);
      expect(view().scale, greaterThan(before.scale));
      expect((onScreen(const Offset(300, 300)) - anchor).distance, lessThan(1));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('una luz del esquema se puede ajustar solo en un plano', (
      tester,
    ) async {
      await seed(tester, siteJson: '{"version":2,"elements":[]}');
      late int setupId;
      await tester.runAsync(() async {
        final setup = await FloorPlanRepository(
          db,
        ).createLightSetup(projectId: projectId, setId: setId, name: 'Setup A');
        setupId = setup.id;
        await db.updateLightSetup(
          setup.copyWith(
            planJson: Value(
              '{"version":2,"elements":['
              '{"type":"light","x":300,"y":300,"rotation":90,'
              '"lightType":"hmi","cameraLetter":"A","cameraNumber":1,'
              '"pathPoints":[],"props":{"intensity":100,"uid":"key"}}]}',
            ),
          ),
        );
        await db.assignLightSetupToShot(shotId, setup.id);
      });
      await tester.pumpWidget(
        host(
          CameraPlanEditor.shot(
            projectId: projectId,
            shotId: shotId,
            shotLabel: 'Esc 1 · Plano 1',
          ),
        ),
      );
      await settle(tester);

      final canvas = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CameraPlanPainter,
      );
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(300, 300));
      await settle(tester);

      // Se ajusta solo en este plano y se apaga.
      Finder switchOf(String label) => find.descendant(
        of: find
            .ancestor(of: find.text(label), matching: find.byType(Row))
            .first,
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(switchOf('Ajustar solo en este plano'));
      await tester.tap(switchOf('Ajustar solo en este plano'));
      await settle(tester);
      expect(
        tester.widget<Switch>(switchOf('Ajustada solo en este plano')).value,
        isTrue,
      );
      await tester.ensureVisible(switchOf('Encendida'));
      await tester.tap(switchOf('Encendida'));
      await settle(tester);

      // El esquema sigue con la luz encendida; el plano la tiene apagada.
      final setup = await tester.runAsync(() => db.getLightSetupById(setupId));
      final shared = FloorPlanJson.decode(setup!.planJson).single;
      expect(shared.props['off'], isNot(true));
      final shot = await tester.runAsync(
        () => (db.select(
          db.shots,
        )..where((s) => s.id.equals(shotId))).getSingle(),
      );
      final own = LightOverrides.decode(shot!.lightOverridesJson);
      expect(own.keys, ['key']);
      expect(own['key']!.props['off'], isTrue);
      // Y así llega a quien pinta el plano.
      final layers = await tester.runAsync(
        () => FloorPlanRepository(db).layersForShot(shot),
      );
      expect(layers!.light.single.props['off'], isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
    });
  });
}
