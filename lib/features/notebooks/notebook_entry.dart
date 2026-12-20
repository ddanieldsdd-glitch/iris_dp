import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_snackbar.dart';
import 'notebook_links.dart';
import 'notebook_models.dart';
import 'notebook_page_editor.dart';
import 'notebook_sheets.dart';
import 'notebook_store.dart';
import 'notebooks_screen.dart';

export 'notebook_sheets.dart' show NotebookThumb;

/// Los cuadernos del proyecto, vivos: los comparten todas las entradas.
final notebookDataProvider = StreamProvider.autoDispose
    .family<NotebookData, int>(
      (ref, projectId) =>
          NotebookStore(ref.watch(databaseProvider)).watch(projectId),
    );

/// Cómo empieza una página.
enum NotebookStart { blank, paste, text }

/// Dónde van las páginas de una escena: a su apartado en «Planta de cámara
/// y luz».
NotebookPlace notebookScenePlace(Scene scene, {List<NotebookLink>? links}) {
  final link = notebookSceneLink(scene);
  return NotebookPlace(
    area: NotebookArea.plan,
    sectionFor: link,
    links: links ?? [?link],
  );
}

NotebookPlace notebookSitePlace(LocationSite site, {LocationBasePlan? set}) =>
    NotebookPlace(
      area: site.uid == null ? NotebookArea.general : NotebookArea.site,
      siteUid: site.uid,
      notebookName: site.name,
      sectionFor: set?.uid == null
          ? null
          : NotebookLink(
              type: NotebookLinkType.set,
              uid: set!.uid!,
              label: set.locationName,
            ),
      links: [
        if (set?.uid != null)
          NotebookLink(
            type: NotebookLinkType.set,
            uid: set!.uid!,
            label: set.locationName,
          ),
        if (site.uid != null)
          NotebookLink(
            type: NotebookLinkType.site,
            uid: site.uid!,
            label: site.name,
          ),
      ],
    );

/// Crea una página en [place] y la abre.
Future<void> startNotebookPage(
  BuildContext context,
  AppDatabase db,
  int projectId, {
  required NotebookPlace place,
  NotebookStart start = NotebookStart.blank,
}) async {
  final page = await createNotebookPage(
    context,
    db,
    projectId,
    place: place,
    start: start,
  );
  // Una nota rápida no abre el folio: se apunta y se sigue.
  if (page == null || start == NotebookStart.text || !context.mounted) return;
  await openNotebookPage(context, db, page);
}

/// Crea una página en [place]: en blanco, con la imagen copiada o con un
/// texto escrito a teclado. Nulo si se cancela.
Future<NotebookPageRow?> createNotebookPage(
  BuildContext context,
  AppDatabase db,
  int projectId, {
  required NotebookPlace place,
  NotebookStart start = NotebookStart.blank,
}) async {
  final store = NotebookStore(db);
  try {
    final NotebookPageRow page;
    switch (start) {
      case NotebookStart.blank:
        page = await store.createPage(projectId, place: place);
      case NotebookStart.paste:
        // Antes de crear nada: sin imagen no hay página.
        final picked = await readPastedImage(context);
        if (picked == null) return null;
        final created = await store.createPage(projectId, place: place);
        final box = await store.addImage(
          projectId,
          ownerUid: created.uid,
          bytes: picked.bytes,
          extension: picked.extension,
          source: picked.source,
        );
        if (box == null) {
          await store.deletePage(projectId, created.uid);
          if (context.mounted) {
            AppSnackBar.show(
              context,
              'Esa imagen no se puede leer.',
              isError: true,
            );
          }
          return null;
        }
        // Casi a todo el ancho, con sitio para apuntar debajo.
        final width = (0.55 / (box.ratio * NotebookStore.portrait)).clamp(
          0.2,
          0.9,
        );
        final height = width * box.ratio * NotebookStore.portrait;
        await store.saveDrawing(
          created,
          NotebookStore.blankDocument().copyWith(
            boxes: [box.copyWith(width: width, y: 0.04 + height / 2)],
          ),
        );
        page = created;
      case NotebookStart.text:
        final text = await _askText(context);
        if (text == null || text.trim().isEmpty) return null;
        page = await store.createPage(
          projectId,
          place: place,
          document: notebookTextDocument(text.trim()),
        );
        if (context.mounted) AppSnackBar.show(context, 'Nota guardada.');
    }
    return page;
  } catch (_) {
    if (context.mounted) {
      AppSnackBar.show(context, 'No se pudo crear la página.', isError: true);
    }
    rethrow;
  }
}

