import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../camera_plan/camera_plan_constants.dart';
import '../camera_plan/plan_data.dart';
import '../camera_plan/plan_set_summary.dart';
import '../camera_plan/plan_target.dart';
import '../camera_plan/plan_thumbnail.dart';
import '../camera_plan/plan_workspace_screen.dart';
import '../camera_plan/rig/stage_workspace.dart';
import 'studio/stage_layouts.dart';

/// Un espacio de IRIS Stage: un set con sus esquemas de luz, o un esquema
/// suelto (sin set).
class StageSpace {
  final LocationBasePlan? set;
  final List<LightSetup> setups;

  const StageSpace(this.set, this.setups);

  String get name => set?.locationName ?? setups.first.name;
}

/// Los espacios del proyecto en IRIS Stage (ST.0): una tarjeta por set con
/// su planta en miniatura, lo que tiene (piezas, luces, planos) y un botón
/// por entorno del estudio: Espacio, Luz y Planos.
class IrisStageSets extends StatelessWidget {
  final int projectId;

  const IrisStageSets({super.key, required this.projectId});

  /// Los espacios por localización, en el orden de rodaje; al final, los
  /// sets sin localización y los esquemas sueltos.
  static List<(String, List<StageSpace>)> spaces(PlanProjectData data) {
    final out = <(String, List<StageSpace>)>[];
    for (final site in data.sites) {
      final list = [
        for (final set in data.setsOfSite(site.id))
          StageSpace(set, data.setupsOfSet(set.id)),
      ];
      if (list.isNotEmpty) out.add((site.name, list));
    }
    final loose = [
      for (final set in data.orphanSets)
        StageSpace(set, data.setupsOfSet(set.id)),
      for (final setup in data.freeSetups) StageSpace(null, [setup]),
    ];
    if (loose.isNotEmpty) out.add(('Sin localización', loose));
    return out;
  }

  @override
  Widget build(BuildContext context) => PlanDataBuilder(
    projectId: projectId,
    builder: (context, data) {
      final palette = context.palette;
      final groups = IrisStageSets.spaces(data);
      if (groups.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
          child: Text(
            'Aún no hay espacios: empieza uno arriba, escaneando, desde '
            'fotos, con un lugar tipo o dibujándolo.',
            style: AppTypography.bodyMedium(
              palette,
            ).copyWith(color: palette.textTertiary),
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (site, list) in groups) ...[
            Padding(
              padding: const EdgeInsets.only(
                top: AppSpacing.md,
                bottom: AppSpacing.sm,
              ),
              child: Text(
                site.toUpperCase(),
                style: AppTypography.label(palette),
              ),
            ),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.md,
              children: [
                for (final space in list)
                  _SpaceCard(projectId: projectId, data: data, space: space),
              ],
            ),
          ],
        ],
      );
    },
  );
}

class _SpaceCard extends StatelessWidget {
  final int projectId;
  final PlanProjectData data;
  final StageSpace space;

  const _SpaceCard({
    required this.projectId,
    required this.data,
    required this.space,
  });

  Future<void> _open(
    BuildContext context,
    PlanTarget target,
    StageWorkspace ws,
  ) => PlanWorkspaceScreen.openStage(
    context,
    projectId: projectId,
    target: target,
    workspace: ws,
  );

  /// El esquema de luz con el que abrir Luz o Planos: el único, o el que se
  /// elija si hay varios.
  Future<LightSetup?> _pickSetup(
    BuildContext context,
    List<LightSetup> setups,
  ) async {
    if (setups.isEmpty) return null;
    if (setups.length == 1) return setups.first;
    return showDialog<LightSetup>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('¿Qué esquema de luz?'),
        children: [
          for (final s in setups)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Text(
                '${s.name} · ${data.shotsOfSetup(s.id).length} planos',
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final set = space.set;
    final setups = space.setups;
    final structure = set == null ? const [] : data.ownOfSet(set);
    final pieces = structure
        .where(
          (e) =>
              e.type != ElementType.light &&
              e.type != ElementType.camera &&
              e.type != ElementType.actor,
        )
        .length;
    var lights = 0, shots = 0, unshot = 0;
    for (final s in setups) {
      final summary = SetSummary.of(data, s);
      lights += summary.lights;
      shots += summary.shots;
      unshot += summary.shotsWithoutCamera;
    }
    final color = set == null ? palette.accent : data.colors.setColor(set);
    final withShots = [
      for (final s in setups)
        if (data.shotsOfSetup(s.id).isNotEmpty) s,
    ];
    Widget stat(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: palette.textSecondary),
        const SizedBox(width: 3),
        Text(text, style: AppTypography.caption(palette)),
      ],
    );
    final spaceTarget = set != null
        ? PlanTarget.set(set.id, set.locationName)
        : PlanTarget.lightSetup(setups.first.id, setups.first.name);
    Future<void> openLight() async {
      final s = await _pickSetup(
        context,
        withShots.isNotEmpty ? withShots : setups,
      );
      if (s == null || !context.mounted) return;
      await _open(
        context,
        PlanTarget.lightSetup(s.id, s.name),
        StageWorkspace.cameraLight,
      );
    }

    return Container(
      key: ValueKey('stage-space-${set?.id ?? 'l${setups.first.id}'}'),
      width: 300,
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            // Abre en el último modo usado (UI.8).
            onTap: () =>
                StageLayouts.lastMode() == StageWorkspace.cameraLight &&
                    setups.isNotEmpty
                ? openLight()
                : _open(context, spaceTarget, StageWorkspace.architecture),
            child: Stack(
              children: [
                SizedBox(
                  height: 140,
                  child: PlanThumbnail(
                    elements: [
                      ...structure,
                      if (setups.isNotEmpty) ...data.ownOfSetup(setups.first),
                    ],
                    emptyIcon: Icons.view_in_ar,
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: Container(width: 4, color: color),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  space.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.titleMedium(palette),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    if (set != null)
                      stat(
                        Icons.architecture_outlined,
                        pieces == 0 ? 'sin espacio' : '$pieces piezas',
                      ),
                    stat(
                      Icons.lightbulb_outline,
                      lights == 1 ? '1 luz' : '$lights luces',
                    ),
                    stat(
                      Icons.videocam_outlined,
                      unshot > 0
                          ? '$shots planos ($unshot sin cámara)'
                          : '$shots planos',
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
            child: Row(
              children: [
                for (final ws in StageWorkspace.values)
                  Expanded(
                    child: TextButton.icon(
                      key: ValueKey(
                        'stage-open-${ws.name}-'
                        '${set?.id ?? 'l${setups.first.id}'}',
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: Icon(ws.icon, size: 16),
                      label: Text(ws.label),
                      onPressed: switch (ws) {
                        StageWorkspace.architecture => () => _open(
                          context,
                          spaceTarget,
                          ws,
                        ),
                        StageWorkspace.cameraLight when setups.isNotEmpty =>
                          openLight,
                        _ => null,
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
