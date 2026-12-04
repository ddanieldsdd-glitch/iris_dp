import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../shared/rich_text/script_markup.dart';
import '../camera_links.dart';
import '../camera_plan_grouping.dart';
import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';
import '../floor_plan_scope.dart';
import '../light_overrides.dart';
import '../plan_data.dart';
import '../plan_target.dart';
import '../plan_thumbnail.dart';
import '../shot_cover.dart';
import 'plan_scene3d.dart';

/// Un plano en la tira del 3D (ED.3).
/// Mirar por la cámara [String] de un plano.
typedef Plan3dLook = (Plan3dShot, String);

class Plan3dShot {
  final PlanTarget target;

  /// Rótulo corto: «3·2».
  final String tag;

  /// Letras de sus cámaras (A, B…).
  final List<String> letters;

  /// Cámaras suyas que están en este 3D, por su identificador del visor.
  /// Vacío: hay que abrir su planta para verlo.
  final List<String> cameraIds;

  /// Es el plano abierto.
  final bool open;

  /// Su luz propia (los ajustes de focos del plano), cuando el 3D es el del
  /// set: al mirar por él, el visor la enseña (ST.3). Nula si no tiene o si
  /// es el plano abierto, que ya se ve con la suya.
  final String? lightJson;

  const Plan3dShot({
    required this.target,
    required this.tag,
    required this.letters,
    required this.cameraIds,
    required this.open,
    this.lightJson,
    this.title,
    this.details,
    this.image,
  });

  /// Lo que pasa en el plano y su tipo, para la tarjeta (UI.16).
  final String? title;
  final String? details;

  /// Su imagen (storyboard, referencia o su planta), para la tarjeta.
  final Widget Function()? image;

  /// Tiene luz propia que enseñar.
  bool get hasLight => lightJson != null;
}

/// Otro sitio al que saltar sin salir del 3D: un set de la localización o
/// una escena del set.
class Plan3dJump {
  final PlanTarget target;
  final String label;
  final bool current;

  const Plan3dJump(this.target, this.label, {this.current = false});
}

/// Lo que enseña la tira del 3D: los planos del set (o de la escena del
/// plano abierto), los sets de la localización y las escenas del set.
class Plan3dNav {
  final String title;
  final List<Plan3dShot> shots;
  final List<Plan3dJump> sets;
  final List<Plan3dJump> scenes;

  /// La escena anterior y la siguiente del guion (con planos), para ir de
  /// escena en escena sin salir del 3D (UI.12).
  final Plan3dJump? prevScene;
  final Plan3dJump? nextScene;

  /// Todo el guion con planos, en orden: cada escena con sus planos, para
  /// saltar a cualquiera desde el VF sin volver a la planta.
  final List<({String scene, String place, List<Plan3dJump> shots})> script;

  const Plan3dNav({
    required this.title,
    required this.shots,
    this.sets = const [],
    this.scenes = const [],
    this.prevScene,
    this.nextScene,
    this.script = const [],
  });

