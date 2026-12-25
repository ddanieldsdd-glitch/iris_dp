import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../scan_jobs/capture_store.dart';
import '../arch/arch_material.dart';
import 'scan_direct.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_layout.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/export_file_saver.dart';
import '../arch/arch_terrain.dart';
import '../camera_plan_constants.dart';
import '../plan_blocking.dart';
import '../plan_marks.dart';
import '../plan_playback_bar.dart';
import '../camera_plan_element_model.dart';
import '../light/ambient.dart';
import '../../../core/settings/app_prefs.dart';
import '../light/exposure.dart';
import '../light/meter.dart';
import '../plan_prefs.dart';
import '../set_environment.dart';
import '../light/plan_light.dart';
import '../plan_cad_export.dart';
import '../plan_piece_controls.dart';
import 'light_floor.dart';
import 'plan_rig.dart';
import 'camera_calco.dart';
import 'plan_3d_vertices.dart';
import 'plan_3d_gizmo_bar.dart';
import 'plan_dimensions.dart';
import 'plan_scene3d.dart';
import 'iris_viewfinder_mark.dart';
import 'stage_plan_pane.dart';
import '../../unreal_link/unreal_library_screen.dart';
import '../../unreal_link/unreal_link.dart';
import '../../unreal_link/unreal_link_button.dart';
import '../../unreal_link/unreal_asset_tile.dart';
import '../../unreal_link/unreal_render_view.dart';
import '../../unreal_link/unreal_return.dart';
import '../../unreal_link/unreal_stage_package.dart';
import '../../unreal_link/unreal_stage_payload.dart';
import '../../unreal_link/unreal_thumbs.dart';
import '../../../core/sync/plan_scan_store.dart';
import '../../../core/utils/media_storage.dart';
import '../light_overrides.dart';
import '../plan_segment.dart';
import '../plan_data.dart';
import '../plan_target.dart';
import '../floor_plan_scope.dart';
import 'stage_vf_panel.dart';
import 'vf_guides.dart';
import '../../iris_stage/studio/stage_rail.dart';
import 'plan_3d_edit.dart';
import 'plan_3d_shots.dart';
import '../plan_strip_link.dart';
import '../shot_frame_card.dart';
import 'plan_transform.dart';
import 'plan_transform_fields.dart';
import 'scan_builder_sheet.dart';
import 'scan_capture_channel.dart';
import 'scan_store.dart';
import 'scan_usdz.dart';
import 'scan_capture.dart';
import 'scan_engine.dart';
import 'scan_review.dart';
import 'scan_review_sheet.dart';
import 'scan_structure.dart';
import 'rig_report.dart';
import 'stage_light_desk.dart';
import '../arch/photo_texture.dart';
import '../arch/photo_texture_sheet.dart';
import 'stage_workspace.dart';

/// Capas del 3D que se pueden ocultar, con su nombre en el visor.
const _layers = <(String, String)>[
  ('walls', 'Paredes'),
  ('glass', 'Vidrio'),
  ('drapes', 'Telas'),
  ('pillars', 'Pilares'),
  ('rig', 'Truss, motores y torres'),
  ('fixtures', 'Focos'),
  ('people', 'Personas y cámaras'),
  ('props', 'Mobiliario y atrezzo'),
];

/// La planta en 3D: three.js en un WebView, empaquetado en la app para que
/// funcione sin red (`assets/viewer3d/`). Recibe la escena resuelta
/// ([PlanScene3d]) cada vez que la planta cambia y avisa de lo que se toca
/// en el 3D para seleccionarlo también en la planta.
///
/// En panel (junto a la planta) la barra es compacta; a pantalla entera
/// ([full]) lleva un lateral con todas las opciones y el resumen.
/// Recibe la cenital de un escaneo: el PNG y su rectángulo en metros de la
/// planta.
typedef ScanTopSink = Future<void> Function(Uint8List png, Rect metres);

/// Guarda una captura del iPhone en la planta (su set o localización) y
/// devuelve el texto que se enseña.
typedef CaptureSink = Future<String> Function(String path);

/// Lo que la Biblioteca del estudio pide al 3D sobre escaneos (UI.8).
enum Plan3dScanAction { importFile, build, planFromCapture, captureWithPhone }

/// Una petición de escaneo; [serial] hace que dos iguales seguidas cuenten.
typedef Plan3dScanRequest = ({Plan3dScanAction action, int serial});

class Plan3dView extends StatefulWidget {
  final List<PlanElement> elements;
  final double metersPerUnit;
  final String? name;
  final PlanElement? selected;
  final ValueChanged<PlanElement?>? onSelect;

  /// Sol y cielo del esquema de luz, para el sol del 3D y la luz del suelo.
  final PlanAmbient? ambient;

  /// Algo nuevo creado desde el 3D (un escaneo importado): la planta lo da
  /// de alta.
  final Future<void> Function(PlanElement)? onAdd;

  /// Algo cambiado desde el 3D (movido, apuntado, retocado en el lateral):
  /// la planta lo guarda. Sin él, el 3D solo se mira.
  final Future<void> Function(PlanElement)? onChanged;

  /// Pantalla entera, con el lateral de opciones.
  final bool full;

  /// Panel: pasar a pantalla entera.
  final VoidCallback? onExpand;

  /// Panel: cerrar.
  final VoidCallback? onClose;

  /// El mundo de Unreal de esta planta (su set o su localización).
  final UnrealWorld? unrealWorld;

  /// Guarda una captura RTX de Unreal en el storyboard del plano; sin él
  /// (planta de set o de localización) no se captura.
  final UnrealCaptureSink? onUnrealCapture;

  /// «Abrir en Unreal» del proyecto de esta planta.
  final Future<void> Function()? onOpenUnreal;

  /// Proyecto de la planta: sus miniaturas de Unreal.
  final int? projectId;

  /// Pone la cenital de un escaneo (PNG) de fondo en la planta, en el
  /// rectángulo dado en metros de la planta.
  final ScanTopSink? onScanTop;

  /// Captura guiada del iPhone: sin él, el .zip solo se comparte.
  final CaptureSink? onCapture;

  /// La cámara con la que se mide y su diafragma (F6.21.4).
  final ExposureSettings? exposure;

  /// Stops de ND que lleva [exposure] puestos solos, por ser de día y no
  /// haber cámara. Se avisa sobre el visor.
  final double autoNd;
  final double? stop;

  /// Plató, interior o exterior (F6.21.1).
  final SetEnvironment? environment;

  /// Guarda lo decidido de un recinto (la altura del techo que sale del
  /// escaneo, ES.3).
  final Future<void> Function(RoomSetting)? onRoom;

  /// La planta abierta (un set o un plano): con ella, el 3D lleva encima la
  /// tira de planos y salta a sus cámaras sin volver al 2D (ED.3).
  final PlanTarget? navTarget;

  /// Abre otra planta (un plano, un set o una escena) sin salir del 3D.
  final ValueChanged<PlanTarget>? onNavigate;

  /// Al cargar, mirar por la cámara del plano abierto.
  final bool lookThrough;

  /// Al cargar, esta vista (`cam:<id>` para mirar por esa cámara): la del
  /// VF pequeño al abrirlo en grande.
  final String? initialView;

  /// En el VF pequeño, abrirlo en grande mirando por esa cámara.
  final ValueChanged<String>? onOpenVf;

  /// La tira de planos arriba del visor. En el estudio va en su panel
  /// (UI.7).
  final bool showShotStrip;

  /// Mirar por la cámara de un plano cuando lo pide otro panel (la tira de
  /// Planos del estudio).
  final ValueListenable<Plan3dLook?>? lookRequests;

  /// Importar o crear escaneos cuando lo pide la Biblioteca (UI.8).
  final ValueListenable<Plan3dScanRequest?>? scanRequests;

  /// El visor principal: el que manda la escena a Unreal y recibe sus
  /// cambios. «Por la cámara» es un segundo visor que solo mira.
  final bool primary;

  /// Añadir, duplicar, borrar y deshacer desde el 3D (ED.2).
  final Plan3dEditing? editing;

  /// Guarda lo que ve una cámara, para dibujar el storyboard encima (ED.5).
  /// Devuelve el aviso que se enseña.
  final Future<String> Function(Uint8List png, String cameraId)? onCameraStill;

  /// El entorno del estudio (ST.1): qué se ofrece para añadir, qué se ve y
  /// el orden del lateral. Sin él, todo a la vez, como antes.
  final StageWorkspace? workspace;

  /// Si una pieza se puede coger en el visor (el modo del estudio).
  final bool Function(PlanElement)? canPick;

  /// Pide otro entorno (las teclas 1, 2 y 3 en el visor).
  final ValueChanged<StageWorkspace>? onWorkspace;

  /// Antes de tocar una pieza desde el 3D o la mesa de luces: la planta de
  /// un plano la pasa a ajuste del plano si «Solo este plano» está puesto
  /// (UI.12). Sin él, el interruptor no se ofrece.
  final ValueChanged<PlanElement>? beforeChange;

  /// «Solo este plano» (UI.12): los cambios de luz se guardan en el plano y
  /// no en el set. Se recuerda al pasar de un plano a otro.
  static final shotOnly = ValueNotifier<bool>(false);

  /// El diafragma que pide la luz en el sujeto de una cámara, sin ND (para
  /// el ND automático del VF, UI.13). Nulo si no llega luz.
  final double? Function(PlanElement camera)? neededStopOf;

  /// De dónde sale el ISO de una cámara sin ISO propio (Ajustes o el
  /// equipo del proyecto), para el VF.
  final VfIsoBase Function(PlanElement camera)? isoBaseOf;

  /// Los modos de sensor del cuerpo de la cámara y elegir uno (UI.14).
  final List<String> Function(PlanElement camera)? sensorModesOf;
  final Future<void> Function(PlanElement camera, String mode)? onSensorMode;

  /// Se entra o se sale del VF (mirar por una cámara a pantalla entera).
  final ValueChanged<bool>? onLookThrough;

  /// Mirar por una cámara lo hace otro visor, el VF (UI.15): este 3D se
  /// queda libre y avisa de la cámara pedida (`cam:<id>`).
  final ValueChanged<String>? onLookCamera;

  /// La tira de planos de la planta (SV.3): con una cámara del set
  /// seleccionada, sus tarjetas la vinculan a planos (UI.16).
  final PlanStripLink? stripLink;

  const Plan3dView({
    super.key,
    required this.elements,
    required this.metersPerUnit,
    this.name,
    this.selected,
    this.onSelect,
    this.ambient,
    this.onChanged,
    this.onAdd,
    this.full = false,
    this.onExpand,
    this.onClose,
    this.unrealWorld,
    this.onUnrealCapture,
    this.onOpenUnreal,
    this.projectId,
    this.onScanTop,
    this.onCapture,
    this.exposure,
    this.autoNd = 0,
    this.stop,
    this.environment,
    this.onRoom,
    this.navTarget,
    this.onNavigate,
    this.lookThrough = false,
    this.initialView,
    this.onOpenVf,
    this.editing,
    this.onCameraStill,
    this.workspace,
    this.canPick,
    this.onWorkspace,
    this.beforeChange,
    this.neededStopOf,
    this.isoBaseOf,
    this.sensorModesOf,
    this.onSensorMode,
    this.onLookThrough,
    this.onLookCamera,
    this.stripLink,
    this.showShotStrip = true,
    this.lookRequests,
    this.scanRequests,
    this.primary = true,
  });

  static const asset = 'assets/viewer3d/index.html';

  @override
  State<Plan3dView> createState() => _Plan3dViewState();
}

class _Plan3dViewState extends State<Plan3dView> {
  InAppWebViewController? _web;

  /// iPhone a pantalla entera: panel de ajustes abierto sobre el visor.
  bool _panelOpen = false;
  bool _ready = false;
  String? _sent;
  Map<String, dynamic>? _scene;
  Timer? _debounce;
  String _view = 'iso';
  bool _cones = true;

  /// Ya se miró por la cámara del plano al abrirlo ([Plan3dView.lookThrough]).
  bool _lookedThrough = false;
  bool _initialUsed = false;

  bool _stillBusy = false;

  /// Lo que ve la cámara por la que se mira, para el storyboard (ED.5).
  Future<void> _saveStill() async {
    final save = widget.onCameraStill;
    if (save == null || !_view.startsWith('cam:') || _stillBusy) return;
    final id = _view.substring(4);
    setState(() => _stillBusy = true);
    try {
      // Con calidad (ST.5): media de pasadas, bordes limpios y sombras con
      // penumbra. Tarda poco más de medio segundo en el Mac.
      final data = await _ask(
        'iris.cameraStill(${jsonEncode(id)}, {"quality": true});',
      );
      final png = data is Map ? data['png'] : null;
      if (png is! String) throw StateError('El 3D no ha dado imagen.');
      final notice = await save(base64Decode(png), id);
      if (mounted) setState(() => _status = notice);
    } catch (e) {
      if (mounted) setState(() => _status = 'No se ha podido guardar: $e');
    } finally {
      if (mounted) setState(() => _stillBusy = false);
    }
  }

  /// Lo que se está dibujando a mano en el 3D (ST.2).
  Plan3dDrawKind? _drawing;

  void _startDraw(Plan3dDrawKind kind) {
    _stopPlacing();
    if (_measuring) _toggle('measure');
    setState(() => _drawing = kind);
    _set({'draw': kind.name});
  }

  void _stopDraw() {
    if (_drawing == null) return;
    setState(() => _drawing = null);
    _set({'draw': false});
  }

  /// Lo dibujado llega del visor: se crean sus piezas.
  Future<void> _drawn(Map message) async {
    final add = widget.onAdd;
    final kind = Plan3dDrawKind.fromName(message['kind']);
    if (mounted) setState(() => _drawing = null);
    if (add == null || kind == null) return;
    final pts = [
      for (final p in (message['pts'] as List? ?? const []))
        if (p is List && p.length >= 2)
          Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ];
    if (kind == Plan3dDrawKind.hole) {
      final save = widget.onChanged;
      final host = save == null
          ? null
          : Plan3dDraw.hole(pts, widget.elements, widget.metersPerUnit);
      if (host != null) await save!(host);
      if (mounted) {
        setState(
          () => _status = host == null
              ? 'El hueco tiene que caer dentro de un suelo o un volumen'
              : 'Hueco nuevo en ${host.displayLabel}',
        );
        _sent = null;
        _schedule();
      }
      return;
    }
    final pieces = Plan3dDraw.build(
      kind,
      pts,
      widget.elements,
      widget.metersPerUnit,
    );
    if (pieces.isEmpty) {
      if (mounted) {
        setState(
          () => _status = kind.closed
              ? 'Hacen falta al menos tres esquinas'
              : 'Hacen falta al menos dos puntos',
        );
      }
      return;
    }
    for (final el in pieces) {
      await add(el);
    }
    if (!mounted) return;
    setState(
      () => _status = switch (kind) {
        Plan3dDrawKind.walls =>
          pieces.length == 1
              ? 'Una pared nueva'
              : '${pieces.length} paredes nuevas',
        Plan3dDrawKind.slab => 'Suelo nuevo: ajusta su altura en la planta',
        Plan3dDrawKind.volume => 'Volumen nuevo',
        Plan3dDrawKind.hole => '',
      },
    );
  }

  /// Lo que se va a soltar en el suelo con el próximo toque (ED.2).
  Plan3dAddItem? _placing;

  /// El visor, para saber dónde se suelta algo encima.
  final _viewerBox = GlobalKey();

  void _startPlacing(Plan3dAddItem item) {
    _stopDraw();
    if (_measuring) _toggle('measure');
    setState(() => _placing = item);
    _set({'place': true});
  }

  void _stopPlacing() {
    if (_placing == null) return;
    setState(() => _placing = null);
    _set({'place': false});
  }

  Future<void> _placeAt(Map message) async {
    final item = _placing;
    if (item == null) return;
    _stopPlacing();
    final x = (message['x'] as num?)?.toDouble() ?? 0;
    final y = (message['y'] as num?)?.toDouble() ?? 0;
    await item.add(Plan3dEditing.canvasAt(x, y, widget.metersPerUnit));
  }

  /// Atajos de teclado del visor: Supr, ⌘D, ⌘Z, ⇧⌘Z y Esc.
  void _onKey(String? key) {
    final edit = widget.editing;
    switch (key) {
      case 'escape':
        if (_drawing != null) {
          _stopDraw();
        } else if (_placing != null) {
          _stopPlacing();
        } else if (_selected != null) {
          widget.onSelect?.call(null);
          setState(() => _selected = null);
          _pushSelection();
        }
      case 'delete' when _selected != null:
        edit?.delete?.call();
      case 'duplicate' when _selected != null:
        edit?.duplicate?.call();
      case 'undo':
        edit?.undo?.call();
      case 'redo':
        edit?.redo?.call();
      case 'next':
        _stepShot(1);
      case 'prev':
        _stepShot(-1);
      case 'nextScene':
        _stepScene(1);
      case 'prevScene':
        _stepScene(-1);
      default:
        if (StageWorkspace.fromKey(key) case final ws?) {
          widget.onWorkspace?.call(ws);
        }
    }
  }

  /// La tira de planos que se ve ahora (para pasar de plano con ← y →).
  Plan3dNav? _nav;

  /// El plano por cuya cámara se mira, si trae luz propia: el 3D del set la
  /// enseña mientras tanto (ST.3).
  Plan3dShot? _lightOf;

  /// Los focos del set con un ajuste en [_lightOf].
  Set<String> get _shotLightUids => _lightOf?.lightJson == null
      ? const {}
      : LightOverrides.decode(_lightOf!.lightJson).keys.toSet();

  /// Lo que se manda al visor: la planta, con la luz del plano si se mira
  /// por uno que la tiene. Los focos que no usa quedan apagados, así cada
  /// pieza conserva su sitio y su identificador.
  List<PlanElement> get _shown => _lightOf?.lightJson == null
      ? widget.elements
      : LightOverrides.apply(
          widget.elements,
          _lightOf!.lightJson,
          keepUnused: true,
        );

  /// Lo que se manda al visor: con la animación de las marcas en marcha,
  /// los focos con los cambios de la marca a la que se ha llegado (UI.14).
  /// Actores y cámaras se mueven aparte, sin rehacer la escena.
  List<PlanElement> get _sceneElements {
    final shown = _shown;
    final pos = PlanPlayback.instance.position;
    if (pos == null || pos < 1) return shown;
    final mark = pos.floor();
    return [
      for (final el in shown)
        el.type == ElementType.light && PlanBlocking.moves(el)
            ? PlanMarks.atPosition(el, mark)
            : el,
    ];
  }

  /// La marca por la que va la animación, para rehacer la luz al pasarla.
  int? _playMark;

