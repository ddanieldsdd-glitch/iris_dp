import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/utils/pdf_safe_image.dart';
import 'annotation_boxes.dart';
import 'annotation_canvas.dart';
import 'annotation_document.dart';
import 'annotation_layers.dart';

/// Pasa un documento de dibujo a PNG (viñeta de storyboard, PDF…).
abstract final class AnnotationRaster {
  static Future<Uint8List> toPng(
    AnnotationDocument document, {
    required Size size,
    Color? background = Colors.white,
  }) async {
    final image = await _draw(document, size, background);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('No se pudo generar la imagen');
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// En JPEG, para un PDF: mucho más ligero, y se comprime fuera del hilo de
  /// la interfaz.
  static Future<Uint8List> toJpeg(
    AnnotationDocument document, {
    required Size size,
  }) async {
    final image = await _draw(document, size, Colors.white);
    final ByteData? data;
    final int width = image.width, height = image.height;
    try {
      data = await image.toByteData();
    } finally {
      image.dispose();
    }
    if (data == null) throw StateError('No se pudo generar la imagen');
    return PdfSafeImage.encodeJpeg(data, width, height);
  }

  static Future<ui.Image> _draw(
    AnnotationDocument document,
    Size size,
    Color? background,
  ) async {
    // La parte aplanada de las capas tiene que estar leída para pintarla.
    await BakedLayerImages.ensure(document);
    await AnnotationImageFiles.ensure(document);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (background != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = background);
    }
    AnnotationPainter(document: document).paint(canvas, size);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(size.width.round(), size.height.round());
    } finally {
      picture.dispose();
    }
  }
}
