import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Un botón pequeño sobre la tarjeta («Vincular», «+ cámara»).
class ShotFrameAction {
  final Key key;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const ShotFrameAction({
    required this.key,
    required this.label,
    required this.onTap,
    this.color,
  });
}

/// La tarjeta de un plano como un fotograma (UI.16): manda la imagen (su
/// storyboard o su referencia, o si no su planta). Encima, el número del
/// plano y sus cámaras; abajo, el nombre y el tipo de plano. Es la misma en
/// la tira de planos de la planta y en la del VF.
class ShotFrameCard extends StatelessWidget {
  /// «3·2» o «P2».
  final String tag;

  /// Lo que pasa en el plano («Lucía entra en el bar»).
  final String? title;

  /// «PM · 35 mm · Travelling».
  final String? details;

  /// Letras de sus cámaras (A, B…).
  final List<String> cameras;

  /// La imagen; nula, un hueco con el icono de la cámara.
  final Widget? image;

  /// Es el que se ve ahora (el abierto, o por el que se mira).
  final bool selected;

  /// Lleva la cámara del set seleccionada.
  final bool linked;

  /// Atenuada: no lleva la cámara seleccionada.
  final bool dimmed;

  /// Tiene luz propia.
  final bool hasLight;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final List<ShotFrameAction> actions;
  final String? tooltip;
  final double width;
  final double height;

  const ShotFrameCard({
    super.key,
    required this.tag,
    this.title,
    this.details,
    this.cameras = const [],
    this.image,
    this.selected = false,
    this.linked = false,
    this.dimmed = false,
    this.hasLight = false,
    this.onTap,
    this.onLongPress,
    this.actions = const [],
    this.tooltip,
    this.width = 160,
    this.height = 90,
  });

  static const _scrim = Color(0x99000000);
  static const _ink = Color(0xFFF4F1EA);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final border = linked
        ? palette.success
        : selected
        ? palette.accent
        : Colors.white.withValues(alpha: 0.10);
    final sub = [
      if (title?.trim().isNotEmpty == true) title!.trim(),
      if (details?.trim().isNotEmpty == true) details!.trim(),
    ];
    Widget pill(String text, {Color? bg, Color fg = _ink, bool mono = false}) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: BoxDecoration(
            color: bg ?? _scrim,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              color: fg,
              fontSize: mono ? 11 : 9.5,
              height: 1.2,
              fontWeight: FontWeight.w700,
              letterSpacing: mono ? 0.3 : 0.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        );

    final card = AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: dimmed ? 0.45 : 1,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFF15161A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border, width: selected || linked ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Stack(
              fit: StackFit.expand,
              children: [
                image ??
                    Center(
                      child: Icon(
                        Icons.videocam_outlined,
                        color: Colors.white.withValues(alpha: 0.25),
                        size: 22,
                      ),
                    ),
                // El número del plano y lo que lleva.
                Positioned(
                  left: 5,
                  top: 5,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      pill(
                        tag,
                        mono: true,
                        bg: selected ? palette.accent : _scrim,
                        fg: selected ? Colors.white : _ink,
                      ),
                      if (hasLight) ...[
                        const SizedBox(width: 3),
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: _scrim,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Icon(
                            Icons.lightbulb_outline,
                            size: 11,
                            color: Color(0xFFFFD60A),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Positioned(
                  right: 5,
                  top: 5,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: cameras.isEmpty
                        ? [pill('SIN CÁMARA', fg: palette.warning)]
                        : [
                            for (final c in cameras)
                              Padding(
                                padding: const EdgeInsets.only(left: 3),
                                child: pill(
                                  'CAM $c',
                                  bg: palette.success.withValues(alpha: 0.85),
                                  fg: Colors.black,
                                ),
                              ),
                          ],
                  ),
                ),
                if (sub.isNotEmpty || actions.isNotEmpty)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      color: _scrim,
                      padding: const EdgeInsets.fromLTRB(6, 3, 4, 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (i, line) in sub.indexed)
                                  Text(
                                    line,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: i == 0 && title != null
                                          ? _ink
                                          : _ink.withValues(alpha: 0.7),
                                      fontSize: i == 0 && title != null
                                          ? 10.5
                                          : 9.5,
                                      height: 1.25,
                                      fontWeight: i == 0 && title != null
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (actions.isNotEmpty)
                            // Si no caben, se encogen antes que el texto.
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final a in actions)
                                      InkWell(
                                        key: a.key,
                                        onTap: a.onTap,
                                        // Más alcance para el dedo (UI.8).
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 5,
                                          ),
                                          child: Text(
                                            a.label,
                                            style: TextStyle(
                                              color: a.color ?? palette.accent,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final tip = tooltip;
    return tip == null ? card : Tooltip(message: tip, child: card);
  }
}
