import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../camera_plan_element_model.dart';
import 'photo_texture.dart';

/// Elige una foto de la localización, se marcan sus cuatro esquinas sobre la
/// pared o el suelo que se ve en ella y queda enderezada como textura de
/// [element] (ST.2). Devuelve si se puso.
Future<bool> pickPhotoTexture(
  BuildContext context, {
  required PlanElement element,
  required double metersPerUnit,
  required int projectId,
}) async {
  final picked = await FilePicker.platform.pickFiles(
    dialogTitle: 'Foto de la localización',
    type: FileType.image,
    withData: true,
  );
  final bytes = picked?.files.single.bytes;
  if (bytes == null || !context.mounted) return false;
  final corners = await Navigator.of(context).push<List<Offset>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PhotoCornersScreen(bytes: bytes),
    ),
  );
  if (corners == null) return false;
  final aspect = PhotoTexture.aspectOf(element, metersPerUnit);
  final result = await compute(PhotoTexture.process, (bytes, corners, aspect));
  if (result == null) return false;
  final (jpg, mean) = result;
  final file = await PhotoTexture.save(projectId, jpg);
  if (file == null) return false;
  PhotoTexture.set(element, file, mean);
  return true;
}

/// Poner, cambiar o quitar la textura por foto de [element]: en Detalles ›
/// Material del estudio y en el 3D a pantalla completa (UI.8).
class PhotoTextureButtons extends StatelessWidget {
  final PlanElement element;
  final double metersPerUnit;
  final int projectId;
  final VoidCallback onUpdate;

  const PhotoTextureButtons({
    super.key,
    required this.element,
    required this.metersPerUnit,
    required this.projectId,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final has = PhotoTexture.fileOf(element) != null;
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('photo-texture'),
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 16),
          label: Text(has ? 'Cambiar la foto' : 'Textura desde la foto'),
          onPressed: () async {
            final ok = await pickPhotoTexture(
              context,
              element: element,
              metersPerUnit: metersPerUnit,
              projectId: projectId,
            );
            if (ok) onUpdate();
          },
        ),
        if (has)
          TextButton(
            key: const ValueKey('photo-texture-clear'),
            onPressed: () {
              PhotoTexture.clear(element);
              onUpdate();
            },
            child: const Text('Quitar la foto'),
          ),
      ],
    );
  }
}

/// Las cuatro esquinas de lo que se quiere sacar de la foto: arriba
/// izquierda, arriba derecha, abajo derecha y abajo izquierda (0–1 de la
/// foto).
class PhotoCornersScreen extends StatefulWidget {
  final Uint8List bytes;

  const PhotoCornersScreen({super.key, required this.bytes});

  @override
  State<PhotoCornersScreen> createState() => _PhotoCornersScreenState();
}

class _PhotoCornersScreenState extends State<PhotoCornersScreen> {
  final _corners = <Offset>[
    const Offset(0.12, 0.12),
    const Offset(0.88, 0.12),
    const Offset(0.88, 0.88),
    const Offset(0.12, 0.88),
  ];
  Size? _imageSize;
  int? _dragging;

  @override
  void initState() {
    super.initState();
    decodeImageFromList(widget.bytes).then((im) {
      if (mounted) {
        setState(
          () => _imageSize = Size(im.width.toDouble(), im.height.toDouble()),
        );
      }
    });
  }

  /// Dónde se pinta la foto dentro de [box], entera.
  Rect _fit(Size box) {
    final s = _imageSize ?? box;
    final k = (box.width / s.width) < (box.height / s.height)
        ? box.width / s.width
        : box.height / s.height;
    final w = s.width * k, h = s.height * k;
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Textura desde la foto'),
        actions: [
          TextButton(
            key: const ValueKey('photo-tex-apply'),
            onPressed: () => Navigator.pop(context, List.of(_corners)),
            child: const Text('Aplicar'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Lleva cada esquina a la de la pared o el suelo en la foto. '
              'IRIS la endereza y la pone en la pieza, de borde a borde.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: Colors.white70),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final rect = _fit(c.biggest);
                Offset toScreen(Offset n) =>
                    rect.topLeft + Offset(n.dx * rect.width, n.dy * rect.height);
                Offset toNorm(Offset s) => Offset(
                  ((s.dx - rect.left) / rect.width).clamp(0.0, 1.0),
                  ((s.dy - rect.top) / rect.height).clamp(0.0, 1.0),
                );
                return GestureDetector(
                  onPanStart: (d) {
                    var best = 0;
                    var bestD = double.infinity;
                    for (var i = 0; i < 4; i++) {
                      final dist = (toScreen(_corners[i]) - d.localPosition)
                          .distance;
                      if (dist < bestD) {
                        bestD = dist;
                        best = i;
                      }
                    }
                    _dragging = bestD < 60 ? best : null;
                  },
                  onPanUpdate: (d) {
                    final i = _dragging;
                    if (i == null) return;
                    setState(() => _corners[i] = toNorm(d.localPosition));
                  },
                  onPanEnd: (_) => _dragging = null,
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: rect,
                        child: Image.memory(widget.bytes, fit: BoxFit.fill),
                      ),
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _CornersPainter(
                            [for (final n in _corners) toScreen(n)],
                            palette.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CornersPainter extends CustomPainter {
  final List<Offset> points;
  final Color color;

  _CornersPainter(this.points, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addPolygon(points, true);
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        path,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    const labels = ['↖', '↗', '↘', '↙'];
    for (final (i, p) in points.indexed) {
      canvas.drawCircle(p, 14, Paint()..color = color.withValues(alpha: 0.35));
      canvas.drawCircle(
        p,
        14,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_CornersPainter old) => true;
}
