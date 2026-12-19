import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/database/material_queries.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/equipment/light_quick_add.dart';
import '../widgets/light_quick_add_sheet.dart';
import 'material_gear.dart';
import 'material_item_sheet.dart';
import 'material_models.dart';
import 'material_tab.dart';
import 'material_widgets.dart';

/// De dónde se elige: las luces y los utensilios del catálogo, con su
/// buscador, y un renglón para apuntar a mano lo que no esté.
class MaterialCatalogPanel extends ConsumerStatefulWidget {
  final int projectId;
  final List<MaterialLight> catalog;
  final List<MaterialLine> lines;
  final MaterialBlock initialBlock;

  const MaterialCatalogPanel({
    super.key,
    required this.projectId,
    required this.catalog,
    required this.lines,
    this.initialBlock = MaterialBlock.lights,
  });

  @override
  ConsumerState<MaterialCatalogPanel> createState() =>
      _MaterialCatalogPanelState();
}

class _MaterialCatalogPanelState extends ConsumerState<MaterialCatalogPanel> {
  late MaterialBlock _block = widget.initialBlock;
  final _search = TextEditingController();
  String? _kind = 'led';
  String? _brand;
  LightColorMode? _color;
  PowerRange? _power;
  bool _lukaOnly = false;

  final _manualName = TextEditingController();
  final _manualQuantity = TextEditingController(text: '1');
  String? _manualKind;

