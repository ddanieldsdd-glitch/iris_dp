import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../camera_aim.dart';
import '../camera_plan_element_model.dart';
import '../light/exposure.dart';
import '../light/meter.dart';
import '../light/plan_light.dart';

/// El ND de una cámara (UI.13): automático (el que pide la luz para rodar a
/// su T), ninguno o el que se elija.
enum VfNdMode { auto, none, manual }

/// Cuentas del VF sin pantalla: ND recomendado y cuánto sobra o falta.
abstract final class VfExposure {
  static const ndModeKey = 'ndMode';

  static VfNdMode modeOf(PlanElement cam) => switch (cam.props[ndModeKey]) {
    'auto' => VfNdMode.auto,
    'manual' => VfNdMode.manual,
    'none' => VfNdMode.none,
    // Sin decir nada: el ND puesto a mano se respeta; si no hay, automático.
    _ =>
      (cam.props[CameraExposure.ndKey] as num? ?? 0) > 0
          ? VfNdMode.manual
          : VfNdMode.auto,
  };

  /// Con ND automático, pone el que pide la luz ahora. Devuelve si cambió.
  static bool syncAuto(PlanElement cam, double? needed) {
    if (needed == null || modeOf(cam) != VfNdMode.auto) return false;
    final want = recommendedNd(needed, CameraExposure.stopOf(cam)).toDouble();
    if (want == ndOf(cam)) return false;
    return applyMode(cam, VfNdMode.auto, needed);
  }

  static double ndOf(PlanElement cam) =>
      (cam.props[CameraExposure.ndKey] as num?)?.toDouble() ?? 0;

  /// Stops de luz que sobran a [stop] sin ND, si hace falta [needed] (el
  /// diafragma que pide la luz del sujeto sin filtro).
  static double excess(double needed, double stop) =>
      stopsBetweenApertures(needed, stop);

  /// El ND que se recomienda: los stops enteros que sobran (un ND 0.3 por
  /// stop), nunca negativo.
  static int recommendedNd(double needed, double stop) =>
      excess(needed, stop).round().clamp(0, 10);

  /// Pone el ND según el modo. Devuelve si cambió.
  static bool applyMode(PlanElement cam, VfNdMode mode, double? needed) {
    final before = ndOf(cam);
    cam.props[ndModeKey] = mode.name;
    final nd = switch (mode) {
      VfNdMode.none => 0.0,
      VfNdMode.manual => before,
      VfNdMode.auto =>
        needed == null
            ? before
            : recommendedNd(needed, CameraExposure.stopOf(cam)).toDouble(),
    };
    if (nd <= 0) {
      cam.props.remove(CameraExposure.ndKey);
    } else {
      cam.props[CameraExposure.ndKey] = nd;
    }
    return nd != before;
  }

  /// «ND 0.9 · 3 stops».
  static String ndLabel(double stops) => stops <= 0
      ? 'Sin ND'
      : 'ND ${(stops * 0.3).toStringAsFixed(1)} · '
            '${stops.round()} ${stops.round() == 1 ? 'stop' : 'stops'}';
}

/// El panel de cámara del VF de IRIS Stage (UI.13): óptica, diafragma con
/// su ND, foco y altura de la cámara por la que se mira. Mientras se
/// arrastra se ve en el panel; al soltar se guarda y el 3D lo enseña.
class StageVfPanel extends StatelessWidget {
  final PlanElement camera;
  final List<PlanElement> elements;
  final double metersPerUnit;

  /// El diafragma que pide la luz en el sujeto sin ND; nulo si no llega luz.
  final double? neededStop;

  final bool dof;
  final VoidCallback onDof;

  /// Algo cambió en el panel, sin guardar (mientras se arrastra).
  final VoidCallback onPreview;

  /// Guardar la cámara.
  final VoidCallback onSave;

  const StageVfPanel({
    super.key,
    required this.camera,
    required this.elements,
    required this.metersPerUnit,
    required this.neededStop,
    required this.dof,
    required this.onDof,
    required this.onPreview,
    required this.onSave,
  });

  static const lenses = [18, 25, 35, 50, 85, 135];

  static int? lensMm(PlanElement cam) {
    final m = RegExp(r'(\d+)').firstMatch(cam.lens ?? '');
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Foco en una escala logarítmica de 0,3 a 30 m.
  static double _focusToSlider(double m) =>
      math.log(m.clamp(0.3, 30) / 0.3) / math.log(100);
  static double _sliderToFocus(double v) => 0.3 * math.pow(100, v);

  String _m(double v) =>
      '${v.toStringAsFixed(v < 10 ? 1 : 0).replaceAll('.', ',')} m';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final caption = AppTypography.caption(
      palette,
    ).copyWith(color: palette.textTertiary);
    Widget label(String text, [Widget? trailing]) => Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Row(
        children: [
          Expanded(child: Text(text, style: AppTypography.label(palette))),
          ?trailing,
        ],
      ),
    );

    final lens = lensMm(camera);
    final stop = CameraExposure.stopOf(camera);
    final stopIndex = _nearestStop(stop);
    final mode = VfExposure.modeOf(camera);
    final nd = VfExposure.ndOf(camera);
    final needed = neededStop;
    final own = CameraAim.ownFocusM(camera);
    final focus = CameraAim.focusM(camera, elements, metersPerUnit);
    final height = CameraAim.heightM(camera);

