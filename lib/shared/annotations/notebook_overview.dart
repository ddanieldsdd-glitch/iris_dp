import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import 'notebook_sheet.dart';

/// Todas las hojas del cuaderno a la vista: tocar una la abre, mantenerla
/// pulsada y arrastrarla la cambia de sitio.
class NotebookOverview extends StatefulWidget {
  final NotebookPages pages;
  final String? current;
  final VoidCallback onClose;
  final ValueChanged<String> onOpen;
  final ValueChanged<String?> onAdd;
  final ValueChanged<String> onDuplicate;
  final ValueChanged<String> onDelete;
  final VoidCallback onExport;
  final VoidCallback onSections;

  const NotebookOverview({
    super.key,
    required this.pages,
    required this.current,
    required this.onClose,
    required this.onOpen,
    required this.onAdd,
    required this.onDuplicate,
    required this.onDelete,
    required this.onExport,
    required this.onSections,
  });

  @override
  State<NotebookOverview> createState() => _NotebookOverviewState();
}

class _NotebookOverviewState extends State<NotebookOverview> {
  static const _gap = 18.0;

  final _scroll = ScrollController();
  final _gridKey = GlobalKey();
  Timer? _edgeTimer;
  double _edgeSpeed = 0;

  /// Dónde caería la hoja que se arrastra: junto a [uid], antes o después.
  ({String uid, bool after})? _drop;

