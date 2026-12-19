import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/database/material_queries.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import 'material_gear.dart';
import 'material_models.dart';
import 'material_picker.dart';

/// La ficha de algo del catálogo, solo para leer.
Future<void> showMaterialEntrySheet(BuildContext context, MaterialEntry e) =>
    showDialog<void>(
      context: context,
      builder: (context) => _SheetFrame(
        title: e.name,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
        ],
        children: [MaterialFactsView(light: e.light, gear: e.gear)],
      ),
    );

/// Una línea de la lista: cantidad, estado, casa y notas, y su ficha.
Future<void> showMaterialItemSheet(
  BuildContext context, {
  required MaterialLine line,
  required List<MaterialLine> all,
  required List<MaterialLight> catalog,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ItemSheet(
    line: line,
    catalog: catalog,
    houses: {for (final l in all) ?l.item.house}.toList()..sort(),
  ),
);

class _SheetFrame extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  const _SheetFrame({
    required this.title,
    required this.children,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Dialog(
      backgroundColor: palette.surface,
      insetPadding: const EdgeInsets.all(AppSpacing.md),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Text(title, style: AppTypography.titleLarge(palette)),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: AppSpacing.sm,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemSheet extends ConsumerStatefulWidget {
  final MaterialLine line;
  final List<String> houses;
  final List<MaterialLight> catalog;

  const _ItemSheet({
    required this.line,
    required this.houses,
    required this.catalog,
  });

  @override
  ConsumerState<_ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends ConsumerState<_ItemSheet> {
  late final _item = widget.line.item;
  late final _name = TextEditingController(text: widget.line.name);
  late final _quantity = TextEditingController(
    text: _item.quantity == 0 ? '' : '${_item.quantity}',
  );
  late final _house = TextEditingController(text: _item.house);
  late final _notes = TextEditingController(text: _item.notes);
  late MaterialStatus _status = widget.line.status;

  @override
  void dispose() {
    for (final c in [_name, _quantity, _house, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _write() => ref
      .read(databaseProvider)
      .updateMaterialItem(
        _item,
        name: widget.line.inCatalog ? null : _name.text,
        quantity: int.tryParse(_quantity.text.trim()) ?? 0,
        status: _status.code,
        house: _house.text,
        notes: _notes.text,
      );

  Future<void> _save() async {
    await _write();
    if (mounted) Navigator.of(context).pop();
  }

  /// Ya se sabe qué modelo es: la línea pasa a ser ese, con su ficha.
  Future<void> _link() async {
    final choice = await showMaterialPicker(
      context,
      entries: allMaterialEntries(widget.catalog),
      block: widget.line.block,
      title: widget.line.name,
    );
    final picked = choice?.entry;
    if (picked == null || !mounted) return;
    await _write();
    await ref
        .read(databaseProvider)
        .linkMaterialItem(
          _item,
          block: picked.block.code,
          kind: picked.kind,
          catalogRef: picked.ref,
          name: picked.name,
          specsJson: picked.snapshot,
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    const gap = SizedBox(height: AppSpacing.md);
    return _SheetFrame(
      title: widget.line.name,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(onPressed: _save, child: const Text('Guardar')),
      ],
      children: [
        const SizedBox(height: AppSpacing.sm),
        if (!line.inCatalog) ...[
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Qué es'),
          ),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _link,
              icon: const Icon(Icons.link, size: 18),
              label: const Text('Elegir el modelo del catálogo'),
            ),
          ),
          gap,
        ],
        Row(
          spacing: AppSpacing.md,
          children: [
            SizedBox(
              width: 112,
              child: TextField(
                key: const Key('material-quantity'),
                controller: _quantity,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Unidades',
                  hintText: '?',
                ),
              ),
            ),
            Expanded(
              child: DropdownButtonFormField<MaterialStatus>(
                initialValue: _status,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Estado'),
                items: [
                  for (final s in MaterialStatus.values)
                    DropdownMenuItem(value: s, child: Text(s.label)),
                ],
                onChanged: (v) => setState(() => _status = v ?? _status),
              ),
            ),
          ],
        ),
        gap,
        TextField(
          key: const Key('material-house'),
          controller: _house,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Casa de alquiler'),
        ),
        if (widget.houses.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final h in widget.houses)
                  ActionChip(
                    label: Text(h),
                    onPressed: () => setState(() => _house.text = h),
                  ),
              ],
            ),
          ),
        gap,
        TextField(
          key: const Key('material-notes'),
          controller: _notes,
          minLines: 1,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Notas',
            hintText: 'Con softbox y octa, 2 de repuesto…',
          ),
        ),
        if (line.inCatalog) ...[
          const SizedBox(height: AppSpacing.lg),
          MaterialFactsView(light: line.light, gear: line.gear),
        ],
      ],
    );
  }
}

/// Los datos de una luz o de un utensilio, cada uno con su origen.
class MaterialFactsView extends StatelessWidget {
  final MaterialLight? light;
  final MaterialGear? gear;

  const MaterialFactsView({super.key, this.light, this.gear});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final facts = light?.facts ?? gear?.facts ?? const <MaterialFact>[];
    final sourceLabel = light?.provenance.sourceLabel ?? gear?.sourceLabel;
    final verifiedAt = light?.provenance.verifiedAt ?? gear?.verifiedAt;
    final url = Uri.tryParse(
      light?.provenance.sourceUrl ?? gear?.sourceUrl ?? '',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (gear != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              gear!.reference == null
                  ? 'Sin datos de fabricante: falta saber qué modelo trae la '
                        'casa de alquiler.'
                  : 'Datos de ${gear!.reference}, como referencia. Comprueba '
                        'el modelo que trae la casa de alquiler, sobre todo '
                        'la carga.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.warning),
            ),
          ),
        for (final f in facts)
          Container(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.sm,
              children: [
                SizedBox(
                  width: 112,
                  child: Text(f.label, style: AppTypography.caption(palette)),
                ),
                Expanded(
                  child: Text(
                    f.value,
                    style: AppTypography.bodyMedium(
                      palette,
                    ).copyWith(color: palette.textPrimary),
                  ),
                ),
                if (f.origin case final origin?)
                  Text(
                    origin.label,
                    style: AppTypography.caption(palette).copyWith(
                      color: switch (origin) {
                        DataOrigin.manufacturer => palette.success,
                        DataOrigin.secondary => palette.textSecondary,
                        DataOrigin.estimated ||
                        DataOrigin.unverified => palette.warning,
                      },
                    ),
                  ),
              ],
            ),
          ),
        if (sourceLabel != null || verifiedAt != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              [
                ?sourceLabel,
                if (verifiedAt != null) 'consultado $verifiedAt',
              ].join(' · '),
              style: AppTypography.caption(palette),
            ),
          ),
        if (url != null && url.scheme == 'https')
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () =>
                  launchUrl(url, mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Ver la fuente'),
            ),
          ),
      ],
    );
  }
}
