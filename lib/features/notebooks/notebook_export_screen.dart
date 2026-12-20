import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_layout.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/export_cancel.dart';
import '../../core/utils/share_origin.dart';
import '../../core/utils/user_error.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../shared/annotations/sketch_pad.dart';
import '../export_center/export_runner.dart';
import 'notebook_models.dart';
import 'notebook_pdf.dart';
import 'notebook_sheets.dart' show NotebookThumb;
import 'notebook_store.dart';

/// Elegir qué hojas salen en PDF: un cuaderno, unos apartados, hojas sueltas
/// o lo encontrado al buscar.
class NotebookExportScreen extends ConsumerStatefulWidget {
  final int projectId;

  /// Solo las hojas de este cuaderno; nulo, las de todos.
  final String? notebookUid;

  /// Solo entre estas hojas (lo encontrado al buscar).
  final Set<String>? among;

  /// Las que salen marcadas; nulo, todas.
  final Set<String>? chosen;

  const NotebookExportScreen({
    super.key,
    required this.projectId,
    this.notebookUid,
    this.among,
    this.chosen,
  });

  static Future<void> open(
    BuildContext context, {
    required int projectId,
    String? notebookUid,
    Set<String>? among,
    Set<String>? chosen,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => NotebookExportScreen(
        projectId: projectId,
        notebookUid: notebookUid,
        among: among,
        chosen: chosen,
      ),
    ),
  );

  @override
  ConsumerState<NotebookExportScreen> createState() =>
      _NotebookExportScreenState();
}

typedef _Group = ({String? book, String? section, List<NotebookPageRow> pages});

class _NotebookExportScreenState extends ConsumerState<NotebookExportScreen> {
  late final AppDatabase _db = ref.read(databaseProvider);
  late final NotebookStore _store = NotebookStore(_db);
  NotebookData? _data;
  String _project = '';
  List<_Group> _groups = const [];
  Set<String> _chosen = {};

  /// Hojas cuyo dibujo aún no ha llegado a este equipo.
  Set<String> _pending = const {};
  bool _index = true;
  bool _footer = true;

  bool _working = false;
  bool _cancelled = false;
  final ValueNotifier<double?> _progress = ValueNotifier(null);

