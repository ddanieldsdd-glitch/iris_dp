import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/database/material_queries.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_layout.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../../shared/equipment/light_optics.dart';
import '../../camera_plan/plan_gear_list.dart';
import 'material_catalog_panel.dart';
import '../rigging/rigging_page.dart';
import 'material_export_dialog.dart';
import 'material_gear.dart';
import 'material_import_page.dart';
import 'material_item_sheet.dart';
import 'material_models.dart';
import 'material_widgets.dart';

/// La lista de material del proyecto: el catálogo a un lado y lo elegido al
/// otro. En una pantalla estrecha, el catálogo se abre aparte.
class MaterialTab extends ConsumerWidget {
  final int projectId;

  const MaterialTab({super.key, required this.projectId});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialData(
    projectId: projectId,
    builder: (context, catalog, lines) => LayoutBuilder(
      builder: (context, constraints) {
        final list = MaterialListView(
          projectId: projectId,
          catalog: catalog,
          lines: lines,
          onAdd: constraints.maxWidth >= AppLayout.wideBreakpoint
              ? null
              : (block) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MaterialCatalogPage(
                      projectId: projectId,
                      initialBlock: block,
                    ),
                  ),
                ),
        );
        if (constraints.maxWidth < AppLayout.wideBreakpoint) return list;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: MaterialCatalogPanel(
                projectId: projectId,
                catalog: catalog,
                lines: lines,
              ),
            ),
            VerticalDivider(width: 1, color: context.palette.divider),
            Expanded(child: list),
          ],
        );
      },
    ),
  );
}

/// El catálogo en su propia página (iPhone y iPad en vertical).
class MaterialCatalogPage extends StatelessWidget {
  final int projectId;
  final MaterialBlock initialBlock;

  const MaterialCatalogPage({
    super.key,
    required this.projectId,
    this.initialBlock = MaterialBlock.lights,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: context.palette.surface,
      title: Text(
        'Añadir material',
        style: AppTypography.titleMedium(context.palette),
      ),
    ),
    body: SafeArea(
      top: false,
      child: MaterialData(
        projectId: projectId,
        builder: (context, catalog, lines) => MaterialCatalogPanel(
          projectId: projectId,
          catalog: catalog,
          lines: lines,
          initialBlock: initialBlock,
        ),
      ),
    ),
  );
}

/// Escucha el catálogo de luces y la lista del proyecto.
class MaterialData extends ConsumerStatefulWidget {
  final int projectId;
  final Widget Function(
    BuildContext context,
    List<MaterialLight> catalog,
    List<MaterialLine> lines,
  )
  builder;

  const MaterialData({
    super.key,
    required this.projectId,
    required this.builder,
  });

  @override
  ConsumerState<MaterialData> createState() => _MaterialDataState();
}

class _MaterialDataState extends ConsumerState<MaterialData> {
  late final AppDatabase _db = ref.read(databaseProvider);
  late final Stream<List<MaterialLight>> _catalog = _watchCatalog();
  late final _items = _db.watchMaterialItems(widget.projectId);