/// Lleva un fragmento del guion a una página de su escena.
Future<void> startNotebookFromScript(
  BuildContext context,
  AppDatabase db,
  int projectId, {
  required String text,
  Scene? scene,
}) async {
  final label = scene == null ? 'Guion literario' : notebookSceneLabel(scene);
  final link = NotebookLink(
    type: NotebookLinkType.script,
    uid: scene?.uid ?? '',
    label: label,
    text: text,
  );
  final page = await NotebookStore(db).createPage(
    projectId,
    place: scene == null
        ? NotebookPlace(area: NotebookArea.general, links: [link])
        : notebookScenePlace(scene, links: [link]),
    title: label,
    document: notebookTextDocument(text, fillArgb: 0xFFFFF3B0),
  );
  if (context.mounted) await openNotebookPage(context, db, page);
}

Future<String?> _askText(BuildContext context) async {
  final controller = TextEditingController();
  final palette = context.palette;
  final text = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: palette.surfaceElevated,
      title: Text('Nota rápida', style: AppTypography.titleMedium(palette)),
      content: SizedBox(
        width: 480,
        child: TextField(
          controller: controller,
          autofocus: true,
          minLines: 5,
          maxLines: 14,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Escribe o dicta lo que se te ocurra',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('Guardar'),
        ),
      ],
    ),
  );
  controller.dispose();
  return text;
}

/// Botón de cuaderno de una pantalla, una escena, un plano o un set: enseña
/// las páginas vinculadas y deja empezar otra ahí mismo.
class NotebookButton extends ConsumerWidget {
  final int projectId;
  final NotebookPlace place;

  /// De qué son las páginas que se enseñan; vacío = las del cuaderno.
  final List<NotebookLink> links;
  final String title;
  final double iconSize;
  final Color? color;

  /// Solo el icono, sin el hueco de un botón normal: para las columnas
  /// estrechas del guion técnico.
  final bool compact;

  const NotebookButton({
    super.key,
    required this.projectId,
    required this.place,
    required this.title,
    this.links = const [],
    this.iconSize = 24,
    this.color,
    this.compact = false,
  });

  List<NotebookPageRow> _pages(NotebookData data) {
    final uid = place.notebookUid ?? place.area.uid(siteUid: place.siteUid);
    return links.isNotEmpty
        ? data.linkedTo(links)
        : uid == null
        ? const []
        : data.pagesOf(uid);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final count = ref.watch(
      notebookDataProvider(
        projectId,
      ).select((d) => d.hasValue ? _pages(d.requireValue).length : 0),
    );
    final tooltip = count == 0
        ? 'Cuaderno'
        : 'Cuaderno · ${count == 1 ? '1 página' : '$count páginas'}';
    final icon = Badge(
      isLabelVisible: count > 0,
      label: Text('$count'),
      backgroundColor: palette.accent,
      child: Icon(
        Icons.auto_stories_outlined,
        size: iconSize,
        color: color ?? palette.textSecondary,
      ),
    );
    if (compact) {
      return Tooltip(
        message: tooltip,
        child: InkResponse(
          onTap: () => _open(context),
          radius: 14,
          child: icon,
        ),
      );
    }
    return IconButton(
      tooltip: tooltip,
      icon: icon,
      onPressed: () => _open(context),
    );
  }

