import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import 'stage_dock.dart';

/// Una pestaña del estudio: un visor (planta, 3D) o un panel (herramientas,
/// en la escena, detalles…).
class StageDockTab {
  final String id;
  final String title;
  final IconData icon;
  final WidgetBuilder builder;

  /// Si se puede cerrar (las que no, solo se mueven).
  final bool closable;

  const StageDockTab({
    required this.id,
    required this.title,
    required this.icon,
    required this.builder,
    this.closable = true,
  });
}

/// Pinta un [StageDockLayout] (UI.1): divisores que se arrastran, grupos
/// de pestañas, y pestañas que se arrastran a otro grupo o a un borde para
/// partir la pantalla, como en Unreal. Cada pestaña conserva su estado al
/// moverla (una clave global por pestaña).
class StageDockView extends StatefulWidget {
  final StageDockLayout layout;
  final Map<String, StageDockTab> tabs;

  /// Tras cada cambio del layout (mover, partir, cerrar, soltar un
  /// divisor), para guardarlo.
  final ValueChanged<StageDockLayout> onChanged;

  const StageDockView({
    super.key,
    required this.layout,
    required this.tabs,
    required this.onChanged,
  });

  @override
  State<StageDockView> createState() => _StageDockViewState();
}

class _StageDockViewState extends State<StageDockView> {
  final Map<String, GlobalKey> _keys = {};

  /// Las pestañas que se han visto alguna vez: las demás no se construyen
  /// (un 3D escondido que nadie ha abierto no carga).
  final Set<String> _seen = {};

  StageDockLayout get _layout => widget.layout;

  void _changed() {
    setState(() {});
    widget.onChanged(_layout);
  }

  @override
  Widget build(BuildContext context) => _node(_layout.root);

  Widget _node(DockNode n) => switch (n) {
    DockSplit() => _split(n),
    DockTabs() => _group(n),
  };