  /// La tira para [target] con los [elements] que tiene el 3D. Nula fuera de
  /// un set o un plano.
  static Plan3dNav? of(
    PlanProjectData data,
    PlanTarget target,
    List<PlanElement> elements,
  ) {
    final LightSetup? setup;
    final List<Shot> shots;
    final String title;
    Scene? openScene;
    switch (target.scope) {
      case FloorPlanScope.lightSetup:
        setup = data.setup(target.id);
        if (setup == null) return null;
        shots = data.shotsOfSetup(setup.id);
        title = setup.name;
      case FloorPlanScope.shot:
        final shot = data.shots.where((s) => s.id == target.id).firstOrNull;
        openScene = data.scene(shot?.sceneId);
        if (shot == null || openScene == null) return null;
        setup = data.setup(shot.lightSetupId);
        shots = data.shotsOfScenes([openScene]);
        title = 'Esc ${openScene.label}';
      case FloorPlanScope.site || FloorPlanScope.set:
        return null;
    }

    // Identificador del visor de cada cámara de este 3D, por el de la
    // cámara del set (las copias de un plano lo llevan en `setupCamera`).
    final bySetupUid = <String, String>{};
    final shotCameras = <String>[];
    for (final (i, el) in elements.indexed) {
      if (el.type != ElementType.camera) continue;
      final id = PlanScene3d.idOf(el, i);
      final uid = LightOverrides.uidOf(el);
      if (uid != null) bySetupUid[uid] = id;
      final copyOf = CameraLinks.setupCameraOf(el);
      if (copyOf != null) bySetupUid.putIfAbsent(copyOf, () => id);
      shotCameras.add(id);
    }

    final list = <Plan3dShot>[];
    for (final shot in shots) {
      final open = target.scope == FloorPlanScope.shot && shot.id == target.id;
      final own = data
          .ownOfShot(shot)
          .where((e) => e.type == ElementType.camera);
      // Desde un plano, los demás se abren en su planta: así se ven con su
      // luz y su cámara, no con las del abierto (UI.12).
      final ids = open
          ? shotCameras
          : target.scope == FloorPlanScope.shot
          ? const <String>[]
          : [
              for (final cam in own)
                if (bySetupUid[CameraLinks.setupCameraOf(cam)] case final id?)
                  id,
            ];
      final sceneLabel = data.scene(shot.sceneId)?.label;
      list.add(
        Plan3dShot(
          target: PlanTarget.shot(shot.id, data.shotLabel(shot)),
          tag: sceneLabel == null
              ? 'P${shot.number}'
              : '$sceneLabel·${shot.number}',
          letters: data.camerasOfShot(shot),
          cameraIds: ids.toSet().toList(),
          open: open,
          title: shotTitleOf(shot),
          details: [
            if (shot.framing?.isNotEmpty == true)
              scriptMarkupToPlain(shot.framing),
            if (shot.lens?.isNotEmpty == true) shot.lens!,
            if (shot.movement?.isNotEmpty == true) shot.movement!,
          ].join(' · '),
          image: () =>
              shotCoverThumbnail(shot, cacheWidth: 300) ??
              PlanThumbnail(
                elements: [...data.lightOfShot(shot), ...data.ownOfShot(shot)],
                inherited: data.baseOfShot(shot),
                focus: data.zoneOf(
                  data.set(data.scene(shot.sceneId)?.locationId),
                ),
                emptyIcon: Icons.videocam_outlined,
              ),
          lightJson:
              open ||
                  target.scope != FloorPlanScope.lightSetup ||
                  LightOverrides.decode(shot.lightOverridesJson).isEmpty
              ? null
              : shot.lightOverridesJson,
        ),
      );
    }

    final siteId = setup == null ? null : data.siteIdOfSetup(setup);
    final sets = setup == null
        ? const <LightSetup>[]
        : siteId == null
        ? [setup]
        : data.lightSetsOfSite(siteId);
    final scenes = setup == null
        ? const <Scene>[]
        : data.scenesOfSetup(setup.id);
    // Las escenas del guion con planos, para ◀ ▶.
    final ordered = [
      for (final sc in scenesInScriptOrder(data.scenes))
        if (data.shotsOfScene(sc.id).firstOrNull case final first?) (sc, first),
    ];
    Plan3dJump jump((Scene, Shot) e) => Plan3dJump(
      PlanTarget.shot(e.$2.id, data.shotLabel(e.$2)),
      'Esc ${e.$1.label}',
    );
    final at = openScene == null
        ? -1
        : ordered.indexWhere((e) => e.$1.id == openScene!.id);
    Plan3dJump? prevScene;
    Plan3dJump? nextScene;
    if (at >= 0) {
      if (at > 0) prevScene = jump(ordered[at - 1]);
      if (at + 1 < ordered.length) nextScene = jump(ordered[at + 1]);
    } else if (setup != null) {
      // Desde el set: la primera escena suya.
      final ofSet = data.scenesOfSetup(setup.id).map((s) => s.id).toSet();
      final first = ordered.where((e) => ofSet.contains(e.$1.id)).firstOrNull;
      if (first != null) nextScene = jump(first);
    }

    return Plan3dNav(
      title: title,
      shots: list,
      prevScene: prevScene,
      nextScene: nextScene,
      script: [
        for (final (sc, _) in ordered)
          (
            scene: 'Esc ${sc.label}',
            place: sc.locationPureName,
            shots: [
              for (final shot in data.shotsOfScene(sc.id))
                Plan3dJump(
                  PlanTarget.shot(shot.id, data.shotLabel(shot)),
                  'P${shot.number}',
                  current:
                      target.scope == FloorPlanScope.shot &&
                      shot.id == target.id,
                ),
            ],
          ),
      ],
      sets: [
        for (final s in sets)
          Plan3dJump(
            PlanTarget.lightSetup(s.id, s.name),
            s.name,
            current:
                target.scope == FloorPlanScope.lightSetup && s.id == target.id,
          ),
      ],
      scenes: [
        for (final sc in scenes)
          if (data
                  .shotsOfSetup(setup!.id)
                  .where((s) => s.sceneId == sc.id)
                  .firstOrNull
              case final first?)
            Plan3dJump(
              PlanTarget.shot(first.id, data.shotLabel(first)),
              'Esc ${sc.label}',
              current: sc.id == openScene?.id,
            ),
      ],
    );
  }
}