    void setStop(double t, {required bool save}) {
      camera.props[CameraExposure.stopKey] = t;
      if (mode == VfNdMode.auto) VfExposure.applyMode(camera, mode, needed);
      save ? onSave() : onPreview();
    }

    final exposureLine = needed == null
        ? 'No llega luz al sujeto'
        : () {
            final off = VfExposure.excess(needed, stop) - nd;
            if (off.abs() < 0.35) return 'Bien expuesto';
            final s = off.abs().toStringAsFixed(1).replaceAll('.', ',');
            return off > 0 ? 'Sobra $s stops de luz' : 'Falta $s stops de luz';
          }();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        label('Óptica'),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final mm in {...lenses, ?lens}.toList()..sort())
              ChoiceChip(
                key: ValueKey('vf-lens-$mm'),
                visualDensity: VisualDensity.compact,
                label: Text('$mm'),
                selected: lens == mm,
                onSelected: (_) {
                  camera.lens = '${mm}mm';
                  onSave();
                },
              ),
          ],
        ),
        label(
          'Diafragma',
          Text(formatStop(stop), style: AppTypography.mono(palette)),
        ),
        Slider(
          key: const ValueKey('vf-stop'),
          value: stopIndex.toDouble(),
          max: (kThirdStops.length - 1).toDouble(),
          divisions: kThirdStops.length - 1,
          onChanged: (v) => setStop(kThirdStops[v.round()], save: false),
          onChangeEnd: (v) => setStop(kThirdStops[v.round()], save: true),
        ),
        label('ND', Text(VfExposure.ndLabel(nd), style: caption)),
        SegmentedButton<VfNdMode>(
          key: const ValueKey('vf-nd-mode'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: VfNdMode.auto, label: Text('Auto')),
            ButtonSegment(value: VfNdMode.none, label: Text('Sin')),
            ButtonSegment(value: VfNdMode.manual, label: Text('A mano')),
          ],
          selected: {mode},
          onSelectionChanged: (v) {
            VfExposure.applyMode(camera, v.first, needed);
            onSave();
          },
        ),
        if (mode == VfNdMode.manual)
          Row(
            children: [
              IconButton(
                key: const ValueKey('vf-nd-less'),
                tooltip: 'Un stop menos',
                onPressed: nd <= 0
                    ? null
                    : () {
                        camera.props[CameraExposure.ndKey] = nd - 1;
                        onSave();
                      },
                icon: const Icon(Icons.remove),
              ),
              Expanded(
                child: Text(
                  VfExposure.ndLabel(nd),
                  textAlign: TextAlign.center,
                  style: AppTypography.mono(palette),
                ),
              ),
              IconButton(
                key: const ValueKey('vf-nd-more'),
                tooltip: 'Un stop más',
                onPressed: nd >= 10
                    ? null
                    : () {
                        camera.props[CameraExposure.ndKey] = nd + 1;
                        onSave();
                      },
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            needed == null
                ? exposureLine
                : '$exposureLine · el sujeto pide ${formatStop(needed)} sin '
                      'ND${mode == VfNdMode.auto ? '' : ' (Auto pondría ${VfExposure.ndLabel(VfExposure.recommendedNd(needed, stop).toDouble())})'}',
            key: const ValueKey('vf-exposure'),
            style: caption,
          ),
        ),
        label(
          'Foco',
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_m(focus), style: AppTypography.mono(palette)),
              if (own != null)
                TextButton(
                  key: const ValueKey('vf-focus-auto'),
                  onPressed: () {
                    camera.props.remove(CameraAim.focusKey);
                    onSave();
                  },
                  child: const Text('Al actor'),
                ),
            ],
          ),
        ),
        Slider(
          key: const ValueKey('vf-focus'),
          value: _focusToSlider(focus),
          onChanged: (v) {
            camera.props[CameraAim.focusKey] =
                (_sliderToFocus(v) * 10).round() / 10;
            onPreview();
          },
          onChangeEnd: (_) => onSave(),
        ),
        label('Altura', Text(_m(height), style: AppTypography.mono(palette))),
        Slider(
          key: const ValueKey('vf-height'),
          value: height.clamp(0.2, 5.0),
          min: 0.2,
          max: 5,
          onChanged: (v) {
            camera.props[PlanLight.heightKey] = (v * 20).round() / 20;
            onPreview();
          },
          onChangeEnd: (_) => onSave(),
        ),
        SwitchListTile(
          key: const ValueKey('vf-dof'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('Profundidad de campo'),
          value: dof,
          onChanged: (_) => onDof(),
        ),
        Text(
          'Arrastra para mirar. Dos dedos (o W A S D) la mueven; con '
          'Mayús, sube y baja; el pellizco avanza. ← → pasan de plano.',
          style: caption,
        ),
      ],
    );
  }

  static int _nearestStop(double stop) {
    var best = 0;
    for (var i = 1; i < kThirdStops.length; i++) {
      if ((kThirdStops[i] - stop).abs() < (kThirdStops[best] - stop).abs()) {
        best = i;
      }
    }
    return best;
  }
}
