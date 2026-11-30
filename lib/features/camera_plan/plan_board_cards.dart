import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'plan_data.dart';
import 'plan_target.dart';
import 'plan_thumbnail.dart';
import 'plan_workspace_screen.dart';

/// Piezas comunes de los tableros de plantas (UI.11 y UI.12): la escena,
/// la localización y todo el proyecto se ven con la misma gramática.

/// Tarjetas a lo ancho: tantas columnas como quepan, de [minWidth] o más.
class PlanCardGrid extends StatelessWidget {
  final List<Widget> cards;
  final double minWidth;

  const PlanCardGrid({super.key, required this.cards, this.minWidth = 300});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      const gap = AppSpacing.md;
      final cols = ((c.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, 6);
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        crossAxisAlignment: WrapCrossAlignment.start,
        children: [for (final card in cards) SizedBox(width: w, child: card)],
      );
    },
  );
}

/// Un dato corto con su icono (planos, sets, noche…).
class PlanStatChip extends StatelessWidget {
  final IconData? icon;
  final String text;

  const PlanStatChip({super.key, this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: palette.textSecondary),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: AppTypography.caption(
              palette,
            ).copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// El plano maestro de una localización como miniatura que se abre.
class PlanMasterPlanTile extends StatelessWidget {
  final LocationSite site;
  final PlanProjectData data;
  final VoidCallback onTap;
  final double width;
  final double height;

  const PlanMasterPlanTile({
    super.key,
    required this.site,
    required this.data,
    required this.onTap,
    this.width = 128,
    this.height = 72,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: 'Abrir el plano maestro de ${site.name}',
      child: Material(
        color: palette.background,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PlanThumbnail(
                  elements: data.environmentOf(site.id),
                  zones: data.zonesOfSite(site.id),
                  emptyIcon: Icons.map_outlined,
                ),
                Positioned(
                  left: 6,
                  bottom: 4,
                  child: Text(
                    'Plano maestro',
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: palette.textSecondary, fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// «Ver en 3D»: abre [target] directamente en IRIS Stage (UI.12).
Future<void> openPlanIn3d(
  BuildContext context, {
  required int projectId,
  required PlanTarget target,
}) => PlanWorkspaceScreen.openStage(
  context,
  projectId: projectId,
  target: target,
);

/// El botón «3D» de las tarjetas y cabeceras.
class PlanView3dButton extends StatelessWidget {
  final VoidCallback onPressed;
  final bool label;

  const PlanView3dButton({
    super.key,
    required this.onPressed,
    this.label = true,
  });

  @override
  Widget build(BuildContext context) => label
      ? OutlinedButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.view_in_ar_outlined, size: 18),
          label: const Text('Ver en 3D'),
        )
      : IconButton(
          tooltip: 'Ver en 3D',
          onPressed: onPressed,
          icon: const Icon(Icons.view_in_ar_outlined, size: 20),
        );
}
