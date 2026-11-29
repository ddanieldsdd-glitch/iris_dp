import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../camera_plan_element_model.dart';
import 'plan_dimensions.dart';
import 'plan_transform.dart';

/// «Transformar», como el panel de detalles de Unreal: posición, giro,
/// alturas, escala y medidas con números y pasos finos. Arrastrar el nombre
/// de una fila a los lados cambia su valor. Cada cambio se guarda al
/// momento.
class PlanTransformFields extends StatefulWidget {
  final PlanElement element;
  final List<PlanElement> elements;
  final double metersPerUnit;

  /// Guarda el elemento y repinta.
  final VoidCallback onUpdate;

  /// Si se enseña el texto de ayuda del 3D.
  final bool hint3d;

  const PlanTransformFields({
    super.key,
    required this.element,
    required this.elements,
    required this.metersPerUnit,
    required this.onUpdate,
    this.hint3d = true,
  });

  @override
  State<PlanTransformFields> createState() => _PlanTransformFieldsState();
}

class _PlanTransformFieldsState extends State<PlanTransformFields> {
  /// El candado de proporción de las medidas, como el de Unreal.
  bool _keepRatio = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final el = widget.element;
    final elements = widget.elements;
    final mpu = widget.metersPerUnit;
    final at = PlanTransform.xyM(el, mpu);
    final dims = PlanDimensions.of(el, mpu);
    void apply(void Function() change) {
      change();
      widget.onUpdate();
    }

    Widget heading(String text, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: AppTypography.caption(
                palette,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          ?trailing,
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading('Transformar'),
          _NumberRow(
            key: ValueKey('x$el${at.x}'),
            label: 'X',
            unit: 'm',
            value: at.x,
            step: 0.1,
            onSet: (v) =>
                apply(() => PlanTransform.setXY(el, v, at.y, elements, mpu)),
          ),
          _NumberRow(
            key: ValueKey('y$el${at.y}'),
            label: 'Y',
            unit: 'm',
            value: at.y,
            step: 0.1,
            onSet: (v) =>
                apply(() => PlanTransform.setXY(el, at.x, v, elements, mpu)),
          ),
          if (PlanTransform.canRotate(el))
            _NumberRow(
              key: ValueKey('r$el${el.rotation}'),
              label: 'Giro',
              unit: '°',
              value: PlanTransform.rotationDeg(el),
              step: 15,
              decimals: 1,
              onSet: (v) => apply(() => PlanTransform.setRotation(el, v)),
            ),
          if (PlanTransform.hasHeight(el))
            _NumberRow(
              key: ValueKey('h$el${PlanTransform.heightM(el)}'),
              label: 'Altura',
              unit: 'm',
              value: PlanTransform.heightM(el),
              step: 0.1,
              min: 0,
              onSet: (v) => apply(() => PlanTransform.setHeight(el, v)),
            ),
          _NumberRow(
            key: ValueKey('z$el${PlanTransform.levelM(el)}'),
            label: 'Cota',
            unit: 'm',
            value: PlanTransform.levelM(el),
            step: 0.1,
            onSet: (v) => apply(() => PlanTransform.setLevel(el, v)),
          ),
          if (dims.isNotEmpty) ...[
            heading(
              'Medidas',
              trailing: IconButton(
                key: const ValueKey('dims-keep-ratio'),
                tooltip: _keepRatio
                    ? 'Proporción fija: cambiar una medida cambia todas'
                    : 'Proporción libre: cada medida por su lado',
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                icon: Icon(
                  _keepRatio ? Icons.link : Icons.link_off,
                  color: _keepRatio ? palette.accent : palette.textTertiary,
                ),
                onPressed: () => setState(() => _keepRatio = !_keepRatio),
              ),
            ),
            // Escala: un multiplicador de una vez, que vuelve a × 1.
            _NumberRow(
              key: ValueKey('s$el${dims.map((d) => d.value).join()}'),
              label: 'Escala',
              unit: '×',
              value: 1,
              step: 0.1,
              min: 0.05,
              onSet: (k) => apply(() => PlanDimensions.scale(el, k, k, k, mpu)),
            ),
            for (final d in dims)
              _NumberRow(
                key: ValueKey('dim${d.id}$el${d.value}'),
                label: d.label,
                unit: 'm',
                value: d.value,
                step: d.id == PlanDimensions.thickness ? 0.01 : 0.05,
                min: d.min,
                onSet: (v) => apply(() {
                  if (_keepRatio) {
                    final k = PlanDimensions.ratioFor(el, d.id, v, mpu);
                    PlanDimensions.scale(el, k, k, k, mpu);
                  } else {
                    PlanDimensions.set(el, d.id, v, mpu);
                  }
                }),
              ),
          ],
          if (widget.hint3d)
            Text(
              'En el 3D: arrastra para moverlo, el aro azul lo gira y la '
              'flecha verde lo sube o lo baja.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
        ],
      ),
    );
  }
}

