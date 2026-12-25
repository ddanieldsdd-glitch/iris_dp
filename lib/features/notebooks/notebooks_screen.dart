import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_layout.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_snackbar.dart';
import '../camera_plan/floor_plan_repository.dart';
import '../camera_plan/plan_sketch.dart';
import 'notebook_entry.dart';
import 'notebook_export_screen.dart';
import 'notebook_links.dart';
import 'notebook_models.dart';
import 'notebook_page_editor.dart';
import 'notebook_store.dart';

enum _Filter { all, toClean, question }

/// La estantería: todos los cuadernos del proyecto, el volcado rápido y el
/// buscador de todo lo apuntado.
class NotebooksScreen extends ConsumerStatefulWidget {
  final int projectId;

  const NotebooksScreen({super.key, required this.projectId});

  static Future<void> open(BuildContext context, {required int projectId}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NotebooksScreen(projectId: projectId),
        ),
      );

  @override
  ConsumerState<NotebooksScreen> createState() => _NotebooksScreenState();
}

class _NotebooksScreenState extends ConsumerState<NotebooksScreen> {
  String _query = '';
  _Filter _filter = _Filter.all;

  late final Stream<List<LocationSite>> _sites = ref
      .read(databaseProvider)
      .watchSitesForProject(widget.projectId);

  AppDatabase get _db => ref.read(databaseProvider);
  int get _projectId => widget.projectId;

  Future<void> _newNotebook() async {
    final name = await askNotebookName(
      context,
      title: 'Cuaderno nuevo',
      hint: 'p. ej. Equipo eléctrico',
    );
    if (name == null || name.isEmpty) return;
    final uid = await NotebookStore(_db).ensureNotebook(
      _projectId,
      NotebookPlace(area: NotebookArea.custom, notebookName: name),
    );
    if (!mounted) return;
    // Directo a su primera hoja.
    await startNotebookPage(
      context,
      _db,
      _projectId,
      place: NotebookPlace(area: NotebookArea.custom, notebookUid: uid),
    );
  }

