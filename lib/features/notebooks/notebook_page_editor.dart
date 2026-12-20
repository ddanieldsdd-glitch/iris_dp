import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/database/app_database.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/clipboard_image_reader.dart';
import '../../core/utils/photo_source_picker.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../shared/annotations/annotation_document.dart';
import '../../shared/annotations/notebook_sheet.dart';
import '../../shared/annotations/sketch_sheet_screen.dart';
import '../camera_plan/plan_image_widgets.dart';
import 'notebook_links.dart';
import 'notebook_models.dart';
import 'notebook_sheets.dart';
import 'notebook_store.dart';

/// Abre el cuaderno de [page] por esa hoja. Se baja de hoja en hoja, se
/// añaden y se dibuja en cualquiera sin salir; todo se guarda solo.
Future<void> openNotebookPage(
  BuildContext context,
  AppDatabase db,
  NotebookPageRow page,
) async {
  final pages = NotebookSheets(db, page.projectId, page.notebookUid);
  try {
    await pages.start();
    if (!context.mounted || pages.pages.isEmpty) return;
    await SketchSheetScreen.openNotebook(context, pages: pages, page: page.uid);
  } finally {
    pages.dispose();
  }
}

/// Una imagen lista para copiar al proyecto.
typedef PickedImage = ({Uint8List bytes, String extension, String source});

/// Lee la imagen copiada; si no hay, lo dice y devuelve nulo.
Future<PickedImage?> readPastedImage(BuildContext context) async {
  final payload = (await ClipboardImageReader.read()).payload;
  if (payload != null) {
    return (
      bytes: payload.bytes,
      extension: payload.extension,
      source: 'paste',
    );
  }
  if (context.mounted) {
    AppSnackBar.show(context, 'No hay ninguna imagen copiada.');
  }
  return null;
}

Future<PickedImage?> _readFile(String? path, String source) async {
  if (path == null || !File(path).existsSync()) return null;
  return (
    bytes: await File(path).readAsBytes(),
    extension: p.extension(path),
    source: source,
  );
}

/// Coloca imágenes en una página o en un boceto a mano ([ownerUid]).
SheetImagePicker notebookImagePicker(
  AppDatabase db,
  int projectId, {
  required String ownerUid,
}) => (context, source) async {
  final PickedImage? picked;
  switch (source) {
    case SheetImageSource.paste:
      picked = await readPastedImage(context);
    case SheetImageSource.pick:
      final paths = await PhotoSourcePicker.pickImages(
        context,
        allowMultiple: false,
      );
      picked = await _readFile(paths.firstOrNull, 'file_picker');
    case SheetImageSource.moodboard:
      final image = await pickMoodboardImage(context, db, projectId);
      picked = await _readFile(image?.imagePath, 'moodboard');
  }
  if (picked == null) return null;
  final box = await NotebookStore(db).addImage(
    projectId,
    ownerUid: ownerUid,
    bytes: picked.bytes,
    extension: picked.extension,
    source: picked.source,
  );
  if (box == null && context.mounted) {
    AppSnackBar.show(context, 'Esa imagen no se puede leer.', isError: true);
  }
  return box;
};

/// Pide un texto corto (el nombre de un cuaderno, una página…).
Future<String?> askNotebookName(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
}) async {
  final palette = context.palette;
  final controller = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: palette.surfaceElevated,
      title: Text(title, style: AppTypography.titleMedium(palette)),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: const Text('Aceptar'),
        ),
      ],
    ),
  );
  controller.dispose();
  return name;
}

/// Título, marcas y vínculos de la página, en la barra del folio.
class NotebookPageHeader extends StatefulWidget {
  final AppDatabase db;
  final NotebookPageRow page;

  /// Guarda lo pendiente antes de ir a otra pantalla, desde la que se puede
  /// volver a abrir esta misma hoja.
  final Future<bool> Function()? beforeLeaving;

  const NotebookPageHeader({
    super.key,
    required this.db,
    required this.page,
    this.beforeLeaving,
  });