  @override
  void dispose() {
    _edgeTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Cerca del borde, la cuadrícula sigue bajando o subiendo.
  void _onDrag(DragUpdateDetails details) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final y = box.globalToLocal(details.globalPosition).dy;
    const edge = 80.0;
    _edgeSpeed = y < edge
        ? -(edge - y) / edge
        : y > box.size.height - edge
        ? (y - box.size.height + edge) / edge
        : 0;
    if (_edgeSpeed == 0) {
      _stopEdge();
    } else {
      _edgeTimer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        if (!_scroll.hasClients) return;
        final position = _scroll.position;
        _scroll.jumpTo(
          (position.pixels + _edgeSpeed.clamp(-1.5, 1.5) * 12).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      });
    }
  }

  void _stopEdge() {
    _edgeTimer?.cancel();
    _edgeTimer = null;
  }

  void _endDrag() {
    _stopEdge();
    if (_drop != null) setState(() => _drop = null);
  }

  Future<void> _move(String uid, ({String uid, bool after}) to) async {
    final pages = widget.pages.pages;
    final rest = [
      for (final page in pages)
        if (page.uid != uid) page,
    ];
    final at = rest.indexWhere((p) => p.uid == to.uid);
    if (at < 0) return;
    final index = to.after ? at + 1 : at;
    if (index == pages.indexWhere((p) => p.uid == uid)) return;
    if (!to.after) return widget.pages.move(uid, before: to.uid);
    if (index == rest.length) return widget.pages.move(uid);
    if (rest[index].section == rest[at].section) {
      return widget.pages.move(uid, before: rest[index].uid);
    }
    // La última de un apartado: se queda en él, no en el siguiente.
    await widget.pages.move(uid, before: to.uid);
    await widget.pages.move(to.uid, before: uid);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: widget.pages,
      builder: (context, _) {
        final pages = widget.pages.pages;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: const Color(0xFF1E1F21),
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Volver a la hoja',
                    color: Colors.white,
                    icon: const Icon(Icons.arrow_back),
                    onPressed: widget.onClose,
                  ),
                  Expanded(
                    child: Text(
                      '${widget.pages.name} · '
                      '${pages.length == 1 ? '1 hoja' : '${pages.length} hojas'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.titleMedium(
                        palette,
                      ).copyWith(color: Colors.white),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Ver por apartados',
                    color: Colors.white70,
                    icon: const Icon(Icons.bookmarks_outlined),
                    onPressed: widget.onSections,
                  ),
                  IconButton(
                    tooltip: 'Exportar en PDF',
                    color: Colors.white70,
                    icon: const Icon(Icons.ios_share),
                    onPressed: widget.onExport,
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                key: _gridKey,
                builder: (context, box) {
                  final phone = box.maxWidth < 600;
                  final side = phone ? 14.0 : 28.0;
                  return GridView.builder(
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(side, 18, side, 40),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: phone ? 150 : 210,
                      mainAxisSpacing: _gap,
                      crossAxisSpacing: _gap,
                      childAspectRatio: 0.62,
                    ),
                    itemCount: pages.length + 1,
                    itemBuilder: (context, i) => i == pages.length
                        ? _buildAdd(pages)
                        : _buildCell(palette, pages[i], i),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAdd(List<NotebookSheetPage> pages) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => widget.onAdd(pages.lastOrNull?.uid),
    child: Column(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: AspectRatio(
              aspectRatio: pages.lastOrNull?.aspectRatio ?? 0.707,
              child: Material(
                color: Colors.white10,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                  side: const BorderSide(color: Colors.white24),
                ),
                child: const Center(
                  child: Icon(Icons.add, size: 34, color: Colors.white70),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(
          height: 44,
          child: Center(
            child: Text('Añadir hoja', style: TextStyle(color: Colors.white70)),
          ),
        ),
      ],
    ),
  );

  Widget _buildCell(AppPalette palette, NotebookSheetPage page, int i) {
    final drop = _drop?.uid == page.uid ? _drop : null;
    return DragTarget<String>(
      key: ValueKey('vista-${page.uid}'),
      onWillAcceptWithDetails: (details) => details.data != page.uid,
      onMove: (details) {
        final box = _cellBox(page.uid);
        if (box == null || details.data == page.uid) return;
        final x = box.globalToLocal(details.offset).dx;
        final next = (uid: page.uid, after: x > box.size.width / 2);
        if (_drop != next) setState(() => _drop = next);
      },
      onLeave: (_) {
        if (_drop?.uid == page.uid) setState(() => _drop = null);
      },
      onAcceptWithDetails: (details) {
        final to = _drop;
        _endDrag();
        if (to != null) unawaited(_move(details.data, to));
      },
      builder: (context, _, _) => Stack(
        key: _cellKeys.putIfAbsent(page.uid, GlobalKey.new),
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          LongPressDraggable<String>(
            data: page.uid,
            delay: const Duration(milliseconds: 220),
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragUpdate: _onDrag,
            onDragEnd: (_) => _endDrag(),
            onDraggableCanceled: (_, _) => _endDrag(),
            feedback: FractionalTranslation(
              translation: const Offset(-0.5, -0.5),
              child: Opacity(
                opacity: 0.9,
                child: SizedBox(
                  width: 130,
                  height: 130 / page.aspectRatio,
                  child: _buildSheet(palette, page, lifted: true),
                ),
              ),
            ),
            childWhenDragging: Opacity(
              opacity: 0.25,
              child: _buildPage(palette, page, i),
            ),
            child: _buildPage(palette, page, i),
          ),
          if (drop != null)
            Positioned(
              left: drop.after ? null : -_gap / 2 - 2,
              right: drop.after ? -_gap / 2 - 2 : null,
              top: 0,
              bottom: 44,
              width: 4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  final Map<String, GlobalKey> _cellKeys = {};

  RenderBox? _cellBox(String uid) =>
      _cellKeys[uid]?.currentContext?.findRenderObject() as RenderBox?;

  Widget _buildSheet(
    AppPalette palette,
    NotebookSheetPage page, {
    bool lifted = false,
  }) {
    final image = widget.pages.thumbnail(page.uid);
    final active = page.uid == widget.current;
    return Container(
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: active ? palette.accent : Colors.white24,
          width: active ? 3 : 1,
        ),
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFCFCFA),
        borderRadius: BorderRadius.circular(6),
        boxShadow: [
          BoxShadow(
            color: Colors.black54,
            blurRadius: lifted ? 20 : 8,
            offset: Offset(0, lifted ? 8 : 3),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: image == null
          ? const SizedBox.expand()
          : Image(
              // Ya viene reducida: volver a reducirla no se puede.
              image: image,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.expand(),
            ),
    );
  }

  Widget _buildPage(AppPalette palette, NotebookSheetPage page, int i) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: AspectRatio(
                aspectRatio: page.aspectRatio,
                child: GestureDetector(
                  onTap: () => widget.onOpen(page.uid),
                  child: _buildSheet(palette, page),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${i + 1} · ${page.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: Colors.white),
                      ),
                      if (page.section != null)
                        Text(
                          page.section!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.caption(
                            palette,
                          ).copyWith(color: Colors.white54),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Opciones de la hoja ${i + 1}',
                  color: palette.surfaceElevated,
                  padding: EdgeInsets.zero,
                  icon: const Icon(
                    Icons.more_horiz,
                    size: 18,
                    color: Colors.white70,
                  ),
                  onSelected: (action) => switch (action) {
                    'add' => widget.onAdd(page.uid),
                    'copy' => widget.onDuplicate(page.uid),
                    _ => widget.onDelete(page.uid),
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'add', child: Text('Añadir detrás')),
                    PopupMenuItem(value: 'copy', child: Text('Duplicar')),
                    PopupMenuItem(value: 'delete', child: Text('Eliminar')),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
}
