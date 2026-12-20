import 'package:flutter/widgets.dart';

import 'annotation_document.dart';

/// De dónde sale la imagen que se coloca en el folio.
enum SheetImageSource { paste, pick, moodboard }

/// Guarda una imagen elegida por el usuario y la devuelve lista para
/// colocar, o nulo si se cancela.
typedef SheetImagePicker =
    Future<AnnotationBox?> Function(
      BuildContext context,
      SheetImageSource source,
    );

/// Una hoja de un cuaderno, sin su dibujo.
class NotebookSheetPage {
  final String uid;
  final String title;
  final double aspectRatio;

  /// Cambia cada vez que se guarda el dibujo, aquí o en otro equipo.
  final String revision;

  /// Apartado en el que está (nulo: suelta).
  final String? section;
  final bool toClean;
  final bool question;

  const NotebookSheetPage({
    required this.uid,
    required this.title,
    required this.aspectRatio,
    required this.revision,
    this.section,
    this.toClean = false,
    this.question = false,
  });
}

/// Las hojas de un cuaderno abierto. El folio no sabe de la base: habla con
/// esto. Avisa cuando cambian las hojas o su orden.
abstract class NotebookPages implements Listenable {
  String get name;
  List<NotebookSheetPage> get pages;

  /// El dibujo de la hoja, o nulo si aún no ha llegado a este equipo.
  AnnotationDocument? read(String uid);

  /// La última imagen guardada de la hoja.
  ImageProvider? thumbnail(String uid);

  /// Guarda solo los trazos, mientras se dibuja.
  Future<void> autosave(String uid, AnnotationDocument document);

  /// Guarda la hoja entera y devuelve su nueva revisión.
  Future<String> save(String uid, AnnotationDocument document);

  /// Añade una hoja en blanco detrás de [uid], con su mismo papel.
  Future<String> addAfter(String uid);
  Future<String> duplicate(String uid);
  Future<void> delete(String uid);
  Future<void> restore(String uid);

  /// Pone [uid] delante de [before] (nulo: la última).
  Future<void> move(String uid, {String? before});

  /// Título, marcas y vínculos de la hoja.
  Widget header(BuildContext context, String uid);

  SheetImagePicker picker(String uid);

  /// Enseña el cuaderno por apartados; devuelve la hoja elegida.
  Future<String?> organize(BuildContext context);

  /// Elegir hojas y sacarlas en PDF.
  Future<void> export(BuildContext context);

  /// La pone el folio: guarda lo pendiente antes de salir a otra pantalla.
  Future<bool> Function()? flush;
}