  @override
  State<NotebookPageHeader> createState() => _NotebookPageHeaderState();
}

class _NotebookPageHeaderState extends State<NotebookPageHeader> {
  late NotebookPageRow _page = widget.page;

  @override
  void didUpdateWidget(NotebookPageHeader old) {
    super.didUpdateWidget(old);
    if (widget.page != old.page) _page = widget.page;
  }

  NotebookStore get _store => NotebookStore(widget.db);

  Future<void> _update({
    String? title,
    List<NotebookLink>? links,
    bool? toClean,
    bool? question,
  }) async {
    await _store.updatePage(
      _page.projectId,
      _page.uid,
      title: title,
      links: links,
      toClean: toClean,
      question: question,
    );
    final fresh = await _store.page(_page.projectId, _page.uid);
    if (fresh != null && mounted) setState(() => _page = fresh);
  }

  Future<void> _rename() async {
    final title = await askNotebookName(
      context,
      title: 'Título de la página',
      initial: _page.title,
      hint: 'p. ej. Secuencia del incendio',
    );
    if (title != null) await _update(title: title);
  }

  Future<void> _link() async {
    final link = await pickNotebookLink(context, widget.db, _page.projectId);
    if (link == null || _page.links.any(link.sameAs)) return;
    await _update(links: [..._page.links, link]);
  }

  Future<void> _onLink(NotebookLink link, String action) async {
    if (action == 'open') {
      await widget.beforeLeaving?.call();
      if (!mounted) return;
      return openNotebookLink(context, widget.db, _page.projectId, link);
    }
    await _update(
      links: [
        for (final l in _page.links)
          if (!l.sameAs(link)) l,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const light = Colors.white70;
    Widget flag(
      String label,
      IconData icon,
      bool on,
      Color color, {
      required VoidCallback onTap,
    }) => IconButton(
      tooltip: label,
      isSelected: on,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
      icon: Icon(icon, size: 20, color: on ? color : light),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Tooltip(
            message: 'Cambiar el título',
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: _rename,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: Text(
                    _page.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.titleMedium(
                      palette,
                    ).copyWith(color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
          flag(
            'Por pasar a limpio',
            Icons.auto_fix_high_outlined,
            _page.toClean,
            const Color(0xFFFFB300),
            onTap: () => _update(toClean: !_page.toClean),
          ),
          flag(
            'Tengo una duda',
            Icons.help_outline,
            _page.question,
            const Color(0xFFFF6B6B),
            onTap: () => _update(question: !_page.question),
          ),
          for (final link in _page.links)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: PopupMenuButton<String>(
                tooltip: link.text ?? link.label,
                color: palette.surfaceElevated,
                onSelected: (action) => _onLink(link, action),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'open', child: Text('Abrir')),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text('Quitar el vínculo'),
                  ),
                ],
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(link.type.icon, size: 14, color: light),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          link.text ?? link.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.caption(
                            palette,
                          ).copyWith(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          TextButton.icon(
            onPressed: _link,
            icon: const Icon(Icons.add_link, size: 18),
            label: const Text('Vincular'),
          ),
        ],
      ),
    );
  }
}

/// Una página nueva con un texto ya escrito arriba.
AnnotationDocument notebookTextDocument(String text, {int? fillArgb}) =>
    NotebookStore.blankDocument().copyWith(
      boxes: [
        AnnotationBox(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          text: text,
          x: 0.5,
          // Por el centro: el alto depende de cuánto texto hay.
          y: (0.06 + notebookTextHeight(text) / 2).clamp(0.06, 0.5),
          width: 0.86,
          fillArgb: fillArgb,
        ),
      ],
    );

/// Alto aproximado del texto en una página vertical (0–1).
double notebookTextHeight(String text) {
  const charsPerLine = 72;
  final lines = text
      .split('\n')
      .fold<int>(0, (n, line) => n + 1 + line.length ~/ charsPerLine);
  return lines * 0.022 * 1.35 * NotebookStore.portrait;
}