  Future<void> _open(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.palette.surfaceElevated,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (_) => _NotebookSheet(
      button: this,
      // Las páginas se abren desde la pantalla, no desde la hoja, que ya se
      // habrá cerrado.
      screenContext: context,
    ),
  );
}

class _NotebookSheet extends ConsumerWidget {
  final NotebookButton button;
  final BuildContext screenContext;

  const _NotebookSheet({required this.button, required this.screenContext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final db = ref.watch(databaseProvider);
    final projectId = button.projectId;
    final data =
        ref.watch(notebookDataProvider(projectId)).valueOrNull ??
        const NotebookData();
    final pages = button._pages(data);

    void start(NotebookStart how) {
      Navigator.pop(context);
      startNotebookPage(
        screenContext,
        db,
        projectId,
        place: button.place,
        start: how,
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    button.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.titleMedium(palette),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    NotebooksScreen.open(screenContext, projectId: projectId);
                  },
                  child: const Text('Todos los cuadernos'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            NotebookStartRow(onStart: start),
            const SizedBox(height: AppSpacing.md),
            if (pages.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  'Aún no hay páginas aquí.',
                  textAlign: TextAlign.center,
                  style: AppTypography.caption(palette),
                ),
              )
            else
              SizedBox(
                height: 220,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: pages.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, i) => SizedBox(
                    width: 136,
                    child: NotebookPageCard(
                      page: pages[i],
                      onTap: () {
                        Navigator.pop(context);
                        openNotebookPage(screenContext, db, pages[i]);
                      },
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Las tres formas de empezar: dibujar, pegar o escribir.
class NotebookStartRow extends StatelessWidget {
  final void Function(NotebookStart start) onStart;

  const NotebookStartRow({super.key, required this.onStart});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      FilledButton.icon(
        onPressed: () => onStart(NotebookStart.blank),
        icon: const Icon(Icons.draw_outlined, size: 18),
        label: const Text('Página nueva'),
      ),
      OutlinedButton.icon(
        onPressed: () => onStart(NotebookStart.paste),
        icon: const Icon(Icons.content_paste, size: 18),
        label: const Text('Pegar imagen'),
      ),
      OutlinedButton.icon(
        onPressed: () => onStart(NotebookStart.text),
        icon: const Icon(Icons.keyboard_outlined, size: 18),
        label: const Text('Nota escrita'),
      ),
    ],
  );
}

/// Miniatura de una página con su título, sus marcas y sus vínculos.
class NotebookPageCard extends StatelessWidget {
  final NotebookPageRow page;
  final VoidCallback onTap;

  /// Dónde está («Planta de cámara y luz · Esc 12»), en las búsquedas.
  final String? where;
  final Widget? menu;

  const NotebookPageCard({
    super.key,
    required this.page,
    required this.onTap,
    this.where,
    this.menu,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final path = page.imagePath;
    final links = page.links;
    final note = where ?? links.map((l) => l.text ?? l.label).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Material(
            color: const Color(0xFFFCFCFA),
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (path != null && File(path).existsSync())
                    Ink.image(
                      image: ResizeImage(NotebookThumb(File(path)), width: 420),
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                    )
                  else
                    const Center(
                      child: Icon(
                        Icons.cloud_download_outlined,
                        color: Colors.black26,
                      ),
                    ),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Row(
                      children: [
                        if (page.toClean)
                          const _Mark(
                            'Por pasar a limpio',
                            Icons.auto_fix_high_outlined,
                            Color(0xFFFFB300),
                          ),
                        if (page.question)
                          const _Mark(
                            'Duda',
                            Icons.help_outline,
                            Color(0xFFE5484D),
                          ),
                      ],
                    ),
                  ),
                  if (menu != null) Positioned(right: 0, top: 0, child: menu!),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          page.displayTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.bodyMedium(palette),
        ),
        Text(
          note,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.caption(palette),
        ),
      ],
    );
  }
}

class _Mark extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;

  const _Mark(this.label, this.icon, this.color);

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Icon(icon, size: 13, color: Colors.white),
    ),
  );
}
