import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// El logo de IRIS (UI.14): «IRIS» en letras gruesas y en cursiva dentro de
/// marcos de encuadre, y un medallón ovalado con el diafragma en el azul de
/// la app. Trazos propios, los mismos que `docs/branding/iris_logo.svg` y el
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

  /// El diafragma (seis láminas) de radio ~23 unidades, centrado en 0.
  static void paintDiaphragm(Canvas canvas, Color color) {
    final hex = Path();
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      final p = Offset(7 * math.cos(a), 7 * math.sin(a));
      i == 0 ? hex.moveTo(p.dx, p.dy) : hex.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(hex..close(), Paint()..color = color);
    final blade = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      final from = Offset(7 * math.cos(a), 7 * math.sin(a));
      final b = a + 1.33;
      canvas.drawLine(from, Offset(23 * math.cos(b), 23 * math.sin(b)), blade);
    }
  }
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

/// El medallón: un óvalo de doble aro con el diafragma, el icono de IRIS.
class IrisMedalPainter extends CustomPainter {
  final Color ink;
  final Color accent;

  const IrisMedalPainter({required this.ink, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width / 64, size.height / 48);
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(s);
    final ring = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke;
    canvas
      ..drawOval(
        Rect.fromCenter(center: Offset.zero, width: 60, height: 44),
        ring..strokeWidth = 2.6,
      )
      ..drawOval(
        Rect.fromCenter(center: Offset.zero, width: 50, height: 35),
        ring..strokeWidth = 1,
      )
      ..scale(0.6);
    IrisMark.paintDiaphragm(canvas, accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(IrisMedalPainter old) =>
      old.ink != ink || old.accent != accent;
}

/// «IRIS VIEWFINDER»: el logo, la palabra y el medallón, para la cabecera.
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
            size: Size(height * 0.9, height * 0.68),
            painter: IrisMedalPainter(ink: fg, accent: context.palette.accent),
          ),
        ],
      ),
    );
  }
}