  void _openBook(String uid, NotebookPlace place, String name) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NotebookScreen(
            projectId: _projectId,
            notebookUid: uid,
            place: place,
            name: name,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final data =
        ref.watch(notebookDataProvider(_projectId)).valueOrNull ??
        const NotebookData();
    final gutter = AppLayout.gutter(context, regular: AppSpacing.lg);
    final searching = _query.trim().isNotEmpty || _filter != _Filter.all;
    final toClean = data.pages.where((p) => p.toClean).length;
    final questions = data.pages.where((p) => p.question).length;

    Widget chip(_Filter filter, String label, int count) => FilterChip(
      label: Text('$label · $count'),
      selected: _filter == filter,
      onSelected: (on) => setState(() => _filter = on ? filter : _Filter.all),
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text('Cuadernos', style: AppTypography.titleLarge(palette)),
        actions: [
          if (data.pages.isNotEmpty)
            IconButton(
              tooltip: 'Exportar en PDF',
              icon: const Icon(Icons.ios_share),
              onPressed: () =>
                  NotebookExportScreen.open(context, projectId: _projectId),
            ),
          IconButton(
            tooltip: 'Cuaderno nuevo',
            icon: const Icon(Icons.add),
            onPressed: _newNotebook,
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, AppSpacing.md, gutter, 0),
            sliver: SliverList.list(
              children: [
                TextField(
                  key: const ValueKey('notebook-search'),
                  decoration: const InputDecoration(
                    hintText: 'Buscar en todo lo apuntado',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
                const SizedBox(height: AppSpacing.md),
                NotebookStartRow(
                  onStart: (start) => startNotebookPage(
                    context,
                    _db,
                    _projectId,
                    place: NotebookPlace.inbox,
                    start: start,
                  ),
                ),
                if (toClean + questions > 0 || _filter != _Filter.all) ...[
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      chip(_Filter.toClean, 'Por pasar a limpio', toClean),
                      chip(_Filter.question, 'Dudas', questions),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
              ],
            ),
          ),
          if (searching)
            ..._results(data, palette, gutter)
          else ...[
            ..._recent(data, palette, gutter),
            StreamBuilder<List<LocationSite>>(
              stream: _sites,
              builder: (_, sites) =>
                  _shelf(data, sites.data ?? const [], palette, gutter),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
        ],
      ),
    );
  }

  Widget _title(String text, AppPalette palette, double gutter) =>
      SliverPadding(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpacing.sm),
        sliver: SliverToBoxAdapter(
          child: Text(text, style: AppTypography.label(palette)),
        ),
      );

  List<Widget> _results(NotebookData data, AppPalette palette, double gutter) {
    final pages = [
      for (final page in searchNotebookPages(
        data.pages,
        _query,
        notebooks: data.notebooks,
        sections: data.sections,
      ))
        if (switch (_filter) {
          _Filter.all => true,
          _Filter.toClean => page.toClean,
          _Filter.question => page.question,
        })
          page,
    ];
    return [
      _title(
        pages.isEmpty
            ? 'Nada con eso. Se busca en títulos, textos, vínculos y '
                  'apartados; lo escrito a mano, todavía no.'
            : pages.length == 1
            ? '1 página'
            : '${pages.length} páginas',
        palette,
        gutter,
      ),
      if (pages.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpacing.sm),
          sliver: SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.ios_share, size: 18),
                label: const Text('Sacar estas en PDF'),
                onPressed: () => NotebookExportScreen.open(
                  context,
                  projectId: _projectId,
                  among: {for (final p in pages) p.uid},
                ),
              ),
            ),
          ),
        ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverGrid.builder(
          gridDelegate: _pageGrid,
          itemCount: pages.length,
          itemBuilder: (_, i) {
            final page = pages[i];
            return NotebookPageCard(
              page: page,
              where: [
                data.notebook(page.notebookUid)?.name,
                data.section(page.sectionUid)?.name,
              ].whereType<String>().join(' · '),
              onTap: () => openNotebookPage(context, _db, page),
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _recent(NotebookData data, AppPalette palette, double gutter) {
    if (data.pages.isEmpty) return const [];
    // Cuadernos, no hojas sueltas: de esas puede haber cientos.
    final books = recentNotebooks(data);
    if (books.length < 2) return const [];
    return [
      _title('Los últimos', palette, gutter),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 210,
          child: ListView.separated(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            scrollDirection: Axis.horizontal,
            itemCount: books.length.clamp(0, 6),
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (_, i) => SizedBox(
              width: 140,
              child: NotebookCover.of(
                books[i],
                onTap: () =>
                    openNotebookPage(context, _db, lastNotebookPage(books[i])),
              ),
            ),
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
    ];
  }

  Widget _shelf(
    NotebookData data,
    List<LocationSite> sites,
    AppPalette palette,
    double gutter,
  ) {
    final places = <(NotebookPlace, String)>[
      (NotebookPlace.inbox, NotebookArea.inbox.label),
      for (final area in const [
        NotebookArea.general,
        NotebookArea.plan,
        NotebookArea.gear,
      ])
        (NotebookPlace(area: area), area.label),
      for (final site in sites)
        if (site.uid != null) (notebookSitePlace(site), site.name),
    ];
    final fixed = {
      for (final (place, _) in places) place.area.uid(siteUid: place.siteUid),
    };
    for (final book in data.notebooks) {
      if (fixed.contains(book.uid)) continue;
      places.add((
        NotebookPlace(
          area: book.kind,
          notebookUid: book.uid,
          siteUid: book.siteUid,
        ),
        book.name,
      ));
    }
    return SliverMainAxisGroup(
      slivers: [
        _title('Estantería', palette, gutter),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              mainAxisExtent: 224,
            ),
            itemCount: places.length,
            itemBuilder: (_, i) {
              final (place, fallback) = places[i];
              final uid =
                  place.notebookUid ?? place.area.uid(siteUid: place.siteUid)!;
              final book = data.notebook(uid);
              // Una localización sigue el nombre que tiene ahora.
              final name = place.area == NotebookArea.site
                  ? fallback
                  : book?.name ?? fallback;
              return NotebookCover(
                key: ValueKey('book-$uid'),
                area: place.area,
                color: book?.color ?? place.area.color,
                name: name,
                pages: data.pagesOf(uid),
                // Se entra a escribir por la última hoja tocada, o por la
                // primera si está sin empezar; los apartados, desde dentro.
                onTap: () {
                  final pages = data.pagesOf(uid);
                  if (pages.isEmpty) {
                    startNotebookPage(context, _db, _projectId, place: place);
                  } else {
                    openNotebookPage(context, _db, _lastOf(pages));
                  }
                },
                onLongPress: () => _openBook(uid, place, name),
              );
            },
          ),
        ),
      ],
    );
  }
}

const _pageGrid = SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 190,
  mainAxisSpacing: 18,
  crossAxisSpacing: 16,
  mainAxisExtent: 270,
);

