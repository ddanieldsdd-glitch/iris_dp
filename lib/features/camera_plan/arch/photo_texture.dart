import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../../../core/utils/media_storage.dart';
import '../camera_plan_element_model.dart';
import '../plan_segment.dart';
import '../rig/plan_rig.dart';
import 'arch_solid.dart';

/// «Textura desde la foto» (ST.2): una foto de la localización real,
/// enderezada a sus cuatro esquinas, puesta sobre una pared (su cara entera)
/// o un forjado (su contorno). Es del set: vive en la carpeta del proyecto y
/// en `props['photoTex'] = {file, mean}` de la pieza. El 3D la pinta y el
/// glTF la lleva a Unreal.
abstract final class PhotoTexture {
  static const key = 'photoTex';

  /// Subcarpeta del proyecto con las fotos enderezadas.
  static const folder = 'textures';

  /// Lado largo de la foto enderezada, en píxeles.
  static const maxSide = 1600;

  /// Las piezas que la admiten: paredes, forjados y volúmenes.
  static bool applies(PlanElement el) {
    if (PlanSegment.isSegment(el)) {
      return PlanSegment.kind(el) == PlanSegment.kindWall;
    }
    return switch (RigTypeCodec.of(el)) {
      RigType.slab || RigType.volume => true,
      _ => false,
    };
  }

  /// El archivo de su foto (nombre dentro de [folder]), o `null`.
  static String? fileOf(PlanElement el) {
    final raw = el.props[key];
    return raw is Map && raw['file'] is String ? raw['file'] as String : null;
  }

  /// Su color medio, lineal (0–1).
  static List<double>? meanOf(PlanElement el) {
    final raw = el.props[key];
    if (raw is! Map || raw['mean'] is! List) return null;
    return [for (final v in raw['mean'] as List) (v as num).toDouble()];
  }

  static void set(PlanElement el, String file, List<double> mean) =>
      el.props[key] = {
        'file': file,
        'mean': [for (final v in mean) double.parse(v.toStringAsFixed(4))],
      };

  static void clear(PlanElement el) => el.props.remove(key);

  /// Dónde está en disco la foto [file] del proyecto.
  static Future<File?> fileIn(int projectId, String file) async {
    final dir = await MediaStorage.projectDirectory(projectId);
    if (dir == null) return null;
    final f = File(p.join(dir.path, folder, p.basename(file)));
    return await f.exists() ? f : null;
  }

  /// Guarda la foto enderezada en el proyecto y devuelve su nombre.
  static Future<String?> save(int projectId, Uint8List jpg) async {
    final dir = await MediaStorage.projectDirectory(projectId);
    if (dir == null) return null;
    final out = Directory(p.join(dir.path, folder));
    await out.create(recursive: true);
    final name = 'foto_${DateTime.now().microsecondsSinceEpoch}.jpg';
    await File(p.join(out.path, name)).writeAsBytes(jpg);
    return name;
  }

  /// Ancho entre alto de la cara que cubre: la pared entera (largo por su
  /// alto) o el contorno del forjado visto desde arriba.
  static double aspectOf(PlanElement el, double metersPerUnit) {
    if (PlanSegment.isSegment(el)) {
      final len = PlanSegment.length(el) * metersPerUnit;
      return len / (PlanSegment.heightM(el) ?? 2.8);
    }
    final o = ArchSolid.outlineM(el);
    if (o.isEmpty) return 1;
    var minX = o.first.dx, maxX = minX, minY = o.first.dy, maxY = minY;
    for (final q in o) {
      minX = math.min(minX, q.dx);
      maxX = math.max(maxX, q.dx);
      minY = math.min(minY, q.dy);
      maxY = math.max(maxY, q.dy);
    }
    return (maxX - minX) / math.max(maxY - minY, 1e-3);
  }

  /// El tamaño de la foto enderezada para una cara de [aspect] (ancho/alto).
  static (int, int) outSize(double aspect) {
    final a = aspect.clamp(0.1, 10.0);
    return a >= 1
        ? (maxSide, math.max(1, (maxSide / a).round()))
        : (math.max(1, (maxSide * a).round()), maxSide);
  }

