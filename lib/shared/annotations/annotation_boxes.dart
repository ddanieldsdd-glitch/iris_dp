import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'annotation_document.dart';
import 'annotation_layers.dart';

/// Por dónde se coge una caja seleccionada.
enum AnnotationBoxHandle { scale, width, rotate }

/// Pinta y mide las cajas del folio (imágenes y textos colocados). Van sobre
/// el papel y debajo de todos los trazos: se puede apuntar encima.
abstract final class AnnotationBoxes {
  /// Tamaño mínimo de una caja, en fracción del ancho del folio.
  static const minWidth = 0.04;

  static const _blue = Color(0xFF2997FF);

  static Offset center(AnnotationBox box, Size size) =>
      Offset(box.x * size.width, box.y * size.height);

  /// Ancho y alto en píxeles de un folio de [size].
  static Size boxSize(AnnotationBox box, Size size) {
    final w = box.width * size.width;
    if (!box.isText) return Size(w, w * box.ratio);
    final painter = _layout(box, size, w);
    final h = painter.height + 2 * _pad(box, size);
    painter.dispose();
    return Size(w, h);
  }

  static double _fontSize(AnnotationBox box, Size size) =>
      math.max(1, box.fontSize * size.width);

  /// Margen del texto dentro de su caja y letra con la que se pinta: los usa
  /// también el campo con el que se escribe sobre la hoja.
  static double textPad(AnnotationBox box, Size size) => _pad(box, size);

  static TextStyle textStyle(AnnotationBox box, Size size) => TextStyle(
    inherit: false,
    textBaseline: TextBaseline.alphabetic,
    color: Color(box.colorArgb),
    fontSize: _fontSize(box, size),
    height: 1.35,
  );

  /// La caja con otro texto: crece hacia abajo, con su borde de arriba quieto.
  static AnnotationBox withText(AnnotationBox box, Size size, String text) {
    final next = box.copyWith(text: text);
    if (size.isEmpty) return next;
    final grown = boxSize(next, size).height - boxSize(box, size).height;
    final shift = _rotate(Offset(0, grown / 2), box.rotation);
    return next.copyWith(
      x: box.x + shift.dx / size.width,
      y: box.y + shift.dy / size.height,
    );
  }

  static double _pad(AnnotationBox box, Size size) =>
      _fontSize(box, size) * (box.fillArgb == null ? 0.2 : 0.6);