  void _onPlayback() {
    if (!mounted) return;
    final pos = PlanPlayback.instance.position;
    final shown = _shown;
    final poses = <Map<String, Object>>[];
    for (final (i, el) in shown.indexed) {
      if (el.type == ElementType.light || !PlanBlocking.moves(el)) continue;
      poses.add(
        PlanScene3d.poseOf(
          pos == null ? el : PlanBlocking.poseAt(el, pos),
          PlanScene3d.idOf(el, i),
          widget.metersPerUnit,
        ),
      );
    }
    if (poses.isNotEmpty && _ready) _call('iris.pose(${jsonEncode(poses)});');
    final mark = pos?.floor();
    if (mark != _playMark) {
      _playMark = mark;
      if (shown.any(
        (e) => e.type == ElementType.light && PlanBlocking.moves(e),
      )) {
        _schedule();
      }
    }
    setState(() {});
  }

  /// Mirar por la cámara [cameraId] de [shot], con su luz.
  void _lookShot(Plan3dShot shot, String cameraId) {
    final light = shot.hasLight ? shot : null;
    if (light?.target.id != _lightOf?.target.id) {
      setState(() => _lightOf = light);
      _schedule();
    }
    _setView('cam:$cameraId');
  }

  /// En el VF de un set, la cámara por la que se mira queda seleccionada:
  /// así la tira de planos dice a qué planos va y deja vincularla (UI.16).
  void _selectLookedSetCamera(String view) {
    if (!view.startsWith('cam:') ||
        widget.stripLink == null ||
        widget.onSelect == null) {
      return;
    }
    final id = view.substring(4);
    for (final (i, el) in widget.elements.indexed) {
      if (el.type != ElementType.camera || PlanScene3d.idOf(el, i) != id) {
        continue;
      }
      if (el.layer == PlanLayer.light && !identical(el, _selected)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onSelect!(el);
        });
      }
      return;
    }
  }

  /// Deja la luz de un plano y vuelve a la del set.
  void _dropShotLight() {
    if (_lightOf == null) return;
    setState(() => _lightOf = null);
    _schedule();
  }

  /// El plano siguiente o el anterior (ST.4): si sus cámaras están en este
  /// 3D, se mira por ellas al momento; si no, se abre su planta.
  void _stepShot(int step) {
    final shots = _nav?.shots ?? const <Plan3dShot>[];
    if (shots.isEmpty) return;
    final looking = _view.startsWith('cam:') ? _view.substring(4) : null;
    var at = shots.indexWhere(
      (s) => looking != null && s.cameraIds.contains(looking),
    );
    if (at < 0) at = shots.indexWhere((s) => s.open);
    final next =
        shots[((at < 0 ? (step > 0 ? -1 : 0) : at) + step) % shots.length];
    if (next.cameraIds.isNotEmpty) {
      _lookShot(next, next.cameraIds.first);
    } else if (!next.open) {
      widget.onNavigate?.call(next.target);
    }
  }

  /// La escena siguiente o la anterior del guion (UI.12), en su primer
  /// plano.
  void _stepScene(int step) {
    final jump = step > 0 ? _nav?.nextScene : _nav?.prevScene;
    if (jump != null) widget.onNavigate?.call(jump.target);
  }

  /// «Mover cámara» (UI.12): mirar por la cámara del plano para pilotarla.
  void _pilotShot() {
    final shots = _nav?.shots ?? const <Plan3dShot>[];
    final shot =
        shots.where((s) => s.open && s.cameraIds.isNotEmpty).firstOrNull ??
        shots.where((s) => s.cameraIds.isNotEmpty).firstOrNull;
    if (shot != null) {
      _lookShot(shot, shot.cameraIds.first);
    } else {
      final cam = widget.elements.indexed
          .where((e) => e.$2.type == ElementType.camera)
          .firstOrNull;
      if (cam == null) {
        setState(() => _status = 'Este plano aún no tiene cámara');
        return;
      }
      _setView('cam:${PlanScene3d.idOf(cam.$2, cam.$1)}');
    }
    setState(
      () => _status =
          'Por la cámara: arrastra para girarla y, con dos dedos, '
          'muévela. Se guarda en el plano.',
    );
  }

  /// La lista de escenas y planos del guion; tocar uno lo abre aquí mismo
  /// (en el VF, mirando por su cámara).
  Future<void> _pickFromScript(
    List<({String scene, String place, List<Plan3dJump> shots})> script,
  ) async {
    final palette = context.palette;
    final picked = await showModalBottomSheet<PlanTarget>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * 0.7,
        child: ListView(
          key: const ValueKey('script-list'),
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            Text('Escenas y planos', style: AppTypography.titleMedium(palette)),
            const SizedBox(height: AppSpacing.sm),
            for (final sc in script) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Text(
                  [sc.scene, if (sc.place.isNotEmpty) sc.place].join(' · '),
                  style: AppTypography.label(palette),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final shot in sc.shots)
                    ChoiceChip(
                      key: ValueKey('script-${shot.target.id}'),
                      label: Text(shot.label),
                      selected: shot.current,
                      onSelected: (_) => Navigator.of(sheet).pop(shot.target),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    if (picked != null && mounted) widget.onNavigate?.call(picked);
  }

  /// La derecha de la tira (UI.12): la exposición del plano, «Mover
  /// cámara» y, en un plano, «Solo este plano».
  List<Widget> _stripTrailing(AppPalette palette, PlanTarget target) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final ev = _ev100;
    final stop = _stopNow;
    final script = _nav?.script ?? const [];
    return [
      // Todo el guion: ir a cualquier escena o plano sin salir de IRIS
      // Stage (ni del VF).
      if (script.isNotEmpty && widget.onNavigate != null)
        IconButton(
          key: const ValueKey('strip3d-scenes'),
          tooltip: 'Escenas y planos',
          visualDensity: VisualDensity.compact,
          onPressed: () => _pickFromScript(script),
          icon: const Icon(Icons.format_list_numbered, size: 20),
        ),
      if (ev != null && !narrow)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            [
              'EV ${ev.toStringAsFixed(1)}',
              if (stop != null) 'T${stop.toStringAsFixed(1)}',
            ].join(' · '),
            key: const ValueKey('strip3d-ev'),
            style: AppTypography.mono(palette),
          ),
        ),
      if (_view.startsWith('cam:'))
        narrow
            ? IconButton(
                key: const ValueKey('strip3d-free'),
                tooltip: '3D libre',
                visualDensity: VisualDensity.compact,
                onPressed: () => _setView('iso'),
                icon: const Icon(Icons.view_in_ar_outlined, size: 20),
              )
            : TextButton.icon(
                key: const ValueKey('strip3d-free'),
                onPressed: () => _setView('iso'),
                icon: const Icon(Icons.view_in_ar_outlined, size: 18),
                label: const Text('3D libre'),
              )
      else if (widget.onChanged != null)
        narrow
            ? IconButton(
                key: const ValueKey('strip3d-pilot'),
                tooltip: 'Mover cámara',
                visualDensity: VisualDensity.compact,
                onPressed: _pilotShot,
                icon: const Icon(Icons.videocam_outlined, size: 20),
              )
            : TextButton.icon(
                key: const ValueKey('strip3d-pilot'),
                onPressed: _pilotShot,
                icon: const Icon(Icons.videocam_outlined, size: 18),
                label: const Text('Mover cámara'),
              ),
      if (widget.beforeChange != null && target.scope == FloorPlanScope.shot)
        ValueListenableBuilder<bool>(
          valueListenable: Plan3dView.shotOnly,
          builder: (context, on, _) => Tooltip(
            message: on
                ? 'Los cambios de luz se guardan solo en este plano'
                : 'Los cambios de luz se guardan en el set (todos sus '
                      'planos)',
            child: FilterChip(
              key: const ValueKey('strip3d-shot-only'),
              visualDensity: VisualDensity.compact,
              avatar: Icon(
                on ? Icons.push_pin : Icons.push_pin_outlined,
                size: 16,
              ),
              label: Text(narrow ? 'Solo plano' : 'Solo este plano'),
              selected: on,
              showCheckmark: false,
              onSelected: (v) {
                Plan3dView.shotOnly.value = v;
                setState(() {});
              },
            ),
          ),
        ),
      const SizedBox(width: 4),
    ];
  }

  /// Lo que pide cada entorno al entrar en él: en Planos, mirar por una
  /// cámara; en Luz, la luz de los focos; en Espacio, la maqueta.
  void _enterWorkspace(StageWorkspace ws) {
    setState(() => _realLight = ws.realLight);
    _schedule();
    if (ws == StageWorkspace.architecture && _view.startsWith('cam:')) {
      _setView('iso');
    }
  }

  /// La cámara pilotada desde su visor (ST.4) pasa a la planta.
  Future<void> _applyCamPose(Map message) async {
    final save = widget.onChanged;
    final el = _byId(message['id']);
    if (save == null || el == null) return;
    double n(String k) => (message[k] as num?)?.toDouble() ?? 0;
    final changed = PlanScene3d.applyCamPose(
      el,
      x: n('x'),
      y: n('y'),
      h: n('h'),
      yawDeg: n('yawDeg'),
      tiltDeg: n('tiltDeg'),
      metersPerUnit: widget.metersPerUnit,
    );
    if (!changed) return;
    await save(el);
    if (mounted) _schedule();
  }

  /// Luz real (con la exposición de la cámara) o luz de trabajo (F6.21.4).
  late bool _realLight = widget.workspace?.realLight ?? true;

  /// La EV100 con la que expone el 3D, si va con luz real.
  double? _ev100;

  /// Cómo se revela la imagen con luz real (ST.3): lineal, como mide el
  /// fotómetro, o con la curva de película AgX o ACES.
  String _tone = 'linear';

  /// Falso color de exposición, por pasos respecto al gris medio.
  bool _falseColor = false;

  /// Profundidad de campo al mirar por una cámara (ST.4).
  bool _dof = true;
  bool _roof = true;

  /// Etiquetas con el nombre de cada pieza (la del seleccionado, siempre).
  bool _names = false;
  bool _ortho = false;
  final _show = {for (final (k, _) in _layers) k: true};
  late PlanElement? _selected = widget.selected;
  String? _status;

  /// La luz calculada pintada en el suelo.
  bool _floor = false;
  int _floorRun = 0;
  bool _floorBusy = false;

  bool _measuring = false;
  String? _measure;

  /// Última medida, en metros: sirve para calibrar un escaneo.
  double? _measuredM;
  final _realLength = TextEditingController();

  /// Cambios que llegan de Unreal (IRIS Stage Link).
  StreamSubscription<List<UnrealEdit>>? _fromUnreal;

  /// iPhone o iPad con ARKit: captura guiada (F6.20 E6).
  bool _canCapture = false;

  @override
  void initState() {
    super.initState();
    PlanPlayback.instance.addListener(_onPlayback);
    AppPrefs.instance.addListener(_sendGuides);
    _realLength.addListener(() => setState(() {}));
    if (widget.primary) {
      _fromUnreal = UnrealLink.instance.edits.listen(_applyFromUnreal);
    }
    widget.lookRequests?.addListener(_onLookRequest);
    widget.scanRequests?.addListener(_onScanRequest);
    _scanArrivals = PlanScanStore.arrivals.listen(
      (file) => _call('iris.rescan(${jsonEncode(file)});'),
    );
    UnrealThumbs.instance.addListener(_onThumbs);
    ArchTerrain.brush.addListener(_onBrush);
    unawaited(_shareScanFolders());
    unawaited(
      ScanCaptureChannel.isSupported().then((ok) {
        if (ok && mounted) setState(() => _canCapture = true);
      }),
    );
    _schedule();
  }

  StreamSubscription<String>? _scanArrivals;

  /// Huella de la estructura ya guardada para Unreal, y espera tras el
  /// último cambio antes de exportarla de nuevo.
  String? _structureKey;
  Timer? _structureTimer;

  /// Con Unreal conectado, la estructura del set (paredes, huecos, techos,
  /// telas, truss) va a Unreal como malla cuando cambia (F6.21.3).
  void _offerStructure(Map<String, dynamic> scene) {
    final key = PlanScene3d.structureKey(scene);
    if (key == null || key == _structureKey) return;
    if (!UnrealLink.instance.isOn || widget.projectId == null) return;
    _structureTimer?.cancel();
    _structureTimer = Timer(const Duration(seconds: 2), () async {
      final web = _web, projectId = widget.projectId;
      if (!mounted || web == null || !_ready || projectId == null) return;
      final result = await web.callAsyncJavaScript(
        functionBody: 'return await iris.structureGlb();',
      );
      final b64 = result?.value;
      if (b64 is! String || b64.isEmpty) return;
      final path = await MediaStorage.writeProjectFileBytes(
        projectId: projectId,
        subfolder: 'unreal_sets',
        bytes: base64Decode(b64),
        fileName: '$key.glb',
      );
      _structureKey = key;
      UnrealStagePayload.structure = {
        'file': '$key.glb',
        'folder': File(path).parent.path,
      };
      if (mounted) _schedule();
    });
  }

  /// Unreal, en este mismo PC, importa los escaneos de estas carpetas.
  Future<void> _shareScanFolders() async {
    final projectId = widget.projectId;
    final folders = <String>[
      if (projectId != null)
        if (await PlanScanStore.pathFor(projectId, 'x.glb') case final path?)
          File(path).parent.path,
      (await ScanStore.dir()).path,
    ];
    UnrealStagePayload.scanFolders = folders;
  }

  @override
  void didUpdateWidget(Plan3dView old) {
    super.didUpdateWidget(old);
    if (widget.workspace case final ws? when ws != old.workspace) {
      _enterWorkspace(ws);
    }
    // Otro plano con el visor ya abierto (FL.6): se mira por su cámara.
    if (widget.lookThrough && widget.navTarget != old.navTarget) {
      _lookedThrough = false;
    }
    _schedule();
    if (old.selected != widget.selected) {
      _selected = widget.selected;
      _pushSelection();
      // En el iPhone, tocar una pieza abre sus ajustes.
      if (widget.selected != null) _panelOpen = true;
    }
  }

  int _scanServed = 0;

  void _onScanRequest() {
    final req = widget.scanRequests?.value;
    if (req == null || req.serial == _scanServed || !mounted) return;
    _scanServed = req.serial;
    unawaited(switch (req.action) {
      Plan3dScanAction.importFile => _importScan(),
      Plan3dScanAction.build => _buildScan(),
      Plan3dScanAction.planFromCapture => _planFromCapture(),
      Plan3dScanAction.captureWithPhone => _captureWithPhone(),
    });
  }

  void _onLookRequest() {
    final look = widget.lookRequests?.value;
    if (look == null || !mounted) return;
    _lookShot(look.$1, look.$2);
  }

  @override
  void dispose() {
    _coveredBy?.removeStatusListener(_onCovered);
    PlanPlayback.instance.removeListener(_onPlayback);
    AppPrefs.instance.removeListener(_sendGuides);
    widget.lookRequests?.removeListener(_onLookRequest);
    widget.scanRequests?.removeListener(_onScanRequest);
    _fromUnreal?.cancel();
    _scanArrivals?.cancel();
    _structureTimer?.cancel();
    UnrealThumbs.instance.removeListener(_onThumbs);
    ArchTerrain.brush.removeListener(_onBrush);
    _debounce?.cancel();
    _realLength.dispose();
    super.dispose();
  }

  /// La planta cambia a menudo mientras se arrastra: se manda al 3D como
  /// mucho cada 150 ms y solo si ha cambiado.
  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), _push);
  }

  Map<String, dynamic> _buildScene() => PlanScene3d.build(
    _sceneElements,
    metersPerUnit: widget.metersPerUnit,
    exposure: _exposureNow,
    stop: _stopNow,
    environment: widget.environment,
    name: widget.name,
    ambient: widget.ambient,
  );

  Future<void> _push() async {
    if (!mounted) return;
    // La animación de las marcas, con las de lo que hay ahora.
    PlanPlayback.instance.load(_shown, widget.metersPerUnit);
    final scene = _buildScene();
    // Unreal recibe la misma escena, esté o no listo el visor (siempre con
    // la exposición: la luz de trabajo es solo para el visor).
    // Otra estructura (otro set, o una pared movida): la anterior no se
    // manda mientras se exporta la nueva.
    if (PlanScene3d.structureKey(scene) != _structureKey) {
      UnrealStagePayload.structure = null;
    }
    if (widget.primary) {
      UnrealLink.instance.offer(scene, world: widget.unrealWorld);
      _offerStructure(scene);
    }
    if (!_realLight) scene['lightMode'] = 'work';
    final web = _web;
    if (!_ready || web == null) return;
    final json = jsonEncode(scene);
    if (json == _sent) return;
    _sent = json;
    setState(() => _scene = scene);
    // Si se abre mirando por una cámara, el visor no prepara antes la vista
    // general: son segundos para algo que no se llega a ver.
    final looks =
        !_lookedThrough &&
        (widget.lookRequests?.value != null ||
            (!_initialUsed && widget.initialView != null) ||
            (widget.lookThrough && _cameras.isNotEmpty));
    await web.evaluateJavascript(
      source: 'iris.load($json);${looks ? 'iris.hold();' : ''}',
    );
    // La escena nueva pone a cada uno en su marca 1: si se está viendo el
    // movimiento, vuelven a donde iban.
    if (PlanPlayback.instance.active) _onPlayback();
    // Un plano pedido desde la tira de Planos antes de que hubiera visor.
    final pending = widget.lookRequests?.value;
    if (!_lookedThrough && pending != null) {
      final look = pending;
      _lookedThrough = true;
      _lookShot(look.$1, look.$2);
    }
    // La vista con la que se abrió, solo la primera vez: en otro plano esa
    // cámara ya no está y se mira por la suya.
    final initial = _initialUsed ? null : widget.initialView;
    if (!_lookedThrough && initial != null) {
      _lookedThrough = true;
      _initialUsed = true;
      _setView(initial);
    }
    if (widget.lookThrough && !_lookedThrough && _cameras.isNotEmpty) {
      _lookedThrough = true;
      _setView('cam:${_cameras.first.$1}');
    }
    unawaited(_sendThumbs());
    await _pushSelection();
    if (_floor) unawaited(_pushFloor());
  }

  /// Miniaturas 3/4 ya mandadas al visor.
  final _sentThumbs = <String>{};

  /// Manda al visor las miniaturas que pide la escena y aún no tiene: van
  /// una vez, como imagen, y el visor rehace el atrezzo con ellas.
  Future<void> _sendThumbs() async {
    final projectId = widget.projectId;
    final scene = _scene;
    if (projectId == null || scene == null || !_ready) return;
    final out = <String, String>{};
    for (final p in (scene['props'] as List? ?? const []).cast<Map>()) {
      final key = p['thumb'] as String?;
      if (key == null || _sentThumbs.contains(key)) continue;
      final file = UnrealThumbs.instance.file(projectId, key);
      if (file == null) continue;
      try {
        out[key] =
            'data:image/png;base64,${base64Encode(await File(file).readAsBytes())}';
        _sentThumbs.add(key);
      } catch (_) {}
    }
    // Las fotos de la localización puestas en paredes y suelos (ST.2).
    for (final list in [scene['walls'], scene['solids']]) {
      for (final w in (list as List? ?? const []).cast<Map>()) {
        final key = w['photo'] as String?;
        if (key == null || _sentThumbs.contains(key)) continue;
        final file = await PhotoTexture.fileIn(projectId, key);
        if (file == null) continue;
        try {
          out[key] =
              'data:image/jpeg;base64,${base64Encode(await file.readAsBytes())}';
          _sentThumbs.add(key);
        } catch (_) {}
      }
    }
    if (out.isNotEmpty) await _call('iris.thumbs(${jsonEncode(out)});');
  }

  /// Pone en la pieza seleccionada una foto de la localización (ST.2).
  /// El calco mandado al visor ahora («archivo·opacidad»), para no leer la
  /// foto otra vez.
  String? _calcoSent;

  /// La cámara por la que se mira, si es de esta planta.
  bool? _vfSent;

  /// Avisa a la pantalla de si se mira por una cámara (el VF).
  void _notifyVf() {
    final vf = _view.startsWith('cam:');
    // Al llegar a otro plano con el VF abierto, la cámara del anterior ya no
    // está y el visor sale un momento de ella: no es que se cierre el VF.
    if (!vf && widget.lookThrough && Plan3dStageLink.instance.waiting) return;
    if (vf == _vfSent) return;
    _vfSent = vf;
    final cb = widget.onLookThrough;
    if (cb != null) WidgetsBinding.instance.addPostFrameCallback((_) => cb(vf));
  }

  /// Con ND automático, el de la cámara por la que se mira sigue a la luz.
  void _syncAutoNd(PlanElement cam, double? needed) {
    final save = widget.onChanged;
    if (save == null ||
        !VfExposure.syncAuto(cam, needed, baseStop: widget.stop))
      return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await save(cam);
      if (mounted) _schedule();
    });
  }

  /// La exposición del 3D: en el VF, la de la cámara por la que se mira
  /// (su ISO, obturación, fotogramas y ND), como un visor de verdad; si
  /// no, la del plano.
  ExposureSettings? get _exposureNow {
    final base = widget.exposure;
    final cam = widget.full ? _lookingCamera : null;
    if (base == null || cam == null) return base;
    double read(String key, double fallback) =>
        (cam.props[key] as num?)?.toDouble() ?? fallback;
    final iso = widget.isoBaseOf == null
        ? read(CameraExposure.isoKey, base.iso)
        : VfIso.of(cam, widget.isoBaseOf!(cam));
    return ExposureSettings(
      iso: iso,
      shutterDeg: read(CameraExposure.shutterKey, base.shutterDeg),
      fps: read(CameraExposure.fpsKey, base.fps),
      // El ND lo lleva la cámara (Auto, Sin o A mano): sin él, nada.
      ndStops: read(CameraExposure.ndKey, 0),
    );
  }

  /// El T del 3D: en el VF, el de la cámara por la que se mira.
  double? get _stopNow {
    final cam = widget.full ? _lookingCamera : null;
    return (cam?.props[CameraExposure.stopKey] as num?)?.toDouble() ??
        widget.stop;
  }

  PlanElement? get _lookingCamera =>
      _view.startsWith('cam:') ? _byId(_view.substring(4)) : null;

  /// Las guías del visor que ya tiene el 3D (UI.15).
  String? _guidesSent;

  /// Manda al visor las guías del VF si han cambiado en Ajustes.
  void _sendGuides() {
    if (!_ready) return;
    final g = VfGuides.of(AppPrefs.instance).toJson();
    final key = jsonEncode(g);
    if (key == _guidesSent) return;
    _guidesSent = key;
    _set({'guides': g});
  }

  /// Manda al visor el calco de la cámara por la que se mira, o lo quita.
  Future<void> _sendCalco() async {
    final cam = _lookingCamera, projectId = widget.projectId;
    final file = cam == null ? null : CameraCalco.fileOf(cam);
    final key = file == null ? null : '$file·${CameraCalco.opacityOf(cam!)}';
    if (key == _calcoSent) return;
    _calcoSent = key;
    if (file == null || projectId == null) {
      await _call('iris.set(${jsonEncode({'calco': null})});');
      return;
    }
    final f = await PhotoTexture.fileIn(projectId, file);
    if (f == null || _calcoSent != key) return;
    final src = 'data:image/jpeg;base64,${base64Encode(await f.readAsBytes())}';
    await _call(
      'iris.set(${jsonEncode({
        'calco': {'src': src, 'opacity': CameraCalco.opacityOf(cam!)},
      })});',
    );
  }

  /// Pone (o cambia) la foto del calco de la cámara por la que se mira.
  Future<void> _pickCalco() async {
    final cam = _lookingCamera, projectId = widget.projectId;
    final save = widget.onChanged;
    if (cam == null || projectId == null || save == null) return;
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: 'Foto para calcar',
      type: FileType.image,
      withData: true,
    );
    final bytes = picked?.files.single.bytes;
    if (bytes == null) return;
    final file = await PhotoTexture.save(projectId, bytes);
    if (file == null) return;
    CameraCalco.set(cam, file);
    await save(cam);
    if (mounted) setState(() {});
    await _sendCalco();
  }

  void _onThumbs() {
    // Una miniatura nueva (o rehecha): se vuelve a mandar.
    _sentThumbs.clear();
    unawaited(_sendThumbs());
  }

  /// Calcula la luz en el suelo aparte y la manda; si entretanto la planta
  /// ha cambiado, se descarta y vale la siguiente.
  Future<void> _pushFloor() async {
    final run = ++_floorRun;
    if (!_floor) {
      await _call('iris.floor(null);');
      return;
    }
    setState(() => _floorBusy = true);
    final floor = await LightFloor.build(
      widget.elements,
      metersPerUnit: widget.metersPerUnit,
      ambient: widget.ambient,
    );
    if (!mounted || run != _floorRun) return;
    setState(() => _floorBusy = false);
    await _call('iris.floor(${jsonEncode(floor)});');
  }

  Future<void> _pushSelection() async {
    final web = _web;
    if (!_ready || web == null) return;
    final index = _selected == null ? -1 : widget.elements.indexOf(_selected!);
    final id = index < 0
        ? null
        : PlanScene3d.idOf(widget.elements[index], index);
    await web.evaluateJavascript(source: 'iris.select(${jsonEncode(id)});');
    // Las asas de sus puntas, para modelar (ST.2): en Espacio, si se puede
    // guardar.
    final modelling =
        widget.onChanged != null &&
        (widget.workspace == null ||
            widget.workspace == StageWorkspace.architecture);
    final handles = id == null || !modelling
        ? null
        : Plan3dVertices.of(widget.elements[index], id, widget.metersPerUnit);
    final scalable =
        id != null &&
        widget.onChanged != null &&
        PlanDimensions.has(widget.elements[index], widget.metersPerUnit);
    await web.evaluateJavascript(
      source:
          'iris.set(${jsonEncode({
            'vertices': handles,
            'scalable': [if (scalable) id],
            'gizmo': _gizmo,
            'snap': {'move': _snap.move, 'rotate': _snap.rotate, 'scale': _snap.scale},
          })});',
    );
  }

  /// El modo del gizmo (UI.4): `all` (arrastrar, aro y flecha), `select`,
  /// `move`, `rotate` o `scale`. Lo cambian Q, W, E y R en el visor.
  static String _gizmo = 'all';

  /// El imán del visor: metros, grados y veces (0, sin imán).
  static Plan3dSnap _snap = (move: 0, rotate: 0, scale: 0);

  void _setGizmo(String mode) {
    setState(() => _gizmo = mode);
    _set({'gizmo': mode});
  }

  void _setSnap({double? move, double? rotate, double? scale}) {
    setState(
      () => _snap = (
        move: move ?? _snap.move,
        rotate: rotate ?? _snap.rotate,
        scale: scale ?? _snap.scale,
      ),
    );
    _set({
      'snap': {
        'move': _snap.move,
        'rotate': _snap.rotate,
        'scale': _snap.scale,
      },
    });
  }

  /// Un vértice soltado en el visor pasa a la planta, con imán.
  Future<void> _applyVertex(Map message) async {
    final save = widget.onChanged;
    final el = _byId(message['id']);
    if (save == null || el == null) return;
    final i = (message['i'] as num?)?.toInt() ?? -1;
    final List<PlanElement> changed;
    if (message['type'] == 'vertexRemove') {
      changed = Plan3dVertices.remove(el, i) ? [el] : const [];
    } else {
      changed = Plan3dVertices.move(
        el,
        i,
        (message['x'] as num?)?.toDouble() ?? 0,
        (message['y'] as num?)?.toDouble() ?? 0,
        widget.elements,
        widget.metersPerUnit,
        insert: message['insert'] == true,
      );
    }
    for (final c in changed) {
      await save(c);
    }
    if (!mounted) return;
    _sent = null;
    _schedule();
    // Las asas vuelven a su sitio (pegadas, o donde estaban si no cambió).
    await _pushSelection();
  }

  /// La escala del pellizco del trackpad en curso.
  double _pinchScale = 1;

  Future<void> _call(String js) async => _web?.evaluateJavascript(source: js);

  void _setView(String v) {
    final route = widget.onLookCamera;
    if (route != null && v.startsWith('cam:')) {
      route(v);
      return;
    }
    if (!v.startsWith('cam:')) _dropShotLight();
    setState(() => _view = v);
    _notifyVf();
    _call('iris.view(${jsonEncode(v)});');
    // Entrar o salir del VF cambia la exposición (la de esa cámara).
    _schedule();
    unawaited(_sendCalco());
  }

  void _set(Map<String, Object> options) =>
      _call('iris.set(${jsonEncode(options)});');

  /// La vista actual (`iso`, `cam:<id>`…), para las pruebas.
  @visibleForTesting
  String get debugView => _view;

  /// Lo que mandaría el visor, para las pruebas (no hay visor web).
  @visibleForTesting
  dynamic debugMessage(Map<String, Object?> message) => _onMessage([message]);

  dynamic _onMessage(List<dynamic> args) {
    final message = args.isEmpty ? null : args.first;
    if (message is! Map) return null;
    switch (message['type']) {
      case 'ready':
        _ready = true;
        _sent = null;
        _calcoSent = null;
        _guidesSent = null;
        final bg = context.palette.background;
        final hex = (bg.toARGB32() & 0xFFFFFF)
            .toRadixString(16)
            .padLeft(6, '0');
        _set({
          'bg': '#$hex',
          'cones': _cones,
          'roof': _roof,
          'ortho': _ortho,
          'names': _names,
          'show': _show,
          'brush': ArchTerrain.brush.value != null,
          'tone': _tone,
          'falseColor': _falseColor,
          'dof': _dof,
          'paused': _paused == true,
          'nav':
              AppPrefs.instance.get(
                PlanPrefs.unrealNav,
                projectId: widget.projectId,
              )
              ? 'unreal'
              : 'orbit',
        });
        _sendGuides();
        _push();
      case 'place':
        _placeAt(message);
      case 'key':
        _onKey(message['key'] as String?);
      case 'select':
        final id = message['id'];
        PlanElement? hit;
        for (final (i, el) in widget.elements.indexed) {
          if (PlanScene3d.idOf(el, i) == id) hit = el;
        }
        // Lo que el modo no deja coger (UI.2) no se elige ni se mueve.
        if (hit != null && !(widget.canPick?.call(hit) ?? true)) {
          hit = null;
          unawaited(_call('iris.select(null);'));
        }
        if (mounted) setState(() => _selected = hit);
        widget.onSelect?.call(hit);
      case 'measure':
        String m(Object? v) =>
            '${((v as num?) ?? 0).toStringAsFixed(2).replaceAll('.', ',')} m';
        if (mounted) {
          setState(() {
            _measuredM = (message['d'] as num?)?.toDouble();
            _measure =
                '${m(message['d'])} · en planta ${m(message['dxy'])} · '
                'desnivel ${m(message['dz'])}';
          });
        }
      case 'scanData':
        // El visor pide los bytes de un escaneo: se le devuelven en base64.
        return ScanStore.bytesOf(
          message['file'] as String,
          projectId: widget.projectId,
        ).then((bytes) => bytes == null ? null : base64Encode(bytes));
      case 'lightMode':
        final ev = message['ev100'];
        if (mounted) {
          setState(
            () => _ev100 = message['physical'] == true && ev is num
                ? ev.toDouble()
                : null,
          );
        }
      case 'scanError':
        if (mounted) {
          setState(() => _status = 'Escaneo: ${message['message']}');
        }
      case 'move' || 'aim' || 'rotate' || 'lift' || 'scale':
        _applyFrom3d(message);
      case 'gizmo':
        if (mounted) setState(() => _gizmo = '${message['mode']}');
      case 'camPose':
        _applyCamPose(message);
      case 'vertex' || 'vertexRemove':
        _applyVertex(message);
      case 'drawn':
        _drawn(message);
      case 'brush':
        _brushAt(message);
      case 'brushEnd':
        _brushEnd();
      case 'view':
        final v = message['view'] as String;
        final route = widget.onLookCamera;
        if (route != null && v.startsWith('cam:')) {
          // Este 3D no mira por cámaras: vuelve a su vista y lo hace el VF.
          _call('iris.view(${jsonEncode(_view.isEmpty ? 'iso' : _view)});');
          route(v);
          return null;
        }
        if (!v.startsWith('cam:')) _dropShotLight();
        if (mounted) setState(() => _view = v);
        _selectLookedSetCamera(v);
        _notifyVf();
        _schedule();
        unawaited(_sendCalco());
      case 'loaded':
        final lit = message['lit'];
        // Las encendidas (antes contaba también las apagadas).
        final total = message['on'] ?? message['fixtures'];
        if (mounted && total is num && lit is num) {
          // Solo en el visor principal y con la luz de los focos: en la
          // maqueta o por la cámara no dice nada útil (UI.10).
          setState(
            () => _status = total > lit && widget.primary && _realLight
                ? '$lit de $total focos con luz real'
                : null,
          );
        }
    }
    return null;
  }

  PlanElement? _byId(Object? id) {
    for (final (i, el) in widget.elements.indexed) {
      if (PlanScene3d.idOf(el, i) == id) return el;
    }
    return null;
  }

  /// Lo arrastrado en el 3D pasa a la planta: se mueve o se apunta el
  /// elemento y la planta lo guarda (y, si es una luz, la cuelga del truss
  /// que tenga cerca).
  Future<void> _applyFrom3d(Map message) async {
    final save = widget.onChanged;
    final el = _byId(message['id']);
    if (save == null || el == null) return;
    // Un foco con la luz del plano a la vista: lo que se ve no es el del
    // set, así que no se toca desde aquí; se cambia en la planta del plano.
    if (_shotLightUids.contains(LightOverrides.uidOf(el))) {
      _sent = null;
      _schedule();
      if (mounted) {
        setState(
          () => _status =
              'Este foco está ajustado en ${_lightOf!.target.label}: '
              'cámbialo en su planta',
        );
      }
      return;
    }
    widget.beforeChange?.call(el);
    double n(String k) => (message[k] as num?)?.toDouble() ?? 0;
    final mpu = widget.metersPerUnit;
    if (message['type'] == 'move') {
      if (!PlanScene3d.moveBy(el, n('dx'), n('dy'), widget.elements, mpu)) {
        return;
      }
    } else if (message['type'] == 'rotate') {
      if (!PlanTransform.canRotate(el)) return;
      PlanTransform.setRotation(el, el.rotation + n('deg'));
    } else if (message['type'] == 'lift') {
      PlanTransform.liftBy(el, n('dz'));
    } else if (message['type'] == 'scale') {
      // El gizmo de escalar (UI.4): ancho, fondo y alto, a sus medidas.
      double k(String key) => (message[key] as num?)?.toDouble() ?? 1;
      if (!PlanDimensions.scale(el, k('sx'), k('sy'), k('sz'), mpu)) {
        _sent = null;
        _schedule();
        return;
      }
    } else if (el.type == ElementType.light) {
      PlanScene3d.aimAt(el, n('x'), n('y'), n('z'), mpu);
    } else {
      return;
    }
    await save(el);
    if (!mounted) return;
    setState(() => _selected = el);
    _schedule();
  }

  /// El pincel del terreno puesto en su panel: en el 3D, arrastrar sobre
  /// el terreno lo trabaja (AM.7).
  void _onBrush() {
    if (_ready) _set({'brush': ArchTerrain.brush.value != null});
  }

  PlanElement? _brushed;
  Offset? _brushLast;

  void _brushAt(Map message) {
    final brush = ArchTerrain.brush.value;
    if (brush == null) return;
    final mpu = widget.metersPerUnit;
    final p = Plan3dEditing.canvasAt(
      (message['x'] as num?)?.toDouble() ?? 0,
      (message['y'] as num?)?.toDouble() ?? 0,
      mpu,
    );
    if (message['start'] == true) {
      _brushLast = null;
      final sel = _selected;
      _brushed = sel != null && ArchTerrain.isTerrain(sel)
          ? sel
          : widget.elements
                .where((e) => ArchTerrain.isTerrain(e))
                .where((e) => ArchTerrain.contains(e, p, mpu))
                .firstOrNull;
    }
    final t = _brushed;
    if (t == null) return;
    final first = _brushLast == null;
    final moved = (p - (_brushLast ?? p)).distance * mpu;
    _brushLast = p;
    ArchTerrain.stroke(
      t,
      p,
      brush,
      mpu,
      amount: first
          ? 0.25
          : (moved / math.max(0.1, brush.radiusM)).clamp(0.02, 1.0),
    );
    _schedule();
  }

  Future<void> _brushEnd() async {
    final t = _brushed, save = widget.onChanged;
    _brushed = null;
    _brushLast = null;
    if (t != null && save != null) await save(t);
    if (mounted) _schedule();
  }

  /// Lo que se ha movido, regulado o recoloreado en Unreal vuelve a la
  /// planta y se guarda, como si se hubiera hecho en este 3D.
  Future<void> _applyFromUnreal(List<UnrealEdit> edits) async {
    final save = widget.onChanged;
    if (save == null || !mounted) return;
    for (final edit in edits) {
      final el = _byId(edit.id);
      if (el == null || !edit.claim()) continue;
      if (UnrealReturn.apply(el, edit, widget.elements, widget.metersPerUnit)) {
        await save(el);
      }
    }
    if (mounted) _preview();
  }

  /// Retoque desde el lateral: repinta mientras se arrastra y guarda al
  /// soltar.
  void _preview() {
    setState(() {});
    _schedule();
  }

  Future<void> _update() async {
    final el = _selected, save = widget.onChanged;
    if (el == null || save == null) return;
    await save(el);
    if (mounted) _preview();
  }

  /// Importa un escaneo (Polycam, Luma AI…): se copia a la carpeta de la
  /// app y se coloca en el centro de lo que hay.
  Future<void> _importScan() async {
    final add = widget.onAdd;
    if (add == null) return;
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: 'Importar un escaneo',
      type: FileType.custom,
      allowedExtensions: [...PlanScan.formats, if (ScanUsdz.supported) 'usdz'],
    );
    final path = picked?.files.single.path;
    if (path == null) return;
    final name = path.split(Platform.pathSeparator).last;
    if (!ScanUsdz.isUsdz(path)) return _addScan(path, name);
    setState(() => _status = 'Convirtiendo el USDZ…');
    final String obj;
    try {
      obj = await ScanUsdz.toObj(path);
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _status = 'No se pudo abrir el USDZ: ${e.message}');
      }
      return;
    }
    await _addScan(obj, name);
    await ScanUsdz.discard(obj);
  }

  /// Crea un escaneo con RealityScan a partir de fotos o vídeo (F6.20 E) y
  /// lo pone en la planta como uno importado.
  Future<void> _buildScan() async {
    if (widget.onAdd == null) return;
    final result = await ScanBuilderSheet.show(context);
    if (result == null) return;
    await _addScan(
      result.irisGlb,
      result.folder.split(Platform.pathSeparator).last,
      unrealPath: result.highGlb,
    );
    if (mounted) {
      setState(
        () => _status = result.metric
            ? 'Escaneo en metros reales (captura del iPhone): no hace falta '
                  'calibrarlo.'
            : 'Escaneo puesto. Calíbralo con una medida antes de proponer '
                  'paredes.',
      );
    }
  }

  /// Captura guiada con el iPhone (F6.20 E6). Queda pendiente en la planta
  /// y pasa sola al PC con RealityScan; sin planta, se comparte el .zip.
  Future<void> _captureWithPhone() async {
    // Se toma antes: si al terminar este visor ya no existe (la planta se
    // rehízo al girar el móvil), la captura se guarda igual.
    final save = widget.onCapture;
    final name = widget.name ?? 'Localización';
    final ultraWide = await ScanCaptureChannel.chooseLens(context);
    if (ultraWide == null) return;
    final path = await ScanCaptureChannel.start(name, ultraWide: ultraWide);
    if (path == null) return;
    if (save != null) {
      String status;
      try {
        status = await save(path);
      } catch (e) {
        status =
            'No se pudo guardar la captura ($e). Las fotos siguen en '
            'el iPhone: recupéralas desde el panel de escaneo del set.';
      }
      if (mounted) setState(() => _status = status);
      return;
    }
    if (!mounted) return;
    setState(
      () => _status =
          'Captura guardada. Pásala al PC y ábrela en «Crear escaneo» → '
          '«Captura del iPhone».',
    );
    await Share.shareXFiles([
      XFile(path),
    ], subject: 'Captura de localización de IRIS');
  }

  /// [unrealPath]: la malla con todo el detalle, que Unreal usa en vez de
  /// la de IRIS (F6.20 E5).
  Future<void> _addScan(String path, String name, {String? unrealPath}) async {
    final add = widget.onAdd;
    if (add == null) return;
    final file = await ScanStore.import(path, projectId: widget.projectId);
    if (unrealPath != null && await File(unrealPath).exists()) {
      await ScanStore.saveUnrealVersion(file, unrealPath);
    }
    // Construido desde una captura del iPhone: su carpeta queda al lado
    // (`captura`), con las fotos que se enseñan al revisar.
    final captureDir = '${File(path).parent.path}/captura';
    final hasCapture = CapturePackage.isCapture(captureDir);
    final size = await File(path).length();
    if (mounted) {
      setState(
        () => _status = widget.projectId == null
            ? 'Escaneo importado (solo en este equipo).'
            : PlanScanStore.fitsCloud(size)
            ? 'Escaneo importado; se sube a la nube para el resto de equipos.'
            : 'Escaneo importado, pero pesa '
                  '${(size / 1048576).round()} MB: no se sube a la nube '
                  '(máximo 50). Expórtalo con menos detalle para usarlo en '
                  'otros equipos.',
      );
    }
    var centre = Offset.zero;
    if (widget.elements.isNotEmpty) {
      for (final el in widget.elements) {
        centre += el.position;
      }
      centre /= widget.elements.length.toDouble();
    }
    final scan = PlanScan.create(
      centre,
      file: file,
      format: file.split('.').last,
      name: name,
    );
    if (hasCapture) scan.props[PlanScan.captureKey] = captureDir;
    await add(scan);
    if (!mounted) return;
    setState(() => _selected = scan);
    _schedule();
  }

  List<Widget> _scanSection(AppPalette palette) {
    final el = _selected;
    final caption = AppTypography.caption(
      palette,
    ).copyWith(color: palette.textTertiary);
    if (el == null || !PlanScan.isScan(el)) {
      return [
        if (widget.onAdd != null)
          OutlinedButton.icon(
            icon: const Icon(Icons.view_in_ar, size: 16),
            label: const Text('Importar escaneo (GLB, OBJ, PLY)'),
            onPressed: _importScan,
          ),
        if (widget.onAdd != null && ScanBuilderSheet.supported)
          OutlinedButton.icon(
            icon: const Icon(Icons.photo_camera_back_outlined, size: 16),
            label: const Text('Crear escaneo desde fotos o vídeo'),
            onPressed: _buildScan,
          ),
        if (widget.onAdd != null && widget.projectId != null)
          OutlinedButton.icon(
            key: const ValueKey('plan-from-capture'),
            icon: const Icon(Icons.architecture, size: 16),
            label: const Text('Sacar la planta de una captura'),
            onPressed: _planFromCapture,
          ),
        if (_canCapture) ...[
          FilledButton.icon(
            icon: const Icon(Icons.photo_camera_outlined, size: 16),
            label: const Text('Capturar localización con el iPhone'),
            onPressed: _captureWithPhone,
          ),
          Text(
            'Recorre el sitio despacio: las fotos se hacen solas y la app '
            'avisa de lo que falta. Luego manda el .zip al PC y ábrelo en '
            '«Crear escaneo» → «Captura del iPhone»: sale en metros reales.',
            style: caption,
          ),
        ],
        Text(
          'De RealityScan, Polycam o Luma AI: exporta en GLB (o OBJ) con '
          'texturas y, para que viaje a otros equipos, de menos de 50 MB '
          '(en RealityScan, detalle medio). El USDZ del iPhone no vale: '
          'expórtalo como GLB. Luego tócalo para colocarlo, girarlo y '
          'ponerlo a escala.',
          style: caption,
        ),
      ];
    }
    Widget slider(
      String label,
      String value,
      double current,
      double min,
      double max,
      ValueChanged<double> set,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: AppTypography.caption(palette))),
            Text(value, style: AppTypography.mono(palette)),
          ],
        ),
        Slider(
          value: current.clamp(min, max),
          min: min,
          max: max,
          onChanged: (v) {
            set(v);
            _preview();
          },
          onChangeEnd: (_) => _update(),
        ),
      ],
    );
    final real = double.tryParse(_realLength.text.replaceAll(',', '.'));
    return [
      Text(
        el.props[PlanScan.nameKey] as String? ?? 'Escaneo',
        style: AppTypography.bodyMedium(palette),
      ),
      slider(
        'Giro',
        '${el.rotation.round()}°',
        el.rotation,
        0,
        359,
        (v) => el.rotation = v.roundToDouble(),
      ),
      slider(
        'Subir o bajar (su suelo al de la planta)',
        '${PlanScan.offsetZ(el).toStringAsFixed(2)} m',
        PlanScan.offsetZ(el),
        -5,
        5,
        (v) => el.props[PlanScan.offsetKey] = (v * 100).round() / 100,
      ),
      slider(
        'Escala',
        PlanScan.scale(el).toStringAsFixed(3),
        PlanScan.scale(el),
        0.01,
        10,
        (v) => el.props[PlanScan.scaleKey] = v,
      ),
      Text(
        'A escala con una medida: activa «Medir», toca los dos extremos de '
        'algo que conozcas (una puerta, una baldosa) y escribe lo que mide.',
        style: caption,
      ),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _realLength,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                isDense: true,
                labelText: 'Mide de verdad (m)',
                helperText: _measuredM == null
                    ? 'Aún no hay medida'
                    : 'En el escaneo: ${_measuredM!.toStringAsFixed(2)} m',
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          FilledButton(
            onPressed: _measuredM == null || real == null || real <= 0
                ? null
                : () {
                    PlanScan.calibrate(el, _measuredM!, real);
                    _measuredM = null;
                    _realLength.clear();
                    _update();
                  },
            child: const Text('Calibrar'),
          ),
        ],
      ),
      if (widget.onScanTop != null) ...[
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          icon: const Icon(Icons.layers_outlined, size: 16),
          label: const Text('Cenital de fondo en la planta'),
          onPressed: () => _scanTop(el),
        ),
        Text(
          'Una vista desde arriba del escaneo, a escala, debajo de la planta '
          'para calcar paredes y muebles. Calíbralo antes.',
          style: caption,
        ),
      ],
      if (widget.onAdd != null) ...[
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          icon: const Icon(Icons.border_outer, size: 16),
          label: const Text('Revisar el escaneo'),
          onPressed: () => _reviewScan(el),
        ),
        Text(
          'Paredes, puertas, ventanas, techo y muebles sacados del escaneo, '
          'para aceptarlos o corregirlos. Calíbralo antes.',
          style: caption,
        ),
      ],
      if (widget.onChanged != null) ...[
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          icon: const Icon(Icons.straighten, size: 16),
          label: const Text('Ajustar mis paredes al escaneo'),
          onPressed: () => _snapWalls(el),
        ),
      ],
    ];
  }

  /// Llama al visor con [source] y lee el JSON que devuelve.
  Future<Object?> _ask(String source) async {
    final raw = await _web?.evaluateJavascript(source: source);
    return raw is String ? jsonDecode(raw) : null;
  }

  /// Lleva puntos (x, y, z seguidos) por `iris.scanToPlan` o
  /// `iris.planToScan` del escaneo [id].
  Future<List<double>?> _mapPoints(
    String fn,
    String id,
    List<double> pts,
  ) async {
    final data = await _ask('iris.$fn(${jsonEncode(id)}, ${jsonEncode(pts)});');
    return data is List ? [for (final v in data) (v as num).toDouble()] : null;
  }

  /// Mide el escaneo [el] y saca su estructura (ES.2), con la captura del
  /// iPhone si se construyó en este equipo. Null si no está cargado.
  Future<
    ({
      String id,
      ScanProfile profile,
      ScanStructure structure,
      CapturePackage? capture,
    })?
  >
  _measureScan(PlanElement el) async {
    if (_web == null || !_ready) return null;
    final id = PlanScene3d.idOf(el, widget.elements.indexOf(el));
    setState(() => _status = 'Midiendo el escaneo…');
    final raw = await _ask('iris.scanProfile(${jsonEncode(id)}, 0.1);');
    var profile = raw is Map ? ScanProfile.fromJson(raw) : null;
    if (profile == null) {
      if (mounted) {
        setState(() => _status = 'El escaneo aún no se ha cargado en el 3D.');
      }
      return null;
    }
    final captureDir = PlanScan.capture(el);
    final capture = captureDir == null ? null : CapturePackage.read(captureDir);
    CaptureHints? hints;
    if (capture != null) {
      hints = CaptureHints(exterior: capture.exterior);
      if (capture.hasStructure) {
        final mapped = await _mapPoints('scanToPlan', id, capture.hintPoints());
        if (mapped != null) hints = capture.hintsFrom(mapped);
      }
    }
    // Primera pasada para el suelo y el techo; con ellos, la rejilla de los
    // muebles.
    final first = solveStructure(profile, capture: hints);
    final grid = await _ask(
      'iris.scanGrid(${jsonEncode(id)}, ${first.floorY + 0.05}, '
      '${first.floorY + first.heightM - 0.15}, 0.1);',
    );
    profile = profile.withGrid(grid is Map ? ScanGrid.fromJson(grid) : null);
    return (
      id: id,
      profile: profile,
      structure: solveStructure(profile, capture: hints),
      capture: capture,
    );
  }

  /// La luz que había al escanear, en palabras: temperatura y cantidad.
  static String? _lightNote(CapturePackage c) {
    final k = c.kelvin, i = c.lightIntensity;
    if (k == null && i == null) return null;
    final parts = [
      if (k != null) '${(k / 100).round() * 100} K',
      if (i != null)
        i < 150
            ? 'muy poca luz'
            : i < 500
            ? 'poca luz'
            : 'luz normal',
    ];
    return 'Al escanear: ${parts.join(', ')} (estimado por el iPhone).';
  }

  /// «Pegar al escaneo» (ES.3): las paredes dibujadas a mano se ajustan a
  /// la recta y el grosor de la pared del escaneo que tienen al lado.
  Future<void> _snapWalls(PlanElement el) async {
    final changed = widget.onChanged;
    if (changed == null) return;
    final m = await _measureScan(el);
    if (m == null) return;
    final mpu = widget.metersPerUnit;
    var n = 0;
    for (final w in widget.elements) {
      if (!PlanSegment.isSegment(w) ||
          PlanSegment.kind(w) != PlanSegment.kindWall ||
          PlanSegment.curve(w) != 0 ||
          w.props[kScanSourceKey] == kScanSourceValue) {
        continue;
      }
      final snap = snapToScan(
        PlanSegment.start(w) * mpu,
        PlanSegment.end(w) * mpu,
        m.structure,
      );
      if (snap == null) continue;
      w.position = snap.start / mpu;
      PlanSegment.setEnd(w, snap.end / mpu);
      w.props[kScanThicknessKey] = (snap.thickness * 100).round() / 100;
      await changed(w);
      n++;
    }
    if (mounted) {
      setState(
        () => _status = n == 0
            ? 'Ninguna pared tuya está junto a una pared del escaneo.'
            : '$n paredes ajustadas al escaneo.',
      );
    }
  }

  /// Revisión del escaneo (ES.3): el solucionador saca paredes, huecos y
  /// muebles; se revisan sobre el lienzo, con la foto del sitio en lo
  /// dudoso, y lo aceptado entra en la planta.
  Future<void> _reviewScan(PlanElement el) async {
    final add = widget.onAdd;
    if (add == null) return;
    final m = await _measureScan(el);
    if (m == null) return;
    final (:id, :profile, :structure, :capture) = m;

    final top = await _ask('iris.scanTop(${jsonEncode(id)}, 2048);');
    double n(Object? v) => (v as num).toDouble();
    final topOk = top is Map && top['png'] is String;

    // El corte a 1 m, de fondo.
    var cut = const <(Offset, Offset)>[];
    var bestGap = double.infinity;
    for (var k = 0; k < profile.heights.length; k++) {
      final gap = (profile.heights[k] - structure.floorY - 1).abs();
      if (gap < bestGap) {
        bestGap = gap;
        cut = profile.slices[k];
      }
    }

    if (!mounted) return;
    setState(() => _status = null);
    final ReviewPhotoFinder? findPhoto =
        capture == null || capture.frames.isEmpty
        ? null
        : (item) async {
            final world = await _mapPoints('planToScan', id, [
              for (final p in reviewPoints(structure, item)) ...p,
            ]);
            if (world == null) return null;
            final view = bestPhoto(capture.frames, [
              for (var i = 0; i + 2 < world.length; i += 3)
                world.sublist(i, i + 3),
            ]);
            if (view == null) return null;
            return (path: '${capture.dir}/${view.frame.file}', view: view);
          };
    final result = await ScanReviewSheet.show(
      context,
      structure: structure,
      lightNote: capture == null ? null : _lightNote(capture),
      cut: cut,
      topPng: topOk ? base64Decode(top['png'] as String) : null,
      topRect: topOk
          ? Rect.fromLTWH(n(top['x']), n(top['y']), n(top['w']), n(top['h']))
          : null,
      findPhoto: findPhoto,
    );
    if (result == null) return;
    await _addReviewed(structure, result, add, findPhoto: findPhoto);
  }

  /// La planta sin PC (ES.A): de una captura ya hecha, con sus planos y sus
  /// toques, a la misma revisión que un escaneo.
  Future<void> _planFromCapture() async {
    final add = widget.onAdd;
    final projectId = widget.projectId;
    if (add == null || projectId == null) return;
    final db = ProviderScope.containerOf(context).read(databaseProvider);
    final rows = await db.watchCapturesForProject(projectId).first;
    final here = <LocationCapture>[];
    for (final row in rows) {
      final uid = row.uid;
      if (uid != null && await (await CaptureStore.zipFor(uid)).exists()) {
        here.add(row);
      }
    }
    if (!mounted) return;
    if (here.isEmpty) {
      setState(() => _status = 'No hay capturas guardadas en este equipo.');
      return;
    }
    final row = here.length == 1
        ? here.single
        : await showDialog<LocationCapture>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: const Text('¿De qué captura?'),
              children: [
                for (final c in here)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, c),
                    child: Text('${c.name} · ${c.photoCount} fotos'),
                  ),
              ],
            ),
          );
    if (row == null) return;
    final uid = row.uid!;
    final capture = await CaptureStore.readPackage(uid);
    if (!mounted) return;
    if (capture == null || !capture.hasStructure) {
      setState(
        () => _status =
            'Esta captura no guardó paredes ni toques. Hazla de nuevo con '
            'la app actual, marcando las esquinas con «Marcar».',
      );
      return;
    }
    final plan = solveCaptureDirect(capture);
    if (plan == null) {
      setState(
        () => _status =
            'No se ha visto ninguna pared. Marca al menos tres esquinas en '
            'la captura.',
      );
      return;
    }
    final ReviewPhotoFinder? findPhoto = capture.frames.isEmpty
        ? null
        : (item) async {
            final view = bestPhoto(
              capture.frames,
              reviewPoints(plan.structure, item),
            );
            if (view == null) return null;
            final path = await CaptureStore.extractPhoto(
              uid,
              view.frame.file,
              capture.dir,
            );
            return path == null ? null : (path: path, view: view);
          };
    final result = await ScanReviewSheet.show(
      context,
      structure: plan.structure,
      cut: plan.cut,
      lightNote: _lightNote(capture),
      findPhoto: findPhoto,
    );
    if (result == null) return;
    await _addReviewed(
      movedStructure(plan.structure, _landingDelta(plan.structure)),
      result,
      add,
      findPhoto: findPhoto,
    );
  }

  /// Cuánto mover una estructura medida en el mundo de ARKit para que caiga
  /// sobre lo que ya hay en la planta o, si está vacía, en el centro de la
  /// vista inicial del lienzo.
  Offset _landingDelta(ScanStructure s) {
    final mpu = widget.metersPerUnit;
    var from = Offset.infinite, to = -Offset.infinite;
    void grow(Offset p) {
      from = Offset(math.min(from.dx, p.dx), math.min(from.dy, p.dy));
      to = Offset(math.max(to.dx, p.dx), math.max(to.dy, p.dy));
    }

    for (final w in s.walls) {
      grow(w.start);
      grow(w.end);
    }
    final center = (from + to) / 2;
    if (widget.elements.isEmpty) return const Offset(12, 8) - center;
    from = Offset.infinite;
    to = -Offset.infinite;
    for (final e in widget.elements) {
      grow(e.position * mpu);
    }
    return (from + to) / 2 - center;
  }

  Future<void> _addReviewed(
    ScanStructure structure,
    ScanReviewResult result,
    Future<void> Function(PlanElement) add, {
    ReviewPhotoFinder? findPhoto,
  }) async {
    final mpu = widget.metersPerUnit;
    if (findPhoto != null) await _materialsByPhoto(result.items, findPhoto);
    final elements = reviewElements(structure, result.items, mpu);
    for (final e in elements) {
      await add(e);
    }
    final inside = interiorPoint(structure);
    if (inside != null && widget.onRoom != null) {
      await widget.onRoom!(
        // En la calle, a cielo abierto; en un local, con su techo.
        RoomSetting(
          x: inside.dx / mpu,
          y: inside.dy / mpu,
          openSky: structure.exterior,
          ceilingM: structure.exterior
              ? null
              : (result.heightM * 100).round() / 100,
        ),
      );
    }
    if (mounted) {
      setState(
        () => _status =
            '${elements.length} elementos añadidos a la planta desde el '
            'escaneo, con el techo a ${result.heightM.toStringAsFixed(2)} m.',
      );
    }
  }

  /// AM.U3: el material de paredes, suelo y techo por el color medio de su
  /// foto, el de la biblioteca más parecido. Lo ya elegido no se toca.
  Future<void> _materialsByPhoto(
    List<ReviewItem> items,
    ReviewPhotoFinder findPhoto,
  ) async {
    final asked = <ReviewItem>[];
    final jobs =
        <
          ({
            String path,
            Size frameSize,
            List<Offset?> pixels,
            Set<ArchFamily> families,
          })
        >[];
    for (final it in items) {
      final families = photoMaterialFamilies(it.kind);
      if (!it.accepted || it.materialId != null || families == null) continue;
      final photo = await findPhoto(it);
      if (photo == null) continue;
      final f = photo.view.frame;
      asked.add(it);
      jobs.add((
        path: photo.path,
        frameSize: Size(f.width.toDouble(), f.height.toDouble()),
        pixels: photo.view.pixels,
        families: families,
      ));
    }
    if (jobs.isEmpty) return;
    if (mounted) setState(() => _status = 'Midiendo el color de las fotos…');
    try {
      final ids = await ScanEngine.materialsFromPhotos(jobs);
      for (var i = 0; i < asked.length; i++) {
        asked[i].materialId = ids[i];
      }
    } on Object {
      // Sin material propuesto: quedan los de siempre.
    }
  }

  /// Pide al visor la cenital del escaneo [el] y la pone de fondo.
  Future<void> _scanTop(PlanElement el) async {
    final web = _web, sink = widget.onScanTop;
    if (web == null || !_ready || sink == null) return;
    final id = PlanScene3d.idOf(el, widget.elements.indexOf(el));
    final raw = await web.evaluateJavascript(
      source: 'iris.scanTop(${jsonEncode(id)}, 2048);',
    );
    final data = raw is String ? jsonDecode(raw) : null;
    if (data is! Map || data['png'] is! String) {
      if (mounted) {
        setState(() => _status = 'El escaneo aún no se ha cargado en el 3D.');
      }
      return;
    }
    double n(Object? v) => (v as num).toDouble();
    await sink(
      base64Decode(data['png'] as String),
      Rect.fromLTWH(n(data['x']), n(data['y']), n(data['w']), n(data['h'])),
    );
    if (mounted) {
      setState(() => _status = 'Cenital puesta de fondo en la planta.');
    }
  }

  /// MVR con las luces y, dentro, la nave y su estructura en glTF.
  Future<void> _exportMvr() async {
    final web = _web;
    if (web == null || !_ready) return;
    final result = await web.callAsyncJavaScript(
      functionBody: 'return await iris.exportGlb({structure: true});',
    );
    final b64 = result?.value;
    final glb = b64 is String && b64.isNotEmpty ? base64Decode(b64) : null;
    final base = (widget.name ?? 'planta').replaceAll(RegExp(r'[^\w\- ]'), '');
    final bytes = PlanCadExport.planMvr(
      widget.elements,
      widget.metersPerUnit,
      layerName: base,
      environmentGlb: glb,
    );
    await ExportFileSaver.saveBytes(
      bytes: bytes,
      dialogTitle: 'Guardar el MVR',
      fileName: '$base luces',
      extension: 'mvr',
    );
  }

  /// Todo el set en un archivo que Unreal abre sin enlace en vivo: para
  /// llevarlo a otro PC o guardarlo con el proyecto.
  Future<void> _exportStagePackage() async {
    final web = _web;
    if (web == null || !_ready) return;
    setState(() => _status = 'Preparando el paquete…');
    final result = await web.callAsyncJavaScript(
      functionBody: 'return await iris.structureGlb();',
    );
    final b64 = result?.value;
    await _shareScanFolders();
    final payload = UnrealStagePayload.build(
      _buildScene(),
      world: widget.unrealWorld,
    );
    final bytes = await UnrealStagePackage.buildInBackground(
      payload: payload,
      structureGlb: b64 is String && b64.isNotEmpty ? base64Decode(b64) : null,
      scans: await UnrealStagePackage.collectScans(
        (payload['scans'] as List).cast<Map>(),
        UnrealStagePayload.scanFolders,
      ),
    );
    final base = (widget.name ?? 'planta').replaceAll(RegExp(r'[^\w\- ]'), '');
    final path = await ExportFileSaver.saveBytes(
      bytes: bytes,
      dialogTitle: 'Guardar el paquete para Unreal',
      fileName: base,
      extension: UnrealStagePackage.extension,
    );
    if (!mounted) return;
    setState(() => _status = null);
    if (path == null) return;
    final command = UnrealStagePackage.importCommand(path);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Paquete guardado'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'En Unreal, con IRIS Stage instalado, pega esto en la consola '
              'de Python. Si llevas el archivo a otro equipo, cambia la ruta.',
            ),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(command),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
          FilledButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: command));
              Navigator.pop(context);
            },
            child: const Text('Copiar orden'),
          ),
        ],
      ),
    );
  }

  /// Guarda lo que se ve en un glTF binario, para Unreal o cualquier
  /// programa 3D.
  Future<void> _exportGlb() async {
    final web = _web;
    if (web == null || !_ready) return;
    final result = await web.callAsyncJavaScript(
      functionBody: 'return await iris.exportGlb();',
    );
    final b64 = result?.value;
    if (b64 is! String || b64.isEmpty) return;
    final bytes = base64Decode(b64);
    final name =
        '${(widget.name ?? 'planta').replaceAll(RegExp(r'[^\w\- ]'), '')}.glb';
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Exportar el 3D',
      fileName: name,
      bytes: bytes,
    );
    // En el Mac el diálogo solo da la ruta: el archivo se escribe aquí.
    if (path != null && !Platform.isIOS && !Platform.isAndroid) {
      await File(path).writeAsBytes(bytes);
    }
  }

  /// Tapado por otra pantalla (IRIS Stage a pantalla entera encima del
  /// estudio): no pinta, para no quitarle GPU (ni luces) al de delante.
  /// Un menú o una hoja encima no cuentan: solo otra página entera.
  bool? _paused;
  Animation<double>? _coveredBy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.of(context)?.secondaryAnimation;
    if (!identical(covered, _coveredBy)) {
      _coveredBy?.removeStatusListener(_onCovered);
      _coveredBy = covered?..addStatusListener(_onCovered);
    }
  }

  void _onCovered(AnimationStatus status) {
    final hidden = status == AnimationStatus.completed;
    if (hidden == _paused || !mounted) return;
    _paused = hidden;
    if (_ready) _set({'paused': hidden});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final playBar =
        !PlanPlayback.instance.blocking.isEmpty &&
        _drawing == null &&
        PlanBlocking.of(_shown, widget.metersPerUnit).marks > 1;
    final viewerStack = Stack(
      children: [
        // Sin visor web (las pruebas), un hueco en su lugar.
        if (InAppWebViewPlatform.instance == null)
          const ColoredBox(color: Color(0xFF15171A), child: SizedBox.expand())
        else
          // El pellizco del trackpad del Mac llega a Flutter, no a la web:
          // se le pasa al visor (UI.10).
          Listener(
            onPointerPanZoomStart: (_) => _pinchScale = 1,
            onPointerPanZoomUpdate: (e) {
              final k = _pinchScale / e.scale;
              _pinchScale = e.scale;
              if ((k - 1).abs() > 0.001) _call('iris.pinch($k);');
            },
            child: InAppWebView(
              initialFile: Plan3dView.asset,
              initialSettings: InAppWebViewSettings(
                isInspectable: kDebugMode,
                transparentBackground: false,
                disableContextMenu: true,
                supportZoom: false,
                allowFileAccessFromFileURLs: true,
                allowUniversalAccessFromFileURLs: true,
              ),
              onWebViewCreated: (controller) {
                _web = controller;
                controller.addJavaScriptHandler(
                  handlerName: 'iris',
                  callback: _onMessage,
                );
              },
            ),
          ),
        if (widget.editing case final edit?)
          Positioned(
            left: AppSpacing.sm,
            top: AppSpacing.sm,
            child: Plan3dEditBar(
              // En el estudio, lo que se añade está en Herramientas y en la
              // Biblioteca (UI.7): aquí no se repite.
              editing: widget.workspace == null
                  ? edit
                  : edit.only((_) => false),
              hasSelection: _selected != null,
              history: widget.workspace == null,
              placing: _placing,
              onPick: _startPlacing,
              onCancel: _stopPlacing,
              onLibrary: edit.pickAsset == null || widget.workspace != null
                  ? null
                  : () async {
                      final item = await edit.pickAsset!();
                      if (item != null && mounted) _startPlacing(item);
                    },
            ),
          ),
        // La barra del visor (UI.4): gizmo e imán, para lo que se edita.
        if (widget.onChanged != null &&
            !_view.startsWith('cam:') &&
            _drawing == null)
          Positioned(
            top: AppSpacing.sm,
            left: 64,
            right: 96,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Plan3dGizmoBar(
                  mode: _gizmo,
                  onMode: _setGizmo,
                  snap: _snap,
                  onSnap: _setSnap,
                ),
              ),
            ),
          ),
        if (_drawing case final kind?)
          Positioned(
            left: AppSpacing.sm,
            right: AppSpacing.sm,
            bottom: AppSpacing.sm,
            child: Center(
              child: Material(
                color: context.palette.surfaceElevated,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.draw_outlined,
                        size: 18,
                        color: context.palette.accent,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '${kind.label}: ${kind.hint}',
                          style: AppTypography.caption(context.palette),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('draw-finish'),
                        onPressed: () => _set({'finishDraw': true}),
                        child: const Text('Terminar'),
                      ),
                      TextButton(
                        key: const ValueKey('draw-cancel'),
                        onPressed: _stopDraw,
                        child: const Text('Cancelar'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        // La animación de las marcas (UI.14): ▶ y la barra de tiempo.
        if (playBar)
          Positioned(
            left: AppSpacing.sm,
            right: AppSpacing.sm,
            bottom: AppSpacing.sm,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: PlanPlaybackBar(
                  compact: MediaQuery.sizeOf(context).width < 700,
                ),
              ),
            ),
          ),
        if (widget.onOpenVf != null && !widget.full && _view.startsWith('cam:'))
          Positioned(
            right: AppSpacing.sm,
            bottom: AppSpacing.sm + (playBar ? 52 : 0),
            child: FilledButton.tonalIcon(
              key: const ValueKey('open-vf'),
              onPressed: () => widget.onOpenVf!(_view),
              icon: const Icon(Icons.fullscreen, size: 18),
              label: const Text('IRIS Viewfinder'),
            ),
          ),
        // «Para el storyboard», en el VF grande (no en el pequeño).
        if (widget.onCameraStill != null &&
            widget.full &&
            _view.startsWith('cam:'))
          Positioned(
            right: AppSpacing.sm,
            bottom: AppSpacing.sm + (playBar ? 52 : 0),
            child: FilledButton.tonalIcon(
              key: const ValueKey('still-for-storyboard'),
              onPressed: _stillBusy ? null : _saveStill,
              icon: _stillBusy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.photo_camera_back_outlined, size: 18),
              label: const Text('Para el storyboard'),
            ),
          ),
        // De día y sin cámara (la imagen saldría en blanco sin ND).
        if (widget.autoNd > 0 && _realLight && _ev100 != null)
          Positioned(
            left: AppSpacing.sm,
            right: AppSpacing.sm,
            bottom: AppSpacing.sm + (playBar || _drawing != null ? 56 : 0),
            child: IgnorePointer(
              child: Center(
                child: DecoratedBox(
                  key: const ValueKey('auto-nd-notice'),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Text(
                      'De día y sin cámara: ${VfExposure.ndLabel(widget.autoNd)} automático',
                      style: AppTypography.caption(palette),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_status != null)
          Positioned(
            left: AppSpacing.sm,
            bottom: AppSpacing.sm + (widget.autoNd > 0 ? 34 : 0),
            child: Text(
              _status!,
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          ),
      ],
    );
    // Una pieza de la Biblioteca soltada en el 3D (UI.7) cae en el suelo
    // bajo el punto donde se suelta.
    final viewer = DragTarget<Plan3dAddItem>(
      onWillAcceptWithDetails: (_) =>
          widget.editing != null && widget.onChanged != null,
      onAcceptWithDetails: (d) {
        final box = _viewerBox.currentContext?.findRenderObject() as RenderBox?;
        if (box == null) return;
        // El punto de la pieza arrastrada: el centro de su ficha.
        final local = box.globalToLocal(d.offset + const Offset(45, 40));
        _startPlacing(d.data);
        unawaited(_call('iris.placeAtScreen(${local.dx}, ${local.dy});'));
      },
      builder: (context, candidates, _) => DecoratedBox(
        key: _viewerBox,
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: candidates.isEmpty
              ? null
              : Border.all(color: palette.accent, width: 2),
        ),
        child: viewerStack,
      ),
    );
    final navTarget = widget.navTarget, projectId = widget.projectId;
    final Widget stage =
        navTarget == null || projectId == null || !widget.showShotStrip
        ? viewer
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PlanDataBuilder(
                projectId: projectId,
                builder: (context, data) => Plan3dShotStrip(
                  link: navTarget.scope == FloorPlanScope.lightSetup
                      ? widget.stripLink
                      : null,
                  nav: _nav = Plan3dNav.of(data, navTarget, widget.elements),
                  view: _view,
                  onView: _setView,
                  onLook: _lookShot,
                  lightOf: _lightOf?.target.id,
                  onNavigate: widget.onNavigate,
                  trailing: _stripTrailing(palette, navTarget),
                ),
              ),
              Expanded(child: viewer),
            ],
          );
    if (widget.full) {
      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= AppLayout.compactBreakpoint) {
            return Material(
              color: palette.surface,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: stage),
                  VerticalDivider(width: 1, color: palette.divider),
                  SizedBox(width: 300, child: _sidebar(palette)),
                ],
              ),
            );
          }
          // iPhone: el visor a todo el ancho y los ajustes en un panel
          // inferior plegable, en el mismo árbol para que se redibuje.
          return Material(
            color: palette.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _compactBar(
                  palette,
                  onSettings: () => setState(() => _panelOpen = !_panelOpen),
                ),
                Divider(height: 1, color: palette.divider),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, area) => Stack(
                      children: [
                        Positioned.fill(child: stage),
                        if (_panelOpen)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: area.maxHeight * 0.55,
                            child: _bottomPanel(palette),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    }
    return Material(
      color: palette.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _compactBar(palette),
          Divider(height: 1, color: palette.divider),
          Expanded(child: stage),
        ],
      ),
    );
  }

  // ── Panel junto a la planta: lo justo, sin desbordar ─────────────────────

  Widget _bottomPanel(AppPalette palette) => Material(
    color: palette.surface,
    elevation: 8,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      side: BorderSide(color: palette.divider),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _panelOpen = false),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Ajustes del 3D',
                    style: AppTypography.label(palette),
                  ),
                ),
                Icon(Icons.expand_more, color: palette.textSecondary),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: palette.divider),
        Expanded(child: _sidebar(palette)),
      ],
    ),
  );

  Widget _compactBar(AppPalette palette, {VoidCallback? onSettings}) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.xs,
      vertical: AppSpacing.xs,
    ),
    child: Row(
      children: [
        // La vista, en un solo botón: los cuatro segmentos no cabían en un
        // panel estrecho. Por la cámara no se cambia de vista (UI.10).
        if (!widget.lookThrough) _viewMenu(palette),
        // Los botones van a la derecha; si el panel es estrecho se
        // desplazan en vez de desbordar.
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UnrealLinkButton(
                    link: UnrealLink.instance,
                    onOpenUnreal: widget.onOpenUnreal,
                  ),
                  ListenableBuilder(
                    listenable: UnrealLink.instance,
                    builder: (context, _) => UnrealLink.instance.isOn
                        ? IconButton(
                            tooltip: 'Render RTX: ver Unreal aquí',
                            icon: Icon(
                              Icons.live_tv_outlined,
                              size: 18,
                              color: palette.textSecondary,
                            ),
                            onPressed: _openRender,
                          )
                        : const SizedBox.shrink(),
                  ),
                  // Luz o maqueta, a mano (CA.1): antes solo estaba en el panel.
                  IconButton(
                    tooltip: _realLight
                        ? 'Ver como maqueta, para colocar'
                        : 'Ver con la luz de los focos',
                    icon: Icon(
                      _realLight
                          ? Icons.view_in_ar_outlined
                          : Icons.lightbulb_outline,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                    onPressed: () => setState(() {
                      _realLight = !_realLight;
                      _schedule();
                    }),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Qué se ve',
                    icon: Icon(
                      Icons.layers_outlined,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(
                        value: 'names',
                        checked: _names,
                        child: const Text('Nombres'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'cones',
                        checked: _cones,
                        child: const Text('Conos de luz'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'roof',
                        checked: _roof,
                        child: const Text('Cubierta'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'ortho',
                        checked: _ortho,
                        child: const Text('Ortográfica'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'floor',
                        checked: _floor,
                        child: const Text('Luz calculada en el suelo'),
                      ),
                      CheckedPopupMenuItem(
                        value: 'measure',
                        checked: _measuring,
                        child: const Text('Medir (dos toques)'),
                      ),
                      for (final c in _cameras)
                        PopupMenuItem(
                          value: 'cam:${c.$1}',
                          child: Text('Ver por la cámara ${c.$2}'),
                        ),
                      const PopupMenuDivider(),
                      for (final (key, label) in _layers)
                        CheckedPopupMenuItem(
                          value: key,
                          checked: _show[key]!,
                          child: Text(label),
                        ),
                    ],
                    onSelected: (v) =>
                        v.startsWith('cam:') ? _setView(v) : _toggle(v),
                  ),
                  if (RigReport.warnings(widget.elements, widget.metersPerUnit)
                      case final list when list.isNotEmpty)
                    IconButton(
                      tooltip: [for (final w in list) w.text].join('\n'),
                      icon: Icon(
                        Icons.warning_amber,
                        size: 18,
                        color: list.any((w) => w.serious)
                            ? palette.error
                            : palette.warning,
                      ),
                      onPressed: widget.onExpand,
                    ),
                  if (onSettings != null)
                    IconButton(
                      tooltip: 'Ajustes del 3D',
                      icon: Icon(
                        _panelOpen ? Icons.tune : Icons.tune_outlined,
                        size: 20,
                        color: _panelOpen
                            ? palette.accent
                            : palette.textSecondary,
                      ),
                      onPressed: onSettings,
                    ),
                  if (widget.onExpand != null)
                    IconButton(
                      tooltip: 'Abrir en IRIS Stage, a pantalla entera',
                      icon: Icon(
                        Icons.open_in_full,
                        size: 18,
                        color: palette.textSecondary,
                      ),
                      onPressed: widget.onExpand,
                    ),
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: 'Cerrar el 3D',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: widget.onClose,
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  /// Cámaras de la escena: id, nombre y objetivo.
  List<(String, String, String?)> get _cameras => [
    for (final c in (_scene?['cameras'] as List? ?? const []).cast<Map>())
      (c['id'] as String, c['name'] as String, c['lens'] as String?),
  ];

  void _toggle(String key) {
    setState(() {
      switch (key) {
        case 'names':
          _names = !_names;
          _set({'names': _names});
        case 'cones':
          _cones = !_cones;
          _set({'cones': _cones});
        case 'roof':
          _roof = !_roof;
          _set({'roof': _roof});
        case 'ortho':
          _ortho = !_ortho;
          _set({'ortho': _ortho});
        case 'floor':
          _floor = !_floor;
          _pushFloor();
        case 'measure':
          _measuring = !_measuring;
          _measure = null;
          _set({'measure': _measuring});
        default:
          _show[key] = !_show[key]!;
          _set({
            'show': {key: _show[key]!},
          });
      }
    });
  }

  /// La vista (Arriba, Frente, Lado, Fondo, Otro lado, Iso) en un menú.
  Widget _viewMenu(AppPalette palette) {
    const views = [
      ('iso', 'Iso', Icons.view_in_ar_outlined),
      ('top', 'Arriba', Icons.vertical_align_bottom),
      ('front', 'Frente', Icons.crop_portrait),
      ('right', 'Lado', Icons.arrow_back),
      ('left', 'Otro lado', Icons.arrow_forward),
      ('back', 'Fondo', Icons.flip_to_back),
    ];
    final current = views.where((v) => v.$1 == _view).firstOrNull;
    final label =
        current?.$2 ?? (_view.startsWith('cam:') ? 'Cámara' : 'Libre');
    return PopupMenuButton<String>(
      key: const ValueKey('stage-3d-view'),
      tooltip: 'Vista',
      onSelected: _setView,
      itemBuilder: (_) => [
        for (final (v, l, icon) in views)
          CheckedPopupMenuItem(
            value: v,
            checked: v == _view,
            child: Row(
              children: [
                Icon(icon, size: 18),
                const SizedBox(width: AppSpacing.sm),
                Text(l),
              ],
            ),
          ),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          border: Border.all(color: palette.border),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              current?.$3 ?? Icons.threed_rotation,
              size: 16,
              color: palette.accent,
            ),
            const SizedBox(width: AppSpacing.xs),
            Text(label, style: AppTypography.bodyMedium(palette)),
            Icon(Icons.arrow_drop_down, size: 18, color: palette.textSecondary),
          ],
        ),
      ),
    );
  }

  // ── Pantalla entera: todas las opciones ─────────────────────────────────

  Widget _sidebar(AppPalette palette) {
    Widget header(String text) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
      child: Text(text.toUpperCase(), style: AppTypography.label(palette)),
    );
    Widget toggle(String label, bool on, VoidCallback onTap) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(label),
      value: on,
      onChanged: (_) => onTap(),
    );
    final views = <(String, String, IconData)>[
      ('top', 'Arriba', Icons.vertical_align_bottom),
      ('front', 'Frente', Icons.crop_portrait),
      ('right', 'Lado', Icons.arrow_back),
      ('left', 'Otro lado', Icons.arrow_forward),
      ('back', 'Fondo', Icons.flip_to_back),
      ('iso', 'Iso', Icons.view_in_ar_outlined),
    ];
    final vfCam = widget.full ? _lookingCamera : null;
    final needed = vfCam == null ? null : widget.neededStopOf?.call(vfCam);
    if (vfCam != null) _syncAutoNd(vfCam, needed);
    final sections = <String, List<Widget>>{
      'vf': [
        if (vfCam != null) ...[
          header('Cámara · ${vfCam.customName ?? vfCam.cameraLabel}'),
          StageVfPanel(
            camera: vfCam,
            elements: widget.elements,
            metersPerUnit: widget.metersPerUnit,
            neededStop: needed,
            baseStop: widget.stop,
            isoBase:
                widget.isoBaseOf?.call(vfCam) ??
                (
                  settings: widget.exposure?.iso ?? 800,
                  native: null,
                  body: null,
                ),
            sensorModes: widget.sensorModesOf?.call(vfCam) ?? const [],
            onSensorMode: widget.onSensorMode == null
                ? null
                : (mode) async {
                    await widget.onSensorMode!(vfCam, mode);
                    if (mounted) {
                      setState(() {});
                      _schedule();
                    }
                  },
            dof: _dof,
            onDof: () {
              setState(() => _dof = !_dof);
              _set({'dof': _dof});
            },
            onPreview: () => setState(() {}),
            onSave: () async {
              setState(() {});
              await widget.onChanged?.call(vfCam);
              if (mounted) _schedule();
            },
          ),
        ],
      ],
      'view': [
        header('Vista'),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          childAspectRatio: 1.6,
          children: [
            for (final (v, label, icon) in views)
              _ViewTile(
                label: label,
                icon: icon,
                selected: _view == v,
                onTap: () => _setView(v),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: false, label: Text('Perspectiva')),
            ButtonSegment(value: true, label: Text('Ortográfica')),
          ],
          selected: {_ortho},
          onSelectionChanged: (v) {
            if (v.first != _ortho) _toggle('ortho');
          },
        ),
        Text(
          'Arrastra para girar, pellizca o rueda para acercar, dos dedos '
          'para girar y, con Mayús, desplazar. Cmd (Alt en Windows) y dos '
          'dedos: andar por el set. El cubo de la esquina también cambia la '
          'vista.',
          style: AppTypography.caption(
            palette,
          ).copyWith(color: palette.textTertiary),
        ),
      ],
      'cameras': [
        if (_cameras.isNotEmpty) ...[
          header('Por la cámara'),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final (id, name, lens) in _cameras)
                ChoiceChip(
                  label: Text(lens == null ? name : '$name · $lens'),
                  selected: _view == 'cam:$id',
                  onSelected: (_) => _setView('cam:$id'),
                ),
            ],
          ),
          if (vfCam == null)
            Text(
              'Desde la altura del objetivo, con su focal y el formato de su '
              'sensor. Mirando por ella, la cámara va en la mano: arrastra '
              'para mirar, W A S D Q E o la rueda para moverla (dos dedos en '
              'el iPad), y la cámara de la planta la sigue. ← y → pasan de '
              'plano.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          // «Grabar movimiento» ya no está (UI.14): el movimiento sale de
          // las marcas de la cámara y los actores, y se ve con ▶ abajo.
          if (_lookingCamera case final cam?
              when widget.onChanged != null && widget.projectId != null) ...[
            Wrap(
              spacing: 6,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('calco-pick'),
                  icon: const Icon(Icons.layers_outlined, size: 16),
                  label: Text(
                    CameraCalco.fileOf(cam) == null
                        ? 'Calco: una foto encima'
                        : 'Cambiar el calco',
                  ),
                  onPressed: _pickCalco,
                ),
                if (CameraCalco.fileOf(cam) != null)
                  TextButton(
                    onPressed: () async {
                      CameraCalco.clear(cam);
                      await widget.onChanged!(cam);
                      if (mounted) setState(() {});
                      await _sendCalco();
                    },
                    child: const Text('Quitar'),
                  ),
              ],
            ),
            if (CameraCalco.fileOf(cam) != null)
              Slider(
                key: const ValueKey('calco-opacity'),
                value: CameraCalco.opacityOf(cam),
                min: 0.05,
                max: 1,
                onChanged: (v) {
                  setState(() => CameraCalco.setOpacity(cam, v));
                  unawaited(_sendCalco());
                },
                onChangeEnd: (_) => widget.onChanged!(cam),
              ),
            Text(
              'Una foto de la localización en transparencia dentro del '
              'marco: mueve la cámara hasta que encaje y modela encima.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          ],
          if (vfCam == null) ...[
            toggle('Profundidad de campo', _dof, () {
              setState(() => _dof = !_dof);
              _set({'dof': _dof});
            }),
            Text(
              'Con su focal, su T y la distancia de foco: lo que queda fuera '
              'de foco se ve desenfocado, como en la cámara.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          ],
        ],
      ],
      'measure': [
        header('Medir'),
        toggle('Medir con dos toques', _measuring, () => _toggle('measure')),
        if (_measuring)
          Text(
            _measure ?? 'Toca un punto y luego otro: suelo, truss, pared…',
            style: _measure == null
                ? AppTypography.caption(
                    palette,
                  ).copyWith(color: palette.textTertiary)
                : AppTypography.mono(palette),
          ),
      ],
      'seen': [
        header('Qué se ve'),
        // Dos maneras de ver el set (F6.22.5): con la luz de los focos, como
        // la cámara, o claro, para colocar.
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: true,
              icon: const Icon(Icons.lightbulb_outline, size: 16),
              label: Text(
                _ev100 == null
                    ? 'Luz'
                    : 'Luz · EV ${_ev100!.toStringAsFixed(1)}',
              ),
            ),
            const ButtonSegment(
              value: false,
              icon: Icon(Icons.view_in_ar_outlined, size: 16),
              label: Text('Maqueta'),
            ),
          ],
          selected: {_realLight},
          onSelectionChanged: (v) => setState(() {
            _realLight = v.first;
            _schedule();
          }),
        ),
        Text(
          _realLight
              ? 'Solo la luz de los focos (y el sol o el cielo si toca), a la '
                    'exposición de la cámara.'
              : 'Maqueta: todo sólido y con luz pareja, con los nombres y la '
                    'altura de cada foco hasta el suelo, para colocar.',
          style: AppTypography.caption(
            palette,
          ).copyWith(color: palette.textTertiary),
        ),
        if (_realLight) ...[
          const SizedBox(height: AppSpacing.sm),
          SegmentedButton<String>(
            key: const ValueKey('stage-tone'),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: 'linear', label: Text('Fotómetro')),
              ButtonSegment(value: 'agx', label: Text('AgX')),
              ButtonSegment(value: 'aces', label: Text('ACES')),
            ],
            selected: {_tone},
            onSelectionChanged: (v) {
              setState(() => _tone = v.first);
              _set({'tone': _tone});
            },
          ),
          Text(
            switch (_tone) {
              'agx' =>
                'Curva de película: las altas se doblan suaves en '
                    'vez de quemarse.',
              'aces' => 'Curva ACES: más contraste y color saturado.',
              _ =>
                'Tal cual mide el fotómetro: lo que pasa de 3,3 pasos '
                    'sobre el gris se quema.',
            },
            style: AppTypography.caption(
              palette,
            ).copyWith(color: palette.textTertiary),
          ),
        ],
        toggle('Falso color', _falseColor, () {
          setState(() => _falseColor = !_falseColor);
          _set({'falseColor': _falseColor});
        }),
        toggle('Nombres', _names, () => _toggle('names')),
        toggle('Cubierta', _roof, () => _toggle('roof')),
        toggle('Conos de luz', _cones, () => _toggle('cones')),
        toggle(
          _floorBusy ? 'Luz en el suelo (calculando…)' : 'Luz en el suelo',
          _floor,
          () => _toggle('floor'),
        ),
        for (final (key, label) in _layers)
          toggle(label, _show[key]!, () => _toggle(key)),
      ],
      'scene': [
        header('En la escena'),
        ..._summary(palette),
        ..._warnings(palette),
      ],
      if (widget.onAdd != null)
        'model': [
          header('Modelar'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final kind in Plan3dDrawKind.values)
                ChoiceChip(
                  key: ValueKey('draw-${kind.name}'),
                  avatar: Icon(switch (kind) {
                    Plan3dDrawKind.walls => Icons.polyline_outlined,
                    Plan3dDrawKind.slab => Icons.crop_square,
                    Plan3dDrawKind.volume => Icons.view_in_ar_outlined,
                    Plan3dDrawKind.hole => Icons.highlight_alt,
                  }, size: 16),
                  label: Text(kind.label),
                  selected: _drawing == kind,
                  onSelected: (on) => on ? _startDraw(kind) : _stopDraw(),
                ),
            ],
          ),
          Text(
            'Dibuja tocando las esquinas en el suelo; se pegan a las puntas '
            'que hay y a la rejilla de 5 cm. Selecciona una pieza para '
            'mover sus puntas. Puertas y ventanas, en «Añadir» › Huecos: '
            'se enganchan a la pared donde las sueltes.',
            style: AppTypography.caption(
              palette,
            ).copyWith(color: palette.textTertiary),
          ),
        ],
      'selection': [
        header('Selección'),
        Text(
          _selected == null
              ? 'Toca algo en el 3D para seleccionarlo también en la planta.'
              : _selected!.displayLabel,
          style: AppTypography.bodyMedium(palette),
        ),
        if (_selected != null && widget.onChanged != null) ...[
          if (_selected!.type != ElementType.actor)
            _NameField(
              key: ValueKey(_selected),
              element: _selected!,
              onCommit: _update,
            ),
          if ((widget.workspace == null ||
                  widget.workspace == StageWorkspace.architecture) &&
              Plan3dVertices.of(_selected!, '', 1) != null)
            Text(
              'Arrastra las puntas naranjas: se pegan a otras puntas y a '
              'la rejilla de 5 cm. Las blancas del centro añaden un '
              'vértice; Alt y toque en una punta la quita.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          if (_selected!.type == ElementType.light)
            Text(
              'El asa naranja cambia adónde apunta. Cerca de un truss se '
              'cuelga de él.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          const SizedBox(height: AppSpacing.sm),
          if (PlanTransform.applies(_selected!))
            PlanTransformFields(
              element: _selected!,
              elements: widget.elements,
              metersPerUnit: widget.metersPerUnit,
              onUpdate: _update,
            ),
          if (PhotoTexture.applies(_selected!) && widget.projectId != null) ...[
            const SizedBox(height: AppSpacing.xs),
            PhotoTextureButtons(
              element: _selected!,
              metersPerUnit: widget.metersPerUnit,
              projectId: widget.projectId!,
              onUpdate: _update,
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
          if (_selected!.type == ElementType.light)
            _LightControls(
              element: _selected!,
              onPreview: _preview,
              onUpdate: _update,
            )
          else if (PlanPieceControls.appliesTo(_selected!))
            PlanPieceControls(
              element: _selected!,
              metersPerUnit: widget.metersPerUnit,
              onPreview: _preview,
              onUpdate: _update,
            ),
          UnrealAssetTile(
            element: _selected!,
            elements: widget.elements,
            link: UnrealLink.instance,
            projectId: widget.projectId,
            onChanged: _update,
          ),
        ],
      ],
      'scans': [header('Escaneos'), ..._scanSection(palette)],
      'export': [
        header('Exportar'),
        OutlinedButton.icon(
          icon: const Icon(Icons.ios_share, size: 16),
          label: const Text('glTF (.glb) para Unreal'),
          onPressed: _exportGlb,
        ),
        const SizedBox(height: AppSpacing.xs),
        OutlinedButton.icon(
          icon: const Icon(Icons.lightbulb_outline, size: 16),
          label: const Text('MVR con la nave y la estructura'),
          onPressed: _exportMvr,
        ),
        const SizedBox(height: AppSpacing.xs),
        OutlinedButton.icon(
          icon: const Icon(Icons.inventory_2_outlined, size: 16),
          label: const Text('Paquete para Unreal (.irisstage)'),
          onPressed: _exportStagePackage,
        ),
      ],
      'unreal': [
        header('Unreal en vivo'),
        ListenableBuilder(
          listenable: UnrealLink.instance,
          builder: (context, _) => OutlinedButton.icon(
            icon: const Icon(Icons.cast_connected_outlined, size: 16),
            label: Text(
              UnrealLink.instance.isOn
                  ? 'Conectado con Unreal'
                  : 'Conectar con Unreal',
            ),
            onPressed: () => showUnrealLinkDialog(
              context,
              UnrealLink.instance,
              onOpenUnreal: widget.onOpenUnreal,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        OutlinedButton.icon(
          icon: const Icon(Icons.live_tv_outlined, size: 16),
          label: const Text('Render RTX: ver Unreal aquí'),
          onPressed: _openRender,
        ),
        Text(
          'Lo que muevas, regules o cambies de color en Unreal vuelve a la '
          'planta.',
          style: AppTypography.caption(
            palette,
          ).copyWith(color: palette.textTertiary),
        ),
      ],
      'desk': [
        header('Mesa de luces'),
        if (_lightOf case final shot?)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Icon(Icons.lightbulb_outline, size: 14, color: palette.accent),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Ves la luz de ${shot.target.label}. La mesa cambia la '
                    'del set; para la del plano, ábrelo.',
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: palette.textTertiary),
                  ),
                ),
                TextButton(
                  key: const ValueKey('stage-set-light'),
                  onPressed: _dropShotLight,
                  child: const Text('Luz del set'),
                ),
              ],
            ),
          ),
        if (_lightOf == null &&
            widget.beforeChange != null &&
            widget.navTarget?.scope == FloorPlanScope.shot)
          ValueListenableBuilder<bool>(
            valueListenable: Plan3dView.shotOnly,
            builder: (context, on, _) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Icon(
                    on ? Icons.push_pin : Icons.lightbulb_outline,
                    size: 14,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      on
                          ? 'Solo este plano: lo que cambies queda en el '
                                'plano. Los marcados ya tienen ajuste.'
                          : 'Cambia la luz del set (todos sus planos).',
                      style: AppTypography.caption(
                        palette,
                      ).copyWith(color: palette.textTertiary),
                    ),
                  ),
                  Switch(
                    key: const ValueKey('stage-desk-shot-only'),
                    value: on,
                    onChanged: (v) {
                      Plan3dView.shotOnly.value = v;
                      setState(() {});
                    },
                  ),
                ],
              ),
            ),
          ),
        StageLightDesk(
          elements: widget.elements,
          selected: _selected,
          onBeforeEdit: widget.beforeChange,
          onSelect: (el) {
            setState(() => _selected = el);
            widget.onSelect?.call(el);
            _pushSelection();
          },
          onPreview: _preview,
          onSave: widget.onChanged == null
              ? null
              : (el) async {
                  await widget.onChanged!(el);
                  if (mounted) _preview();
                },
        ),
      ],
    };
    // Cada entorno del estudio pone delante lo suyo (ST.1).
    final keys = switch (widget.workspace) {
      null => const [
        'view',
        'cameras',
        'desk',
        'measure',
        'seen',
        'scene',
        'selection',
        'scans',
        'export',
        'unreal',
      ],
      StageWorkspace.architecture => const [
        'model',
        'selection',
        'view',
        'scans',
        'seen',
        'measure',
        'scene',
        'export',
        'unreal',
      ],
      StageWorkspace.cameraLight => const [
        'cameras',
        'desk',
        'selection',
        'view',
        'seen',
        'measure',
        'scene',
        'export',
        'unreal',
      ],
    };
    // El VF (UI.13): solo lo de la cámara, la imagen y la mesa de luces.
    final shown = vfCam != null
        ? const ['vf', 'cameras', 'seen', 'desk']
        : keys;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.md,
      ),
      children: [for (final k in shown) ...?sections[k]],
    );
  }

  void _openRender() => UnrealRenderScreen.open(
    context,
    cameras: [for (final (id, name, _) in _cameras) (id, name)],
    onCapture: widget.onUnrealCapture,
  );

  /// Avisos de rigging; tocar uno selecciona lo que lo provoca.
  List<Widget> _warnings(AppPalette palette) {
    final list = RigReport.warnings(widget.elements, widget.metersPerUnit);
    if (list.isEmpty) return const [];
    return [
      const SizedBox(height: AppSpacing.sm),
      for (final w in list)
        InkWell(
          onTap: () {
            setState(() => _selected = w.element);
            _pushSelection();
            widget.onSelect?.call(w.element);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  w.serious ? Icons.error_outline : Icons.warning_amber,
                  size: 16,
                  color: w.serious ? palette.error : palette.warning,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(w.text, style: AppTypography.caption(palette)),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  List<Widget> _summary(AppPalette palette) {
    final s = _scene;
    if (s == null) {
      return [Text('Cargando…', style: AppTypography.caption(palette))];
    }
    List<Map> list(String k) => (s[k] as List? ?? const []).cast<Map>();
    final fixtures = list('fixtures');
    final watts = fixtures.fold<double>(
      0,
      (a, f) => a + ((f['watts'] as num?)?.toDouble() ?? 0),
    );
    var trussM = 0.0;
    for (final t in list('trusses')) {
      final a = (t['from'] as List).cast<num>(),
          b = (t['to'] as List).cast<num>();
      trussM += math.sqrt(math.pow(b[0] - a[0], 2) + math.pow(b[1] - a[1], 2));
    }
    final rig = list('rigging');
    final motors = rig.where((r) => r['type'] == 'motor').length;
    final towers = rig.length - motors;
    final rows = <(String, String)>[
      (
        'Focos',
        '${fixtures.length}'
            '${watts > 0 ? ' · ${(watts / 1000).toStringAsFixed(1)} kW' : ''}',
      ),
      if (trussM > 0) ('Truss', '${trussM.toStringAsFixed(1)} m'),
      if (motors > 0) ('Motores', '$motors'),
      if (towers > 0) ('Ground support', '$towers'),
      ('Paredes', '${list('walls').length}'),
      if (list('drapes').isNotEmpty) ('Telas', '${list('drapes').length}'),
      if (list('pillars').isNotEmpty) ('Pilares', '${list('pillars').length}'),
    ];
    return [
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(label, style: AppTypography.caption(palette)),
              ),
              Text(value, style: AppTypography.mono(palette)),
            ],
          ),
        ),
    ];
  }
}

