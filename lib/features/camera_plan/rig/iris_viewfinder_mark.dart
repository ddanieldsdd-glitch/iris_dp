import 'dart:math' as math;

import 'package:flutter/material.dart';


/// El logo de IRIS (UI.15): «IRIS» en letras gruesas y en cursiva dentro de
/// un marco de encuadre, VIEWFINDER y el logo de la app (el objetivo de
/// frente con el diafragma pequeño). Trazos propios, los mismos que `docs/branding/iris_logo.svg` y el
/// VF de `viewer.js`.
abstract final class IrisMark {
  /// La palabra, en unidades: de x 0 a 276 y de y −100 (arriba) a 0.
  static Path word() {
    final p = Path()..fillType = PathFillType.evenOdd;
    p.addRect(const Rect.fromLTWH(0, -100, 26, 100));
    // R, con su hueco.
    p
      ..moveTo(40, 0)
      ..lineTo(40, -100)
      ..lineTo(104, -100)
      ..quadraticBezierTo(128, -100, 128, -74)
      ..lineTo(128, -66)
      ..quadraticBezierTo(128, -48, 110, -44)
      ..lineTo(132, 0)
      ..lineTo(104, 0)
      ..lineTo(86, -40)
      ..lineTo(66, -40)
      ..lineTo(66, 0)
      ..close()
      ..moveTo(66, -78)
      ..lineTo(98, -78)
      ..quadraticBezierTo(104, -78, 104, -72)
      ..lineTo(104, -68)
      ..quadraticBezierTo(104, -62, 98, -62)
      ..lineTo(66, -62)
      ..close();
    p.addRect(const Rect.fromLTWH(146, -100, 26, 100));
    // S.
    p
      ..moveTo(276, -100)
      ..lineTo(212, -100)
      ..quadraticBezierTo(186, -100, 186, -74)
      ..lineTo(186, -62)
      ..quadraticBezierTo(186, -40, 212, -40)
      ..lineTo(246, -40)
      ..quadraticBezierTo(250, -40, 250, -36)
      ..lineTo(250, -30)
      ..quadraticBezierTo(250, -26, 246, -26)
      ..lineTo(186, -26)
      ..lineTo(186, 0)
      ..lineTo(250, 0)
      ..quadraticBezierTo(276, 0, 276, -26)
      ..lineTo(276, -38)
      ..quadraticBezierTo(276, -60, 250, -60)
      ..lineTo(216, -60)
      ..quadraticBezierTo(212, -60, 212, -64)
      ..lineTo(212, -70)
      ..quadraticBezierTo(212, -74, 216, -74)
      ..lineTo(276, -74)
      ..close();
    return p;
  }

  /// Ancho y alto del logo (la palabra en su marco) en unidades.
  static const width = 340.0;
  static const height = 140.0;
}

/// La palabra IRIS en cursiva dentro de un marco de encuadre (UI.14).
class IrisMarkPainter extends CustomPainter {
  final Color ink;

  const IrisMarkPainter({required this.ink});

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(
      size.width / IrisMark.width,
      size.height / IrisMark.height,
    );
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(s);
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: IrisMark.width - 10,
        height: IrisMark.height - 10,
      ),
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8,
    );
    final word = IrisMark.word().transform(
      (Matrix4.skewX(-12 * math.pi / 180)
            ..scaleByDouble(0.8, 0.8, 1, 1)
            ..translateByDouble(-138, 50, 0, 1))
          .storage,
    );
    canvas
      ..drawPath(word, Paint()..color = ink)
      ..restore();
  }

  @override
  bool shouldRepaint(IrisMarkPainter old) => old.ink != ink;
}

/// El logo de la app (`assets/branding/iris_logo_master.png`) en trazos:
/// el objetivo de frente, con tres aros que se apagan hacia dentro, el
/// reflejo azul del tratamiento y un diafragma pequeño de siete láminas.
/// En tamaños pequeños los trazos engordan para no perderse.
class IrisLensPainter extends CustomPainter {
  final Color ink;

  const IrisLensPainter({this.ink = const Color(0xFFE9E1D2)});

  static const reflex = Color(0xFF608CBE);

  @override
  void paint(Canvas canvas, Size size) {
    // Unidades: el aro de fuera tiene radio 34 en una caja de 72.
    final s = math.min(size.width, size.height) / 72;
    final boost = math.max(1.0, 0.9 / (0.68 * s));
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(s);
    Paint ring(double w, double alpha) => Paint()
      ..color = ink.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * boost;
    canvas
      ..drawCircle(Offset.zero, 34, ring(0.68, 1))
      ..drawCircle(Offset.zero, 28.5, ring(0.4, 0.59))
      ..drawCircle(Offset.zero, 20.5, ring(0.4, 0.37))
      ..drawArc(
        Rect.fromCircle(center: Offset.zero, radius: 24.5),
        200 * math.pi / 180,
        62 * math.pi / 180,
        false,
        Paint()
          ..color = reflex
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.4 * boost,
      );
    // El diafragma: cada lado de la abertura se alarga hasta la pupila.
    const pr = 7.2, open = 2.6;
    canvas.drawCircle(
      Offset.zero,
      pr,
      Paint()..color = const Color(0xFF181715),
    );
    const rot = -math.pi / 2 + math.pi / 7;
    final v = [
      for (var i = 0; i < 7; i++)
        Offset(
          open * math.cos(rot + 2 * math.pi * i / 7),
          open * math.sin(rot + 2 * math.pi * i / 7),
        ),
    ];
    canvas.drawPath(
      Path()..addPolygon(v, true),
      Paint()..color = const Color(0xFF060605),
    );
    final blade = ring(0.36, 0.88)..strokeCap = StrokeCap.round;
    for (var i = 0; i < 7; i++) {
      final a = v[i];
      final d = v[(i + 1) % 7] - a;
      final u = d / d.distance;
      final bq = a.dx * u.dx + a.dy * u.dy;
      final cq = a.distanceSquared - pr * pr;
      final t = -bq + math.sqrt(bq * bq - cq);
      canvas.drawLine(a, a + u * t, blade);
    }
    canvas
      ..drawCircle(Offset.zero, pr, ring(0.4, 0.82))
      ..restore();
  }

  @override
  bool shouldRepaint(IrisLensPainter old) => old.ink != ink;
}

/// «IRIS VIEWFINDER»: la palabra en su marco, VIEWFINDER y el objetivo, para la cabecera.
class IrisViewfinderMark extends StatelessWidget {
  /// Alto del logo.
  final double height;
  final Color? ink;

  const IrisViewfinderMark({super.key, this.height = 22, this.ink});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg =
        ink ?? theme.appBarTheme.foregroundColor ?? theme.colorScheme.onSurface;
    return Semantics(
      label: 'IRIS Viewfinder',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(
            size: Size(height * IrisMark.width / IrisMark.height, height),
            painter: IrisMarkPainter(ink: fg),
          ),
          SizedBox(width: height * 0.35),
          ExcludeSemantics(
            child: Text(
              'VIEWFINDER',
              style: TextStyle(
                color: fg,
                fontSize: height * 0.5,
                fontWeight: FontWeight.w500,
                letterSpacing: height * 0.16,
              ),
            ),
          ),
          SizedBox(width: height * 0.2),
          CustomPaint(
            size: Size.square(height * 1.1),
            painter: const IrisLensPainter(),
          ),
        ],
      ),
    );
  }
}
