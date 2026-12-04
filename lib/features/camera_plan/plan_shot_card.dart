import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/scene_format.dart';
import '../../core/widgets/scene_meta_display.dart';
import 'camera_plan_scene_badge.dart';
import 'floor_plan_repository.dart';
import 'plan_data.dart';
import 'plan_scene_titles.dart';
import 'plan_target.dart';
import 'plan_thumbnail.dart';
import 'shot_cover.dart';
import '../../shared/rich_text/script_markup.dart';
import 'plan_start_from.dart' show createSetupAsked;

/// Tarjeta de un plano: miniatura de lo que se ve en él y la etiqueta de su
/// esquema de luz. Tocar la tarjeta lo abre; tocar la etiqueta cambia el
/// esquema sin entrar.
class PlanShotCard extends ConsumerWidget {
  final Shot shot;
  final PlanProjectData data;
  final void Function(PlanTarget target) onOpen;

  const PlanShotCard({
    super.key,
    required this.shot,
    required this.data,
    required this.onOpen,
  });

  static const double width = 156;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final scene = data.scene(shot.sceneId);
    final details = [
      if (shot.framing?.isNotEmpty == true) scriptMarkupToPlain(shot.framing),
      if (shot.lens?.isNotEmpty == true) shot.lens!,
    ].join(' · ');