/// Una fila «X  [−] 3,25 m [+]». Admite coma o punto.
class _NumberRow extends StatefulWidget {
  final String label;
  final String unit;
  final double value;
  final double step;
  final int decimals;
  final double? min;
  final ValueChanged<double> onSet;

  const _NumberRow({
    super.key,
    required this.label,
    required this.unit,
    required this.value,
    required this.step,
    required this.onSet,
    this.decimals = 2,
    this.min,
  });

  @override
  State<_NumberRow> createState() => _NumberRowState();
}

class _NumberRowState extends State<_NumberRow> {
  late final TextEditingController _text = TextEditingController(
    text: _format(widget.value),
  );

  /// Lo arrastrado sobre el nombre, en píxeles.
  double _scrub = 0;

  double get _scrubbed {
    final v = widget.value + (_scrub / 12).round() * widget.step / 2;
    final min = widget.min;
    return min == null ? v : math.max(min, v);
  }

  String _format(double v) =>
      v.toStringAsFixed(widget.decimals).replaceAll('.', ',');

  /// Ya se mandó este valor: perder el foco después no lo manda otra vez.
  bool _sent = false;

  void _set(double v) {
    final min = widget.min;
    _sent = true;
    widget.onSet(min == null || v >= min ? v : min);
  }

  @override
  void didUpdateWidget(covariant _NumberRow old) {
    super.didUpdateWidget(old);
    _sent = false;
    if (old.value != widget.value) _text.text = _format(widget.value);
  }

  void _commit() {
    if (_sent) return;
    final v = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    if (v == null || (v - widget.value).abs() < 1e-9) {
      _text.text = _format(widget.value);
      return;
    }
    _set(v);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget nudge(IconData icon, double by, String tip) => IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      iconSize: 16,
      icon: Icon(icon),
      onPressed: () => _set(widget.value + by),
    );
    return Row(
      children: [
        // Arrastrar el nombre a los lados cambia el valor (un paso cada
        // 12 px), y se guarda al soltar.
        MouseRegion(
          cursor: SystemMouseCursors.resizeLeftRight,
          child: GestureDetector(
            key: ValueKey('scrub-${widget.label}'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) => _scrub = 0,
            onHorizontalDragUpdate: (d) {
              _scrub += d.delta.dx;
              _text.text = _format(_scrubbed);
            },
            onHorizontalDragEnd: (_) {
              final v = _scrubbed;
              _scrub = 0;
              if ((v - widget.value).abs() > 1e-9) _set(v);
            },
            child: SizedBox(
              width: 48,
              child: Text(
                widget.label,
                style: AppTypography.caption(palette),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        nudge(Icons.remove, -widget.step, 'Menos'),
        Expanded(
          child: Focus(
            onFocusChange: (has) {
              if (!has) _commit();
            },
            child: TextField(
              controller: _text,
              textAlign: TextAlign.right,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[-0-9.,]')),
              ],
              decoration: InputDecoration(
                isDense: true,
                suffixText: widget.unit,
              ),
              onSubmitted: (_) => _commit(),
            ),
          ),
        ),
        nudge(Icons.add, widget.step, 'Más'),
      ],
    );
  }
}