/// Lo justo de una luz para retocarla en el 3D: si cuelga, a qué altura,
/// hacia dónde mira y cuánto se inclina.
/// Nombre libre del elemento seleccionado; se guarda al terminar de
/// escribir.
class _NameField extends StatefulWidget {
  final PlanElement element;
  final Future<void> Function() onCommit;

  const _NameField({super.key, required this.element, required this.onCommit});

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final _ctrl = TextEditingController(
    text: widget.element.customName ?? '',
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _commit() {
    if (_ctrl.text.trim() == (widget.element.customName ?? '')) return;
    widget.element.customName = _ctrl.text;
    widget.onCommit();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: TextField(
      controller: _ctrl,
      decoration: InputDecoration(
        isDense: true,
        labelText: 'Nombre',
        hintText: widget.element.typeLabel,
      ),
      onSubmitted: (_) => _commit(),
      onTapOutside: (_) => _commit(),
    ),
  );
}

class _LightControls extends StatelessWidget {
  final PlanElement element;
  final VoidCallback onPreview;
  final VoidCallback onUpdate;

  const _LightControls({
    required this.element,
    required this.onPreview,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final el = element;
    final overhead = PlanLight.isOverhead(el);
    final onTruss = el.props['rig'] != null;

    Widget slider(
      String label,
      String value, {
      required double current,
      required double min,
      required double max,
      required ValueChanged<double> onChanged,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: AppTypography.caption(palette))),
            Text(value, style: AppTypography.mono(palette)),
          ],
        ),
        Slider(
          value: current.clamp(min, max),
          min: min,
          max: max,
          onChanged: (v) {
            onChanged(v);
            onPreview();
          },
          onChangeEnd: (_) => onUpdate(),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: false, label: Text('Trípode')),
            ButtonSegment(value: true, label: Text('Colgada')),
          ],
          selected: {overhead},
          onSelectionChanged: (v) {
            if (v.first) {
              el.props[PlanLight.mountKey] = PlanLight.mountCeiling;
            } else {
              el.props
                ..remove(PlanLight.mountKey)
                ..remove('rig');
            }
            onUpdate();
          },
        ),
        if (!onTruss)
          slider(
            'Altura',
            '${PlanLight.heightOf(el).toStringAsFixed(2)} m',
            current: PlanLight.heightOf(el),
            min: 0.3,
            max: 15,
            onChanged: (v) =>
                el.props[PlanLight.heightKey] = (v * 20).round() / 20,
          )
        else
          Text(
            'Cuelga del truss a ${PlanLight.heightOf(el).toStringAsFixed(2)} m.',
            style: AppTypography.caption(palette),
          ),
        slider(
          'Hacia dónde mira',
          '${el.rotation.round()}°',
          current: el.rotation,
          min: 0,
          max: 359,
          onChanged: (v) => el.rotation = v.roundToDouble(),
        ),
        slider(
          'Inclinación (tilt)',
          PlanLight.tiltLabel(PlanLight.elevationOf(el)),
          current: PlanLight.elevationOf(el),
          min: -90,
          max: 90,
          onChanged: (v) => PlanLight.setElevation(el, v.roundToDouble()),
        ),
      ],
    );
  }
}

