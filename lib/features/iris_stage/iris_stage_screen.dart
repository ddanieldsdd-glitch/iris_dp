import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../camera_plan/plan_data.dart';
import '../camera_plan/rig/stage_workspace.dart';
import '../unreal_link/unreal_library_screen.dart';
import '../unreal_link/unreal_link.dart';
import '../unreal_link/unreal_render_view.dart';
import '../unreal_link/unreal_stage_card.dart';
import '../unreal_link/unreal_tutorial_screen.dart';
import 'iris_stage_files.dart';
import 'iris_stage_new_space.dart';
import 'iris_stage_sets.dart';

/// IRIS Stage (ST.0): la casa del 3D del proyecto. Arriba, el camino de
/// trabajo (espacio, luz y planos) y cómo empezar un espacio nuevo; debajo,
/// cada set con su miniatura y un botón por entorno del estudio; al final,
/// Unreal en una tarjeta. El flujo antiguo por archivos está en «Avanzado».
class IrisStageScreen extends ConsumerWidget {
  final int projectId;
  final String projectName;

  const IrisStageScreen({
    super.key,
    required this.projectId,
    required this.projectName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text('IRIS Stage', style: AppTypography.titleMedium(palette)),
        actions: [
          IconButton(
            tooltip: 'Ayuda',
            icon: const Icon(Icons.help_outline),
            onPressed: () => UnrealTutorialScreen.open(
              context,
              projectId: projectId,
              projectName: projectName,
            ),
          ),
          PopupMenuButton<String>(
            key: const ValueKey('stage-advanced'),
            tooltip: 'Avanzado',
            icon: const Icon(Icons.more_vert),
            onSelected: (_) => IrisStageFilesScreen.open(
              context,
              projectId: projectId,
              projectName: projectName,
            ),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'files',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.upload_file_outlined),
                  title: Text('Archivos para Unreal y LUKA'),
                  subtitle: Text('Exportar JSON, escala y reimportar renders'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          const StageFlow(),
          const SizedBox(height: AppSpacing.lg),
          _NewSpace(projectId: projectId),
          const SizedBox(height: AppSpacing.lg),
          Text('Tus espacios', style: AppTypography.titleMedium(palette)),
          IrisStageSets(projectId: projectId),
          const SizedBox(height: AppSpacing.xl),
          _UnrealCard(projectId: projectId, projectName: projectName),
        ],
      ),
    );
  }
}

/// El camino de trabajo en tres pasos: 1 Espacio → 2 Luz → 3 Planos.
class StageFlow extends StatelessWidget {
  const StageFlow({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget step(int n, StageWorkspace ws, String body) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: palette.accent.withValues(alpha: 0.18),
                  child: Text(
                    '$n',
                    style: AppTypography.label(
                      palette,
                    ).copyWith(color: palette.accent),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(ws.icon, color: palette.accent),
              ],
            ),
            const SizedBox(height: 8),
            Text(ws.label, style: AppTypography.titleMedium(palette)),
            const SizedBox(height: 2),
            Text(
              body,
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          ],
        ),
      ),
    );
    Widget arrow() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Icon(Icons.arrow_forward, size: 18, color: palette.textTertiary),
    );
    return LayoutBuilder(
      builder: (context, c) {
        final steps = [
          step(
            1,
            StageWorkspace.architecture,
            'Escanea, trae fotos, elige un lugar tipo o dibújalo. Modela y '
            'pon materiales, en la planta y en el 3D a la vez.',
          ),
          step(
            2,
            StageWorkspace.cameraLight,
            'Coloca cámaras y focos con la luz real, y mira plano a plano '
            'por la cámara: la planta la sigue.',
          ),
        ];
        if (c.maxWidth < 560) {
          return Column(
            children: [
              for (final s in steps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [s]),
                ),
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [steps[0], arrow(), steps[1]],
          ),
        );
      },
    );
  }
}

class _NewSpace extends ConsumerWidget {
  final int projectId;

  const _NewSpace({required this.projectId});

  @override
  Widget build(BuildContext context, WidgetRef ref) => PlanDataBuilder(
    projectId: projectId,
    builder: (context, data) {
      final palette = context.palette;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Nuevo espacio', style: AppTypography.titleMedium(palette)),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final start in NewSpaceStart.values)
                SizedBox(
                  width: 210,
                  child: Material(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      key: ValueKey('new-space-${start.name}'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => startNewSpace(
                        context,
                        db: ref.read(databaseProvider),
                        projectId: projectId,
                        sites: data.sites,
                        start: start,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Row(
                          children: [
                            Icon(start.icon, size: 28, color: palette.accent),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    start.label,
                                    style: AppTypography.bodyLarge(palette),
                                  ),
                                  Text(
                                    start.hint,
                                    style: AppTypography.caption(
                                      palette,
                                    ).copyWith(color: palette.textTertiary),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}

/// Unreal en una sola tarjeta: abrir y conectar, la biblioteca y el render
/// RTX. Cómo se prepara está en Ayuda.
class _UnrealCard extends StatelessWidget {
  final int projectId;
  final String projectName;

  const _UnrealCard({required this.projectId, required this.projectName});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Unreal Engine', style: AppTypography.titleMedium(palette)),
        const SizedBox(height: 2),
        Text(
          'Opcional: IRIS Stage vale solo. Con Unreal, el mismo set en vivo '
          'y el render RTX.',
          style: AppTypography.caption(
            palette,
          ).copyWith(color: palette.textTertiary),
        ),
        const SizedBox(height: AppSpacing.sm),
        UnrealStageCard(projectId: projectId, projectName: projectName),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.collections_outlined, size: 18),
              label: const Text('Biblioteca (Fab, Megascans)'),
              onPressed: () =>
                  UnrealLibraryScreen.open(context, projectId: projectId),
            ),
            ListenableBuilder(
              listenable: UnrealLink.instance,
              builder: (context, _) => OutlinedButton.icon(
                icon: const Icon(Icons.live_tv_outlined, size: 18),
                label: const Text('Render RTX'),
                onPressed: UnrealLink.instance.isOn
                    ? () => UnrealRenderScreen.open(context, cameras: const [])
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Cómo se prepara Unreal, paso a paso: en Ayuda (arriba).',
          style: AppTypography.caption(
            palette,
          ).copyWith(color: palette.textTertiary),
        ),
      ],
    );
  }
}