NotebookPageRow _lastOf(List<NotebookPageRow> pages) =>
    pages.reduce((a, b) => a.updatedAt.compareTo(b.updatedAt) >= 0 ? a : b);

/// Un cuaderno con sus hojas.
typedef NotebookWithPages = ({NotebookRow book, List<NotebookPageRow> pages});

/// La hoja por la que se entra: la última tocada.
NotebookPageRow lastNotebookPage(NotebookWithPages book) => _lastOf(book.pages);

/// Los cuadernos con algo escrito, el último tocado primero.
List<NotebookWithPages> recentNotebooks(NotebookData data) {
  final books = <NotebookWithPages>[
    for (final book in data.notebooks)
      if (data.pagesOf(book.uid) case final pages when pages.isNotEmpty)
        (book: book, pages: pages),
  ];
  return books..sort(
    (a, b) =>
        lastNotebookPage(b).updatedAt.compareTo(lastNotebookPage(a).updatedAt),
  );
}

/// La portada de un cuaderno: su lomo de color y su última página.
class NotebookCover extends StatelessWidget {
  final NotebookArea area;
  final Color color;
  final String name;
  final List<NotebookPageRow> pages;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const NotebookCover({
    super.key,
    required this.area,
    required this.color,
    required this.name,
    required this.pages,
    required this.onTap,
    this.onLongPress,
  });

  NotebookCover.of(NotebookWithPages book, {super.key, required this.onTap})
    : area = book.book.kind,
      color = book.book.color,
      name = book.book.name,
      pages = book.pages,
      onLongPress = null;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final last = pages.isEmpty ? null : _lastOf(pages);
    final path = last?.imagePath;
    final empty = pages.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Material(
            color: empty
                ? color.withValues(alpha: 0.14)
                : const Color(0xFFFCFCFA),
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(4),
                right: Radius.circular(12),
              ),
              side: BorderSide(color: palette.divider),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 14, color: color),
                  Expanded(
                    child: path != null && File(path).existsSync()
                        ? Ink.image(
                            image: ResizeImage(
                              NotebookThumb(File(path)),
                              width: 420,
                            ),
                            fit: BoxFit.cover,
                            alignment: Alignment.topCenter,
                          )
                        : Icon(area.icon, size: 40, color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (!empty) ...[
              Icon(area.icon, size: 14, color: color),
              const SizedBox(width: 5),
            ],
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodyMedium(palette),
              ),
            ),
          ],
        ),
        Text(
          empty
              ? 'Sin empezar'
              : pages.length == 1
              ? '1 página'
              : '${pages.length} páginas',
          style: AppTypography.caption(palette),
        ),
      ],
    );
  }
}

/// Un cuaderno abierto: sus apartados y sus páginas, que se ordenan
/// arrastrándolas.
class NotebookScreen extends ConsumerStatefulWidget {
  final int projectId;
  final String notebookUid;
  final NotebookPlace place;
  final String name;

  /// Abierta desde el propio cuaderno: elegir una hoja vuelve a él con ella.
  final bool picking;

  const NotebookScreen({
    super.key,
    required this.projectId,
    required this.notebookUid,
    required this.place,
    required this.name,
    this.picking = false,
  });

  @override
  ConsumerState<NotebookScreen> createState() => _NotebookScreenState();
}

/// Un apartado que se enseña: uno creado o el de un set sin empezar.
typedef _Section = ({String? uid, String name, NotebookLink? link});

