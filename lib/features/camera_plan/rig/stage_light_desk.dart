import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';
import '../light_beam.dart';

/// La mesa de luces del entorno Luz (ST.3): cada foco en una fila, con su
/// color, encendido y nivel, como los canales de una mesa. Tocar el nombre
/// lo selecciona.
class StageLightDesk extends StatelessWidget {
  final List<PlanElement> elements;
  final PlanElement? selected;
  final ValueChanged<PlanElement> onSelect;

  /// Mientras se arrastra un nivel: el 3D se rehace sin guardar.
  final VoidCallback onPreview;

  /// Al soltar o al encender o apagar: se guarda.
  final ValueChanged<PlanElement>? onSave;

  /// Antes de cambiar un foco (UI.12): con «Solo este plano», la planta lo
  /// pasa a ajuste del plano.
  final ValueChanged<PlanElement>? onBeforeEdit;

  const StageLightDesk({
    super.key,
    required this.elements,
    required this.selected,
    required this.onSelect,
    required this.onPreview,
    required this.onSave,
    this.onBeforeEdit,
  });

  /// Los focos que emiten, en el orden de la planta.
  static List<PlanElement> lightsOf(List<PlanElement> elements) => [
    for (final el in elements)
      if (el.type == ElementType.light && LightBeam.of(el) != null) el,
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lights = lightsOf(elements);
    if (lights.isEmpty) {
      return Text(
        'Aún no hay focos: añádelos desde Herramientas.',
        style: AppTypography.caption(
          palette,
        ).copyWith(color: palette.textTertiary),
      );
    }
    final save = onSave;
    // Dos focos con el mismo nombre se distinguen por su número.
    final counts = <String, int>{};
    for (final el in lights) {
      counts.update(el.displayLabel, (n) => n + 1, ifAbsent: () => 1);
    }
    final seen = <String, int>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final el in lights)
          _Channel(
            key: ValueKey('desk-${identityHashCode(el)}'),
            element: el,
            label: labelFor(el, counts, seen),
            selected: identical(el, selected),
            onSelect: () => onSelect(el),
            onPreview: onPreview,
            onSave: save == null ? null : () => save(el),
            onBeforeEdit: onBeforeEdit == null ? null : () => onBeforeEdit!(el),
          ),
      ],
    );
  }

  /// El nombre en la mesa: «Practical · 2» si hay más de uno igual.
  static String labelFor(
    PlanElement el,
    Map<String, int> counts,
    Map<String, int> seen,
  ) {
    final name = el.displayLabel;
    if ((counts[name] ?? 0) < 2) return name;
    final n = seen.update(name, (v) => v + 1, ifAbsent: () => 1);
    return '$name · $n';
  }
}

class _Channel extends StatelessWidget {
  final PlanElement element;
  final String label;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onPreview;
  final VoidCallback? onSave;
  final VoidCallback? onBeforeEdit;

  const _Channel({
    super.key,
    required this.element,
    required this.label,
    required this.selected,
    required this.onSelect,
    required this.onPreview,
    required this.onSave,
    this.onBeforeEdit,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final beam = LightBeam.of(element)!;
    final on = !beam.off;
    final save = onSave;
    final dot = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: on ? beam.color : palette.divider,
        shape: BoxShape.circle,
      ),
    );
    final name = InkWell(
      onTap: onSelect,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodyMedium(palette),
              ),
            ),
            // Ajustado solo en este plano (UI.12).
            if (element.shotOverride) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: 'Ajustado solo en este plano',
                child: Icon(
                  Icons.push_pin,
                  key: const ValueKey('desk-shot-override'),
                  size: 12,
                  color: palette.accent,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    final level = SizedBox(
      width: 44,
      child: Text(
        on ? '${beam.intensity.round()} %' : 'off',
        textAlign: TextAlign.end,
        style: AppTypography.caption(palette),
      ),
    );
    final slider = SizedBox(
      height: 44,
      child: Slider(
        value: beam.intensity,
        max: 100,
        onChangeStart: save == null || !on ? null : (_) => onBeforeEdit?.call(),
        onChanged: save == null || !on
            ? null
            : (v) {
                element.props[LightBeam.intensityKey] = v.roundToDouble();
                onPreview();
              },
        onChangeEnd: save == null || !on ? null : (_) => save(),
      ),
    );
    final toggle = Switch(
      value: on,
      onChanged: save == null
          ? null
          : (v) {
              onBeforeEdit?.call();
              if (v) {
                element.props.remove(LightBeam.offKey);
              } else {
                element.props[LightBeam.offKey] = true;
              }
              save();
            },
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: selected
            ? palette.accent.withValues(alpha: 0.12)
            : palette.surfaceElevated.withValues(alpha: 0.5),
      ),
      // Un canal por fila, como en una mesa: con ancho, nombre y nivel van
      // en la misma línea; en un panel estrecho, el nivel baja debajo.
      child: LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth >= 420) {
            return Row(
              children: [
                dot,
                const SizedBox(width: 8),
                SizedBox(width: c.maxWidth * 0.32, child: name),
                Expanded(child: slider),
                level,
                toggle,
              ],
            );
          }
          return Column(
            children: [
              Row(
                children: [
                  dot,
                  const SizedBox(width: 8),
                  Expanded(child: name),
                  level,
                  toggle,
                ],
              ),
              slider,
            ],
          );
        },
      ),
    );
  }
}
