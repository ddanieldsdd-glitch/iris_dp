import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../camera_plan/arch/arch_recipe.dart';
import '../camera_plan/arch/recipe_controls.dart';
import '../camera_plan/floor_plan_repository.dart';
import '../camera_plan/plan_target.dart';
import '../camera_plan/plan_workspace_screen.dart';
import '../camera_plan/rig/stage_workspace.dart';

/// Por dónde empieza un espacio nuevo en IRIS Stage (ST.0).
enum NewSpaceStart {
  scan(
    'Escanear',
    Icons.view_in_ar,
    'Con el iPhone, recorriendo el sitio',
  ),
  photos(
    'Desde fotos o vídeo',
    Icons.photo_library_outlined,
    'Fotos o vídeo de la localización, con RealityScan en el PC',
  ),
  recipe(
    'Lugar tipo',
    Icons.location_city_outlined,
    'Vagón, calle, estación, casa, puente… listo para retocar',
  ),
  draw(
    'Dibujar',
    Icons.draw_outlined,
    'Muros y piezas a mano en la planta',
  );

  final String label;
  final IconData icon;
  final String hint;

  const NewSpaceStart(this.label, this.icon, this.hint);
}

/// Crea el set de un espacio nuevo y lo abre: el lugar tipo y los escaneos,
/// en el entorno Espacio del estudio; dibujar, en la planta.
Future<void> startNewSpace(
  BuildContext context, {
  required AppDatabase db,
  required int projectId,
  required List<LocationSite> sites,
  required NewSpaceStart start,
}) async {
  RecipeKind? recipe;
  if (start == NewSpaceStart.recipe) {
    recipe = await showRecipePicker(context);
    if (recipe == null || !context.mounted) return;
  }
  final asked = await _askName(
    context,
    sites: sites,
    name: recipe?.label ?? 'Set nuevo',
  );
  if (asked == null || !context.mounted) return;
  final set = await FloorPlanRepository(db).createSet(
    projectId: projectId,
    name: asked.name,
    siteId: asked.siteId,
    recipe: recipe,
  );
  if (!context.mounted) return;
  final target = PlanTarget.set(set.id, set.locationName);
  if (start == NewSpaceStart.draw) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PlanWorkspaceScreen(projectId: projectId, initial: target),
      ),
    );
    return;
  }
  await PlanWorkspaceScreen.openStage(
    context,
    projectId: projectId,
    target: target,
    workspace: StageWorkspace.architecture,
  );
}

Future<({String name, int? siteId})?> _askName(
  BuildContext context, {
  required List<LocationSite> sites,
  required String name,
}) {
  final palette = context.palette;
  final controller = TextEditingController(text: name);
  int? siteId = sites.length == 1 ? sites.first.id : null;
  return showDialog<({String name, int? siteId})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, again) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text('Espacio nuevo', style: AppTypography.titleMedium(palette)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('new-space-name'),
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Nombre del set'),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<int?>(
              key: const ValueKey('new-space-site'),
              initialValue: siteId,
              decoration: const InputDecoration(labelText: 'Localización'),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('Sin localización'),
                ),
                for (final s in sites)
                  DropdownMenuItem(value: s.id, child: Text(s.name)),
              ],
              onChanged: (v) => again(() => siteId = v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('new-space-create'),
            onPressed: () {
              final text = controller.text.trim();
              Navigator.pop(ctx, (
                name: text.isEmpty ? name : text,
                siteId: siteId,
              ));
            },
            child: const Text('Crear'),
          ),
        ],
      ),
    ),
  );
}