  Stream<List<MaterialLight>> _watchCatalog() async* {
    await LightOpticsCatalog.ensureLoaded();
    await GearCatalog.ensureLoaded();
    yield* _db.watchAllLights().map(
      (lights) => [for (final l in lights) MaterialLight(l)],
    );
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<MaterialLight>>(
    stream: _catalog,
    builder: (context, catalog) => StreamBuilder<List<MaterialItem>>(
      stream: _items,
      builder: (context, items) {
        if (catalog.hasError || items.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text(
                'No se pudo leer la lista de material: '
                '${catalog.error ?? items.error}',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        if (!catalog.hasData || !items.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return widget.builder(
          context,
          catalog.data!,
          MaterialLine.resolve(items.data!, catalog.data!),
        );
      },
    ),
  );
}

/// Lo elegido, por bloques, con los totales arriba.
class MaterialListView extends StatefulWidget {
  final int projectId;
  final List<MaterialLight> catalog;
  final List<MaterialLine> lines;

  /// Abre el catálogo en un bloque. `null` si ya se ve al lado.
  final void Function(MaterialBlock block)? onAdd;

  const MaterialListView({
    super.key,
    required this.projectId,
    required this.catalog,
    required this.lines,
    this.onAdd,
  });

  @override
  State<MaterialListView> createState() => _MaterialListViewState();
}

class _MaterialListViewState extends State<MaterialListView> {
  bool _onlyUndecided = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final MaterialListView(:projectId, :catalog, :lines) = widget;
    final undecided = lines.where((l) => l.undecided).toList();
    // Resueltas todas, el filtro deja de tener sentido.
    final only = _onlyUndecided && undecided.isNotEmpty;
    final shown = only ? undecided : lines;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TotalsBar(
          lines: lines,
          onAdd: widget.onAdd,
          onPaste: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MaterialImportPage(projectId: projectId),
            ),
          ),
          onExport: () =>
              showMaterialExport(context, projectId: projectId, lines: lines),
          onRigging: () => RiggingPage.open(context, projectId),
          onlyUndecided: only,
          onOnlyUndecided: (v) => setState(() => _onlyUndecided = v),
        ),
        Divider(height: 1, color: palette.divider),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.xl,
            ),
            children: [
              if (!lines.any((l) => l.block == MaterialBlock.lights))
                _AssignedLights(projectId: projectId, catalog: catalog),
              if (lines.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                  child: Text(
                    'Aún no hay material. Búscalo en el catálogo y súmalo '
                    'con +, o pega la lista que te hayan mandado.',
                    textAlign: TextAlign.center,
                    style: AppTypography.bodyMedium(
                      palette,
                    ).copyWith(color: palette.textSecondary),
                  ),
                ),
              for (final block in MaterialBlock.values)
                ..._block(context, block, shown),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _block(
    BuildContext context,
    MaterialBlock block,
    List<MaterialLine> lines,
  ) {
    final palette = context.palette;
    final own = lines.where((l) => l.block == block).toList();
    if (own.isEmpty) return const [];
    final totals = MaterialTotals.of(own);
    // Los apartados en su orden; lo que no tenga uno, al final.
    final kinds = <String?>[...block.kinds.keys, null];
    return [
      Padding(
        padding: const EdgeInsets.only(
          top: AppSpacing.md,
          bottom: AppSpacing.xs,
        ),
        child: Row(
          children: [
            Icon(block.icon, size: 18, color: palette.accent),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                block.label,
                style: AppTypography.titleMedium(palette),
              ),
            ),
            Text(
              [
                '${totals.units} ud.',
                if (totals.watts > 0) formatWatts(totals.watts),
              ].join(' · '),
              style: AppTypography.caption(palette),
            ),
            if (widget.onAdd != null)
              IconButton(
                tooltip: 'Añadir en ${block.label}',
                icon: const Icon(Icons.add, size: 20),
                onPressed: () => widget.onAdd!(block),
              ),
          ],
        ),
      ),
      for (final kind in kinds)
        ...() {
          final rows = own
              .where(
                (l) => kind == null
                    ? !block.kinds.containsKey(l.item.kind)
                    : l.item.kind == kind,
              )
              .toList();
          if (rows.isEmpty) return const <Widget>[];
          return [
            if (kind != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  block.kinds[kind]!.toUpperCase(),
                  style: AppTypography.caption(palette).copyWith(
                    color: palette.textTertiary,
                    letterSpacing: 1,
                    fontSize: 11,
                  ),
                ),
              ),
            for (final l in rows)
              _LineTile(
                key: ValueKey(l.item.uid),
                line: l,
                all: widget.lines,
                catalog: widget.catalog,
              ),
          ];
        }(),
    ];
  }
}

class _TotalsBar extends StatelessWidget {
  final List<MaterialLine> lines;
  final void Function(MaterialBlock block)? onAdd;

  final VoidCallback onPaste;
  final VoidCallback onExport;
  final VoidCallback onRigging;
  final bool onlyUndecided;
  final ValueChanged<bool> onOnlyUndecided;

  const _TotalsBar({
    required this.lines,
    required this.onAdd,
    required this.onPaste,
    required this.onExport,
    required this.onRigging,
    required this.onlyUndecided,
    required this.onOnlyUndecided,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final totals = MaterialTotals.of(lines);
    Widget figure(String value, String label) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: AppTypography.titleMedium(palette)),
        Text(label, style: AppTypography.caption(palette)),
      ],
    );
    return Container(
      color: palette.surface,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.lg,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              figure('${totals.units}', 'unidades'),
              figure(formatWatts(totals.watts), 'consumo máximo'),
              figure(formatAmps(totals.watts), 'a 230 V'),
              figure('${totals.confirmed} de ${totals.units}', 'confirmadas'),
              if (onAdd != null)
                FilledButton.icon(
                  onPressed: () => onAdd!(MaterialBlock.lights),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Añadir'),
                ),
              OutlinedButton.icon(
                onPressed: onPaste,
                icon: const Icon(Icons.content_paste, size: 18),
                label: const Text('Pegar una lista'),
              ),
              if (lines.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: onExport,
                  icon: const Icon(Icons.ios_share, size: 18),
                  label: const Text('PDF o Word'),
                ),
              OutlinedButton.icon(
                onPressed: onRigging,
                icon: const Icon(Icons.view_in_ar_outlined, size: 18),
                label: const Text('Montajes 3D'),
              ),
              if (totals.undecided > 0)
                FilterChip(
                  avatar: Icon(
                    MaterialStatus.undecided.icon,
                    size: 16,
                    color: palette.warning,
                  ),
                  showCheckmark: false,
                  label: Text('${totals.undecided} por definir'),
                  selected: onlyUndecided,
                  onSelected: onOnlyUndecided,
                ),
            ],
          ),
          if (totals.unknownDraw > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                totals.unknownDraw == 1
                    ? 'Hay una luz sin modelo: su consumo no está sumado.'
                    : 'Hay ${totals.unknownDraw} luces sin modelo: su consumo '
                          'no está sumado.',
                style: AppTypography.caption(
                  palette,
                ).copyWith(color: palette.warning),
              ),
            ),
          if (totals.nominal > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                '${totals.nominal} ud. sin consumo publicado: se cuentan con la '
                'potencia de su ficha. Compruébalas antes de calcular la '
                'corriente.',
                style: AppTypography.caption(
                  palette,
                ).copyWith(color: palette.warning),
              ),
            ),
        ],
      ),
    );
  }
}

