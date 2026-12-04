import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/shot_reference_import.dart';
import '../../shared/rich_text/script_markup.dart';

/// La imagen que representa al plano (su storyboard o su referencia, la
/// que se eligió), recortada para una miniatura. `null` si no tiene ninguna
/// o el archivo ya no está: entonces se enseña su planta.
Widget? shotCoverThumbnail(Shot shot, {int cacheWidth = 320}) {
  final path = coverImageOf(shot);
  if (path == null || !File(path).existsSync()) return null;
  return Image.file(
    File(path),
    fit: BoxFit.cover,
    cacheWidth: cacheWidth,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
  );
}

/// Lo que pasa en el plano, en una línea («Lucía entra en el bar»): su
/// descripción o, si no tiene, su acción. Nulo si no tiene ninguna.
String? shotTitleOf(Shot shot) {
  for (final raw in [shot.description, shot.action]) {
    if (raw == null || raw.trim().isEmpty) continue;
    final text = scriptMarkupToPlain(
      raw,
    ).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isNotEmpty) return text;
  }
  return null;
}
