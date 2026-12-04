import 'package:flutter/material.dart';

import '../arch/arch_recipe.dart';
import '../arch/arch_solid.dart';
import '../arch/arch_stair.dart';
import '../arch/arch_sweep.dart';
import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';

/// Los dos modos de IRIS Stage (UI.2): la misma planta y el mismo 3D, con
/// las herramientas y los paneles de lo que se está haciendo.
enum StageWorkspace {
  /// Crear el sitio: escanear, lugares tipo, piezas, materiales y atrezzo.
  architecture(
    'Arquitectura',
    Icons.architecture_outlined,
    'Crea y modela el sitio',
  ),

  /// Cámaras, reparto, focos, grip y fotómetros, plano a plano.
  cameraLight(
    'Cámara y luz',
    Icons.videocam_outlined,
    'Coloca cámaras y focos, y mira cada plano',
  );

  final String label;
  final IconData icon;
  final String hint;

  const StageWorkspace(this.label, this.icon, this.hint);

  /// Los grupos de «Añadir» del 3D que se ofrecen en este modo.
  bool offers(String group) => switch (this) {
    architecture =>
      group != 'Luces' &&
          group != 'Grip' &&
          group != 'Medición' &&
          group != 'Cámara y reparto',
    cameraLight =>
      group == 'Luces' ||
          group == 'Grip' ||
          group == 'Medición' ||
          group == 'Cámara y reparto',
  };

  /// Los grupos de la Biblioteca de abajo (UI.7): solo objetos sueltos.
  /// Al modelar, huecos y atrezzo; al iluminar, el atrezzo (si se abre).
  bool libraryOffers(String group) => switch (this) {
    architecture => group == 'Huecos' || group == 'Atrezzo',
    cameraLight => group == 'Atrezzo',
  };

  /// Con la luz de los focos (o en maqueta, para colocar).
  bool get realLight => this == cameraLight;

  /// Si [el] se coge tocándolo en los visores: en Arquitectura, las cámaras,
  /// el reparto y los focos no; en Cámara y luz, la arquitectura queda fija
  /// salvo que se suelte el candado ([unlocked]).
  bool picks(PlanElement el, {bool unlocked = false}) => switch (this) {
    architecture => !isCameraLight(el),
    cameraLight => unlocked || !isArchitecture(el),
  };

  /// Paredes, puertas, ventanas, calles, suelos, volúmenes, barridos,
  /// escaleras y lugares tipo.
  static bool isArchitecture(PlanElement el) =>
      el.type == ElementType.wall ||
      ArchSolid.isSolid(el) ||
      ArchSweep.isSweep(el) ||
      ArchStair.isStair(el) ||
      ArchRecipe.isRecipe(el) ||
      ArchRecipe.ownerOf(el) != null;

  /// Cámaras, personajes y focos.
  static bool isCameraLight(PlanElement el) =>
      el.type == ElementType.camera ||
      el.type == ElementType.actor ||
      el.type == ElementType.light;

  /// El modo con el que se abre una planta si no se pide otro: con planos,
  /// Cámara y luz.
  static StageWorkspace forScope({required bool hasShots}) =>
      hasShots ? cameraLight : architecture;

  /// El atajo de teclado: 1 o 2.
  static StageWorkspace? fromKey(String? key) => switch (key) {
    'workspace1' => architecture,
    'workspace2' => cameraLight,
    _ => null,
  };
}
