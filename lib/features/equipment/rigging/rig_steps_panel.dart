import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../material/material_models.dart';
import 'rig_plan.dart';
import 'rig_view.dart';

/// El paso en el que se está, con sus mandos, y la lista de todos.
class RigStepsPanel extends StatelessWidget {
  final RigPlan plan;
  final RigPlayhead playhead;
  final ValueChanged<int> onStep;
  final ValueChanged<bool> onPlay;

  const RigStepsPanel({
    super.key,
    required this.plan,
    required this.playhead,
    required this.onStep,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (plan.steps.isEmpty) {
      return const Center(child: Text('Este montaje no tiene pasos.'));
    }
    final i = playhead.step.clamp(0, plan.steps.length - 1);
    final step = plan.steps[i];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(
          value: (i + playhead.t) / plan.steps.length,
          minHeight: 3,
          backgroundColor: palette.divider,
          color: palette.accent,
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Paso anterior',
              iconSize: 32,
              onPressed: i == 0 ? null : () => onStep(i - 1),
              icon: const Icon(Icons.skip_previous),
            ),
            IconButton(
              tooltip: playhead.playing ? 'Pausa' : 'Reproducir',
              iconSize: 48,
              color: palette.accent,
              onPressed: () => onPlay(!playhead.playing),
              icon: Icon(
                playhead.playing
                    ? Icons.pause_circle_filled
                    : Icons.play_circle_fill,
              ),
            ),
            IconButton(
              tooltip: 'Paso siguiente',
              iconSize: 32,
              onPressed: i == plan.steps.length - 1
                  ? null
                  : () => onStep(i + 1),
              icon: const Icon(Icons.skip_next),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.lg,
            ),
            children: [
              Text(
                'Paso ${i + 1} de ${plan.steps.length}',
                style: AppTypography.caption(palette),
              ),
              Text(
                plan.titleOf(step),
                style: AppTypography.titleLarge(palette),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(plan.textOf(step), style: AppTypography.bodyLarge(palette)),
              if (plan.checkOf(step) case final check?) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.fact_check_outlined, color: palette.warning),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        check,
                        style: AppTypography.bodyMedium(palette),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Divider(height: 1, color: palette.divider),
              for (final (n, s) in plan.steps.indexed)
                ListTile(
                  key: Key('rig-step-$n'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  selected: n == i,
                  selectedColor: palette.accent,
                  leading: n < i
                      ? Icon(Icons.check, size: 18, color: palette.success)
                      : SizedBox(
                          width: 18,
                          child: Text('${n + 1}', textAlign: TextAlign.center),
                        ),
                  title: Text(plan.titleOf(s)),
                  onTap: () => onStep(n),
                ),
              Divider(height: 1, color: palette.divider),
              const SizedBox(height: AppSpacing.sm),
              Text(_load(), style: AppTypography.caption(palette)),
            ],
          ),
        ),
      ],
    );
  }

  String _load() {
    final kg = plan.knownKg;
    if (kg == null) {
      return plan.fixture.ref == null
          ? 'Elige el foco en Ajustar para ver pesos y consumo.'
          : '${plan.fixture.name}: sin peso en el catálogo.';
    }
    return '${plan.sizeM == 6 ? 'Focos, big ben y palio' : 'Focos y big ben'}: '
        '${formatNumber(kg.roundToDouble())} kg. Falta sumar truss, telas, '
        'cable y motores para saber la carga.';
  }
}