class _LineTile extends ConsumerWidget {
  final MaterialLine line;
  final List<MaterialLine> all;
  final List<MaterialLight> catalog;

  const _LineTile({
    super.key,
    required this.line,
    required this.all,
    required this.catalog,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final db = ref.read(databaseProvider);
    final item = line.item;
    final watts = line.unitDrawW;
    final extra = [?item.house, ?item.notes].join(' · ');
    return InkWell(
      onTap: () => showMaterialItemSheet(
        context,
        line: line,
        all: all,
        catalog: catalog,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            IconButton(
              tooltip: '${line.status.label} · tocar para cambiar',
              icon: Icon(
                line.status.icon,
                size: 20,
                color: switch (line.status) {
                  MaterialStatus.undecided => palette.warning,
                  MaterialStatus.pending => palette.textTertiary,
                  MaterialStatus.ordered => palette.warning,
                  MaterialStatus.confirmed => palette.success,
                },
              ),
              onPressed: () =>
                  db.setMaterialStatus(item, line.status.next.code),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: line.name),
                        if (line.light?.inLuka ?? false) ...const [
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
                  if (line.summary case final summary?)
                    Text(
                      [
                        summary,
                        if (watts != null && item.quantity > 1)
                          'total ${formatWatts(watts * item.quantity)}',
                      ].join(' · '),
                      style: AppTypography.caption(palette),
                    ),
                  if (extra.isNotEmpty)
                    Text(
                      extra,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(
                        palette,
                      ).copyWith(color: palette.textSecondary),
                    ),
                ],
              ),
            ),
            QuantityStepper(
              name: line.name,
              quantity: item.quantity,
              listed: true,
              onAdd: () => db.changeMaterialQuantity(item, 1),
              onRemove: () => item.quantity > 1
                  ? db.changeMaterialQuantity(item, -1)
                  : removeMaterial(context, db, item),
            ),
          ],
        ),
      ),
    );
  }
}

/// Quita una línea y deja deshacerlo.
Future<void> removeMaterial(
  BuildContext context,
  AppDatabase db,
  MaterialItem item,
) async {
  await db.softDeleteMaterialItem(item, DateTime.now().toIso8601String());
  if (!context.mounted) return;
  AppSnackBar.show(
    context,
    '${item.name}: fuera de la lista',
    actionLabel: 'Deshacer',
    onAction: () => db.softDeleteMaterialItem(item, null),
  );
}

/// Las luces que el proyecto ya tenía en «Luces», para empezar por ellas.
class _AssignedLights extends ConsumerStatefulWidget {
  final int projectId;
  final List<MaterialLight> catalog;

  const _AssignedLights({required this.projectId, required this.catalog});

  @override
  ConsumerState<_AssignedLights> createState() => _AssignedLightsState();
}

class _AssignedLightsState extends ConsumerState<_AssignedLights> {
  late final _assigned = ref
      .read(databaseProvider)
      .watchProjectEquipment(widget.projectId);

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _assigned,
    builder: (context, snap) {
      final ids = {
        for (final e in snap.data ?? const <ProjectEquipmentData>[])
          if (e.equipmentType == 'light') e.equipmentId,
      };
      final found = widget.catalog
          .where((l) => ids.contains(l.light.id) && l.ref.isNotEmpty)
          .toList();
      if (found.isEmpty) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          icon: const Icon(Icons.playlist_add, size: 18),
          label: Text(
            found.length == 1
                ? 'Añadir la luz que ya tiene el proyecto'
                : 'Añadir las ${found.length} luces que ya tiene el proyecto',
          ),
          onPressed: () async {
            final db = ref.read(databaseProvider);
            for (final l in found) {
              await addMaterialEntry(
                db,
                widget.projectId,
                MaterialEntry.light(l),
              );
            }
          },
        ),
      );
    },
  );
}
