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

  const StageLightDesk({
    super.key,
    required this.elements,
    required this.selected,
    required this.onSelect,
    required this.onPreview,
    required this.onSave,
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
        'Aún no hay focos: añádelos con «Añadir» en el visor.',
        style: AppTypography.caption(
          palette,
        ).copyWith(color: palette.textTertiary),
      );
    }
    final save = onSave;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final el in lights)
          _Channel(
            key: ValueKey('desk-${identityHashCode(el)}'),
            element: el,
            selected: identical(el, selected),
            onSelect: () => onSelect(el),
            onPreview: onPreview,
            onSave: save == null ? null : () => save(el),
          ),
      ],
    );
  }
}

class _Channel extends StatelessWidget {
  final PlanElement element;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onPreview;
  final VoidCallback? onSave;

  const _Channel({
    super.key,
    required this.element,
    required this.selected,
    required this.onSelect,
    required this.onPreview,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final beam = LightBeam.of(element)!;
    final on = !beam.off;
    final save = onSave;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(8, 4, 0, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: selected
            ? palette.accent.withValues(alpha: 0.12)
            : palette.surfaceElevated.withValues(alpha: 0.5),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: on ? beam.color : palette.divider,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  onTap: onSelect,
                  child: Text(
                    element.displayLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyMedium(palette),
                  ),
                ),
              ),
              Text(
                on ? '${beam.intensity.round()} %' : 'apagado',
                style: AppTypography.caption(palette),
              ),
              Switch(
                value: on,
                onChanged: save == null
                    ? null
                    : (v) {
                        if (v) {
                          element.props.remove(LightBeam.offKey);
                        } else {
                          element.props[LightBeam.offKey] = true;
                        }
                        save();
                      },
              ),
            ],
          ),
          SizedBox(
            height: 28,
            child: Slider(
              value: beam.intensity,
              max: 100,
              onChanged: save == null || !on
                  ? null
                  : (v) {
                      element.props[LightBeam.intensityKey] = v.roundToDouble();
                      onPreview();
                    },
              onChangeEnd: save == null || !on ? null : (_) => save(),
            ),
          ),
        ],
      ),
    );
  }
}
