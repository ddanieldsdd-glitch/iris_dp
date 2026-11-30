import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../camera_plan/rig/plan_3d_edit.dart';

/// La biblioteca de abajo (UI.5), como el Content Browser de Unreal: lo
/// que se puede poner en la escena, por grupos y con búsqueda. Tocar una
/// pieza la pone en el centro de la planta; arrastrarla, donde se suelte.
class StageLibraryPanel extends StatefulWidget {
  final List<Plan3dAddItem> items;
  final ValueChanged<Plan3dAddItem> onAdd;

  /// Abre la biblioteca de Unreal, si hay.
  final VoidCallback? onUnreal;

  /// Lo del grupo «Escaneos» (UI.8): importar, crear desde fotos, sacar la
  /// planta de una captura… Vacío, no hay grupo.
  final List<StageLibraryAction> scanActions;

  const StageLibraryPanel({
    super.key,
    required this.items,
    required this.onAdd,
    this.onUnreal,
    this.scanActions = const [],
  });

  /// El grupo de los escaneos.
  static const scansGroup = 'Escaneos';

  @override
  State<StageLibraryPanel> createState() => _StageLibraryPanelState();
}

class _StageLibraryPanelState extends State<StageLibraryPanel> {
  String? _group;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final groups = {for (final i in widget.items) i.group}.toList();
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final i in widget.items)
        if ((_group == null || i.group == _group) &&
            (q.isEmpty || i.label.toLowerCase().contains(q)))
          i,
    ];
    return ColoredBox(
      color: palette.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final search = TextField(
                key: const ValueKey('library-search'),
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search, size: 16),
                  hintText: 'Buscar',
                ),
                onChanged: (v) => setState(() => _query = v),
              );
              final chips = ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final g in [
                    null,
                    if (widget.scanActions.isNotEmpty)
                      StageLibraryPanel.scansGroup,
                    ...groups,
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: ChoiceChip(
                        key: ValueKey('library-group-${g ?? 'all'}'),
                        label: Text(g ?? 'Todo'),
                        selected: _group == g,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _group = g),
                      ),
                    ),
                ],
              );
              final unreal = widget.onUnreal == null
                  ? null
                  : TextButton.icon(
                      onPressed: widget.onUnreal,
                      icon: const Icon(Icons.inventory_2_outlined, size: 16),
                      label: const Text('Unreal'),
                    );
              // En un panel estrecho (el iPad), la búsqueda arriba y los
              // grupos debajo (UI.8).
              if (box.maxWidth < 480) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    AppSpacing.xs,
                    AppSpacing.xs,
                    0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 40,
                        child: Row(
                          children: [
                            Expanded(child: search),
                            ?unreal,
                          ],
                        ),
                      ),
                      SizedBox(height: 44, child: chips),
                    ],
                  ),
                );
              }
              return SizedBox(
                height: 40,
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    SizedBox(width: 180, child: search),
                    const SizedBox(width: 8),
                    Expanded(child: chips),
                    ?unreal,
                    const SizedBox(width: 4),
                  ],
                ),
              );
            },
          ),
          Expanded(
            child: _group == StageLibraryPanel.scansGroup
                ? ListView(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    children: [
                      for (final a in widget.scanActions)
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                          child: Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              key: ValueKey('library-scan-${a.id}'),
                              minTileHeight: 52,
                              tileColor: palette.surfaceElevated,
                              shape: RoundedRectangleBorder(
                                borderRadius: AppRadius.small,
                                side: BorderSide(color: palette.divider),
                              ),
                              leading: Icon(a.icon, color: palette.accent),
                              title: Text(
                                a.label,
                                style: AppTypography.bodyMedium(palette),
                              ),
                              subtitle: a.hint == null
                                  ? null
                                  : Text(
                                      a.hint!,
                                      style: AppTypography.caption(palette),
                                    ),
                              onTap: a.onTap,
                            ),
                          ),
                        ),
                    ],
                  )
                : shown.isEmpty
                ? Center(
                    child: Text(
                      'Nada que poner aquí en este modo',
                      style: AppTypography.caption(palette),
                    ),
                  )
                : GridView.extent(
                    padding: const EdgeInsets.all(8),
                    maxCrossAxisExtent: 104,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                    childAspectRatio: 1.1,
                    children: [
                      for (final item in shown)
                        _Tile(item: item, onTap: () => widget.onAdd(item)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Una acción de la Biblioteca que no es poner un objeto (UI.8).
class StageLibraryAction {
  final String id;
  final IconData icon;
  final String label;
  final String? hint;
  final VoidCallback onTap;

  const StageLibraryAction({
    required this.id,
    required this.icon,
    required this.label,
    this.hint,
    required this.onTap,
  });
}

class _Tile extends StatelessWidget {
  final Plan3dAddItem item;
  final VoidCallback onTap;

  const _Tile({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final body = Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(item.icon, size: 26, color: palette.accent),
          const SizedBox(height: 4),
          Text(
            item.label,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption(palette),
          ),
        ],
      ),
    );
    return Tooltip(
      message: '${item.group} · toca para ponerlo, o arrástralo a la planta',
      child: Draggable<Plan3dAddItem>(
        data: item,
        feedback: Material(
          color: Colors.transparent,
          child: SizedBox(width: 90, height: 80, child: body),
        ),
        child: InkWell(
          key: ValueKey('library-${item.group}-${item.label}'),
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: body,
        ),
      ),
    );
  }
}
