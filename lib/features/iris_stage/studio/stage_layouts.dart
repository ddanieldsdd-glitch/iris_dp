import 'package:flutter/widgets.dart';

import '../../../core/settings/app_prefs.dart';
import '../../camera_plan/rig/stage_workspace.dart';
import 'stage_dock.dart';

/// Las pestañas del estudio.
abstract final class StageTabs {
  static const tools = 'tools';
  static const plan = 'plan';
  static const view3d = 'view3d';
  static const scene = 'scene';
  static const details = 'details';
  static const library = 'library';
  static const lights = 'lights';
  static const shots = 'shots';
  static const camera = 'camera';

  /// Todas, en el orden del menú Ventana.
  static const all = [
    tools,
    plan,
    view3d,
    camera,
    scene,
    details,
    library,
    shots,
    lights,
  ];
}

/// Los layouts de partida de cada modo y el guardado del que se haya
/// hecho cada uno (UI.1). Se guardan en este aparato, no en la nube.
abstract final class StageLayouts {
  static PrefKey<String> _key(StageWorkspace mode) =>
      PrefKey('stage_layout_${mode.name}', '');

  /// La versión de los layouts de partida: uno guardado con otra se
  /// descarta (UI.7 cambió lo que trae cada modo; UI.9 igualó el esqueleto
  /// de los dos modos).
  static const version = 3;

  /// Herramientas | planta y 3D, con la biblioteca debajo | en la escena
  /// y detalles (en Cámara y luz, con la mesa de luces al lado).
  static StageDockLayout initial(StageWorkspace mode) {
    final views = switch (mode) {
      // Para modelar, la planta delante y el 3D al lado.
      StageWorkspace.architecture => DockSplit(
        Axis.horizontal,
        [
          DockTabs([StageTabs.plan]),
          DockTabs([StageTabs.view3d]),
        ],
        [1.2, 1],
      ),
      // Para iluminar y mirar planos: la planta, y al lado el 3D encima
      // de lo que ve la cámara del plano.
      StageWorkspace.cameraLight => DockSplit(
        Axis.horizontal,
        [
          DockTabs([StageTabs.plan]),
          DockSplit(
            Axis.vertical,
            [
              DockTabs([StageTabs.view3d]),
              DockTabs([StageTabs.camera]),
            ],
            [1, 1],
          ),
        ],
        [1, 1.1],
      ),
    };
    // Abajo, la biblioteca al modelar y la mesa de luces al iluminar. Los
    // planos ya están en la tira de arriba (UI.9): la pestaña se abre desde
    // Ventana si se quiere.
    final bottom = switch (mode) {
      StageWorkspace.architecture => StageTabs.library,
      StageWorkspace.cameraLight => StageTabs.lights,
    };
    return StageDockLayout(
      DockSplit(
        Axis.horizontal,
        [
          DockTabs([StageTabs.tools]),
          DockSplit(
            Axis.vertical,
            [
              views,
              DockTabs([bottom]),
            ],
            [0.76, 0.24],
          ),
          DockSplit(
            Axis.vertical,
            [
              DockTabs([StageTabs.scene]),
              // El mismo esqueleto en los dos modos (UI.9).
              DockTabs([StageTabs.details]),
            ],
            [0.8, 1.2],
          ),
        ],
        [0.16, 0.6, 0.24],
      ),
    );
  }

  static StageDockLayout load(StageWorkspace mode) {
    final text = AppPrefs.instance.globalValue(_key(mode));
    final fallback = initial(mode);
    if (text.isEmpty) return fallback;
    final (layout, v) = StageDockLayout.decodeVersioned(text, fallback);
    if (v != version) return fallback;
    // Si falta la planta o el 3D (un layout de otra versión), se vuelven a
    // abrir.
    for (final t in [StageTabs.plan, StageTabs.view3d]) {
      if (!layout.contains(t)) layout.open(t);
    }
    return layout;
  }

  static Future<void> save(StageWorkspace mode, StageDockLayout layout) =>
      AppPrefs.instance.setIn(
        _key(mode),
        const SettingsScope.global(),
        layout.encode(version: version),
      );

  /// Dónde vuelve a abrirse [tab] cerrada: junto a una pestaña que tenía al
  /// lado en el layout de partida y siga abierta; si no, en su lado
  /// (herramientas a la izquierda, biblioteca y planos abajo, el resto a la
  /// derecha).
  static void reopen(StageWorkspace mode, StageDockLayout layout, String tab) {
    if (layout.contains(tab)) {
      layout.activate(tab);
      return;
    }
    final home = initial(mode);
    final near = switch (tab) {
      // Abajo: biblioteca, planos y mesa de luces (UI.9).
      StageTabs.library => [StageTabs.shots, StageTabs.lights],
      StageTabs.shots => [StageTabs.lights, StageTabs.library],
      StageTabs.lights => [StageTabs.shots, StageTabs.library],
      StageTabs.camera => [StageTabs.plan, StageTabs.view3d],
      StageTabs.plan => [StageTabs.camera, StageTabs.view3d],
      StageTabs.view3d => [StageTabs.plan, StageTabs.camera],
      StageTabs.details => [StageTabs.scene],
      StageTabs.scene => [StageTabs.details],
      _ => const <String>[],
    };
    final group = home.groupOf(tab)?.tabs ?? const <String>[];
    for (final n in [...group, ...near]) {
      if (n != tab && layout.contains(n)) {
        layout.open(tab, near: n);
        return;
      }
    }
    if (tab == StageTabs.library ||
        tab == StageTabs.shots ||
        tab == StageTabs.lights) {
      // Debajo de los visores.
      final view = [
        StageTabs.view3d,
        StageTabs.plan,
        StageTabs.camera,
      ].where(layout.contains).firstOrNull;
      if (view != null) {
        layout.openBeside(tab, view, DockEdge.bottom);
        return;
      }
    }
    layout.open(
      tab,
      edge: switch (tab) {
        StageTabs.tools => DockEdge.left,
        StageTabs.library ||
        StageTabs.shots ||
        StageTabs.lights => DockEdge.bottom,
        _ => DockEdge.right,
      },
    );
  }

  /// El último modo con el que se trabajó en este aparato: la ficha del set
  /// en IRIS Stage abre en él (UI.8).
  static StageWorkspace lastMode() {
    final name = AppPrefs.instance.globalValue(_lastModeKey);
    for (final m in StageWorkspace.values) {
      if (m.name == name) return m;
    }
    return StageWorkspace.architecture;
  }

  static Future<void> saveLastMode(StageWorkspace mode) => AppPrefs.instance
      .setIn(_lastModeKey, const SettingsScope.global(), mode.name);

  static const _lastModeKey = PrefKey<String>('stage_last_mode', '');

  static Future<void> reset(StageWorkspace mode) =>
      AppPrefs.instance.setIn(_key(mode), const SettingsScope.global(), '');
}
