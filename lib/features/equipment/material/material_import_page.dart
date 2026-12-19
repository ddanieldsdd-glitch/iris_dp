import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/database/material_queries.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_snackbar.dart';
import 'material_import.dart';
import 'material_models.dart';
import 'material_picker.dart';
import 'material_tab.dart';
import 'material_widgets.dart';

/// Pegar la lista que manda el director de foto, revisarla y sumarla.
class MaterialImportPage extends StatelessWidget {
  final int projectId;

  const MaterialImportPage({super.key, required this.projectId});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: context.palette.surface,
      title: Text(
        'Pegar una lista',
        style: AppTypography.titleMedium(context.palette),
      ),
    ),
    body: SafeArea(
      top: false,
      child: MaterialData(
        projectId: projectId,
        builder: (context, catalog, lines) => MaterialImportView(
          projectId: projectId,
          catalog: catalog,
          existing: lines,
        ),
      ),
    ),
  );
}

class MaterialImportView extends ConsumerStatefulWidget {
  final int projectId;
  final List<MaterialLight> catalog;
  final List<MaterialLine> existing;

  const MaterialImportView({
    super.key,
    required this.projectId,
    required this.catalog,
    required this.existing,
  });

  @override
  ConsumerState<MaterialImportView> createState() => _MaterialImportViewState();
}

class _MaterialImportViewState extends ConsumerState<MaterialImportView> {
  final _text = TextEditingController();
  late final _entries = allMaterialEntries(widget.catalog);