  /// Lo último montado: verlo y luego guardarlo no lo monta dos veces.
  (String, Uint8List)? _last;
  static int _serial = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelled = true;
    _progress.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final project = await _db.getProject(widget.projectId);
    await _store.registerImages(widget.projectId);
    final data = await _store.load(widget.projectId);
    if (!mounted) return;
    final groups = <_Group>[];
    final books = [
      for (final book in data.notebooks)
        if (widget.notebookUid == null || book.uid == widget.notebookUid) book,
    ];
    for (final book in books) {
      for (final page in data.pagesOf(book.uid)) {
        if (widget.among?.contains(page.uid) == false) continue;
        final section = data.section(page.sectionUid);
        final last = groups.lastOrNull;
        if (last != null &&
            last.pages.last.notebookUid == book.uid &&
            last.pages.last.sectionUid == page.sectionUid) {
          last.pages.add(page);
        } else {
          groups.add((
            book: books.length > 1 && last?.pages.last.notebookUid != book.uid
                ? book.name
                : null,
            section: section?.name,
            pages: [page],
          ));
        }
      }
    }
    final all = {
      for (final g in groups)
        for (final p in g.pages) p.uid,
    };
    setState(() {
      _project = project?.name ?? '';
      _data = data;
      _groups = groups;
      _pending = {
        for (final g in groups)
          for (final p in g.pages)
            if (p.imagePath != null && !isEditableSketch(p.imagePath!)) p.uid,
      };
      _chosen = widget.chosen?.intersection(all) ?? all;
    });
  }

  String get _key => [...(_chosen.toList()..sort()), _index, _footer].join('|');

  Future<Uint8List> _build() async {
    final key = _key;
    final last = _last;
    if (last != null && last.$1 == key) return last.$2;
    final bytes = await ExportCancel.run(
      () => _cancelled,
      () => NotebookPdf(_store, _data!, _project).build(
        {..._chosen},
        index: _index,
        footer: _footer,
        onProgress: (done, total) {
          if (!_cancelled) _progress.value = done / total;
        },
      ),
    );
    _last = (key, bytes);
    return bytes;
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_working) return;
    setState(() => _working = true);
    _progress.value = null;
    try {
      await job();
    } on ExportCancelled {
      // Se ha salido de la pantalla.
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, userFriendlyError(e));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _preview() => _run(() async {
    final bytes = await _build();
    if (!mounted) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Vista previa')),
            body: PdfViewer.data(
              bytes,
              sourceName: 'cuaderno_${++_serial}.pdf',
              params: const PdfViewerParams(margin: 12),
            ),
          ),
        ),
      ),
    );
  });

  Future<void> _export() => _run(() async {
    final path = await ExportRunner.save([
      ExportFile(_fileName, 'pdf', _build),
    ], shareOrigin: shareOrigin(context));
    if (mounted && path != null) {
      AppSnackBar.show(context, 'Guardado en $path');
    }
  });

  String get _fileName {
    final pages = NotebookPdf.ordered(_data!, _chosen);
    final books = {for (final p in pages) p.notebookUid};
    final sections = {for (final p in pages) p.sectionUid};
    return exportFileName([
      _project,
      if (books.length == 1)
        _data!.notebook(books.single)?.name ?? ''
      else
        'Cuadernos',
      if (books.length == 1 && sections.length == 1)
        _data!.section(sections.single)?.name ?? '',
      if (pages.length == 1) pages.single.displayTitle,
    ]);
  }

  void _toggle(Iterable<NotebookPageRow> pages, bool on) => setState(() {
    final uids = {for (final p in pages) p.uid};
    _chosen = on ? {..._chosen, ...uids} : _chosen.difference(uids);
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final data = _data;
    final gutter = AppLayout.gutter(context, regular: AppSpacing.lg);
    final total = _groups.fold(0, (n, g) => n + g.pages.length);
    final pending = data == null ? 0 : _chosen.intersection(_pending).length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(
          'Exportar en PDF',
          style: AppTypography.titleMedium(palette),
        ),
        actions: [
          if (total > 0)
            TextButton(
              onPressed: _working
                  ? null
                  : () => _toggle([
                      for (final g in _groups) ...g.pages,
                    ], _chosen.length < total),
              child: Text(_chosen.length < total ? 'Todas' : 'Ninguna'),
            ),
        ],
      ),
      body: data == null
          ? const Center(child: CircularProgressIndicator())
          : total == 0
          ? Center(
              child: Text(
                'Todavía no hay hojas en los cuadernos.',
                style: AppTypography.bodyMedium(palette),
              ),
            )
          : AbsorbPointer(
              absorbing: _working,
              child: CustomScrollView(
                slivers: [
                  for (final group in _groups) ..._group(group, gutter),
                  const SliverToBoxAdapter(
                    child: SizedBox(height: AppSpacing.lg),
                  ),
                ],
              ),
            ),
      bottomNavigationBar: total == 0
          ? null
          : Material(
              color: palette.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 10),
                  child: _bottom(palette, pending),
                ),
              ),
            ),
    );
  }

  Widget _bottom(AppPalette palette, int pending) {
    final n = _chosen.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pending > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              pending == 1
                  ? 'Una hoja aún se está bajando: puede salir incompleta.'
                  : '$pending hojas aún se están bajando: pueden salir '
                        'incompletas.',
              style: AppTypography.caption(palette),
            ),
          ),
        if (_working)
          ValueListenableBuilder(
            valueListenable: _progress,
            builder: (_, value, _) => LinearProgressIndicator(value: value),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            FilterChip(
              label: const Text('Índice'),
              selected: _index && n > 1,
              onSelected: _working || n < 2
                  ? null
                  : (on) => setState(() => _index = on),
            ),
            FilterChip(
              label: const Text('Título y número al pie'),
              selected: _footer,
              onSelected: _working
                  ? null
                  : (on) => setState(() => _footer = on),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                n == 1 ? '1 hoja' : '$n hojas',
                style: AppTypography.bodyMedium(palette),
              ),
            ),
            OutlinedButton(
              onPressed: _working || n == 0 ? null : _preview,
              child: const Text('Ver'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _working || n == 0 ? null : _export,
              icon: const Icon(Icons.ios_share, size: 18),
              label: const Text('Exportar'),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _group(_Group group, double gutter) {
    final palette = context.palette;
    final on = group.pages.where((p) => _chosen.contains(p.uid)).length;
    final all = on == group.pages.length;
    final name = group.section ?? (group.book == null ? 'Hojas' : 'Sueltas');
    return [
      if (group.book != null)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, AppSpacing.lg, gutter, 0),
          sliver: SliverToBoxAdapter(
            child: Text(group.book!, style: AppTypography.titleMedium(palette)),
          ),
        ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter - 8),
        sliver: SliverToBoxAdapter(
          child: CheckboxListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            controlAffinity: ListTileControlAffinity.leading,
            tristate: true,
            value: all
                ? true
                : on == 0
                ? false
                : null,
            onChanged: (_) => _toggle(group.pages, !all),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            secondary: Text(
              '$on de ${group.pages.length}',
              style: AppTypography.caption(palette),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 130,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: 182,
          ),
          itemCount: group.pages.length,
          itemBuilder: (_, i) => _page(group.pages[i], palette),
        ),
      ),
    ];
  }

  Widget _page(NotebookPageRow page, AppPalette palette) {
    final on = _chosen.contains(page.uid);
    final path = page.imagePath;
    return Semantics(
      key: ValueKey('export-${page.uid}'),
      button: true,
      selected: on,
      label: page.displayTitle,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggle([page], !on),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Opacity(
                opacity: on ? 1 : 0.45,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      color: const Color(0xFFFCFCFA),
                      foregroundDecoration: BoxDecoration(
                        border: Border.all(
                          color: on ? palette.accent : palette.divider,
                          width: on ? 2 : 1,
                        ),
                      ),
                      child: path != null && File(path).existsSync()
                          ? Image(
                              image: ResizeImage(
                                NotebookThumb(File(path)),
                                width: 360,
                              ),
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox.expand(),
                            )
                          : null,
                    ),
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Icon(
                        on ? Icons.check_circle : Icons.circle_outlined,
                        color: on ? palette.accent : Colors.black45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              page.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.caption(palette),
            ),
          ],
        ),
      ),
    );
  }
}
