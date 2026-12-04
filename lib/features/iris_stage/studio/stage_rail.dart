import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import 'stage_icons.dart';

/// La barra de iconos del estudio en el iPad (UI.8): en horizontal va a la
/// izquierda; en vertical y en el iPhone, abajo. Cada icono abre su panel.
/// Todos los botones miden al menos 52 × 52.
class StageRail extends StatelessWidget {
  /// Las pestañas que se ofrecen (StageTabs), en orden.
  final List<String> tabs;

  /// Las que están abiertas ahora.
  final Set<String> open;
  final ValueChanged<String> onTap;

  /// Abajo, en fila (vertical y iPhone), en vez de a la izquierda.
  final bool horizontal;

  const StageRail({
    super.key,
    required this.tabs,
    required this.open,
    required this.onTap,
    this.horizontal = false,
  });

  static const double width = 68;
  static const double height = 76;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final buttons = [
      for (final tab in tabs)
        _RailButton(
          key: ValueKey('stage-rail-$tab'),
          tab: tab,
          on: open.contains(tab),
          wide: horizontal,
          onTap: () => onTap(tab),
        ),
    ];
    final border = BorderSide(color: palette.border);
    if (horizontal) {
      return Container(
        height: height,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: palette.background,
          border: Border(top: border),
        ),
        child: SafeArea(
          top: false,
          child: Row(children: [for (final b in buttons) Expanded(child: b)]),
        ),
      );
    }
    return Container(
      width: width,
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      decoration: BoxDecoration(
        color: palette.background,
        border: Border(right: border),
      ),
      child: Column(
        children: [
          for (final b in buttons)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: b,
            ),
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  final String tab;
  final bool on;
  final bool wide;
  final VoidCallback onTap;

  const _RailButton({
    super.key,
    required this.tab,
    required this.on,
    required this.wide,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = on ? palette.accent : palette.textSecondary;
    return Tooltip(
      message: StageIcons.titleOf(tab),
      child: Semantics(
        button: true,
        selected: on,
        label: StageIcons.titleOf(tab),
        child: Material(
          color: on ? palette.accentMuted : Colors.transparent,
          borderRadius: AppRadius.small,
          child: InkWell(
            borderRadius: AppRadius.small,
            onTap: onTap,
            child: SizedBox(
              width: wide ? null : 52,
              height: wide ? 60 : 52,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(StageIcons.forTab(tab), size: 22, color: color),
                  const SizedBox(height: 2),
                  Text(
                    wide
                        ? StageIcons.titleOf(tab)
                        : StageIcons.shortTitleOf(tab),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: color, fontSize: wide ? 11 : 10),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Un panel del estudio táctil (UI.8): con su título, el botón de fijarlo
/// (en horizontal) y el de cerrarlo. Se usa a la izquierda, flotando junto
/// al raíl, y a la derecha para Detalles.
class StagePanel extends StatelessWidget {
  final String tab;
  final Widget child;
  final VoidCallback onClose;

  /// Fijado, el panel ocupa su sitio y no tapa el lienzo. Nulo: sin botón.
  final bool? pinned;
  final VoidCallback? onPin;

  /// Lo que se ve a la derecha del título (por ejemplo, el nombre de la
  /// pieza en Detalles).
  final String? subtitle;

  /// Flota sobre el lienzo, con sombra y esquinas redondas.
  final bool floating;

  const StagePanel({
    super.key,
    required this.tab,
    required this.child,
    required this.onClose,
    this.pinned,
    this.onPin,
    this.subtitle,
    this.floating = true,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      key: ValueKey('stage-panel-$tab'),
      color: palette.surface,
      elevation: floating ? 8 : 0,
      shadowColor: Colors.black,
      shape: floating
          ? RoundedRectangleBorder(
              borderRadius: AppRadius.medium,
              side: BorderSide(color: palette.border),
            )
          : const RoundedRectangleBorder(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 52,
            padding: const EdgeInsets.only(left: AppSpacing.md),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.border)),
            ),
            child: Row(
              children: [
                Icon(StageIcons.forTab(tab), size: 18, color: palette.accent),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    StageIcons.titleOf(tab),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.titleMedium(palette),
                  ),
                ),
                if (subtitle case final s?) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      s,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(palette),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (onPin != null)
                  IconButton(
                    key: ValueKey('stage-panel-pin-$tab'),
                    tooltip: pinned == true
                        ? 'Soltar: que flote sobre la planta'
                        : 'Fijar a un lado, sin tapar la planta',
                    icon: Icon(
                      pinned == true ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 20,
                      color: pinned == true
                          ? palette.accent
                          : palette.textSecondary,
                    ),
                    onPressed: onPin,
                  ),
                IconButton(
                  key: ValueKey('stage-panel-close-$tab'),
                  tooltip: 'Cerrar',
                  icon: Icon(
                    Icons.close,
                    size: 20,
                    color: palette.textSecondary,
                  ),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// El divisor que se arrastra entre la planta y el 3D en el iPad: 24 de
/// grueso, con un asa en el centro, para el dedo.
class StageSplitHandle extends StatelessWidget {
  final Axis axis;
  final ValueChanged<double> onDrag;

  const StageSplitHandle({super.key, required this.axis, required this.onDrag});

  static const double thickness = 24;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final vertical = axis == Axis.vertical;
    return MouseRegion(
      cursor: vertical
          ? SystemMouseCursors.resizeRow
          : SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        key: const ValueKey('stage-split-handle'),
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: vertical ? null : (d) => onDrag(d.delta.dx),
        onVerticalDragUpdate: vertical ? (d) => onDrag(d.delta.dy) : null,
        child: Container(
          width: vertical ? null : thickness,
          height: vertical ? thickness : null,
          color: palette.background,
          alignment: Alignment.center,
          child: Container(
            width: vertical ? 44 : 4,
            height: vertical ? 4 : 44,
            decoration: BoxDecoration(
              color: palette.borderBright,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }
}