  /// `null` = aún no se ha leído.
  List<ImportedLine>? _lines;
  List<String> _skipped = const [];
  final _excluded = <int>{};
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    if (data?.text case final text? when text.trim().isNotEmpty) {
      setState(() => _text.text = text);
    } else {
      AppSnackBar.show(context, 'No hay texto copiado.');
    }
  }

  void _read() {
    final (:lines, :skipped) = MaterialListReader(_entries).read(_text.text);
    if (lines.isEmpty) {
      AppSnackBar.show(context, 'No se ha encontrado material en el texto.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _lines = lines;
      _skipped = skipped;
      _excluded.clear();
    });
  }

  /// La línea del proyecto a la que corresponde, si ya estaba. Igual que
  /// `findImported` en la base.
  MaterialLine? _existing(ImportedLine l) =>
      widget.existing
          .where((e) => e.item.uid == l.uid || e.item.uid == l.textUid)
          .firstOrNull ??
      (l.entry == null
          ? null
          : widget.existing
                .where((e) => e.item.catalogRef == l.entry!.ref)
                .firstOrNull);

  Future<void> _save() async {
    setState(() => _saving = true);
    final db = ref.read(databaseProvider);
    final drafts = <MaterialDraft>[
      for (final (i, l) in _lines!.indexed)
        if (!_excluded.contains(i))
          (
            uid: _existing(l)?.item.uid ?? l.uid,
            block: (l.entry?.block ?? l.block).code,
            kind: l.entry?.kind,
            catalogRef: l.entry?.ref,
            name: l.title,
            quantity: l.quantity,
            status:
                (l.undecided
                        ? MaterialStatus.undecided
                        : MaterialStatus.pending)
                    .code,
            notes: l.notes,
            specsJson: l.entry?.snapshot,
          ),
    ];
    try {
      final r = await db.importMaterial(widget.projectId, drafts);
      if (!mounted) return;
      AppSnackBar.show(
        context,
        '${r.added} añadidas'
        '${r.updated > 0 ? ' · ${r.updated} con otra cantidad' : ''}',
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppSnackBar.show(context, 'No se pudo guardar la lista: $e');
    }
  }

  void _set(int i, ImportedLine l) => setState(() => _lines![i] = l);

  @override
  Widget build(BuildContext context) => _lines == null ? _paper() : _review();

  Widget _paper() {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Pega la lista tal como te la mandan, con sus apartados y sus '
            '«x8». Antes de guardar verás qué se ha entendido.',
            style: AppTypography.bodyMedium(palette),
          ),
          const SizedBox(height: AppSpacing.md),
          Expanded(
            child: TextField(
              key: const Key('material-import-text'),
              controller: _text,
              onChanged: (_) => setState(() {}),
              expands: true,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              autocorrect: false,
              decoration: const InputDecoration(
                hintText: 'Hierros\n  Combo x8\n  Cardellini x10',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              OutlinedButton.icon(
                onPressed: _paste,
                icon: const Icon(Icons.content_paste, size: 18),
                label: const Text('Pegar'),
              ),
              FilledButton(
                onPressed: _text.text.trim().isEmpty ? null : _read,
                child: const Text('Leer la lista'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _review() {
    final palette = context.palette;
    final lines = _lines!;
    final known = lines.where((l) => l.entry != null).length;
    final chosen = lines.length - _excluded.length;
    final matched = {for (final l in lines) ?_existing(l)?.item.uid};
    final missing = [
      for (final e in widget.existing)
        if (!matched.contains(e.item.uid)) e.name,
    ];
    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Text(text, style: AppTypography.caption(palette)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Text(
                '${lines.length} cosas: $known en el catálogo y '
                '${lines.length - known} apuntadas tal cual',
                style: AppTypography.titleMedium(palette),
              ),
              note('Toca una para cambiar a qué corresponde.'),
              if (_skipped.isNotEmpty)
                note('No se toma como material: ${_skipped.join(' / ')}'),
              if (missing.isNotEmpty)
                note(
                  'Está en el proyecto y no en esta lista (no se toca): '
                  '${missing.join(', ')}',
                ),
              for (final block in MaterialBlock.values) ...[
                if (lines.any((l) => (l.entry?.block ?? l.block) == block))
                  Padding(
                    padding: const EdgeInsets.only(
                      top: AppSpacing.lg,
                      bottom: AppSpacing.xs,
                    ),
                    child: Text(
                      block.label,
                      style: AppTypography.titleMedium(palette),
                    ),
                  ),
                for (final (i, l) in lines.indexed)
                  if ((l.entry?.block ?? l.block) == block) _row(i, l),
              ],
            ],
          ),
        ),
        Divider(height: 1, color: palette.divider),
        Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              TextButton(
                onPressed: _saving ? null : () => setState(() => _lines = null),
                child: const Text('Volver al texto'),
              ),
              FilledButton(
                onPressed: _saving || chosen == 0 ? null : _save,
                child: Text('Guardar $chosen en la lista'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _change(int i, ImportedLine l) async {
    final picked = await showMaterialPicker(
      context,
      entries: _entries,
      block: l.entry?.block ?? l.block,
      title: l.raw.join(' / '),
      plainLabel: l.entry == null ? null : 'Apuntar tal cual',
    );
    if (picked == null || !mounted) return;
    _set(i, l.copyWith(entry: picked.entry, clearEntry: picked.entry == null));
  }

  Widget _row(int i, ImportedLine l) {
    final palette = context.palette;
    final on = !_excluded.contains(i);
    final before = _existing(l);
    final status = before == null
        ? null
        : l.quantity > 0 && l.quantity != before.item.quantity
        ? 'Ya está: pasa de ${quantityLabel(before.item.quantity)} a '
              '${l.quantity}'
        : 'Ya está: no cambia';
    return Opacity(
      opacity: on ? 1 : 0.45,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: on,
            semanticLabel: 'Incluir ${l.title}',
            onChanged: (v) => setState(
              () => v ?? false ? _excluded.remove(i) : _excluded.add(i),
            ),
          ),
          Expanded(
            child: InkWell(
              onTap: () => _change(i, l),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.title, style: AppTypography.bodyLarge(palette)),
                    Text(
                      l.entry == null
                          ? 'No está en el catálogo: se apunta tal cual'
                          : [
                              if (l.entry!.summary.isNotEmpty) l.entry!.summary,
                              '«${l.raw.join('» «')}»',
                            ].join(' · '),
                      style: AppTypography.caption(palette).copyWith(
                        color: l.entry == null ? palette.warning : null,
                      ),
                    ),
                    if (l.notes case final notes?)
                      Text(
                        notes,
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.textSecondary),
                      ),
                    if (status != null)
                      Text(
                        status,
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.accent),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (before == null)
            IconButton(
              tooltip: l.undecided
                  ? 'Por definir · tocar para darlo por decidido'
                  : 'Decidido · tocar para dejarlo por definir',
              icon: Icon(
                l.undecided
                    ? MaterialStatus.undecided.icon
                    : MaterialStatus.pending.icon,
                size: 20,
                color: l.undecided ? palette.warning : palette.textTertiary,
              ),
              onPressed: () => _set(i, l.copyWith(undecided: !l.undecided)),
            ),
          QuantityStepper(
            name: l.title,
            quantity: l.quantity,
            listed: true,
            removes: false,
            onAdd: () => _set(i, l.copyWith(quantity: l.quantity + 1)),
            onRemove: l.quantity == 0
                ? null
                : () => _set(i, l.copyWith(quantity: l.quantity - 1)),
          ),
        ],
      ),
    );
  }
}
