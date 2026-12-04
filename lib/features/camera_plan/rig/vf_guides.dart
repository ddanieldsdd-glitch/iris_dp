import 'package:flutter/material.dart';

import '../../../core/settings/app_prefs.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';

/// Las guías del visor de IRIS Viewfinder (UI.15), como en el visor de una
/// ARRI: oscurecer lo de fuera del marco, tercios, cruceta central grande o
/// pequeña y punto central, con el color de la cruceta y del punto. Son
/// gustos de quien mira: valen para toda la app, no para un plano.
@immutable
class VfGuides {
  /// Lo oscuro de fuera del marco: 0 se ve igual, 1 negro.
  final double shade;
  final bool thirds;
  final bool crossLarge;
  final bool crossSmall;
  final bool dot;

  /// Colores, como `#RRGGBB`.
  final String crossColor;
  final String dotColor;

  const VfGuides({
    this.shade = 0.45,
    this.thirds = false,
    this.crossLarge = false,
    this.crossSmall = false,
    this.dot = false,
    this.crossColor = '#FFFFFF',
    this.dotColor = '#FF3B30',
  });

  static const shadeKey = PrefKey<double>('vf.shade', 0.45);
  static const thirdsKey = PrefKey<bool>('vf.thirds', false);
  static const crossLargeKey = PrefKey<bool>('vf.crossLarge', false);
  static const crossSmallKey = PrefKey<bool>('vf.crossSmall', false);
  static const dotKey = PrefKey<bool>('vf.dot', false);
  static const crossColorKey = PrefKey<String>('vf.crossColor', '#FFFFFF');
  static const dotColorKey = PrefKey<String>('vf.dotColor', '#FF3B30');

  /// Los colores que se ofrecen: los del visor de una cámara de cine y el
  /// azul de la app.
  static const colors = <(String, String)>[
    ('#FFFFFF', 'Blanco'),
    ('#FF3B30', 'Rojo'),
    ('#34C759', 'Verde'),
    ('#FFD60A', 'Amarillo'),
    ('#2997FF', 'Azul'),
    ('#000000', 'Negro'),
  ];

  static VfGuides of(AppPrefs p) => VfGuides(
    shade: p.get(shadeKey).clamp(0.0, 1.0).toDouble(),
    thirds: p.get(thirdsKey),
    crossLarge: p.get(crossLargeKey),
    crossSmall: p.get(crossSmallKey),
    dot: p.get(dotKey),
    crossColor: p.get(crossColorKey),
    dotColor: p.get(dotColorKey),
  );

  /// Lo que se manda al visor 3D (`iris.set({guides: …})`).
  Map<String, Object> toJson() => {
    'shade': shade,
    'thirds': thirds,
    'crossLarge': crossLarge,
    'crossSmall': crossSmall,
    'dot': dot,
    'crossColor': crossColor,
    'dotColor': dotColor,
  };

  static Color colorOf(String hex) =>
      Color(0xFF000000 | int.parse(hex.substring(1), radix: 16));
}

/// La sección «Visor» del panel del VF: opacidad de fuera y guías.
class VfGuidesSection extends StatelessWidget {
  const VfGuidesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = AppPrefs.instance;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final palette = context.palette;
        final g = VfGuides.of(prefs);
        void put<T extends Object>(PrefKey<T> key, T value) =>
            prefs.setIn(key, const SettingsScope.global(), value);
        Widget chip(String key, String label, bool on, PrefKey<bool> pref) =>
            FilterChip(
              key: ValueKey(key),
              label: Text(label),
              selected: on,
              visualDensity: VisualDensity.compact,
              onSelected: (v) => put(pref, v),
            );
        Widget swatches(String key, String selected, PrefKey<String> pref) =>
            Wrap(
              spacing: 6,
              children: [
                for (final (hex, name) in VfGuides.colors)
                  Tooltip(
                    message: name,
                    child: InkResponse(
                      key: ValueKey('$key-$hex'),
                      radius: 16,
                      onTap: () => put(pref, hex),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: VfGuides.colorOf(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: hex == selected
                                ? palette.accent
                                : palette.border,
                            width: hex == selected ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
        final label = AppTypography.label(palette);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Row(
                children: [
                  Expanded(child: Text('Fuera del marco', style: label)),
                  Text(
                    '${(g.shade * 100).round()} %',
                    style: AppTypography.mono(palette),
                  ),
                ],
              ),
            ),
            Slider(
              key: const ValueKey('vf-shade'),
              value: g.shade,
              onChanged: (v) => put(VfGuides.shadeKey, (v * 20).round() / 20),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: Text('Guías', style: label),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                chip('vf-thirds', 'Tercios', g.thirds, VfGuides.thirdsKey),
                chip(
                  'vf-cross-large',
                  'Cruceta grande',
                  g.crossLarge,
                  VfGuides.crossLargeKey,
                ),
                chip(
                  'vf-cross-small',
                  'Cruceta pequeña',
                  g.crossSmall,
                  VfGuides.crossSmallKey,
                ),
                chip('vf-dot', 'Punto central', g.dot, VfGuides.dotKey),
              ],
            ),
            if (g.crossLarge || g.crossSmall) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Text('Color de la cruceta', style: label),
              ),
              swatches('vf-cross-color', g.crossColor, VfGuides.crossColorKey),
            ],
            if (g.dot) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Text('Color del punto', style: label),
              ),
              swatches('vf-dot-color', g.dotColor, VfGuides.dotColorKey),
            ],
          ],
        );
      },
    );
  }
}