  @override
  void dispose() {
    _search.dispose();
    _manualName.dispose();
    _manualQuantity.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
    _search.clear();
    _kind = _brand = null;
    _color = null;
    _power = null;
    _lukaOnly = false;
  });

  Future<void> _newLight() async {
    final light = await showLightQuickAdd(
      context,
      initialModel: _search.text.trim(),
      confirmLabel: 'Añadir a la lista',
    );
    if (light == null) return;
    await addMaterialEntry(
      ref.read(databaseProvider),
      widget.projectId,
      MaterialEntry.light(MaterialLight(light)),
    );
  }

  Future<void> _addManual() async {
    final name = _manualName.text.trim();
    if (name.isEmpty) return;
    await ref
        .read(databaseProvider)
        .addManualMaterial(
          widget.projectId,
          block: _block.code,
          kind: _manualKind,
          name: name,
          quantity: (int.tryParse(_manualQuantity.text.trim()) ?? 0).clamp(
            0,
            9999,
          ),
        );
    if (!mounted) return;
    _manualName.clear();
    _manualQuantity.text = '1';
  }

  Widget _chips(List<Widget> chips) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.xs,
    ),
    child: Row(spacing: AppSpacing.sm, children: chips),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: AppSpacing.xs),
      _chips([
        for (final b in MaterialBlock.values)
          ChoiceChip(
            avatar: Icon(b.icon, size: 16),
            showCheckmark: false,
            label: Text(b.label),
            selected: b == _block,
            onSelected: (_) => setState(() {
              _block = b;
              _manualKind = null;
              _search.clear();
            }),
          ),
      ]),
      Expanded(child: _block == MaterialBlock.lights ? _lights() : _gear()),
    ],
  );

  Widget _lights() {
    final palette = context.palette;
    final filter = MaterialFilter(
      query: _search.text,
      kind: _kind,
      brand: _brand,
      color: _color,
      power: _power,
      lukaOnly: _lukaOnly,
    );
    final usable = widget.catalog.where(
      (l) => l.ref.isNotEmpty && !MaterialLight.notContinuous.contains(l.ref),
    );
    final brands = {
      for (final l in usable)
        if (_kind == null || l.kind == _kind) l.light.brand,
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final found = usable.where(filter.matches).toList()
      ..sort((a, b) {
        final brand = a.light.brand.toLowerCase().compareTo(
          b.light.brand.toLowerCase(),
        );
        return brand != 0 ? brand : b.light.powerW.compareTo(a.light.powerW);
      });
    // Octas, bolas chinas…: no tienen marca, color ni potencia que filtrar.
    final plain =
        _brand == null && _color == null && _power == null && !_lukaOnly;
    final entries = [
      for (final l in found) MaterialEntry.light(l),
      if (plain)
        for (final e in _gearOf(MaterialBlock.lights, _kind)) e,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField('Marca o modelo'),
        _chips([
          for (final e in {
            null: 'Todas',
            ...MaterialBlock.lights.kinds,
          }.entries)
            ChoiceChip(
              showCheckmark: false,
              label: Text(e.value),
              selected: _kind == e.key,
              onSelected: (_) => setState(() {
                _kind = e.key;
                _brand = null;
              }),
            ),
        ]),
        _chips([
          _Menu<String>(
            label: 'Marca',
            value: _brand,
            options: {for (final b in brands) b: b},
            onChanged: (v) => setState(() => _brand = v),
          ),
          _Menu<LightColorMode>(
            label: 'Color',
            value: _color,
            options: {for (final c in LightColorMode.values) c: c.label},
            onChanged: (v) => setState(() => _color = v),
          ),
          _Menu<PowerRange>(
            label: 'Potencia',
            value: _power,
            options: {for (final p in PowerRange.values) p: p.label},
            onChanged: (v) => setState(() => _power = v),
          ),
          FilterChip(
            label: const Text('En LUKA'),
            selected: _lukaOnly,
            onSelected: (v) => setState(() => _lukaOnly = v),
          ),
        ]),
        Divider(height: 1, color: palette.divider),
        Expanded(
          child: ListView.builder(
            itemCount: entries.length + 1,
            itemBuilder: (context, i) => i == entries.length
                ? _footer(entries.isEmpty)
                : _tile(entries[i]),
          ),
        ),
      ],
    );
  }

  List<MaterialEntry> _gearOf(MaterialBlock block, String? kind) => [
    for (final g in GearCatalog.all)
      if (g.block == block &&
          (kind == null || g.kind == kind) &&
          g.matches(_search.text))
        MaterialEntry.gear(g),
  ];

  Widget _searchField(String hint) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.xs,
    ),
    child: TextField(
      key: const Key('material-search'),
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 20),
        hintText: hint,
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Borrar búsqueda',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(_search.clear),
              ),
      ),
    ),
  );

  Widget _tile(MaterialEntry e) {
    final palette = context.palette;
    final db = ref.read(databaseProvider);
    final item = widget.lines
        .where((l) => l.item.catalogRef == e.ref)
        .firstOrNull
        ?.item;
    return InkWell(
      onTap: () => showMaterialEntrySheet(context, e),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.sm,
          AppSpacing.xs,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: e.name),
                        if (e.light?.inLuka ?? false) ...const [
                          TextSpan(text: '  '),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: LukaTag(),
                          ),
                        ],
                      ],
                    ),
                    style: AppTypography.bodyLarge(palette),
                  ),
                  if (e.summary.isNotEmpty)
                    Text(e.summary, style: AppTypography.caption(palette)),
                ],
              ),
            ),
            QuantityStepper(
              name: e.name,
              quantity: item?.quantity ?? 0,
              listed: item != null,
              onAdd: () => addMaterialEntry(db, widget.projectId, e),
              onRemove: () => item!.quantity > 1
                  ? db.changeMaterialQuantity(item, -1)
                  : removeMaterial(context, db, item),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer(bool empty) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        children: [
          Text(
            empty ? 'Ninguna luz con esos filtros.' : '¿No está la que buscas?',
            style: AppTypography.caption(palette),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              if (empty)
                TextButton(
                  onPressed: _reset,
                  child: const Text('Quitar filtros'),
                ),
              OutlinedButton.icon(
                onPressed: _newLight,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Crear una luz'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _gear() {
    final entries = _gearOf(_block, _manualKind);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField('Nombre o modelo'),
        _chips([
          for (final e in {null: 'Todo', ..._block.kinds}.entries)
            ChoiceChip(
              showCheckmark: false,
              label: Text(e.value),
              selected: _manualKind == e.key,
              onSelected: (_) => setState(() => _manualKind = e.key),
            ),
        ]),
        Divider(height: 1, color: context.palette.divider),
        Expanded(
          child: ListView.builder(
            itemCount: entries.length + 1,
            itemBuilder: (context, i) => i == entries.length
                ? _manual(entries.isEmpty)
                : _tile(entries[i]),
          ),
        ),
      ],
    );
  }

  Widget _manual(bool empty) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            empty
                ? 'Nada en el catálogo: apúntalo a mano.'
                : '¿No está? Apúntalo a mano.',
            style: AppTypography.caption(palette),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 72,
                child: TextField(
                  key: const Key('material-manual-quantity'),
                  controller: _manualQuantity,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Cant.',
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextField(
                  key: const Key('material-manual-name'),
                  controller: _manualName,
                  textCapitalization: TextCapitalization.sentences,
                  onSubmitted: (_) => _addManual(),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Qué es',
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilledButton(onPressed: _addManual, child: const Text('Añadir')),
            ],
          ),
        ],
      ),
    );
  }
}

/// Un filtro con su lista de opciones.
class _Menu<T extends Object> extends StatelessWidget {
  final String label;
  final T? value;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;

  const _Menu({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      MenuItemButton(
        onPressed: () => onChanged(null),
        child: const Text('Cualquiera'),
      ),
      for (final e in options.entries)
        MenuItemButton(onPressed: () => onChanged(e.key), child: Text(e.value)),
    ],
    builder: (context, controller, _) => FilterChip(
      label: Text(value == null ? label : options[value] ?? label),
      selected: value != null,
      showCheckmark: false,
      onSelected: (_) =>
          controller.isOpen ? controller.close() : controller.open(),
      deleteIcon: const Icon(Icons.arrow_drop_down, size: 18),
      deleteButtonTooltipMessage: 'Elegir $label',
      onDeleted: () =>
          controller.isOpen ? controller.close() : controller.open(),
    ),
  );
}
