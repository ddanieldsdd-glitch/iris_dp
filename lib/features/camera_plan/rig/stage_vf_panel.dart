import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../camera_aim.dart';
import '../camera_plan_element_model.dart';
import '../light/exposure.dart';
import '../light/meter.dart';
import '../light/plan_light.dart';
import '../plan_lens_coverage.dart';
import 'vf_guides.dart';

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
  /// [baseStop] es el T si la cámara no lleva uno.
  static bool syncAuto(PlanElement cam, double? needed, {double? baseStop}) {
    if (needed == null || modeOf(cam) != VfNdMode.auto) return false;
    final want = recommendedNd(
      needed,
      CameraExposure.stopOf(cam, baseStop),
    ).toDouble();
    if (want == ndOf(cam)) return false;
    return applyMode(cam, VfNdMode.auto, needed, baseStop: baseStop);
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
  static bool applyMode(
    PlanElement cam,
    VfNdMode mode,
    double? needed, {
    double? baseStop,
  }) {
    final before = ndOf(cam);
    cam.props[ndModeKey] = mode.name;
    final nd = switch (mode) {
      VfNdMode.none => 0.0,
      VfNdMode.manual => before,
      VfNdMode.auto =>
        needed == null
            ? before
            : recommendedNd(
                needed,
                CameraExposure.stopOf(cam, baseStop),
              ).toDouble(),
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

/// De dónde sale el ISO de una cámara si no se le pone uno: [settings] es
/// el de Ajustes de planta; [native], el nativo del cuerpo del equipo del
/// proyecto que lleva ([body], su nombre).
typedef VfIsoBase = ({double settings, int? native, String? body});

/// El ISO de una cámara del VF: el que tiene puesto y de dónde sale.
abstract final class VfIso {
  /// Los ISO de cine más usados.
  static const common = [200, 400, 640, 800, 1280, 1600, 2500, 3200];

  /// El ISO con el que se rueda: el de la cámara o, si no dice, el nativo del
  /// equipo o el de Ajustes.
  static double of(PlanElement cam, VfIsoBase base) =>
      (cam.props[CameraExposure.isoKey] as num?)?.toDouble() ??
      base.native?.toDouble() ??
      base.settings;

  /// El que vale sin tocar nada: el nativo del equipo o el de Ajustes.
  static double defaultOf(VfIsoBase base) =>
      base.native?.toDouble() ?? base.settings;

  /// «ISO nativo de la ARRI Alexa 35 (equipo del proyecto)».
  static String sourceOf(PlanElement cam, VfIsoBase base) {
    final own = (cam.props[CameraExposure.isoKey] as num?)?.toDouble();
    final native = base.native?.toDouble();
    if (native != null && (own == null || own == native)) {
      final body = base.body ?? cam.props['cameraName'] as String?;
      return body == null
          ? 'Nativo de la cámara del equipo del proyecto'
          : 'Nativo de la $body (equipo del proyecto)';
    }
    if (own == null) return 'El de Ajustes de planta';
    return 'Elegido para esta cámara en la planta';
  }

  /// Pone [iso]; si es el que vale sin tocar nada, deja la cámara sin
  /// ISO propio para que siga al equipo o a Ajustes.
  static void set(PlanElement cam, double iso, VfIsoBase base) {
    if (iso == defaultOf(base) && base.native == null) {
      cam.props.remove(CameraExposure.isoKey);
    } else {
      cam.props[CameraExposure.isoKey] = iso;
    }
  }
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

  /// El diafragma con el que se ve si la cámara no lleva uno.
  final double? baseStop;

  /// De dónde sale el ISO si la cámara no lleva uno.
  final VfIsoBase isoBase;

  /// Los modos de sensor del cuerpo (Open Gate, 4K 16:9…) y elegir uno:
  /// cambian el encuadre y la cobertura de la lente (UI.14).
  final List<String> sensorModes;
  final ValueChanged<String>? onSensorMode;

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
    this.baseStop,
    this.isoBase = (settings: 800, native: null, body: null),
    this.sensorModes = const [],
    this.onSensorMode,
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
    final stop = CameraExposure.stopOf(camera, baseStop);
    final stopIndex = _nearestStop(stop);
    final mode = VfExposure.modeOf(camera);
    final nd = VfExposure.ndOf(camera);
    final needed = neededStop;
    final own = CameraAim.ownFocusM(camera);
    final focus = CameraAim.focusM(camera, elements, metersPerUnit);
    final height = CameraAim.heightM(camera);
    final iso = VfIso.of(camera, isoBase);
    final isoDefault = VfIso.defaultOf(isoBase);
    final coverage = PlanLensCoverage.statusOf(camera);

    void setStop(double t, {required bool save}) {
      camera.props[CameraExposure.stopKey] = t;
      if (mode == VfNdMode.auto) {
        VfExposure.applyMode(camera, mode, needed, baseStop: baseStop);
      }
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
        if (sensorModes.length > 1 && onSensorMode != null) ...[
          label('Modo de sensor'),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final (i, m) in sensorModes.indexed)
                ChoiceChip(
                  key: ValueKey('vf-mode-$i'),
                  visualDensity: VisualDensity.compact,
                  label: Text(m),
                  selected:
                      (camera.props[PlanLensCoverage.modeKey] ??
                          sensorModes.first) ==
                      m,
                  onSelected: (_) => onSensorMode!(m),
                ),
            ],
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Icon(
                switch (coverage) {
                  PlanCoverageStatus.covers => Icons.check_circle_outline,
                  PlanCoverageStatus.unknown => Icons.help_outline,
                  _ => Icons.warning_amber_rounded,
                },
                size: 14,
                color: switch (coverage) {
                  PlanCoverageStatus.covers => palette.success,
                  PlanCoverageStatus.unknown => palette.textTertiary,
                  _ => palette.warning,
                },
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  PlanLensCoverage.describe(camera),
                  key: const ValueKey('vf-coverage'),
                  style: caption,
                ),
              ),
            ],
          ),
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
        label(
          'ISO',
          Text('ISO ${iso.round()}', style: AppTypography.mono(palette)),
        ),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final v in {
              ...VfIso.common,
              ?isoBase.native,
              iso.round(),
            }.toList()..sort())
              ChoiceChip(
                key: ValueKey('vf-iso-$v'),
                visualDensity: VisualDensity.compact,
                label: Text(v == isoBase.native ? '$v · nativo' : '$v'),
                selected: iso.round() == v,
                onSelected: (_) {
                  VfIso.set(camera, v.toDouble(), isoBase);
                  onSave();
                },
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                VfIso.sourceOf(camera, isoBase),
                key: const ValueKey('vf-iso-source'),
                style: caption,
              ),
            ),
            if (iso != isoDefault)
              TextButton(
                key: const ValueKey('vf-iso-reset'),
                onPressed: () {
                  VfIso.set(camera, isoDefault, isoBase);
                  onSave();
                },
                child: Text('Volver a ${isoDefault.round()}'),
              ),
          ],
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
            VfExposure.applyMode(camera, v.first, needed, baseStop: baseStop);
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
        // El visor (UI.15): lo de fuera del marco y las guías, a gusto.
        const VfGuidesSection(),
        const SizedBox(height: 8),
        Text(
          'Arrastra para mirar. Dos dedos (o W A S D) la mueven; con '
          'Mayús, sube y baja; con Cmd (Alt en Windows), anda hacia donde '
          'van los dedos; el pellizco avanza. ← → pasan de plano.',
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
