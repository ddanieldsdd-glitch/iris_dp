import '../../core/database/app_database.dart';

/// Nombres cortos de una escena para las plantas (rediseño del tablero):
/// en una localización todas empiezan igual («EXT. RAMBLA DEL RAVAL…»), así
/// que se enseña lo que las distingue, el momento y de qué va.
abstract final class PlanSceneTitles {
  /// «Noche · Ali conduce su moto», o el nombre libre si no es un
  /// encabezado.
  static String short(Scene scene) {
    if (!_isHeading(scene)) return scene.name.trim();
    final when = _sentence(scene.dayNight);
    final gist = gistOf(scene);
    return [
      if (when.isNotEmpty) when,
      if (gist.isNotEmpty) gist,
    ].join(' · ').ifEmpty(scene.locationPureName);
  }

  /// De qué va: la descripción o, si no hay, el arranque de la acción sin
  /// el encabezado ni los números de escena.
  static String gistOf(Scene scene) {
    final desc = scene.description?.trim() ?? '';
    if (desc.isNotEmpty) return desc.split('\n').first.trim();
    var text = (scene.actionText ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '';
    final heading = scene.name.trim();
    if (heading.isNotEmpty &&
        text.toUpperCase().startsWith(heading.toUpperCase())) {
      text = text.substring(heading.length).trim();
    }
    text = text.replaceFirst(RegExp(r'^([0-9]+[A-Za-z]?\s+)+'), '').trim();
    final words = text.split(' ');
    return words.length <= 8 ? text : '${words.take(8).join(' ')}…';
  }

  /// Si el nombre es el encabezado del guion (INT./EXT. y el lugar).
  static bool _isHeading(Scene scene) {
    final name = scene.name.trim().toUpperCase();
    if (name.isEmpty) return true;
    final place = scene.locationPureName.trim().toUpperCase();
    return RegExp(r'^(INT|EXT|I/E|INT\./EXT)').hasMatch(name) ||
        (place.isNotEmpty && name.contains(place));
  }

  static String _sentence(String s) {
    final t = s.trim();
    if (t.isEmpty) return '';
    return t[0].toUpperCase() + t.substring(1).toLowerCase();
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