  /// La homografía que lleva el cuadrado unidad (0,0)-(1,0)-(1,1)-(0,1) a
  /// las cuatro esquinas [q] (arriba izq., arriba der., abajo der., abajo
  /// izq.). Devuelve los 8 coeficientes de `x = (a u + b v + c) / (g u + h v
  /// + 1)`, `y = (d u + e v + f) / (g u + h v + 1)`.
  static List<double> squareTo(List<Offset> q) {
    final (x0, y0) = (q[0].dx, q[0].dy);
    final (x1, y1) = (q[1].dx, q[1].dy);
    final (x2, y2) = (q[2].dx, q[2].dy);
    final (x3, y3) = (q[3].dx, q[3].dy);
    final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    double a, b, c, d, e, f, g, h;
    if (sx.abs() < 1e-12 && sy.abs() < 1e-12) {
      a = x1 - x0;
      b = x3 - x0;
      d = y1 - y0;
      e = y3 - y0;
      g = 0;
      h = 0;
    } else {
      final dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
      final den = dx1 * dy2 - dx2 * dy1;
      g = (sx * dy2 - dx2 * sy) / den;
      h = (dx1 * sy - sx * dy1) / den;
      a = x1 - x0 + g * x1;
      b = x3 - x0 + h * x3;
      d = y1 - y0 + g * y1;
      e = y3 - y0 + h * y3;
    }
    c = x0;
    f = y0;
    return [a, b, c, d, e, f, g, h];
  }

  /// Endereza [src]: lo que hay entre las cuatro esquinas [corners] (en
  /// píxeles de la foto, en el orden de [squareTo]) pasa a un rectángulo de
  /// [w]×[h], muestreado con interpolación bilineal.
  static img.Image rectify(
    img.Image src,
    List<Offset> corners,
    int w,
    int h,
  ) {
    final m = squareTo(corners);
    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      final v = (y + 0.5) / h;
      for (var x = 0; x < w; x++) {
        final u = (x + 0.5) / w;
        final den = m[6] * u + m[7] * v + 1;
        final sx = (m[0] * u + m[1] * v + m[2]) / den;
        final sy = (m[3] * u + m[4] * v + m[5]) / den;
        final c = src.getPixelInterpolate(
          sx - 0.5,
          sy - 0.5,
          interpolation: img.Interpolation.linear,
        );
        out.setPixelRgb(x, y, c.r, c.g, c.b);
      }
    }
    return out;
  }

  /// Color medio lineal (0–1) de una imagen sRGB, muestreando una rejilla.
  static List<double> meanLinear(img.Image im) {
    double lin(num c) {
      final s = c / 255;
      return s <= 0.04045
          ? s / 12.92
          : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
    }

    var r = 0.0, g = 0.0, b = 0.0, n = 0;
    final step = math.max(1, math.min(im.width, im.height) ~/ 48);
    for (var y = 0; y < im.height; y += step) {
      for (var x = 0; x < im.width; x += step) {
        final c = im.getPixel(x, y);
        r += lin(c.r);
        g += lin(c.g);
        b += lin(c.b);
        n++;
      }
    }
    return n == 0 ? const [0.5, 0.5, 0.5] : [r / n, g / n, b / n];
  }

  /// Todo en uno, para un isolate: de los bytes de la foto y sus esquinas
  /// (0–1 de la foto) al JPEG enderezado de [aspect] y su color medio.
  static (Uint8List, List<double>)? process(
    (Uint8List, List<Offset>, double) job,
  ) {
    final (bytes, corners, aspect) = job;
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final src = img.bakeOrientation(decoded);
    final px = [
      for (final c in corners)
        Offset(c.dx * src.width, c.dy * src.height),
    ];
    final (w, h) = outSize(aspect);
    final out = rectify(src, px, w, h);
    return (img.encodeJpg(out, quality: 88), meanLinear(out));
  }
}