class _NotebookScreenState extends ConsumerState<NotebookScreen> {
  late final AppDatabase _db = ref.read(databaseProvider);
  late final NotebookStore _store = NotebookStore(_db);
  late final Stream<List<LocationBasePlan>> _sets = _db
      .watchLocationsForProject(widget.projectId);
  late final Stream<List<LocationSite>> _sites = _db.watchSitesForProject(
    widget.projectId,
  );
  late final Stream<List<LightSetup>> _setups = _db.watchLightSetupsForProject(
    widget.projectId,
  );

  int get _projectId => widget.projectId;
  String get _uid => widget.notebookUid;

  NotebookPlace _placeFor(_Section? section) => NotebookPlace(
    area: widget.place.area,
    notebookUid: _uid,
    siteUid: widget.place.siteUid,
    notebookName: widget.name,
    sectionUid: section?.uid,
    sectionFor: section?.uid == null ? section?.link : null,
    links: [?section?.link, ...widget.place.links],
  );

  Future<void> _openPage(NotebookPageRow page) async => widget.picking
      ? Navigator.pop(context, page.uid)
      : await openNotebookPage(context, _db, page);

  Future<void> _start(
    NotebookPlace place, [
    NotebookStart start = NotebookStart.blank,
  ]) async {
    if (!widget.picking) {
      return startNotebookPage(
        context,
        _db,
        _projectId,
        place: place,
        start: start,
      );
    }
    final page = await createNotebookPage(
      context,
      _db,
      _projectId,
      place: place,
      start: start,
    );
    if (page != null && start != NotebookStart.text && mounted) {
      Navigator.pop(context, page.uid);
    }
  }

  Future<void> _addSection() async {
    final name = await askNotebookName(
      context,
      title: 'Apartado nuevo',
      hint: 'p. ej. Exterior noche',
    );
    if (name == null || name.isEmpty) return;
    await _store.ensureNotebook(_projectId, _placeFor(null));
    await _store.addSection(_projectId, _uid, name: name);
  }