class _ViewTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ViewTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected
          ? palette.accent.withValues(alpha: 0.18)
          : palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: selected ? palette.accent : palette.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected ? palette.accent : palette.textSecondary,
            ),
            Text(label, style: AppTypography.caption(palette)),
          ],
        ),
      ),
    );
  }
}

/// La barra de edición del 3D (ED.2): añadir (se elige y se toca el suelo),
/// duplicar, borrar, deshacer y rehacer.
class Plan3dEditBar extends StatelessWidget {
  final Plan3dEditing editing;
  final bool hasSelection;
  final Plan3dAddItem? placing;
  final ValueChanged<Plan3dAddItem> onPick;
  final VoidCallback onCancel;

  /// Abre la biblioteca de Unreal para soltar uno de sus assets.
  final VoidCallback? onLibrary;

  /// Con deshacer y rehacer. En el estudio no: ya están en la cabecera
  /// (UI.9).
  final bool history;

  const Plan3dEditBar({
    super.key,
    required this.editing,
    required this.hasSelection,
    required this.placing,
    required this.onPick,
    required this.onCancel,
    this.onLibrary,
    this.history = true,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final placing = this.placing;
    Widget button(
      String tip,
      IconData icon,
      Future<void> Function()? action, {
      Key? key,
    }) => IconButton(
      key: key,
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      color: palette.textSecondary,
      onPressed: action == null ? null : () => action(),
      icon: Icon(icon),
    );
    final entries = <PopupMenuEntry<Plan3dAddItem>>[];
    String? group;
    for (final item in editing.items) {
      if (item.group != group) {
        if (group != null) entries.add(const PopupMenuDivider());
        group = item.group;
        entries.add(
          PopupMenuItem(enabled: false, height: 28, child: Text(group)),
        );
      }
      entries.add(
        PopupMenuItem(
          value: item,
          height: 36,
          child: Row(
            children: [
              Icon(item.icon, size: 16, color: palette.textSecondary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(item.label, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          color: palette.surface.withValues(alpha: 0.92),
          elevation: 2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: palette.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (entries.isNotEmpty)
                PopupMenuButton<Plan3dAddItem>(
                  key: const ValueKey('edit3d-add'),
                  tooltip: 'Añadir: elige y toca el suelo',
                  icon: Icon(
                    Icons.add_circle_outline,
                    size: 20,
                    color: placing != null
                        ? palette.accent
                        : palette.textSecondary,
                  ),
                  itemBuilder: (_) => entries,
                  onSelected: onPick,
                ),
              if (onLibrary case final open?)
                IconButton(
                  key: const ValueKey('edit3d-library'),
                  tooltip: 'Desde la biblioteca de Unreal (Fab, Megascans)',
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  color: palette.textSecondary,
                  onPressed: open,
                  icon: const Icon(Icons.collections_outlined),
                ),
              button(
                'Duplicar (⌘D)',
                Icons.copy_all_outlined,
                hasSelection ? editing.duplicate : null,
                key: const ValueKey('edit3d-duplicate'),
              ),
              button(
                'Borrar (Supr)',
                Icons.delete_outline,
                hasSelection ? editing.delete : null,
                key: const ValueKey('edit3d-delete'),
              ),
              if (history) ...[
                button(
                  'Deshacer (⌘Z)',
                  Icons.undo,
                  editing.undo,
                  key: const ValueKey('edit3d-undo'),
                ),
                button(
                  'Rehacer (⇧⌘Z)',
                  Icons.redo,
                  editing.redo,
                  key: const ValueKey('edit3d-redo'),
                ),
              ],
            ],
          ),
        ),
        if (placing != null) ...[
          const SizedBox(width: 8),
          Material(
            color: palette.surface.withValues(alpha: 0.92),
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: palette.accent),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(placing.icon, size: 16, color: palette.accent),
                  const SizedBox(width: 6),
                  Text(
                    'Toca el suelo donde va «${placing.label}»',
                    style: AppTypography.caption(palette),
                  ),
                  IconButton(
                    key: const ValueKey('edit3d-cancel'),
                    tooltip: 'Cancelar (Esc)',
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    onPressed: onCancel,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// La tira de planos encima del 3D (ED.3): cada plano salta a su cámara
/// (tocarlo otra vez pasa a la siguiente); si su cámara no está en este 3D,
/// abre su planta. El menú del título cambia de set o de escena.
class Plan3dShotStrip extends StatelessWidget {
  final Plan3dNav? nav;
  final String view;
  final ValueChanged<String> onView;
  final ValueChanged<PlanTarget>? onNavigate;

  /// Mirar por una cámara de un plano (con su luz). Sin él, solo la vista.
  final void Function(Plan3dShot shot, String cameraId)? onLook;

  /// El plano cuya luz se está viendo.
  final int? lightOf;

  /// Lo que va a la derecha (UI.12): la exposición, «Mover cámara» y
  /// «Solo este plano».
  final List<Widget> trailing;

  /// En un set: la cámara seleccionada y sus planos, para vincularla.
  final PlanStripLink? link;

  const Plan3dShotStrip({
    super.key,
    required this.nav,
    required this.view,
    required this.onView,
    required this.onNavigate,
    this.onLook,
    this.lightOf,
    this.trailing = const [],
    this.link,
  });

  void _tap(Plan3dShot shot) {
    final ids = shot.cameraIds;
    if (ids.isEmpty) {
      if (!shot.open) onNavigate?.call(shot.target);
      return;
    }
    final at = ids.indexOf(view.startsWith('cam:') ? view.substring(4) : '');
    final id = ids[(at + 1) % ids.length];
    if (onLook case final look?) {
      look(shot, id);
    } else {
      onView('cam:$id');
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = this.link;
    if (link == null) return _build(context, null);
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) => _build(context, link),
    );
  }

  Widget _build(BuildContext context, PlanStripLink? link) {
    final nav = this.nav;
    if (nav == null) return const SizedBox.shrink();
    final camera = link?.camera;
    final palette = context.palette;
    final looking = view.startsWith('cam:') ? view.substring(4) : null;
    final jumps = onNavigate == null
        ? const <PopupMenuEntry<PlanTarget>>[]
        : <PopupMenuEntry<PlanTarget>>[
            if (nav.sets.length > 1) ...[
              const PopupMenuItem(enabled: false, child: Text('Sets')),
              for (final s in nav.sets)
                CheckedPopupMenuItem(
                  value: s.target,
                  checked: s.current,
                  child: Text(s.label),
                ),
            ],
            if (nav.scenes.length > 1) ...[
              if (nav.sets.length > 1) const PopupMenuDivider(),
              const PopupMenuItem(enabled: false, child: Text('Escenas')),
              for (final s in nav.scenes)
                CheckedPopupMenuItem(
                  value: s.target,
                  checked: s.current,
                  child: Text(s.label),
                ),
            ],
          ];
    final title = Text(
      nav.title,
      overflow: TextOverflow.ellipsis,
      style: AppTypography.label(palette),
    );
    Widget sceneButton(Plan3dJump? jump, bool next) => IconButton(
      key: ValueKey(next ? 'strip3d-next-scene' : 'strip3d-prev-scene'),
      visualDensity: VisualDensity.compact,
      iconSize: 20,
      tooltip: jump == null
          ? (next ? 'No hay escena siguiente' : 'No hay escena anterior')
          : '${next ? 'Siguiente' : 'Anterior'}: ${jump.label} '
                '(${next ? '⇧→' : '⇧←'})',
      onPressed: jump == null || onNavigate == null
          ? null
          : () => onNavigate!(jump.target),
      icon: Icon(next ? Icons.chevron_right : Icons.chevron_left),
    );
    return Container(
      height: 84,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Row(
        children: [
          sceneButton(nav.prevScene, false),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: jumps.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: title,
                  )
                : PopupMenuButton<PlanTarget>(
                    key: const ValueKey('strip3d-jump'),
                    tooltip: 'Cambiar de set o de escena',
                    itemBuilder: (_) => jumps,
                    onSelected: onNavigate,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: title),
                          Icon(
                            Icons.arrow_drop_down,
                            size: 18,
                            color: palette.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          sceneButton(nav.nextScene, true),
          const SizedBox(width: 4),
          Expanded(
            child: nav.shots.isEmpty
                ? Text(
                    'Sin planos todavía',
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: palette.textTertiary),
                  )
                : ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    children: [
                      for (final shot in nav.shots)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _ShotChip3d(
                            key: ValueKey('strip3d-${shot.target.id}'),
                            shot: shot,
                            active:
                                looking != null &&
                                (lightOf == null
                                    ? shot.cameraIds.contains(looking)
                                    : lightOf == shot.target.id),
                            onTap: () => _tap(shot),
                            onOpen: shot.open || onNavigate == null
                                ? null
                                : () => onNavigate!(shot.target),
                            camera: camera,
                            linked:
                                camera != null &&
                                link!.linked.contains(shot.target.id),
                            onToggleLink: camera == null
                                ? null
                                : () => link!.toggle(shot.target.id),
                            onAddCamera:
                                link != null &&
                                    link.canAddCamera &&
                                    shot.letters.isEmpty
                                ? () => link.addCamera(shot.target.id)
                                : null,
                          ),
                        ),
                    ],
                  ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

class _ShotChip3d extends StatelessWidget {
  final Plan3dShot shot;

  /// Se está mirando por una de sus cámaras.
  final bool active;
  final VoidCallback onTap;

  /// Abre su planta (pulsación larga).
  final VoidCallback? onOpen;

  /// La cámara del set seleccionada (su letra), si se puede vincular.
  final String? camera;
  final bool linked;
  final VoidCallback? onToggleLink;

  /// «+ cámara»: una cámara nueva en el set, ya de este plano.
  final VoidCallback? onAddCamera;

  const _ShotChip3d({
    super.key,
    required this.shot,
    required this.active,
    required this.onTap,
    this.onOpen,
    this.camera,
    this.linked = false,
    this.onToggleLink,
    this.onAddCamera,
  });

  @override
  Widget build(BuildContext context) {
    final here = shot.cameraIds.isNotEmpty;
    final tip = here
        ? '${shot.target.label}: ver por su cámara'
              '${shot.hasLight ? ', con su luz' : ''}'
              '${shot.cameraIds.length > 1 ? ' (otra vez, la siguiente)' : ''}'
        : shot.open
        ? '${shot.target.label}: aún no tiene cámara'
        : '${shot.target.label}: ver con su luz y su cámara';
    // La misma tarjeta que en la tira de planos de la planta (UI.16).
    return ShotFrameCard(
      tag: shot.tag,
      title: shot.title,
      details: shot.details,
      cameras: shot.letters,
      image: shot.image?.call(),
      selected: active || (shot.open && shot.cameraIds.isEmpty),
      hasLight: shot.hasLight,
      linked: linked,
      onTap: onTap,
      onLongPress: onOpen,
      actions: [
        if (onToggleLink case final toggle?)
          ShotFrameAction(
            key: ValueKey('strip3d-link-${shot.target.id}'),
            label: linked ? 'Quitar $camera' : 'Cámara $camera',
            color: linked ? context.palette.success : context.palette.accent,
            onTap: toggle,
          ),
        if (onAddCamera case final add?)
          ShotFrameAction(
            key: ValueKey('strip3d-add-camera-${shot.target.id}'),
            label: '+ cámara',
            onTap: add,
          ),
      ],
      tooltip: onOpen == null || !here
          ? tip
          : '$tip · mantén pulsado para abrir su planta',
      width: 124,
      height: 70,
    );
  }
}

/// El 3D a pantalla entera, con todas las opciones a la vista. En el iPad
/// es la pantalla del 3D; en el Mac se abre desde el panel. Lo que se
/// mueve o se retoca aquí se guarda en la planta.
class Plan3dScreen extends StatefulWidget {
  final List<PlanElement> elements;
  final double metersPerUnit;
  final String? name;
  final PlanElement? selected;
  final ValueChanged<PlanElement?>? onSelect;
  final Future<void> Function(PlanElement)? onChanged;
  final Future<void> Function(PlanElement)? onAdd;
  final PlanAmbient? ambient;
  final UnrealWorld? unrealWorld;
  final UnrealCaptureSink? onUnrealCapture;
  final Future<void> Function()? onOpenUnreal;
  final int? projectId;
  final ScanTopSink? onScanTop;
  final CaptureSink? onCapture;
  final ExposureSettings? exposure;

  /// Stops de ND que lleva [exposure] puestos solos, por ser de día y no
  /// haber cámara. Se avisa sobre el visor.
  final double autoNd;
  final double? stop;
  final SetEnvironment? environment;
  final Future<void> Function(RoomSetting)? onRoom;
  final PlanTarget? navTarget;
  final ValueChanged<PlanTarget>? onNavigate;
  final bool lookThrough;

  /// Abrir mirando por esta cámara (`cam:<id>`): el VF en grande.
  final String? initialView;
  final Plan3dEditing Function()? editing;

  /// Lo que hay ahora en la planta y lo seleccionado: tras añadir, borrar o
  /// deshacer desde aquí, el 3D se rehace con ello.
  final List<PlanElement> Function()? liveElements;
  final PlanElement? Function()? liveSelected;

  /// La lista de todo lo de la planta (ED.4), como el Outliner de Unreal:
  /// [changed] avisa de que se tocó una fila (seleccionar, ocultar).
  final Widget Function(VoidCallback changed)? outliner;
  final Future<String> Function(Uint8List png, String cameraId)? onCameraStill;

  /// El entorno con el que se abre el estudio (ST.1); sin él, el 3D de
  /// siempre, sin pestañas.
  final StageWorkspace? workspace;

  /// Antes de tocar una pieza: «Solo este plano» (UI.12).
  final ValueChanged<PlanElement>? beforeChange;

  /// Para el ND automático del VF (UI.13).
  final double? Function(PlanElement camera)? neededStopOf;

  /// Para el ISO del VF.
  final VfIsoBase Function(PlanElement camera)? isoBaseOf;

  /// Los modos de sensor del cuerpo de la cámara y elegir uno (UI.14).
  final List<String> Function(PlanElement camera)? sensorModesOf;

  /// La tira de planos de la planta, para vincular cámaras del set (UI.16).
  final PlanStripLink? stripLink;

  final Future<void> Function(PlanElement camera, String mode)? onSensorMode;

  const Plan3dScreen({
    super.key,
    required this.elements,
    required this.metersPerUnit,
    this.name,
    this.selected,
    this.onSelect,
    this.onChanged,
    this.onAdd,
    this.ambient,
    this.unrealWorld,
    this.onUnrealCapture,
    this.onOpenUnreal,
    this.projectId,
    this.onScanTop,
    this.onCapture,
    this.exposure,
    this.autoNd = 0,
    this.stop,
    this.environment,
    this.onRoom,
    this.navTarget,
    this.onNavigate,
    this.lookThrough = false,
    this.initialView,
    this.editing,
    this.liveElements,
    this.liveSelected,
    this.outliner,
    this.onCameraStill,
    this.workspace,
    this.beforeChange,
    this.neededStopOf,
    this.isoBaseOf,
    this.sensorModesOf,
    this.stripLink,
    this.onSensorMode,
  });

  /// Abre [screen] a pantalla entera.
  static Future<void> push(BuildContext context, Plan3dScreen screen) =>
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => screen));

  static Future<void> show(
    BuildContext context, {
    required List<PlanElement> elements,
    required double metersPerUnit,
    String? name,
    PlanElement? selected,
    ValueChanged<PlanElement?>? onSelect,
    Future<void> Function(PlanElement)? onChanged,
    Future<void> Function(PlanElement)? onAdd,
    PlanAmbient? ambient,
    UnrealWorld? unrealWorld,
    UnrealCaptureSink? onUnrealCapture,
    Future<void> Function()? onOpenUnreal,
    int? projectId,
    ScanTopSink? onScanTop,
    CaptureSink? onCapture,
    ExposureSettings? exposure,
    double? stop,
    SetEnvironment? environment,
    Future<void> Function(RoomSetting)? onRoom,
    PlanTarget? navTarget,
    ValueChanged<PlanTarget>? onNavigate,
    bool lookThrough = false,
    Plan3dEditing Function()? editing,
    List<PlanElement> Function()? liveElements,
    PlanElement? Function()? liveSelected,
    Widget Function(VoidCallback changed)? outliner,
    Future<String> Function(Uint8List png, String cameraId)? onCameraStill,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Plan3dScreen(
        elements: elements,
        metersPerUnit: metersPerUnit,
        name: name,
        selected: selected,
        onSelect: onSelect,
        onChanged: onChanged,
        onAdd: onAdd,
        ambient: ambient,
        unrealWorld: unrealWorld,
        onUnrealCapture: onUnrealCapture,
        onOpenUnreal: onOpenUnreal,
        projectId: projectId,
        onScanTop: onScanTop,
        onCapture: onCapture,
        exposure: exposure,
        stop: stop,
        environment: environment,
        onRoom: onRoom,
        navTarget: navTarget,
        onNavigate: onNavigate,
        lookThrough: lookThrough,
        editing: editing,
        liveElements: liveElements,
        liveSelected: liveSelected,
        outliner: outliner,
        onCameraStill: onCameraStill,
      ),
    ),
  );

  @override
  State<Plan3dScreen> createState() => _Plan3dScreenState();
}

class _Plan3dScreenState extends State<Plan3dScreen> {
  /// Lo que pinta: lo de la planta abierta. Al pasar a otra planta sin
  /// salir del 3D, el editor que la abre manda la suya ([Plan3dStageLink]).
  late Plan3dScreen _cfg = widget;
  late PlanElement? _selected = _cfg.selected;
  late StageWorkspace? _workspace = widget.workspace;

  @override
  void initState() {
    super.initState();
    // Se abre mirando por una cámara: el VF, solo (el 3D sigue detrás).
    final initial = widget.initialView;
    if (initial != null && initial.startsWith('cam:')) {
      _vfView = initial;
      _vfOnly = true;
    } else if (widget.lookThrough) {
      _vfView = '';
      _vfOnly = true;
    }
    Plan3dStageLink.instance._open = true;
    Plan3dStageLink.instance.addListener(_onSource);
  }

  @override
  void dispose() {
    Plan3dStageLink.instance
      ..removeListener(_onSource)
      .._open = false
      .._waiting = false
      .._owner = null
      .._source = null;
    super.dispose();
  }

  void _onSource() {
    final source = Plan3dStageLink.instance._source;
    if (!mounted || source == null) return;
    setState(() {
      _cfg = source();
      _selected = _cfg.liveSelected?.call() ?? _cfg.selected;
    });
  }

  void _setWorkspace(StageWorkspace ws) {
    if (_workspace == null || ws == _workspace) return;
    setState(() => _workspace = ws);
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {
      if (_cfg.liveSelected case final live?) _selected = live();
    });
  }

  /// La lista va al lado en pantallas anchas; en el iPhone, en una hoja.
  bool _showList = true;

  /// El VF (UI.15): un visor propio que mira por la cámara `cam:<id>`
  /// (vacío: la primera), junto al 3D, que sigue libre. Nulo, cerrado.
  String? _vfView;

  /// Solo el VF, con el 3D escondido (sin cerrarlo).
  bool _vfOnly = false;

  final _vfKey = GlobalKey(debugLabel: 'stage-vf');

  /// El VF ya llegó a mirar por su cámara. Hasta entonces, que diga que no
  /// mira (al arrancar el visor) no lo cierra.
  bool _vfLooked = false;

  /// Se mira por una cámara: sin la lista de la planta.
  bool get _vf => _vfView != null;

  /// El 3D pide mirar por [view]: se abre el VF (o cambia de cámara).
  void _openVf(String view) {
    final vf = _vfKey.currentState;
    if (vf is _Plan3dViewState && _vfView != null) {
      vf._setView(view);
      if (_vfOnly) setState(() => _vfOnly = false);
      return;
    }
    setState(() => _vfView = view);
  }

  void _closeVf() => setState(() {
    _vfView = null;
    _vfOnly = false;
    _vfLooked = false;
  });

  /// La planta al lado del 3D (vista partida 2D | 3D).
  bool _split = false;

  /// Lo que ocupa la planta en la vista partida.
  double _splitAt = 0.5;

  /// El visor es siempre el mismo: entrar en el VF, partir la pantalla o
  /// esconder la lista no lo rehace (antes se perdía y volvía a «Iso»).
  final _viewKey = GlobalKey(debugLabel: 'stage-3d');

  void _select(PlanElement? el) {
    setState(() => _selected = el);
    _cfg.onSelect?.call(el);
  }

  void _toggleList(bool wide) {
    final outliner = _cfg.outliner;
    if (outliner == null) return;
    if (wide) {
      setState(() => _showList = !_showList);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * 0.7,
        child: StatefulBuilder(
          builder: (_, again) => outliner(() {
            _refresh();
            again(() {});
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final outliner = _cfg.outliner;
    final projectId = _cfg.projectId;
    final palette = context.palette;
    final view3d = _view();
    // Siempre la misma forma (Flex con el 3D al final): lo que se pone o
    // se quita va delante y el 3D no cambia de sitio.
    final axis = wide ? Axis.horizontal : Axis.vertical;
    final save = _cfg.onChanged;
    final view = LayoutBuilder(
      builder: (context, c) {
        final span = wide ? c.maxWidth : c.maxHeight;
        return Flex(
          direction: axis,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_split) ...[
              SizedBox(
                width: wide ? span * _splitAt : null,
                height: wide ? null : span * _splitAt,
                child: StagePlanPane(
                  elements: _cfg.liveElements?.call() ?? _cfg.elements,
                  selected: _selected,
                  metersPerUnit: _cfg.metersPerUnit,
                  onSelect: _select,
                  onBeforeEdit: _cfg.beforeChange,
                  onChanged: save == null
                      ? null
                      : (el) async {
                          if (Plan3dStageLink.instance.waiting) return;
                          await save(el);
                          if (mounted) setState(() {});
                        },
                ),
              ),
              // El divisor se arrastra (UI.14): más planta o más 3D.
              StageSplitHandle(
                axis: wide ? Axis.horizontal : Axis.vertical,
                onDrag: (d) => setState(
                  () => _splitAt = (_splitAt + d / math.max(span, 1)).clamp(
                    0.2,
                    0.8,
                  ),
                ),
              ),
            ],
            // El 3D, siempre montado: con «Solo el VF» se esconde sin
            // perder su vista.
            if (!(_vf && _vfOnly))
              Expanded(child: view3d)
            else
              Offstage(child: SizedBox.square(dimension: 1, child: view3d)),
            if (_vf) ...[
              if (!_vfOnly)
                SizedBox(
                  width: wide ? 1 : null,
                  height: wide ? null : 1,
                  child: ColoredBox(color: palette.divider),
                ),
              Expanded(child: _vfViewer()),
            ],
          ],
        );
      },
    );
    final showList = outliner != null && wide && _showList && !_vf;
    return Scaffold(
      appBar: AppBar(
        title: _vf
            ? Row(
                children: [
                  const IrisViewfinderMark(
                    key: ValueKey('vf-title-mark'),
                    height: 20,
                  ),
                  if (_cfg.name case final name?)
                    Flexible(
                      child: Text(' · $name', overflow: TextOverflow.ellipsis),
                    ),
                ],
              )
            : Text(
                ['IRIS Stage', ?_cfg.name].join(' · '),
                overflow: TextOverflow.ellipsis,
              ),
        bottom: _workspace == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: StageWorkspaceTabs(
                  value: _workspace!,
                  onChanged: _setWorkspace,
                ),
              ),
        actions: [
          if (_vf) ...[
            IconButton(
              key: const ValueKey('stage-vf-only'),
              tooltip: _vfOnly ? '3D y VF a la vez' : 'Solo el VF',
              icon: Icon(_vfOnly ? Icons.view_in_ar_outlined : Icons.crop_free),
              onPressed: () => setState(() => _vfOnly = !_vfOnly),
            ),
            IconButton(
              key: const ValueKey('stage-vf-close'),
              tooltip: 'Cerrar el VF',
              icon: const Icon(Icons.close),
              onPressed: _closeVf,
            ),
          ],
          IconButton(
            key: const ValueKey('stage-split'),
            tooltip: _split ? 'Solo el 3D' : 'Planta y 3D a la vez',
            icon: Icon(
              Icons.vertical_split_outlined,
              color: _split ? palette.accent : null,
            ),
            onPressed: () => setState(() => _split = !_split),
          ),
          if (outliner != null && !_vf)
            IconButton(
              key: const ValueKey('stage-outliner'),
              tooltip: 'Elementos de la escena',
              icon: Icon(
                Icons.account_tree_outlined,
                color: wide && _showList ? palette.accent : null,
              ),
              onPressed: () => _toggleList(wide),
            ),
          if (projectId != null)
            IconButton(
              tooltip: 'Biblioteca de Unreal (Fab, Megascans)',
              icon: const Icon(Icons.collections_outlined),
              onPressed: () =>
                  UnrealLibraryScreen.open(context, projectId: projectId),
            ),
        ],
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showList) ...[
            SizedBox(width: 280, child: outliner(_refresh)),
            VerticalDivider(width: 1, color: palette.divider),
          ],
          Expanded(child: view),
        ],
      ),
    );
  }

  Widget _view() => Plan3dView(
    key: _viewKey,
    elements: _cfg.liveElements?.call() ?? _cfg.elements,
    metersPerUnit: _cfg.metersPerUnit,
    name: _cfg.name,
    ambient: _cfg.ambient,
    onAdd: _cfg.onAdd == null
        ? null
        : (el) async {
            if (Plan3dStageLink.instance.waiting) return;
            await _cfg.onAdd!(el);
            if (mounted) setState(() {});
          },
    selected: _selected,
    onSelect: _select,
    onChanged: _cfg.onChanged == null
        ? null
        : (el) async {
            if (Plan3dStageLink.instance.waiting) return;
            await _cfg.onChanged!(el);
            // La escena se rehace con lo guardado.
            if (mounted) setState(() {});
          },
    full: true,
    unrealWorld: _cfg.unrealWorld,
    onUnrealCapture: _cfg.onUnrealCapture,
    onOpenUnreal: _cfg.onOpenUnreal,
    projectId: _cfg.projectId,
    onScanTop: _cfg.onScanTop,
    onCapture: _cfg.onCapture,
    exposure: _cfg.exposure,
    autoNd: _cfg.autoNd,
    stop: _cfg.stop,
    environment: _cfg.environment,
    onRoom: _cfg.onRoom,
    navTarget: _cfg.navTarget,
    onNavigate: _cfg.onNavigate,
    // Este 3D no mira por cámaras: lo hace el VF, al lado (UI.15).
    initialView: (_cfg.initialView ?? '').startsWith('cam:')
        ? null
        : _cfg.initialView,
    onLookCamera: _openVf,
    editing: _cfg.editing?.call().then(_refresh),
    onCameraStill: _cfg.onCameraStill,
    workspace: _workspace,
    onWorkspace: _setWorkspace,
    beforeChange: _cfg.beforeChange,
    neededStopOf: _cfg.neededStopOf,
    isoBaseOf: _cfg.isoBaseOf,
    sensorModesOf: _cfg.sensorModesOf,
    onSensorMode: _cfg.onSensorMode,
    stripLink: _cfg.stripLink,
  );

  /// El VF: otro visor que mira por la cámara, con su panel, sus datos y
  /// «Para el storyboard». Al dejar la cámara («3D libre») se cierra.
  Widget _vfViewer() {
    final view = _vfView;
    return Plan3dView(
      key: _vfKey,
      elements: _cfg.liveElements?.call() ?? _cfg.elements,
      metersPerUnit: _cfg.metersPerUnit,
      name: _cfg.name,
      ambient: _cfg.ambient,
      selected: _selected,
      onSelect: _select,
      onChanged: _cfg.onChanged == null
          ? null
          : (el) async {
              if (Plan3dStageLink.instance.waiting) return;
              await _cfg.onChanged!(el);
              if (mounted) setState(() {});
            },
      full: true,
      primary: false,
      projectId: _cfg.projectId,
      exposure: _cfg.exposure,
      autoNd: _cfg.autoNd,
      stop: _cfg.stop,
      environment: _cfg.environment,
      navTarget: _cfg.navTarget,
      onNavigate: _cfg.onNavigate,
      lookThrough: true,
      initialView: view == null || view.isEmpty ? null : view,
      onCameraStill: _cfg.onCameraStill,
      workspace: _workspace,
      onWorkspace: _setWorkspace,
      beforeChange: _cfg.beforeChange,
      neededStopOf: _cfg.neededStopOf,
      isoBaseOf: _cfg.isoBaseOf,
      sensorModesOf: _cfg.sensorModesOf,
      onSensorMode: _cfg.onSensorMode,
      stripLink: _cfg.stripLink,
      onLookThrough: (vf) {
        if (vf) {
          _vfLooked = true;
          return;
        }
        if (!_vfLooked) return;
        // Se deja la cámara («3D libre»), o se pasa a la del plano nuevo: se
        // espera un poco y solo se cierra si de verdad ya no mira por ella.
        Timer(const Duration(milliseconds: 500), () {
          final st = _vfKey.currentState;
          if (!mounted || !_vf || st is! _Plan3dViewState) return;
          if (!st._view.startsWith('cam:')) _closeVf();
        });
      },
    );
  }
}

/// El 3D a pantalla entera y la planta que lo alimenta (ST.4). Al pasar de
/// plano o de set desde el 3D, el editor de la nueva planta se engancha
/// aquí: el 3D sigue abierto, sin cerrarse ni volver a cargar el visor.
class Plan3dStageLink extends ChangeNotifier {
  Plan3dStageLink._();
  static final instance = Plan3dStageLink._();

  bool _open = false;
  Object? _owner;
  Plan3dScreen Function()? _source;

  /// Hay un 3D a pantalla entera abierto.
  bool get isOpen => _open;

  /// La planta que lo alimentaba se ha ido y la nueva aún no ha llegado (se
  /// está cargando otro plano): no se guarda nada con la vieja.
  bool get waiting => _waiting;
  bool _waiting = false;

  /// La planta de [owner] pasa a alimentar el 3D abierto.
  void attach(Object owner, Plan3dScreen Function() source) {
    _owner = owner;
    _source = source;
    _waiting = false;
    notifyListeners();
  }

  /// Algo cambió en la planta de [owner]: el 3D se rehace.
  void refresh(Object owner) {
    if (_open && identical(owner, _owner)) notifyListeners();
  }

  /// [owner] se va: el 3D se queda con lo último hasta que llegue otra.
  void detach(Object owner) {
    if (identical(owner, _owner)) {
      _owner = null;
      _source = null;
      _waiting = _open;
    }
  }
}

/// Las pestañas de los entornos del estudio: Espacio · Luz · Planos.
class StageWorkspaceTabs extends StatelessWidget {
  final StageWorkspace value;
  final ValueChanged<StageWorkspace> onChanged;

  const StageWorkspaceTabs({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 48,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (i, ws) in StageWorkspace.values.indexed)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Tooltip(
                  message: '${ws.hint} · tecla ${i + 1}',
                  child: ChoiceChip(
                    key: ValueKey('stage-ws-${ws.name}'),
                    avatar: Icon(
                      ws.icon,
                      size: 18,
                      color: ws == value ? palette.accent : null,
                    ),
                    label: Text(ws.label),
                    selected: ws == value,
                    showCheckmark: false,
                    onSelected: (_) => onChanged(ws),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
