import 'package:flutter/material.dart';

import '../../core/database/material_mark_queries.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_radius.dart';
import '../../core/theme/app_spacing.dart';
import '../onboarding/guest_step_page.dart';
import 'light_crew_data.dart';
import 'material_marks_view.dart';

/// Cómo se marca el material (B.6): una línea de ejemplo que se puede tocar y
/// no guarda nada, y lo que conviene saber.
class MaterialHowTo extends StatefulWidget {
  const MaterialHowTo({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Así se marca'),
      content: const SizedBox(
        width: 440,
        child: SingleChildScrollView(child: MaterialHowTo()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Entendido'),
        ),
      ],
    ),
  );

  @override
  State<MaterialHowTo> createState() => _MaterialHowToState();
}

class _MaterialHowToState extends State<MaterialHowTo> {
  static const _line = CrewMaterialLine(
    key: 'ejemplo',
    name: 'Tubos LED',
    detail: 'Ejemplo: pruébalo, no se guarda',
    quantity: 8,
  );

  MaterialStep _step = MaterialStep.loaded;
  final _counts = {MaterialStep.loaded: 8, MaterialStep.rigged: 6};

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.md,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surfaceElevated,
            borderRadius: AppRadius.medium,
            border: Border.all(color: palette.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final s in MaterialStep.values)
                      ChoiceChip(
                        label: Text(s.label),
                        selected: s == _step,
                        onSelected: (_) => setState(() => _step = s),
                      ),
                  ],
                ),
                MaterialLineTile(
                  line: _line,
                  count: _counts[_step] ?? 0,
                  canMark: true,
                  onCount: (n) => setState(() => _counts[_step] = n),
                ),
              ],
            ),
          ),
        ),
        const GuestStepPoint(
          Icons.touch_app_outlined,
          'Elige el paso y suma las unidades, o márcalas todas de golpe.',
        ),
        const GuestStepPoint(
          Icons.photo_camera_outlined,
          'Si algo falla, avisa con una nota y una foto.',
        ),
        const GuestStepPoint(
          Icons.wifi_off,
          'Sin cobertura se guarda aquí y se envía después.',
        ),
      ],
    );
  }
}
