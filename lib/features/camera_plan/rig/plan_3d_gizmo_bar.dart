import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../iris_stage/studio/stage_icons.dart';

/// El imán del visor: metros al mover, grados al girar y veces al escalar
/// (0, sin imán).
typedef Plan3dSnap = ({double move, double rotate, double scale});

/// La barra del visor (UI.4 y UI.5), como la de Unreal: el modo del gizmo
/// (Q elegir, W mover, E girar, R escalar) y los valores del imán.
class Plan3dGizmoBar extends StatelessWidget {
  final String mode;
  final ValueChanged<String> onMode;

  /// Sin imán (la planta usa su rejilla), no se enseña.
  final Plan3dSnap? snap;
  final void Function({double? move, double? rotate, double? scale})? onSnap;

  const Plan3dGizmoBar({
    super.key,
    required this.mode,
    required this.onMode,
    this.snap,
    this.onSnap,
  });

  static const modes = <(String, IconData, String)>[
    (
      'all',
      Icons.pan_tool_alt_outlined,
      'Libre: arrastra, gira con el aro y sube con la flecha',
    ),
    ('select', StageIcons.select, 'Seleccionar, sin mover (Q)'),
    ('move', StageIcons.move, 'Mover por ejes (W)'),
    ('rotate', StageIcons.rotate, 'Girar (E)'),
    ('scale', StageIcons.scale, 'Medidas y escala (R)'),
  ];

  static const moveSteps = [0.0, 0.01, 0.05, 0.1, 0.5];
  static const rotateSteps = [0.0, 5.0, 15.0, 45.0];
  static const scaleSteps = [0.0, 0.1, 0.25];

  static String moveLabel(double m) =>
      m == 0 ? 'sin imán' : '${(m * 100).round()} cm';
  static String rotateLabel(double d) => d == 0 ? 'sin imán' : '${d.round()}°';
  static String scaleLabel(double k) =>
      k == 0 ? 'sin imán' : '×${k.toStringAsFixed(2).replaceAll('.', ',')}';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget snapMenu(
      String keyName,
      IconData icon,
      String tip,
      double value,
      List<double> steps,
      String Function(double) label,
      void Function(double) pick,
    ) => PopupMenuButton<double>(
      key: ValueKey('snap-$keyName'),
      tooltip: tip,
      onSelected: pick,
      itemBuilder: (_) => [
        for (final s in steps)
          CheckedPopupMenuItem(
            value: s,
            checked: s == value,
            child: Text(label(s)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: value > 0 ? palette.accent : palette.textTertiary,
            ),
            const SizedBox(width: 3),
            Text(
              value == 0 ? '—' : label(value),
              style: AppTypography.caption(palette).copyWith(
                color: value > 0 ? palette.textPrimary : palette.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );

    return Material(
      color: palette.surfaceElevated.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(10),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, icon, tip) in modes)
              IconButton(
                key: ValueKey('gizmo-$id'),
                tooltip: tip,
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                isSelected: mode == id,
                style: IconButton.styleFrom(
                  backgroundColor: mode == id
                      ? palette.accent.withValues(alpha: 0.18)
                      : null,
                ),
                icon: Icon(
                  icon,
                  color: mode == id ? palette.accent : palette.textSecondary,
                ),
                onPressed: () => onMode(id),
              ),
            if ((snap, onSnap) case (final snap?, final onSnap?)) ...[
              Container(
                width: 1,
                height: 22,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: palette.border,
              ),
              snapMenu(
                'move',
                Icons.grid_4x4,
                'Imán al mover',
                snap.move,
                moveSteps,
                moveLabel,
                (v) => onSnap(move: v),
              ),
              snapMenu(
                'rotate',
                Icons.rotate_90_degrees_ccw_outlined,
                'Imán al girar',
                snap.rotate,
                rotateSteps,
                rotateLabel,
                (v) => onSnap(rotate: v),
              ),
              snapMenu(
                'scale',
                Icons.photo_size_select_small,
                'Imán al escalar',
                snap.scale,
                scaleSteps,
                scaleLabel,
                (v) => onSnap(scale: v),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
