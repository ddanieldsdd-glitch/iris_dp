import 'package:flutter/material.dart';

import 'stage_layouts.dart';

/// Un icono por concepto en el estudio (UI.8), siempre de contorno. Ningún
/// icono se repite para dos cosas distintas.
abstract final class StageIcons {
  static const tools = Icons.handyman_outlined;
  static const plan = Icons.map_outlined;
  static const view3d = Icons.view_in_ar_outlined;
  static const throughCamera = Icons.center_focus_strong_outlined;
  static const scene = Icons.account_tree_outlined;
  static const details = Icons.tune_outlined;
  static const library = Icons.widgets_outlined;
  static const shots = Icons.movie_outlined;
  static const lightDesk = Icons.equalizer_outlined;

  static const select = Icons.near_me_outlined;
  static const move = Icons.open_with_outlined;
  static const rotate = Icons.rotate_right_outlined;
  static const scale = Icons.aspect_ratio_outlined;
  static const fullScreen = Icons.fullscreen_outlined;
  static const volume = Icons.inventory_2_outlined;
  static const slab = Icons.horizontal_split_outlined;
  static const levels = Icons.layers_outlined;
  static const section = Icons.content_cut_outlined;
  static const zone = Icons.crop_free_outlined;
  static const more = Icons.more_horiz;

  /// El icono de cada pestaña del estudio.
  static IconData forTab(String tab) => switch (tab) {
    StageTabs.tools => tools,
    StageTabs.plan => plan,
    StageTabs.view3d => view3d,
    StageTabs.camera => throughCamera,
    StageTabs.scene => scene,
    StageTabs.details => details,
    StageTabs.library => library,
    StageTabs.shots => shots,
    StageTabs.lights => lightDesk,
    _ => Icons.crop_square_outlined,
  };

  /// El nombre de cada pestaña, el mismo en el dock, el raíl y el menú.
  static String titleOf(String tab) => switch (tab) {
    StageTabs.tools => 'Herramientas',
    StageTabs.plan => 'Planta',
    StageTabs.view3d => '3D',
    StageTabs.camera => 'Por la cámara',
    StageTabs.scene => 'En la escena',
    StageTabs.details => 'Detalles',
    StageTabs.library => 'Biblioteca',
    StageTabs.shots => 'Planos',
    StageTabs.lights => 'Mesa de luces',
    _ => tab,
  };

  /// El nombre corto, para el raíl de iconos del iPad.
  static String shortTitleOf(String tab) => switch (tab) {
    StageTabs.tools => 'Herram.',
    StageTabs.scene => 'Escena',
    StageTabs.lights => 'Mesa luz',
    _ => titleOf(tab),
  };
}
