import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import 'camera_plan_element_model.dart';
import 'plan_blocking.dart';

/// Los mandos de la animación de las marcas (UI.14), iguales en la planta,
/// el 3D de IRIS Stage y el VF: ▶/⏸, la barra de tiempo con las marcas, la
/// velocidad, pararse en cada marca y volver a la 1.
class PlanPlaybackBar extends StatelessWidget {
  const PlanPlaybackBar({
    super.key,
    this.compact = false,
    this.elements,
    this.metersPerUnit = 0.02,
  });

  /// Sin la barra de tiempo (en anchos pequeños).
  final bool compact;

  /// Las piezas cuyas marcas se animan: si se dan, el reloj se carga con
  /// ellas (la planta sin 3D abierto).
  final List<PlanElement>? elements;
  final double metersPerUnit;

  static String _s(double t) =>
      '${t.toStringAsFixed(1).replaceAll('.', ',')} s';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final p = PlanPlayback.instance;
    final own = elements;
    if (own != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => p.load(own, metersPerUnit),
      );
    }
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final b = p.blocking;
        if (b.isEmpty) return const SizedBox.shrink();
        final pos = p.position;
        final mark = pos == null ? 1 : pos.floor() + 1;
        return Material(
          color: palette.surfaceElevated.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const ValueKey('playback-play'),
                  tooltip: p.playing ? 'Pausa' : 'Ver el movimiento',
                  visualDensity: VisualDensity.compact,
                  onPressed: p.toggle,
                  icon: Icon(p.playing ? Icons.pause : Icons.play_arrow),
                ),
                IconButton(
                  key: const ValueKey('playback-stop'),
                  tooltip: 'Volver a la marca 1',
                  visualDensity: VisualDensity.compact,
                  onPressed: p.active ? p.stop : null,
                  icon: const Icon(Icons.stop, size: 20),
                ),
                if (!compact)
                  SizedBox(
                    width: 220,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Las marcas, como rayas sobre la barra.
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: LayoutBuilder(
                              builder: (context, c) => Stack(
                                children: [
                                  for (var i = 0; i < b.marks; i++)
                                    Positioned(
                                      left:
                                          c.maxWidth *
                                              b.arrival(i) /
                                              (b.total <= 0 ? 1 : b.total) -
                                          1,
                                      top: c.maxHeight / 2 - 7,
                                      child: Container(
                                        width: 2,
                                        height: 14,
                                        color: palette.textTertiary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Slider(
                          key: const ValueKey('playback-time'),
                          value: p.time.clamp(0, b.total).toDouble(),
                          max: b.total <= 0 ? 1 : b.total,
                          onChanged: (v) {
                            if (p.playing) p.pause();
                            p.seek(v);
                          },
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    'Marca $mark/${b.marks} · ${_s(p.time)}',
                    key: const ValueKey('playback-mark'),
                    style: AppTypography.mono(palette).copyWith(fontSize: 12),
                  ),
                ),
                PopupMenuButton<double>(
                  key: const ValueKey('playback-speed'),
                  tooltip: 'Velocidad',
                  initialValue: p.speed,
                  onSelected: p.setSpeed,
                  itemBuilder: (_) => [
                    for (final v in const [0.5, 1.0, 2.0])
                      PopupMenuItem(
                        value: v,
                        child: Text(v == 0.5 ? '½×' : '${v.round()}×'),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      p.speed == 0.5 ? '½×' : '${p.speed.round()}×',
                      style: AppTypography.label(palette),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('playback-stops'),
                  tooltip: p.stopAtMarks
                      ? 'Se para en cada marca'
                      : 'Seguido, sin pararse en las marcas',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => p.setStopAtMarks(!p.stopAtMarks),
                  icon: Icon(
                    p.stopAtMarks ? Icons.flag : Icons.outlined_flag,
                    size: 20,
                    color: p.stopAtMarks ? palette.accent : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