  Widget _split(DockSplit s) {
    final palette = context.palette;
    final horizontal = s.axis == Axis.horizontal;
    return LayoutBuilder(
      builder: (context, c) {
        final extent = horizontal ? c.maxWidth : c.maxHeight;
        final total = s.weights.fold<double>(0, (a, b) => a + b);
        final children = <Widget>[];
        for (final (i, child) in s.children.indexed) {
          if (i > 0) {
            children.add(
              MouseRegion(
                cursor: horizontal
                    ? SystemMouseCursors.resizeColumn
                    : SystemMouseCursors.resizeRow,
                child: GestureDetector(
                  key: ValueKey('dock-divider-${_idOf(s.children[i - 1])}'),
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) {
                    if (extent <= 0) return;
                    setState(
                      () => StageDockLayout.resize(
                        s,
                        i - 1,
                        (horizontal ? d.delta.dx : d.delta.dy) / extent,
                      ),
                    );
                  },
                  onPanEnd: (_) => widget.onChanged(_layout),
                  child: SizedBox(
                    // 12 de alcance para el dedo; la raya sigue fina.
                    width: horizontal ? 12 : null,
                    height: horizontal ? null : 12,
                    child: Center(
                      child: Container(
                        width: horizontal ? 1 : null,
                        height: horizontal ? null : 1,
                        color: palette.border,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          children.add(
            Flexible(
              flex: (s.weights[i] / total * 10000).round().clamp(1, 10000),
              child: _node(child),
            ),
          );
        }
        return Flex(
          direction: s.axis,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
      },
    );
  }

  String _idOf(DockNode n) => switch (n) {
    DockTabs() => n.tabs.first,
    DockSplit() => _idOf(n.children.first),
  };

  Widget _group(DockTabs g) {
    final palette = context.palette;
    final shown = [
      for (final t in g.tabs)
        if (widget.tabs[t] != null) t,
    ];
    if (shown.isEmpty) return ColoredBox(color: palette.background);
    final current = shown.contains(g.current) ? g.current : shown.first;
    _seen.add(current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(g, shown, current),
        Expanded(
          child: _DropArea(
            group: g,
            onDrop: (tab, edge) {
              if (_layout.move(tab, g.tabs.first, edge)) _changed();
            },
            child: IndexedStack(
              index: [
                for (final t in shown)
                  if (_seen.contains(t)) t,
              ].indexOf(current),
              sizing: StackFit.expand,
              children: [
                for (final t in shown)
                  if (_seen.contains(t))
                    KeyedSubtree(
                      key: _keys.putIfAbsent(
                        t,
                        () => GlobalKey(debugLabel: 'dock-$t'),
                      ),
                      child: Builder(builder: widget.tabs[t]!.builder),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _header(DockTabs g, List<String> shown, String current) {
    final palette = context.palette;
    final missing = [
      for (final t in widget.tabs.values)
        if (!_layout.contains(t.id)) t,
    ];
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final t in shown)
                  _TabChip(
                    tab: widget.tabs[t]!,
                    active: t == current,
                    onTap: () {
                      if (_layout.activate(t)) _changed();
                    },
                    onClose: widget.tabs[t]!.closable && _layout.tabs.length > 1
                        ? () {
                            if (_layout.close(t)) _changed();
                          }
                        : null,
                  ),
              ],
            ),
          ),
          PopupMenuButton<(String, String)>(
            key: ValueKey('dock-menu-${g.tabs.first}'),
            tooltip: 'Partir, mover o abrir',
            padding: EdgeInsets.zero,
            iconSize: 16,
            icon: Icon(Icons.more_horiz, color: palette.textTertiary),
            onSelected: (v) {
              final (what, tab) = v;
              final ok = switch (what) {
                'right' => _layout.move(current, current, DockEdge.right),
                'down' => _layout.move(current, current, DockEdge.bottom),
                'close' => _layout.close(current),
                _ => () {
                  _layout.open(tab, near: current);
                  return true;
                }(),
              };
              if (ok) _changed();
            },
            itemBuilder: (_) => [
              if (g.tabs.length > 1) ...[
                PopupMenuItem(
                  value: ('right', current),
                  child: const Text('Partir a la derecha'),
                ),
                PopupMenuItem(
                  value: ('down', current),
                  child: const Text('Partir abajo'),
                ),
              ],
              if (widget.tabs[current]?.closable ?? false)
                PopupMenuItem(
                  value: ('close', current),
                  child: Text('Cerrar «${widget.tabs[current]!.title}»'),
                ),
              if (missing.isNotEmpty) const PopupMenuDivider(),
              for (final t in missing)
                PopupMenuItem(
                  value: ('open', t.id),
                  child: Row(
                    children: [
                      Icon(t.icon, size: 16),
                      const SizedBox(width: 8),
                      Text('Abrir «${t.title}» aquí'),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  final StageDockTab tab;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  const _TabChip({
    required this.tab,
    required this.active,
    required this.onTap,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = active ? palette.textPrimary : palette.textTertiary;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: active ? palette.background : null,
        border: Border(
          top: BorderSide(
            color: active ? palette.accent : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(tab.icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            tab.title,
            style: AppTypography.caption(palette).copyWith(color: color),
          ),
          if (onClose != null) ...[
            const SizedBox(width: 2),
            InkResponse(
              key: ValueKey('dock-close-${tab.id}'),
              radius: 16,
              onTap: onClose,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.close, size: 14, color: palette.textTertiary),
              ),
            ),
          ],
        ],
      ),
    );
    return Draggable<String>(
      data: tab.id,
      feedback: Material(
        color: palette.surface,
        elevation: 4,
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(height: 28, child: chip),
      ),
      child: InkWell(
        key: ValueKey('dock-tab-${tab.id}'),
        onTap: onTap,
        child: chip,
      ),
    );
  }
}

/// El cuerpo de un grupo, que recibe pestañas: en el centro se unen al
/// grupo; cerca de un borde lo parten.
class _DropArea extends StatefulWidget {
  final DockTabs group;
  final void Function(String tab, DockEdge edge) onDrop;
  final Widget child;

  const _DropArea({
    required this.group,
    required this.onDrop,
    required this.child,
  });

  @override
  State<_DropArea> createState() => _DropAreaState();
}

class _DropAreaState extends State<_DropArea> {
  DockEdge? _edge;

  DockEdge _edgeAt(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return DockEdge.center;
    final p = box.globalToLocal(global);
    final s = box.size;
    final fx = p.dx / s.width;
    final fy = p.dy / s.height;
    // El borde más cercano, si está en su cuarto.
    final near = <(double, DockEdge)>[
      (fx, DockEdge.left),
      (1 - fx, DockEdge.right),
      (fy, DockEdge.top),
      (1 - fy, DockEdge.bottom),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return near.first.$1 < 0.25 ? near.first.$2 : DockEdge.center;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          !(widget.group.tabs.length == 1 &&
              widget.group.tabs.contains(d.data)),
      onMove: (d) {
        final e = _edgeAt(d.offset + const Offset(20, 14));
        if (e != _edge) setState(() => _edge = e);
      },
      onLeave: (_) => setState(() => _edge = null),
      onAcceptWithDetails: (d) {
        final e = _edge ?? DockEdge.center;
        setState(() => _edge = null);
        widget.onDrop(d.data, e);
      },
      builder: (context, candidate, _) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (candidate.isNotEmpty && _edge != null)
            IgnorePointer(
              child: FractionallySizedBox(
                alignment: switch (_edge!) {
                  DockEdge.left => Alignment.centerLeft,
                  DockEdge.right => Alignment.centerRight,
                  DockEdge.top => Alignment.topCenter,
                  DockEdge.bottom => Alignment.bottomCenter,
                  DockEdge.center => Alignment.center,
                },
                widthFactor: _edge == DockEdge.left || _edge == DockEdge.right
                    ? 0.5
                    : 1,
                heightFactor: _edge == DockEdge.top || _edge == DockEdge.bottom
                    ? 0.5
                    : 1,
                child: Container(
                  decoration: BoxDecoration(
                    color: palette.accent.withValues(alpha: 0.15),
                    border: Border.all(color: palette.accent, width: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