  static TextPainter _layout(AnnotationBox box, Size size, double width) =>
      TextPainter(
        text: TextSpan(text: box.text, style: textStyle(box, size)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(1, width - 2 * _pad(box, size)));

  /// Los renglones de un texto tal como se pintan: qué dice cada uno y dónde
  /// cae dentro de la caja sin girar, con el origen en su esquina.
  static List<(String, Rect)> textLines(AnnotationBox box, Size size) {
    final pad = _pad(box, size);
    final painter = _layout(box, size, box.width * size.width);
    final lines = <(String, Rect)>[];
    for (final line in painter.computeLineMetrics()) {
      final rect = Rect.fromLTWH(
        line.left + pad,
        line.baseline - line.ascent + pad,
        line.width,
        line.height,
      );
      final range = painter.getLineBoundary(
        painter.getPositionForOffset(
          Offset(line.left + 0.1, line.baseline - line.ascent / 2),
        ),
      );
      final text = range.textInside(box.text).trim();
      if (text.isNotEmpty && line.width > 0) lines.add((text, rect));
    }
    painter.dispose();
    return lines;
  }

  static Offset _rotate(Offset v, double angle) {
    final c = math.cos(angle), s = math.sin(angle);
    return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
  }

  /// [point] visto desde la caja sin girar, con el origen en su centro.
  static Offset toLocal(AnnotationBox box, Size size, Offset point) =>
      _rotate(point - center(box, size), -box.rotation);

  static bool contains(AnnotationBox box, Size size, Offset point) {
    final local = toLocal(box, size, point);
    final s = boxSize(box, size);
    return local.dx.abs() <= s.width / 2 && local.dy.abs() <= s.height / 2;
  }

  /// Caja recta que encierra la caja girada.
  static Rect bounds(AnnotationBox box, Size size) {
    final s = boxSize(box, size);
    final c = center(box, size);
    final cos = math.cos(box.rotation).abs();
    final sin = math.sin(box.rotation).abs();
    return Rect.fromCenter(
      center: c,
      width: s.width * cos + s.height * sin,
      height: s.width * sin + s.height * cos,
    );
  }

  /// Dónde están los tiradores, en píxeles del folio.
  static List<(AnnotationBoxHandle, Offset)> handles(
    AnnotationBox box,
    Size size,
  ) {
    final s = boxSize(box, size);
    final c = center(box, size);
    Offset at(double dx, double dy) =>
        c + _rotate(Offset(dx, dy), box.rotation);
    final w = s.width / 2, h = s.height / 2;
    return [
      (AnnotationBoxHandle.rotate, at(0, -h - 26)),
      for (final (sx, sy) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
        (AnnotationBoxHandle.scale, at(w * sx, h * sy)),
      if (box.isText) (AnnotationBoxHandle.width, at(w, 0)),
    ];
  }

  static AnnotationBoxHandle? hitHandle(
    AnnotationBox box,
    Size size,
    Offset point, {
    double radius = 20,
  }) {
    AnnotationBoxHandle? best;
    var distance = radius;
    for (final (handle, at) in handles(box, size)) {
      final d = (point - at).distance;
      if (d <= distance) {
        distance = d;
        best = handle;
      }
    }
    return best;
  }

  static void paint(Canvas canvas, Size size, AnnotationBox box) {
    final s = boxSize(box, size);
    final c = center(box, size);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: s.width,
      height: s.height,
    );
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(box.rotation);
    if (box.isText) {
      final fill = box.fillArgb;
      if (fill != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(_pad(box, size) * 0.5)),
          Paint()..color = Color(fill),
        );
      }
      final pad = _pad(box, size);
      final painter = _layout(box, size, s.width);
      painter.paint(canvas, rect.topLeft + Offset(pad, pad));
      painter.dispose();
    } else {
      _paintImage(canvas, rect, box.imageRef!);
    }
    canvas.restore();
  }

  static void _paintImage(Canvas canvas, Rect rect, String ref) {
    final image = AnnotationImageFiles.peek(ref);
    if (image != null) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        Paint()..filterQuality = FilterQuality.medium,
      );
      return;
    }
    // Aún no está en este equipo (se está leyendo, o falta por bajar).
    canvas.drawRect(rect, Paint()..color = const Color(0x14000000));
    canvas.drawRect(
      rect,
      Paint()
        ..color = const Color(0x40000000)
        ..style = PaintingStyle.stroke,
    );
    if (!AnnotationImageFiles.isMissing(ref)) return;
    final painter = TextPainter(
      text: TextSpan(
        text: 'Imagen pendiente de bajar',
        style: TextStyle(
          color: const Color(0x99000000),
          fontSize: math.max(8, rect.width / 20),
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: rect.width);
    painter.paint(
      canvas,
      rect.center - Offset(painter.width / 2, painter.height / 2),
    );
    painter.dispose();
  }

  /// Marco y tiradores de la caja seleccionada.
  static void paintSelection(Canvas canvas, Size size, AnnotationBox box) {
    final s = boxSize(box, size);
    final c = center(box, size);
    final line = Paint()
      ..color = _blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(box.rotation);
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: s.width, height: s.height),
      line,
    );
    if (!box.locked) {
      canvas.drawLine(
        Offset(0, -s.height / 2),
        Offset(0, -s.height / 2 - 26),
        line,
      );
    }
    canvas.restore();
    if (box.locked) return;
    for (final (handle, at) in handles(box, size)) {
      final wide = handle == AnnotationBoxHandle.width;
      canvas.drawCircle(at, wide ? 6 : 8, Paint()..color = _blue);
      canvas.drawCircle(
        at,
        wide ? 6 : 8,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  /// Rayado del papel del cuaderno: renglones, cuadrícula o puntos.
  static void paintRuling(Canvas canvas, Size size, AnnotationRuling ruling) {
    if (ruling == AnnotationRuling.none) return;
    final width = math.min(size.width, size.height);
    final step = width / (ruling == AnnotationRuling.lines ? 26 : 32);
    final line = Paint()
      ..color = const Color(0x3D5B7FA6)
      ..strokeWidth = math.max(0.5, width / 1400);
    if (ruling == AnnotationRuling.dots) {
      final dot = Paint()..color = const Color(0x735B7FA6);
      final r = math.max(0.6, width / 900);
      for (var y = step; y < size.height; y += step) {
        for (var x = step; x < size.width; x += step) {
          canvas.drawCircle(Offset(x, y), r, dot);
        }
      }
      return;
    }
    final top = ruling == AnnotationRuling.lines ? step * 2 : step;
    for (var y = top; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    if (ruling == AnnotationRuling.grid) {
      for (var x = step; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      }
    }
  }
}

/// Dónde está en este equipo el archivo de cada imagen colocada en un folio.
/// El documento guarda solo su referencia (la ruta cambia de un equipo a
/// otro); quien abre el folio registra antes las suyas con [register].
abstract final class AnnotationImageFiles {
  /// Lado largo con el que se leen: basta para acercarse a leer un esquema
  /// sin llenar la memoria del iPad.
  static const _maxSide = 1800;
  static const _keep = 24;

  static final Map<String, String> _paths = {};
  static final Map<String, ui.Image> _images = {};
  static final Map<String, Future<ui.Image?>> _pending = {};
  static final Set<String> _failed = {};

  static void register(Map<String, String> paths) {
    for (final MapEntry(key: ref, value: path) in paths.entries) {
      if (_paths[ref] == path && !_failed.contains(ref)) continue;
      _paths[ref] = path;
      _failed.remove(ref);
      _images.remove(ref)?.dispose();
    }
  }

  static String? pathOf(String ref) => _paths[ref];

  static bool isMissing(String ref) =>
      _failed.contains(ref) || !_paths.containsKey(ref);

  /// La imagen si ya está leída; si no, empieza a leerla y da `null`.
  static ui.Image? peek(String ref) {
    final image = _images.remove(ref);
    if (image != null) {
      _images[ref] = image;
      return image;
    }
    if (!isMissing(ref)) load(ref);
    return null;
  }

  static Future<ui.Image?> load(String ref) {
    final ready = _images[ref];
    if (ready != null) return Future.value(ready);
    return _pending[ref] ??= _read(ref);
  }

  /// Deja leídas las imágenes de [document] (antes de pintarlo fuera de
  /// pantalla: PNG, PDF).
  static Future<void> ensure(AnnotationDocument document) async {
    for (final box in document.boxes) {
      final ref = box.imageRef;
      if (ref != null && !isMissing(ref)) await load(ref);
    }
  }

  static Future<ui.Image?> _read(String ref) async {
    try {
      final path = _paths[ref]!;
      final bytes = await File(path).readAsBytes();
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          final longest = math.max(w, h);
          if (longest <= _maxSide) return const ui.TargetImageSize();
          return w >= h
              ? const ui.TargetImageSize(width: _maxSide)
              : const ui.TargetImageSize(height: _maxSide);
        },
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      // Mientras se leía se registró otra versión del archivo.
      if (_paths[ref] != path) {
        frame.image.dispose();
        return null;
      }
      _images.remove(ref)?.dispose();
      _images[ref] = frame.image;
      while (_images.length > _keep) {
        _images.remove(_images.keys.first)!.dispose();
      }
      return frame.image;
    } catch (_) {
      _failed.add(ref);
      return null;
    } finally {
      _pending.remove(ref);
      BakedLayerImages.loaded.value++;
    }
  }
}
