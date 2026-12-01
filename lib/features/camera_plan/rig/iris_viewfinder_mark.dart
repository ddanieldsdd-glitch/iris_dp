import 'dart:math' as math;

import 'package:flutter/material.dart';

/// El logo de IRIS (UI.14): «IRIS» en letras gruesas y en cursiva, cruzadas
/// por la elipse ámbar del objetivo, que las invierte. Trazos propios, los
/// mismos que `docs/branding/iris_logo.svg` y el VF de `viewer.js`.
abstract final class IrisMark {
  static const accent = Color(0xFFE8963F);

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

  /// Ancho y alto del logo (palabra y elipse) en unidades.
  static const width = 352.0;
  static const height = 120.0;
}

/// Pinta el logo centrado: [ink] es la palabra y [knockout] la palabra
/// dentro de la elipse (el color del fondo).
class IrisMarkPainter extends CustomPainter {
  final Color ink;
  final Color knockout;

  const IrisMarkPainter({required this.ink, required this.knockout});

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(
      size.width / IrisMark.width,
      size.height / IrisMark.height,
    );
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2);
    final oval = Path()
      ..addOval(Rect.fromCenter(center: Offset.zero, width: 358, height: 100))
      ..fillType = PathFillType.nonZero;
    final lens = oval
        .transform(Matrix4.rotationZ(-11 * math.pi / 180).storage)
        .transform(Matrix4.diagonal3Values(s, s, 1).storage);
    canvas.drawPath(lens, Paint()..color = IrisMark.accent);
    final word = IrisMark.word().transform(
      (Matrix4.skewX(-12 * math.pi / 180)
            ..scaleByDouble(s, s, 1, 1)
            ..translateByDouble(-138, 50, 0, 1))
          .storage,
    );
    canvas.drawPath(word, Paint()..color = ink);
    canvas
      ..save()
      ..clipPath(lens)
      ..drawPath(word, Paint()..color = knockout)
      ..restore()
      ..restore();
  }

  @override
  bool shouldRepaint(IrisMarkPainter old) =>
      old.ink != ink || old.knockout != knockout;
}

/// «IRIS VIEWFINDER»: el logo y la palabra, para la cabecera del VF.
class IrisViewfinderMark extends StatelessWidget {
  /// Alto del logo.
  final double height;
  final Color? ink;
  final Color? knockout;

  const IrisViewfinderMark({
    super.key,
    this.height = 22,
    this.ink,
    this.knockout,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg =
        ink ?? theme.appBarTheme.foregroundColor ?? theme.colorScheme.onSurface;
    final bg =
        knockout ??
        theme.appBarTheme.backgroundColor ??
        theme.colorScheme.surface;
    return Semantics(
      label: 'IRIS Viewfinder',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(
            size: Size(height * IrisMark.width / IrisMark.height, height),
            painter: IrisMarkPainter(ink: fg, knockout: bg),
          ),
          SizedBox(width: height * 0.3),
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
        ],
      ),
    );
  }
}
