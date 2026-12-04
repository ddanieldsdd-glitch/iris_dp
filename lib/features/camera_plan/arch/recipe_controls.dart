import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../camera_plan_element_model.dart';
import '../plan_segment.dart' show defaultMetersPerUnit;
import '../plan_thumbnail.dart';
import 'arch_recipe.dart';

/// Elegir un lugar tipo (AM.8): una hoja con la miniatura de cada lugar,
/// por grupos (UI.8). Un toque lo pone en la planta.
Future<RecipeKind?> showRecipePicker(BuildContext context) {
  final palette = context.palette;
  return showModalBottomSheet<RecipeKind>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: palette.surfaceElevated,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => CustomScrollView(
        controller: scroll,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Lugar tipo',
                style: AppTypography.titleMedium(palette),
              ),
            ),
          ),
          for (final group in RecipeGroup.values) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(group.label, style: AppTypography.caption(palette)),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  mainAxisExtent: 190,
                  crossAxisSpacing: AppSpacing.md,
                  mainAxisSpacing: AppSpacing.md,
                ),
                delegate: SliverChildListDelegate([
                  for (final k in RecipeKind.values.where(
                    (k) => k.group == group,
                  ))
                    _RecipeCard(kind: k, onTap: () => Navigator.pop(ctx, k)),
                ]),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
        ],
      ),
    ),
  );
}

/// La tarjeta de un lugar tipo: su planta de muestra, el nombre y qué trae.
class _RecipeCard extends StatelessWidget {
  final RecipeKind kind;
  final VoidCallback onTap;

  const _RecipeCard({required this.kind, required this.onTap});

  /// Las piezas de muestra de cada lugar, hechas una vez.
  static final _samples = <RecipeKind, List<PlanElement>>{};

  static List<PlanElement> _sample(RecipeKind k) => _samples.putIfAbsent(k, () {
    try {
      final recipe = ArchRecipe.create(k, Offset.zero);
      final els = [recipe];
      ArchRecipe.regenerate(els, recipe, defaultMetersPerUnit);
      return els;
    } catch (_) {
      return const [];
    }
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      key: ValueKey('recipe-pick-${kind.name}'),
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.medium,
        side: BorderSide(color: palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: PlanThumbnail(
                elements: _sample(kind),
                emptyIcon: Icons.location_city_outlined,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    kind.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyLarge(palette),
                  ),
                  Text(
                    kind.hint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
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
    );
  }
}

/// El panel de una receta de lugar (AM.8): sus medidas y opciones. Al
/// soltar un mando, la receta se rehace (lo tocado a mano se respeta).
class RecipeControls extends StatelessWidget {
  final PlanElement element;
  final VoidCallback onPreview;
  final VoidCallback onUpdate;

  const RecipeControls({
    super.key,
    required this.element,
    required this.onPreview,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final el = element;
    final k = ArchRecipe.kind(el);
    final caption = AppTypography.caption(palette);
    String num(double v, double step) {
      final whole = step >= 1;
      final text = v.toStringAsFixed(whole ? 0 : 2).replaceAll('.', ',');
      return whole && !v.isNaN ? text : '$text m';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(k.hint, style: caption.copyWith(color: palette.textTertiary)),
        const SizedBox(height: AppSpacing.sm),
        for (final knob in ArchRecipe.knobs(k))
          if (knob.isNumber)
            Column(
              key: ValueKey('recipe-${knob.key}'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(knob.label, style: caption)),
                    Text(
                      num(ArchRecipe.number(el, knob.key), knob.step),
                      style: caption,
                    ),
                  ],
                ),
                Slider(
                  value: ArchRecipe.number(el, knob.key),
                  min: knob.min,
                  max: knob.max,
                  divisions: ((knob.max - knob.min) / knob.step).round().clamp(
                    1,
                    400,
                  ),
                  onChanged: (v) {
                    ArchRecipe.set(el, knob.key, v);
                    onPreview();
                  },
                  onChangeEnd: (_) => onUpdate(),
                ),
              ],
            )
          else if (knob.isChoice)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(knob.label, style: caption),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (value, label) in knob.options)
                        ChoiceChip(
                          key: ValueKey('recipe-${knob.key}-$value'),
                          label: Text(label),
                          selected: ArchRecipe.value(el, knob.key) == value,
                          onSelected: (_) {
                            ArchRecipe.set(el, knob.key, value);
                            onUpdate();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            )
          else
            SwitchListTile(
              key: ValueKey('recipe-${knob.key}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(knob.label),
              value: ArchRecipe.value(el, knob.key) as bool,
              onChanged: (v) {
                ArchRecipe.set(el, knob.key, v);
                onUpdate();
              },
            ),
        Text(
          'Las piezas que toques a mano se quedan como las dejes.',
          style: caption.copyWith(color: palette.textTertiary),
        ),
      ],
    );
  }
}
