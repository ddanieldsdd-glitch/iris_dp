import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../camera_plan/plan_gear_list.dart';
import '../material/material_models.dart';
import '../material/material_picker.dart';
import 'rig_plan.dart';

/// Medidas, focos y pasos de un montaje. Cada cambio sale por [onChanged] y
/// se ve en el 3D al momento.
class RigAdjustPanel extends StatefulWidget {
  final RigPlan plan;
  final List<MaterialLight> catalog;
  final List<MaterialLine> lines;
  final ValueChanged<RigPlan> onChanged;

  const RigAdjustPanel({
    super.key,
    required this.plan,
    required this.catalog,
    required this.lines,
    required this.onChanged,
  });

  @override
  State<RigAdjustPanel> createState() => _RigAdjustPanelState();
}

class _RigAdjustPanelState extends State<RigAdjustPanel> {
  late RigPlan _plan = widget.plan;
  late final _cloth = TextEditingController(text: _plan.cloth);

  @override
  void dispose() {
    _cloth.dispose();
    super.dispose();
  }

  void _set(RigPlan plan) {
    setState(() => _plan = plan);
    widget.onChanged(plan);
  }

  Future<void> _pickFixture() async {
    final listed = [
      for (final l in widget.lines)
        if (l.light case final light? when l.item.kind != 'modifiers') light,
    ];
    final picked = await showDialog<Object>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('¿Qué foco se cuelga?'),
        children: [
          for (final light in listed)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, light),
              child: Text(light.name),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'catalog'),
            child: Text(
              'Buscar en el catálogo…',
              style: TextStyle(color: ctx.palette.accent),
            ),
          ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    var light = picked is MaterialLight ? picked : null;
    if (light == null) {
      final choice = await showMaterialPicker(
        context,
        entries: [
          for (final e in allMaterialEntries(widget.catalog))
            if (e.light != null) e,
        ],
        block: MaterialBlock.lights,
        title: 'Foco del montaje',
      );
      light = choice?.entry?.light;
    }
    if (mounted && light != null) {
      _set(_plan.copyWith(fixture: RigFixture.of(light)));
    }
  }

  Future<void> _editStep(int i) async {
    final step = _plan.steps[i];
    final title = TextEditingController(text: _plan.titleOf(step));
    final text = TextEditingController(text: _plan.textOf(step));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Paso ${i + 1}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                decoration: const InputDecoration(labelText: 'Título'),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const Key('rig-step-text'),
                controller: text,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(labelText: 'Explicación'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    final newTitle = title.text.trim(), newText = text.text.trim();
    if (ok != true || !mounted) return;
    // Lo que no se ha tocado sigue escribiéndose solo.
    final auto = RigStep(step.kind);
    _set(
      _plan.copyWith(
        steps: [..._plan.steps]
          ..[i] = RigStep(
            step.kind,
            title: newTitle.isEmpty || newTitle == _plan.titleOf(auto)
                ? null
                : newTitle,
            text: newText.isEmpty || newText == _plan.textOf(auto)
                ? null
                : newText,
          ),
      ),
    );
  }

  Future<void> _addStep() async {
    final missing = [
      for (final s in RigPlan.topLightSteps)
        if (!_plan.steps.any((o) => o.kind == s.kind)) s,
      const RigStep(RigStepKind.note),
    ];
    final step = await showDialog<RigStep>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Añadir un paso'),
        children: [
          for (final s in missing)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Text(
                s.kind == RigStepKind.note
                    ? 'Uno propio, solo con texto'
                    : _plan.titleOf(s),
              ),
            ),
        ],
      ),
    );
    if (step == null || !mounted) return;
    _set(_plan.copyWith(steps: [..._plan.steps, step]));
    if (step.kind == RigStepKind.note) await _editStep(_plan.steps.length - 1);
  }

  Widget _number(
    String label,
    String value, {
    required VoidCallback? onLess,
    required VoidCallback? onMore,
  }) => Row(
    children: [
      Expanded(
        child: Text(label, style: AppTypography.bodyMedium(context.palette)),
      ),
      IconButton(
        tooltip: '$label: menos',
        onPressed: onLess,
        icon: const Icon(Icons.remove),
      ),
      SizedBox(
        width: 64,
        child: Text(
          value,
          textAlign: TextAlign.center,
          style: AppTypography.titleMedium(context.palette),
        ),
      ),
      IconButton(
        tooltip: '$label: más',
        onPressed: onMore,
        icon: const Icon(Icons.add),
      ),
    ],
  );

  /// Una medida entre [min] y [max], de [step] en [step].
  Widget _measure(
    String label,
    double value,
    RigPlan Function(double) change, {
    required double min,
    required double max,
    double step = 0.5,
    String unit = 'm',
  }) {
    double to(double v) => ((v.clamp(min, max)) * 100).roundToDouble() / 100;
    return _number(
      label,
      '${formatNumber(value)} $unit',
      onLess: value <= min ? null : () => _set(change(to(value - step))),
      onMore: value >= max ? null : () => _set(change(to(value + step))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final p = _plan;
    return ReorderableListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      buildDefaultDragHandles: false,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p.fixture.name),
            subtitle: Text(
              [
                if (p.fixture.weightKg != null)
                  '${formatNumber(p.fixture.weightKg!)} kg',
                if (p.fixture.drawW != null) formatWatts(p.fixture.drawW!),
                'Foco que se cuelga',
              ].join(' · '),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _pickFixture,
          ),
          _number(
            'Focos',
            '${p.count}',
            onLess: p.count <= 1
                ? null
                : () => _set(p.copyWith(count: p.count - 1)),
            onMore: p.count >= 40
                ? null
                : () => _set(p.copyWith(count: p.count + 1)),
          ),
          _measure(
            'Lado',
            p.sizeM,
            (v) => p.copyWith(sizeM: v),
            min: 2,
            max: 12,
          ),
          _measure(
            'Altura para las telas',
            p.liftM,
            (v) => p.copyWith(liftM: v),
            min: RigPlan.minLiftM,
            max: RigPlan.maxLiftM,
            step: 0.1,
          ),
          _measure(
            'Altura final',
            p.highM,
            (v) => p.copyWith(highM: v),
            min: RigPlan.maxLiftM,
            max: RigPlan.maxHighM,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _cloth,
            decoration: const InputDecoration(labelText: 'Tela'),
            onChanged: (v) {
              if (v.trim().isNotEmpty) _set(_plan.copyWith(cloth: v.trim()));
            },
          ),
          if (p.setupUid != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text('Sitio en el set', style: AppTypography.label(palette)),
            _measure(
              'A la derecha',
              p.atX,
              (v) => p.copyWith(atX: v),
              min: -50,
              max: 50,
            ),
            _measure(
              'Hacia el fondo',
              p.atY,
              (v) => p.copyWith(atY: v),
              min: -50,
              max: 50,
            ),
            _measure(
              'Giro',
              p.rotDeg,
              (v) => p.copyWith(rotDeg: v),
              min: -180,
              max: 180,
              step: 15,
              unit: '°',
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text('Pasos', style: AppTypography.label(palette)),
        ],
      ),
      footer: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _addStep,
          icon: const Icon(Icons.add),
          label: const Text('Añadir un paso'),
        ),
      ),
      onReorderItem: (from, to) {
        final steps = [...p.steps];
        final moved = steps.removeAt(from);
        steps.insert(to, moved);
        _set(p.copyWith(steps: steps));
      },
      children: [
        for (final (i, s) in p.steps.indexed)
          ListTile(
            key: ValueKey((s.kind, i)),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: ReorderableDragStartListener(
              index: i,
              child: const Icon(Icons.drag_handle),
            ),
            title: Text('${i + 1}. ${p.titleOf(s)}'),
            onTap: () => _editStep(i),
            trailing: IconButton(
              tooltip: 'Quitar el paso',
              icon: const Icon(Icons.close, size: 18),
              onPressed: p.steps.length == 1
                  ? null
                  : () => _set(p.copyWith(steps: [...p.steps]..removeAt(i))),
            ),
          ),
      ],
    );
  }
}
