import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import 'material_gear.dart';
import 'material_models.dart';

/// Todo lo que se puede elegir: las luces que sirven y los utensilios.
List<MaterialEntry> allMaterialEntries(List<MaterialLight> lights) => [
  for (final l in lights)
    if (l.ref.isNotEmpty && !MaterialLight.notContinuous.contains(l.ref))
      MaterialEntry.light(l),
  for (final g in GearCatalog.all) MaterialEntry.gear(g),
];

/// Lo elegido. Sin [entry]: ninguno, se queda como está escrito.
typedef MaterialChoice = ({MaterialEntry? entry});

/// Busca en todo el catálogo. `null` = se ha cancelado. Con [plainLabel]
/// ofrece además no elegir ninguno.
Future<MaterialChoice?> showMaterialPicker(
  BuildContext context, {
  required List<MaterialEntry> entries,
  required MaterialBlock block,
  required String title,
  String? plainLabel,
}) => showDialog<MaterialChoice>(
  context: context,
  builder: (_) => _Picker(
    entries: entries,
    block: block,
    title: title,
    plainLabel: plainLabel,
  ),
);

class _Picker extends StatefulWidget {
  final List<MaterialEntry> entries;
  final MaterialBlock block;
  final String title;
  final String? plainLabel;

  const _Picker({
    required this.entries,
    required this.block,
    required this.title,
    required this.plainLabel,
  });

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Sin buscar, solo lo de su bloque; buscando, todo.
    final found = [
      for (final e in widget.entries)
        if (_query.trim().isEmpty ? e.block == widget.block : e.matches(_query))
          e,
    ];
    return Dialog(
      backgroundColor: palette.surface,
      insetPadding: const EdgeInsets.all(AppSpacing.md),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Text(
                widget.title,
                style: AppTypography.titleMedium(palette),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              child: TextField(
                key: const Key('material-picker-search'),
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search, size: 20),
                  hintText: 'Marca, modelo o nombre',
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: found.isEmpty
                  ? Center(
                      child: Text(
                        'Nada con ese nombre.',
                        style: AppTypography.caption(palette),
                      ),
                    )
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, i) {
                        final e = found[i];
                        return ListTile(
                          dense: true,
                          leading: Icon(e.block.icon, size: 18),
                          title: Text(
                            e.name,
                            style: AppTypography.bodyLarge(palette),
                          ),
                          subtitle: e.summary.isEmpty ? null : Text(e.summary),
                          onTap: () => Navigator.of(context).pop((entry: e)),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: AppSpacing.sm,
                children: [
                  if (widget.plainLabel case final label?)
                    TextButton(
                      onPressed: () => Navigator.of(context).pop((entry: null)),
                      child: Text(label),
                    ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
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