  Future<void> _onBook(String action, NotebookRow book) async {
    if (action == 'rename') {
      final name = await askNotebookName(
        context,
        title: 'Renombrar el cuaderno',
        initial: book.name,
      );
      if (name == null || name.isEmpty) return;
      return _store.renameNotebook(_projectId, _uid, name);
    }
    final ok = await _confirm(
      '¿Eliminar «${book.name}»?',
      'Sus páginas no se borran: pasan a «Sin ordenar».',
    );
    if (!ok) return;
    await _store.deleteNotebook(_projectId, _uid);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _onSection(String action, NotebookSectionRow section) async {
    if (action == 'rename') {
      final name = await askNotebookName(
        context,
        title: 'Renombrar el apartado',
        initial: section.name,
      );
      if (name == null || name.isEmpty) return;
      return _store.renameSection(_projectId, section.uid, name);
    }
    final ok = await _confirm(
      '¿Eliminar el apartado «${section.name}»?',
      'Sus páginas se quedan en el cuaderno, sin apartado.',
    );
    if (ok) await _store.deleteSection(_projectId, section.uid);
  }

  Future<bool> _confirm(String title, String detail) async {
    final palette = context.palette;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: palette.surfaceElevated,
            title: Text(title),
            content: Text(detail),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Eliminar'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final data =
        ref.watch(notebookDataProvider(_projectId)).valueOrNull ??
        const NotebookData();
    final book = data.notebook(_uid);
    final own = widget.place.area != NotebookArea.custom;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(
          own ? widget.name : book?.name ?? widget.name,
          style: AppTypography.titleLarge(palette),
        ),
        actions: [
          if (data.pagesOf(_uid).isNotEmpty)
            IconButton(
              tooltip: 'Exportar en PDF',
              icon: const Icon(Icons.ios_share),
              onPressed: () => NotebookExportScreen.open(
                context,
                projectId: _projectId,
                notebookUid: _uid,
              ),
            ),
          IconButton(
            tooltip: 'Apartado nuevo',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _addSection,
          ),
          if (!own && book != null)
            PopupMenuButton<String>(
              color: palette.surfaceElevated,
              onSelected: (action) => _onBook(action, book),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Renombrar')),
                PopupMenuItem(value: 'delete', child: Text('Eliminar')),
              ],
            ),
        ],
      ),
      body: StreamBuilder<List<LocationSite>>(
        stream: _sites,
        builder: (_, sites) => StreamBuilder<List<LocationBasePlan>>(
          stream: _sets,
          builder: (_, sets) => _body(
            data,
            palette,
            _siteSets(sites.data ?? const [], sets.data ?? const []),
          ),
        ),
      ),
    );
  }

  /// Los sets de la localización del cuaderno: sus apartados de partida.
  List<LocationBasePlan> _siteSets(
    List<LocationSite> sites,
    List<LocationBasePlan> sets,
  ) {
    if (widget.place.siteUid == null) return const [];
    final site = sites.where((s) => s.uid == widget.place.siteUid).firstOrNull;
    return [
      for (final s in sets)
        if (site != null && s.siteId == site.id && s.uid != null) s,
    ];
  }

  Widget _body(
    NotebookData data,
    AppPalette palette,
    List<LocationBasePlan> siteSets,
  ) {
    final gutter = AppLayout.gutter(context, regular: AppSpacing.lg);
    final rows = data.sectionsOf(_uid);
    final pages = data.pagesOf(_uid);
    final known = {for (final s in rows) s.uid};
    final started = {for (final s in rows) s.linkUid};
    final loose = [
      for (final p in pages)
        if (!known.contains(p.sectionUid)) p,
    ];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, AppSpacing.md, gutter, 0),
          sliver: SliverToBoxAdapter(
            child: NotebookStartRow(
              onStart: (start) => _start(_placeFor(null), start),
            ),
          ),
        ),
        if (pages.length > 1)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, AppSpacing.sm, gutter, 0),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Mantén pulsada una página para moverla de sitio.',
                style: AppTypography.caption(palette),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
        if (loose.isNotEmpty) _grid(loose, gutter),
        for (final s in rows)
          ..._section(
            (
              uid: s.uid,
              name: s.name,
              link: s.linkUid == null
                  ? null
                  : NotebookLink(
                      type: s.linkType == 'scene'
                          ? NotebookLinkType.scene
                          : NotebookLinkType.set,
                      uid: s.linkUid!,
                      label: s.name,
                    ),
            ),
            [
              for (final p in pages)
                if (p.sectionUid == s.uid) p,
            ],
            palette,
            gutter,
            row: s,
          ),
        for (final set in siteSets)
          if (!started.contains(set.uid))
            ..._section(
              (
                uid: null,
                name: set.locationName,
                link: NotebookLink(
                  type: NotebookLinkType.set,
                  uid: set.uid!,
                  label: set.locationName,
                ),
              ),
              const [],
              palette,
              gutter,
            ),
        if (widget.place.area == NotebookArea.plan) _sketches(palette, gutter),
        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
      ],
    );
  }

  List<Widget> _section(
    _Section section,
    List<NotebookPageRow> pages,
    AppPalette palette,
    double gutter, {
    NotebookSectionRow? row,
  }) => [
    SliverPadding(
      padding: EdgeInsets.fromLTRB(gutter, AppSpacing.md, gutter, 8),
      sliver: SliverToBoxAdapter(
        child: DragTarget<NotebookPageRow>(
          onWillAcceptWithDetails: (d) => d.data.sectionUid != section.uid,
          onAcceptWithDetails: (d) => _moveToSection(d.data, section),
          builder: (_, over, _) => Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              color: over.isEmpty
                  ? palette.surfaceElevated
                  : palette.accent.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  section.link?.type.icon ?? Icons.folder_outlined,
                  size: 16,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    section.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyMedium(palette),
                  ),
                ),
                if (pages.isNotEmpty)
                  Text(
                    '${pages.length}',
                    style: AppTypography.caption(palette),
                  ),
                IconButton(
                  tooltip: 'Página nueva en «${section.name}»',
                  icon: const Icon(Icons.add, size: 20),
                  onPressed: () => _start(_placeFor(section)),
                ),
                if (row != null)
                  PopupMenuButton<String>(
                    color: palette.surfaceElevated,
                    icon: const Icon(Icons.more_horiz, size: 20),
                    onSelected: (action) => action == 'pdf'
                        ? NotebookExportScreen.open(
                            context,
                            projectId: _projectId,
                            notebookUid: _uid,
                            chosen: {for (final p in pages) p.uid},
                          )
                        : _onSection(action, row),
                    itemBuilder: (_) => [
                      if (pages.isNotEmpty)
                        const PopupMenuItem(
                          value: 'pdf',
                          child: Text('Exportar en PDF'),
                        ),
                      const PopupMenuItem(
                        value: 'rename',
                        child: Text('Renombrar'),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Eliminar'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    if (pages.isNotEmpty) _grid(pages, gutter),
  ];

  Future<void> _moveToSection(NotebookPageRow page, _Section section) async {
    final uid =
        section.uid ??
        await _store.addSection(
          _projectId,
          _uid,
          name: section.name,
          link: section.link,
        );
    await _store.movePage(
      _projectId,
      page.uid,
      notebookUid: _uid,
      sectionUid: uid,
    );
  }

  Widget _grid(List<NotebookPageRow> pages, double gutter) => SliverPadding(
    padding: EdgeInsets.symmetric(horizontal: gutter),
    sliver: SliverGrid.builder(
      gridDelegate: _pageGrid,
      itemCount: pages.length,
      itemBuilder: (_, i) => _page(pages[i]),
    ),
  );

  Widget _page(NotebookPageRow page) {
    final palette = context.palette;
    final card = NotebookPageCard(
      page: page,
      onTap: () => _openPage(page),
      menu: PopupMenuButton<String>(
        tooltip: 'Opciones de la página',
        color: palette.surfaceElevated,
        icon: const Icon(Icons.more_vert, size: 20, color: Colors.black54),
        onSelected: (action) => _onPage(action, page),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'title', child: Text('Título…')),
          const PopupMenuItem(value: 'link', child: Text('Vincular…')),
          const PopupMenuItem(
            value: 'move',
            child: Text('Llevar a otro sitio…'),
          ),
          PopupMenuItem(
            value: 'clean',
            child: Text(
              page.toClean ? 'Ya está pasada a limpio' : 'Por pasar a limpio',
            ),
          ),
          PopupMenuItem(
            value: 'question',
            child: Text(page.question ? 'Duda resuelta' : 'Tengo una duda'),
          ),
          const PopupMenuItem(value: 'delete', child: Text('Eliminar')),
        ],
      ),
    );
    return DragTarget<NotebookPageRow>(
      onWillAcceptWithDetails: (d) => d.data.uid != page.uid,
      onAcceptWithDetails: (d) =>
          _store.placeBefore(_projectId, d.data.uid, page.uid),
      builder: (_, over, _) => LongPressDraggable<NotebookPageRow>(
        data: page,
        feedback: Opacity(
          opacity: 0.85,
          child: SizedBox(
            width: 120,
            height: 170,
            child: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child:
                  page.imagePath != null && File(page.imagePath!).existsSync()
                  ? Image.file(
                      File(page.imagePath!),
                      cacheWidth: 360,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                    )
                  : const SizedBox.expand(),
            ),
          ),
        ),
        childWhenDragging: Opacity(opacity: 0.3, child: card),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                width: 3,
                color: over.isEmpty ? Colors.transparent : palette.accent,
              ),
            ),
          ),
          child: Padding(padding: const EdgeInsets.only(left: 4), child: card),
        ),
      ),
    );
  }

  Future<void> _onPage(String action, NotebookPageRow page) async {
    switch (action) {
      case 'title':
        final title = await askNotebookName(
          context,
          title: 'Título de la página',
          initial: page.title,
        );
        if (title != null) {
          await _store.updatePage(_projectId, page.uid, title: title);
        }
      case 'link':
        final link = await pickNotebookLink(context, _db, _projectId);
        if (link == null || page.links.any(link.sameAs)) return;
        await _store.updatePage(
          _projectId,
          page.uid,
          links: [...page.links, link],
        );
      case 'move':
        await moveNotebookPage(context, _db, page);
      case 'clean':
        await _store.updatePage(_projectId, page.uid, toClean: !page.toClean);
      case 'question':
        await _store.updatePage(_projectId, page.uid, question: !page.question);
      case 'delete':
        await _store.deletePage(_projectId, page.uid);
        if (!mounted) return;
        AppSnackBar.show(
          context,
          'Página eliminada.',
          actionLabel: 'Deshacer',
          onAction: () => _store.restorePage(_projectId, page.uid),
        );
    }
  }

  /// Los bocetos de planta a mano, que siguen viviendo con sus plantas.
  Widget _sketches(AppPalette palette, double gutter) =>
      StreamBuilder<List<LightSetup>>(
        stream: _setups,
        builder: (_, snapshot) {
          final sketches = [
            for (final s in snapshot.data ?? const <LightSetup>[])
              if (s.kind == LightSetupKind.sketchFreehand) s,
          ];
          if (sketches.isEmpty) {
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          }
          return SliverMainAxisGroup(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, AppSpacing.lg, gutter, 8),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    'Bocetos de planta a mano',
                    style: AppTypography.label(palette),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 240,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    mainAxisExtent: 190,
                  ),
                  itemCount: sketches.length,
                  itemBuilder: (_, i) {
                    final path = sketches[i].sketchImagePath;
                    return InkWell(
                      onTap: () => openPlanSketch(context, sketches[i]),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: ColoredBox(
                                color: Colors.white,
                                child: path != null && File(path).existsSync()
                                    ? Image(
                                        image: ResizeImage(
                                          NotebookThumb(File(path)),
                                          width: 480,
                                        ),
                                        fit: BoxFit.cover,
                                      )
                                    : const Icon(
                                        Icons.draw_outlined,
                                        color: Colors.black26,
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            sketches[i].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyMedium(palette),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      );
}

/// Elige cuaderno y apartado y lleva allí la página.
Future<void> moveNotebookPage(
  BuildContext context,
  AppDatabase db,
  NotebookPageRow page,
) async {
  final store = NotebookStore(db);
  final projectId = page.projectId;
  final data = await store.load(projectId);
  final sites = await db.watchSitesForProject(projectId).first;
  if (!context.mounted) return;
  final palette = context.palette;
  final options =
      <({String label, bool section, Future<void> Function() go})>[];
  void addBook(NotebookPlace place, String name) {
    final uid = place.notebookUid ?? place.area.uid(siteUid: place.siteUid)!;
    options.add((
      label: name,
      section: false,
      go: () async => store.movePage(
        projectId,
        page.uid,
        notebookUid: await store.ensureNotebook(projectId, place),
      ),
    ));
    for (final s in data.sectionsOf(uid)) {
      options.add((
        label: s.name,
        section: true,
        go: () => store.movePage(
          projectId,
          page.uid,
          notebookUid: uid,
          sectionUid: s.uid,
        ),
      ));
    }
  }

  final seen = <String>{};
  for (final area in const [
    NotebookArea.general,
    NotebookArea.plan,
    NotebookArea.gear,
  ]) {
    addBook(NotebookPlace(area: area), area.label);
    seen.add(area.uid()!);
  }
  for (final site in sites) {
    if (site.uid == null) continue;
    addBook(notebookSitePlace(site), site.name);
    seen.add(NotebookArea.site.uid(siteUid: site.uid)!);
  }
  for (final book in data.notebooks) {
    if (seen.contains(book.uid)) continue;
    addBook(NotebookPlace(area: book.kind, notebookUid: book.uid), book.name);
  }
  final go = await showDialog<Future<void> Function()>(
    context: context,
    builder: (ctx) => SimpleDialog(
      backgroundColor: palette.surfaceElevated,
      title: Text(
        'Llevar «${page.displayTitle}» a…',
        style: AppTypography.titleMedium(palette),
      ),
      children: [
        for (final option in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, option.go),
            padding: EdgeInsets.fromLTRB(option.section ? 52 : 24, 9, 24, 9),
            child: Text(
              option.label,
              style: option.section
                  ? AppTypography.caption(palette)
                  : AppTypography.bodyMedium(palette),
            ),
          ),
      ],
    ),
  );
  await go?.call();
}