    return SizedBox(
      width: width,
      child: Material(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onOpen(PlanTarget.shot(shot.id, data.shotLabel(shot))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 100,
                width: double.infinity,
                // La imagen del plano y, si no tiene, su planta.
                child:
                    shotCoverThumbnail(shot) ??
                    PlanThumbnail(
                      elements: [
                        ...data.lightOfShot(shot),
                        ...data.ownOfShot(shot),
                      ],
                      inherited: data.baseOfShot(shot),
                      focus: data.zoneOf(data.set(scene?.locationId)),
                      emptyIcon: Icons.videocam_outlined,
                    ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                child: Row(
                  children: [
                    Text(
                      'P${shot.number}',
                      style: AppTypography.label(palette),
                    ),
                    if (details.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          details,
                          style: AppTypography.caption(palette),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                child: _SetupTag(shot: shot, scene: scene, data: data),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Etiqueta con el esquema de luz del plano; abre un menú para cambiarlo.
class _SetupTag extends ConsumerWidget {
  final Shot shot;
  final Scene? scene;
  final PlanProjectData data;

  const _SetupTag({
    required this.shot,
    required this.scene,
    required this.data,
  });

  static const int _none = -1;
  static const int _create = -2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final setup = data.setup(shot.lightSetupId);
    final color = setup != null ? data.setupColor(setup) : palette.textTertiary;
    final options = scene != null
        ? data.setupsForScene(scene!)
        : <LightSetup>[];

    return PopupMenuButton<int>(
      tooltip: 'Set del plano',
      padding: EdgeInsets.zero,
      onSelected: (choice) async {
        final db = ref.read(databaseProvider);
        if (choice == _create) {
          final earlier = data
              .shotsOfScene(shot.sceneId)
              .where((s) => s.sortOrder <= shot.sortOrder && s.id != shot.id)
              .map((s) => data.setup(s.lightSetupId))
              .nonNulls;
          final created = await createSetupAsked(
            context,
            db,
            projectId: shot.projectId,
            setId: data.set(scene?.locationId)?.id,
            siteId: data.set(scene?.locationId) == null
                ? data.site(scene?.locationSiteId)?.id
                : null,
            previous: earlier.lastOrNull ?? options.lastOrNull,
          );
          if (created == null) return;
          await db.assignLightSetupToShot(shot.id, created.id);
        } else {
          await db.assignLightSetupToShot(
            shot.id,
            choice == _none ? null : choice,
          );
        }
      },
      itemBuilder: (_) => [
        for (final option in options)
          PopupMenuItem(
            value: option.id,
            child: Row(
              children: [
                _Swatch(color: data.setupColor(option)),
                const SizedBox(width: 8),
                Text(option.name),
              ],
            ),
          ),
        const PopupMenuItem(value: _create, child: Text('Set nuevo')),
        if (setup != null)
          const PopupMenuItem(value: _none, child: Text('Sin luz')),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: setup != null ? 0.18 : 0.08),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            _Swatch(color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                setup?.name ?? 'Sin luz',
                style: AppTypography.caption(palette).copyWith(
                  color: setup != null
                      ? palette.textPrimary
                      : palette.textTertiary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 16, color: palette.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color color;

  const _Swatch({required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(3),
    ),
  );
}

/// Una escena con sus planos: cabecera de guion y una tarjeta por plano.
class PlanSceneBlock extends StatelessWidget {
  final Scene scene;
  final PlanProjectData data;
  final void Function(PlanTarget target) onOpen;

  /// Enseña «Localización › Set» bajo la cabecera (vista por guion).
  final bool showLocation;

  /// Tocar la cabecera abre el tablero de la escena.
  final ValueChanged<Scene>? onScene;

  /// Una sola fila (UI.12): número, nombre corto y sus esquemas de luz.
  final bool compact;

  const PlanSceneBlock({
    super.key,
    required this.scene,
    required this.data,
    required this.onOpen,
    this.showLocation = false,
    this.onScene,
    this.compact = false,
  });

  /// La escena en una fila: se toca y abre su tablero; cada esquema, el
  /// suyo.
  Widget _compactRow(BuildContext context) {
    final palette = context.palette;
    final color = data.colors.sceneColor(scene);
    final shots = data.shotsOfScene(scene.id);
    final tiros = data.tirosOf(scene);
    final unlit = tiros
        .where((t) => t.setup == null)
        .fold<int>(0, (n, t) => n + t.shots.length);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Material(
        color: palette.surfaceElevated.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onScene == null ? null : () => onScene!(scene),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: color),
                  ),
                  child: Text(
                    scene.label,
                    style: AppTypography.caption(palette).copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        PlanSceneTitles.short(scene),
                        style: AppTypography.bodyMedium(palette),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          '${shots.length} plano${shots.length == 1 ? '' : 's'}',
                          if (unlit > 0) '$unlit sin luz',
                        ].join(' · '),
                        style: AppTypography.caption(palette).copyWith(
                          color: unlit > 0
                              ? palette.warning
                              : palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final t in tiros)
                        if (t.setup case final setup?)
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            avatar: _Swatch(color: data.setupColor(setup)),
                            label: Text('${setup.name} · ${t.shots.length}'),
                            onPressed: () => onOpen(
                              PlanTarget.lightSetup(setup.id, setup.name),
                            ),
                          ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (compact) return _compactRow(context);
    final palette = context.palette;
    final color = data.colors.sceneColor(scene);
    final location = locationFromCanonical(scene.locationCanonical);
    final shots = data.shotsOfScene(scene.id);
    final owner = data.set(scene.locationId);
    final site = data.site(scene.locationSiteId ?? owner?.siteId);
    final where = [
      site?.name ?? 'Sin localización',
      owner?.locationName ?? 'Sin set',
    ].join(' › ');

    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onScene == null ? null : () => onScene!(scene),
            child: SceneHeaderRow(
              sceneNumber: scene.label,
              sceneColor: color,
              title: scene.name.isNotEmpty
                  ? scene.name
                  : formatSceneTitle(
                      number: scene.label,
                      intExt: scene.intExt,
                      dayNight: scene.dayNight,
                      location: location,
                    ),
              subtitleWidget: SceneMetaDisplay(
                intExt: scene.intExt,
                dayNight: scene.dayNight,
                location: location,
                style: AppTypography.caption(palette),
              ),
              palette: palette,
            ),
          ),
          if (showLocation)
            Padding(
              padding: const EdgeInsets.only(left: 44, top: 2),
              child: Text(where, style: AppTypography.caption(palette)),
            ),
          const SizedBox(height: AppSpacing.sm),
          Padding(
            padding: const EdgeInsets.only(left: 44),
            child: shots.isEmpty
                ? Text(
                    'Sin planos en esta escena.',
                    style: AppTypography.bodyMedium(palette),
                  )
                : Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.md,
                    crossAxisAlignment: WrapCrossAlignment.start,
                    children: [
                      for (final tiro in data.tirosOf(scene))
                        PlanTiroCard(
                          scene: scene,
                          setup: tiro.setup,
                          shots: tiro.shots,
                          data: data,
                          onOpen: onOpen,
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Un tiro de luz: los planos de una escena que comparten esquema, en una
/// sola planta con todas sus cámaras rotuladas y los planos debajo.
class PlanTiroCard extends ConsumerWidget {
  final Scene scene;

  /// `null` para los planos que aún no tienen luz.
  final LightSetup? setup;
  final List<Shot> shots;
  final PlanProjectData data;
  final void Function(PlanTarget target) onOpen;

  const PlanTiroCard({
    super.key,
    required this.scene,
    required this.setup,
    required this.shots,
    required this.data,
    required this.onOpen,
  });

  static const double width = 250;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final setup = this.setup;
    final color = setup != null ? data.setupColor(setup) : palette.textTertiary;
    final zone = data.zoneOf(data.set(scene.locationId));
    final usedElsewhere = setup == null
        ? 0
        : data.shotsOfSetup(setup.id).length - shots.length;

    return SizedBox(
      width: width,
      child: Material(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              // La planta abre el esquema; cada plano, el suyo.
              onTap: setup == null
                  ? () => onOpen(
                      PlanTarget.shot(
                        shots.first.id,
                        data.shotLabel(shots.first),
                      ),
                    )
                  : () => onOpen(PlanTarget.lightSetup(setup.id, setup.name)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 150,
                    width: double.infinity,
                    child: PlanThumbnail(
                      elements: [
                        if (setup != null) ...data.ownOfSetup(setup),
                        for (final shot in shots)
                          ...data.ownOfShot(shot, tagged: true),
                      ],
                      inherited: shots.isEmpty
                          ? const []
                          : data.baseOfShot(shots.first),
                      focus: zone,
                      emptyIcon: Icons.videocam_outlined,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
                    child: Row(
                      children: [
                        _Swatch(color: color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            setup?.name ?? 'Sin luz',
                            style: AppTypography.label(palette),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${shots.length} plano${shots.length == 1 ? '' : 's'}',
                          style: AppTypography.caption(palette),
                        ),
                      ],
                    ),
                  ),
                  if (setup != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        [
                          lightSetupStatusLabel(setup.status),
                          if (usedElsewhere > 0)
                            'también en $usedElsewhere plano'
                                '${usedElsewhere == 1 ? '' : 's'} de otras '
                                'escenas',
                        ].join(' · '),
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.textTertiary, fontSize: 10),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final shot in shots)
                    _ShotChip(
                      shot: shot,
                      scene: scene,
                      data: data,
                      onOpen: onOpen,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Un plano dentro de su tiro: tocarlo lo abre; la flecha cambia su esquema
/// de luz sin entrar.
class _ShotChip extends ConsumerWidget {
  final Shot shot;
  final Scene scene;
  final PlanProjectData data;
  final void Function(PlanTarget target) onOpen;

  const _ShotChip({
    required this.shot,
    required this.scene,
    required this.data,
    required this.onOpen,
  });

  static const int _none = -1;
  static const int _create = -2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final details = [
      if (shot.framing?.isNotEmpty == true) scriptMarkupToPlain(shot.framing),
      if (shot.lens?.isNotEmpty == true) shot.lens!,
    ].join(' ');
    final own = data.hasLightOverrides(shot);

    return Material(
      color: palette.surfaceOverlay,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => onOpen(PlanTarget.shot(shot.id, data.shotLabel(shot))),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 5, 4, 5),
              child: Text(
                [
                  'P${shot.number}',
                  if (details.isNotEmpty) details,
                  if (own) '· luz propia',
                ].join(' '),
                style: AppTypography.caption(
                  palette,
                ).copyWith(color: palette.textPrimary),
              ),
            ),
          ),
          PopupMenuButton<int>(
            tooltip: 'Set del plano',
            padding: EdgeInsets.zero,
            onSelected: (choice) async {
              final db = ref.read(databaseProvider);
              if (choice == _create) {
                final created = await FloorPlanRepository(db).createLightSetup(
                  projectId: shot.projectId,
                  setId: data.set(scene.locationId)?.id,
                  siteId: data.set(scene.locationId) == null
                      ? data.site(scene.locationSiteId)?.id
                      : null,
                );
                await db.assignLightSetupToShot(shot.id, created.id);
              } else {
                await db.assignLightSetupToShot(
                  shot.id,
                  choice == _none ? null : choice,
                );
              }
            },
            itemBuilder: (_) => [
              for (final option in data.setupsForScene(scene))
                PopupMenuItem(
                  value: option.id,
                  child: Row(
                    children: [
                      _Swatch(color: data.setupColor(option)),
                      const SizedBox(width: 8),
                      Text(option.name),
                    ],
                  ),
                ),
              const PopupMenuItem(value: _create, child: Text('Set nuevo')),
              if (shot.lightSetupId != null)
                const PopupMenuItem(value: _none, child: Text('Sin luz')),
            ],
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 5, 4, 5),
              child: Icon(
                Icons.arrow_drop_down,
                size: 16,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
