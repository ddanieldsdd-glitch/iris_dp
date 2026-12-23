import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import 'arch/arch_solid.dart';
import 'arch/arch_stair.dart';
import 'arch/arch_sweep.dart';
import 'arch/arch_terrain.dart';
import 'arch/plan_levels.dart';
import 'arch/wall_faces.dart';
import 'arch/wall_joints.dart';
import 'camera_plan_constants.dart';
import 'camera_plan_element_model.dart';
import 'light/ambient.dart';
import 'light/exposure.dart';
import 'light/light_scene.dart';
import 'light/meter.dart';
import 'light/plan_light.dart';
import 'light_beam.dart';
import 'light_overrides.dart';
import 'light_symbols.dart';
import 'light/modifiers.dart';
import 'light/surfaces.dart';
import 'plan_category.dart';
import '../unreal_link/unreal_asset_ref.dart';
import 'plan_images.dart';
import 'plan_gear_list.dart';
import 'plan_light_map.dart';
import 'plan_marks.dart';
import 'plan_classes.dart';
import 'plan_opening.dart';
import 'plan_path_separation.dart';
import 'plan_sun_painter.dart';
import 'plan_terrain_painter.dart';
import 'plan_segment.dart';
import 'plan_street.dart';
import 'plan_document_labels.dart';
import 'plan_document_light.dart';
import 'prop_box.dart';
import 'rig/plan_drape.dart';
import 'rig/plan_rig.dart';
import 'rig/rig_painter.dart';

/// Colores del lienzo: fondo oscuro, como en un plató a oscuras, para que
/// los haces de luz se lean.
class _CanvasColors {
  static const background = Color(0xFF0C0C0F);
  static const grid = Color(0xFF1E1E24);
  static const ink = Color(0xFFE4E4EA);
  static const inkSecondary = Color(0xFFA9A9B4);
  static const inkTertiary = Color(0xFF74747F);
  static const accent = Color(0xFF4DA3FF);
  static const body = Color(0xFF1A1A20);
}

/// Zona de un set sobre el plano maestro de la localización.
/// Desde dónde se mira la planta. Va aparte del editor para que mover la
/// vista o hacer zoom repinte el lienzo sin reconstruir la pantalla.
class PlanCanvasView extends ChangeNotifier {
  Offset _offset = Offset.zero;
  double _scale = 1.0;
  Timer? _zoomEnd;

  /// Mientras se hace zoom se reutiliza lo ya pintado; al parar se afina.
  static const zoomSettle = Duration(milliseconds: 160);

  Offset get offset => _offset;
  double get scale => _scale;
  bool get zooming => _zoomEnd?.isActive ?? false;

  set offset(Offset value) {
    if (value == _offset) return;
    _offset = value;
    notifyListeners();
  }

  set scale(double value) {
    if (value == _scale) return;
    _scale = value;
    notifyListeners();
  }

  /// Zoom en curso, de un gesto o de la rueda.
  void zoomTo(double scale, Offset offset) {
    _scale = scale;
    _offset = offset;
    _zoomEnd?.cancel();
    _zoomEnd = Timer(zoomSettle, notifyListeners);
    notifyListeners();
  }

  @override
  void dispose() {
    _zoomEnd?.cancel();
    super.dispose();
  }
}

class PlanZone {
  final Rect rect;
  final Color color;
  final String label;

  /// La del set que se está viendo.
  final bool active;

  const PlanZone({
    required this.rect,
    required this.color,
    required this.label,
    this.active = false,
  });

  @override
  bool operator ==(Object other) =>
      other is PlanZone &&
      other.rect == rect &&
      other.color == color &&
      other.label == label &&
      other.active == active;

  @override
  int get hashCode => Object.hash(rect, color, label, active);
}

class CameraPlanPainter extends CustomPainter {
  final List<PlanElement> elements;

  /// La posición del plano que se ve (0 es la primera): la luz se calcula
  /// con los focos, cámaras y actores en esa marca (PL.3).
  final int viewPosition;

  /// El nivel que se está viendo (AM.6), por la cota de su suelo: lo de
  /// los demás niveles se ve atenuado y no entra en la luz. `null`: todo.
  final double? activeLevelM;

  /// Capas de fondo: se ven atenuadas.
  final List<PlanElement> inheritedElements;
  final double inheritedOpacity;
  final bool showGrid;

  /// El asa de giro de siempre. Con el gizmo de W, E o R (UI.7) no se
  /// pinta: lo sustituye el del centro.
  final bool showRotationHandle;

  /// Zonas de los sets sobre el plano maestro.
  final List<PlanZone> zones;

  /// Otros elementos seleccionados a la vez (selección múltiple).
  final Set<PlanElement> alsoSelected;

  /// Marco de selección que se está arrastrando.
  final Rect? marquee;

  /// Tramo que se está dibujando.
  final ({Offset from, Offset to, String kind})? segmentPreview;

  /// Medida en curso.
  final ({Offset from, Offset to})? measure;

  /// Zona con asas en las esquinas, mientras se ajusta.
  final Rect? zoneHandles;

  /// Ajustes de cámara con los que se lee la luz en diafragmas. `null` =
  /// sin lecturas: ni fotómetros, ni actores, ni mapa.
  final ExposureSettings? exposure;

  /// Diafragma de trabajo, para decir cuánto sobra o falta.
  final double targetStop;

  /// Sol, cielo y rebote de paredes del esquema de luz.
  final PlanAmbient? ambient;

  /// Enseña bajo cada actor el diafragma que le llega.
  final bool showReadings;

  /// Mapa de exposición en falso color, en lugar de los haces.
  final bool exposureMap;

  /// Contra qué se pinta el brillo de la luz: la exposición de la cámara
  /// ([exposure] y [targetStop]) o lo más iluminado de la planta.
  final LightView lightView;

  /// Rótulos de equipo en cada aparato (unidad, vatios, lúmenes, haz) y
  /// la leyenda con el total, como en una hoja de luces.
  final bool gearLabels;

  /// Rótulos de las luces. En Arquitectura no se ponen (UI.9).
  final bool lightLabels;

  /// Cada elemento con el color de su categoría ([PlanCategory]) debajo, y
  /// la leyenda de tipos.
  final bool colorByType;

  /// El nombre de cada elemento encima, en una etiqueta.
  final bool showNames;

  /// «Vista de assets» (F6.20 B4): los elementos con miniatura cenital de
  /// su asset de Unreal se dibujan con ella, a escala y girados con él.
  final bool assetView;

  /// La cenital ya cargada de una clave de miniatura, o `null`.
  final ui.Image? Function(String key)? thumbOf;

  /// Metros por unidad del lienzo; con él se rotulan longitudes y se pinta
  /// la barra de escala. `null` = sin rótulos de medida.
  final double? metersPerUnit;
  final PlanElement? selectedElement;

  /// Punto dentro del recinto seleccionado.
  final Offset? selectedRoom;

  /// Se está girando el seleccionado: se rotulan sus grados.
  final bool rotating;
  final int? selectedPathIndex;
  final double _fixedScale;
  final Offset _fixedOffset;

  /// Vista viva del editor. Sin ella (miniaturas, exports), la de [scale] y
  /// [offset] al crear el pintor.
  final PlanCanvasView? view;

  double get scale => view?.scale ?? _fixedScale;
  Offset get offset => view?.offset ?? _fixedOffset;
  final AppPalette palette;
  final ui.Image? backgroundImage;
  final Rect? backgroundRect;
  final double backgroundOpacity;

  /// Con él, la luz se pinta calculada punto a punto (ver [PlanLightMap])
  /// en vez de con un haz por fuente. Sin él (miniaturas), los haces.
  final PlanLightMapCache? lightMap;

  /// Imágenes puestas en la planta (cenitales, storyboard, referencias),
  /// debajo o encima de los elementos.
  final List<PlanImageDraw> images;

  /// Se está arrastrando algo: la luz va en borrador (ver
  /// [PlanLightMapCache.draft]) y se afina al parar.
  final bool interacting;

  /// Planta para un documento: se ve encogida en media página, así que
  /// cámaras, actores y luces guardan un tamaño legible y los haces se ven
  /// sin el mapa de luz del editor.
  final bool documentMarks;

  /// Imagen que sustituye al fondo negro en un documento.
  final ui.Image? documentBackdrop;

  /// Pinta la luz que cae en el suelo: haces, charcos y sol. Sin ella quedan
  /// los aparatos sobre la planta limpia.
  final bool showBeams;

  /// Lo que no se dibuja en esta vista (AR.1). Sigue dando luz y
  /// contando para el material.
  final Set<PlanClass> hiddenClasses;

  /// En un documento, cada luz lleva solo su número de [documentLightLegend]
  /// y el texto va en la leyenda de al lado, fuera de la planta.
  final bool documentLightNumbers;

  /// En un documento, el hueco del dibujo dentro de la hoja. Lo de fuera
  /// son los márgenes de los nombres de cámaras y actores, que van ahí con
  /// su línea y nunca encima de la planta.
  final Rect? documentDrawing;

  /// Planta de luz de un documento: cada foco con su haz contorneado y,
  /// al margen, su número y nombre corto; cámaras y actores enteros, sin
  /// nombres ni recorridos, para ver a quién alumbra cada foco (P.4).
  final bool documentLightOnly;

  CameraPlanPainter({
    required this.elements,
    required this.palette,
    this.inheritedElements = const [],
    this.inheritedOpacity = 0.55,
    this.showGrid = true,
    this.showRotationHandle = true,
    this.zones = const [],
    this.alsoSelected = const {},
    this.marquee,
    this.segmentPreview,
    this.measure,
    this.zoneHandles,
    this.metersPerUnit,
    this.exposure,
    this.targetStop = CameraExposure.defaultStop,
    this.ambient,
    this.showReadings = false,
    this.exposureMap = false,
    this.lightView = LightView.camera,
    this.gearLabels = false,
    this.lightLabels = true,
    this.colorByType = false,
    this.showNames = false,
    this.assetView = false,
    this.thumbOf,
    this.selectedElement,
    this.selectedRoom,
    this.rotating = false,
    this.selectedPathIndex,
    double scale = 1.0,
    Offset offset = Offset.zero,
    this.view,
    this.backgroundImage,
    this.backgroundRect,
    this.backgroundOpacity = 0.85,
    this.lightMap,
    this.images = const [],
    this.interacting = false,
    this.documentMarks = false,
    this.documentBackdrop,
    this.showBeams = true,
    this.hiddenClasses = const {},
    this.documentLightNumbers = false,
    this.documentDrawing,
    this.documentLightOnly = false,
    this.viewPosition = 0,
    this.activeLevelM,
  }) : _fixedScale = scale,
       _fixedOffset = offset,
       _contents = PlanLightKey.drawing([
         ...inheritedElements,
         ...elements,
       ], alsoSelected),
       super(
         repaint: view == null || lightMap == null
             ? view ?? lightMap
             : Listenable.merge([view, lightMap]),
       );

  /// Huella de lo que se dibuja, tomada al montar el pintor: los elementos
  /// se cambian en su sitio y las listas siguen siendo las mismas.
  final int _contents;

  /// Todo lo que entra en la luz: las capas de fondo y las de la planta.
  late final List<PlanElement> _lit = [...inheritedElements, ...elements];

  /// Lo que se dibuja: sin las clases ocultas.
  late final List<PlanElement> _shown = PlanClass.shown(
    elements,
    hiddenClasses,
  );
  late final List<PlanElement> _shownInherited = PlanClass.shown(
    inheritedElements,
    hiddenClasses,
  );

  /// Los niveles de la planta (AM.6).
  late final List<PlanStorey> _storeys = PlanLevels.of(_lit);

  /// Si una pieza es de otro nivel que el que se ve.
  bool _offLevel(PlanElement el) =>
      activeLevelM != null && !PlanLevels.isOn(el, activeLevelM!, _storeys);

  /// Lo que entra en el cálculo de la luz: en la posición que se ve y,
  /// viendo un nivel, solo lo de ese nivel (sin su propio forjado, que es
  /// su suelo).
  late final List<PlanElement> _litScene = [
    for (final el in _lit)
      if (!_offLevel(el) &&
          !(activeLevelM != null &&
              PlanLevels.isLevelSlab(el) &&
              (PlanLevels.slabFloorM(el) - activeLevelM!).abs() <=
                  PlanLevels.tolerance))
        viewPosition == 0 ? el : PlanMarks.atPosition(el, viewPosition),
  ];

  // Un pintor se crea cada vez que cambia algo; mover la vista solo lo vuelve
  // a usar. Lo que no depende de la vista se calcula una vez por pintor.
  late final int _lightKey = PlanLightKey.light(
    _litScene,
    metersPerUnit: metersPerUnit ?? defaultMetersPerUnit,
    ambient: ambient,
  );
  LightScene? _resolvedScene;
  bool? _resolvedDraft;

  /// Lo que va debajo y encima de la luz, ya pintado. Sirve mientras no
  /// cambien la escala ni la escena: al mover la vista se reproduce tal cual.
  ui.Picture? _under;
  ui.Picture? _over;
  double? _recordedScale;
  LightScene? _recordedScene;

  LightScene _sceneFor(bool draft) {
    final kept = _resolvedScene;
    if (kept != null && _resolvedDraft == draft) return kept;
    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    _resolvedDraft = draft;
    return _resolvedScene =
        lightMap?.scene(
          _litScene,
          metersPerUnit: mpu,
          ambient: ambient,
          draft: draft,
        ) ??
        LightScene.from(_litScene, metersPerUnit: mpu, ambient: ambient);
  }

  /// Asegura [_under] y [_over] para esta escala y [scene].
  void _record(LightScene scene) {
    final rough = view?.zooming ?? false;
    if (_under != null &&
        identical(_recordedScene, scene) &&
        (rough || _recordedScale == scale)) {
      return;
    }
    _under?.dispose();
    _over?.dispose();
    final under = ui.PictureRecorder();
    _paintUnderLight(Canvas(under), scene);
    _under = under.endRecording();
    final over = ui.PictureRecorder();
    _paintOverLight(Canvas(over));
    _over = over.endRecording();
    _recordedScale = scale;
    _recordedScene = scene;
  }

  /// De la planta, lo que va debajo de la luz: zonas, recintos y lo heredado.
  void _paintUnderLight(Canvas canvas, LightScene scene) {
    for (final zone in zones) {
      _drawZone(canvas, zone);
    }
    _drawRooms(canvas, scene);

    // El suelo va debajo de todo: calles, taludes y colinas. La luz y las
    // sombras caen encima.
    for (final el in _lit) {
      if (PlanTerrainPainter.isTerrain(el)) _drawTerrain(canvas, el);
    }

    if (inheritedElements.isNotEmpty) {
      canvas.saveLayer(
        null,
        Paint()
          ..color = const Color(0xFFFFFFFF).withValues(alpha: inheritedOpacity),
      );
      for (final el in _paintOrder(_shownInherited)) {
        _drawElement(canvas, el, body: !PlanTerrainPainter.isTerrain(el));
      }
      canvas.restore();
    }
  }

  /// De la planta, lo que va encima de la luz: recorridos, elementos,
  /// imágenes y nombres.
  void _paintOverLight(Canvas canvas) {
    if (_documentStage) {
      _paintDocumentStage(canvas);
      return;
    }
    for (final el in [
      if (documentMarks) ..._shownInherited,
      ..._shown,
    ].where(
      (e) =>
          (PlanMarks.supports(e) && !documentLightOnly) ||
          // Los focos que se mueven en el plano (PL.3), también en la
          // planta de luz del documento (P.6).
          (e.type == ElementType.light && e.pathPoints.isNotEmpty),
    )) {
      final isSelected = el.id == selectedElement?.id;
      _drawCameraPath(
        canvas,
        el,
        highlightPathIndex: isSelected ? selectedPathIndex : null,
        showHandles: isSelected,
      );
      // En papel, un foco en caliente enseña dónde está y qué cambia en
      // cada posición (P.6).
      if (documentMarks && el.type == ElementType.light) {
        _drawDocumentLightStops(canvas, el);
      }
    }

    final ordered = _paintOrder(_shown);
    if (colorByType) {
      for (final el in ordered) {
        _drawCategoryTint(canvas, el);
      }
    }
    if (assetView) {
      for (final el in ordered) {
        _drawAssetTop(canvas, el);
      }
    }
    // En la planta de luz, cámara y actores del plano van enteros: con
    // ellos se entiende a quién alumbra cada foco.
    for (final el in ordered) {
      _drawElement(
        canvas,
        el,
        selected: el.id == selectedElement?.id,
        ringed: alsoSelected.contains(el),
        body: !PlanTerrainPainter.isTerrain(el),
      );
    }

    for (final image in images) {
      if (image.above) _drawPlanImage(canvas, image);
    }
    for (final image in images) {
      if (image.linkTo != null) _drawImageLink(canvas, image);
    }
    for (final image in images) {
      if (image.selected) _drawImageSelection(canvas, image);
    }

    if (showNames) {
      for (final el in ordered) {
        _drawNameTag(canvas, el);
      }
    }
  }

  /// La planta de cámara y actores de un documento, por capas: encuadres,
  /// recorridos, actores y lo demás, y las cámaras encima de todo, que es
  /// lo primero que se busca.
  void _paintDocumentStage(Canvas canvas) {
    final all = [..._shownInherited, ..._shown];
    final cameras = all.where((e) => e.type == ElementType.camera).toList();
    final moving = all.where(PlanMarks.supports).toList();
    for (final el in moving) {
      _drawCameraPath(canvas, el);
    }
    for (final el in moving) {
      if (el.type == ElementType.actor) _drawDocumentStopFigures(canvas, el);
    }
    final ordered = _paintOrder(_shown);
    for (final el in ordered) {
      if (el.type == ElementType.camera) continue;
      _drawElement(canvas, el, body: !PlanTerrainPainter.isTerrain(el));
    }
    for (final image in images) {
      if (image.above) _drawPlanImage(canvas, image);
    }
    for (final el in cameras) {
      if (el.pathPoints.isNotEmpty) _drawDocumentStopFigures(canvas, el);
    }
    for (final el in ordered) {
      if (el.type == ElementType.camera) _drawElement(canvas, el);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    _sheet = size;
    _wallOutlines = null;
    _lightLabelBoxes.clear();
    _drawCanvasBackground(canvas, size);

    canvas.save();
    final drawing = documentDrawing;
    if (drawing != null) canvas.clipRect(drawing);
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);

    _drawBackgroundImage(canvas);
    for (final image in images) {
      if (!image.above) _drawPlanImage(canvas, image);
    }
    if (showGrid) _drawGrid(canvas, size);

    // La planta vista por la luz: aparatos, rebotes, telas y paredes de
    // todas las capas, con lo que las tapa.
    final cache = lightMap;
    final lightKey = _lightKey;
    // Mientras se arrastra, la luz va en borrador; se afina al parar.
    final draft = cache?.draft(lightKey, interacting: interacting) ?? false;
    final scene = _sceneFor(draft);
    _scene = scene;
    _units = gearLabels ? lightUnitNumbers(_lit) : const {};
    final dimmed = {...inheritedElements};

    // El editor (el que tiene vista viva) guarda lo pintado. Mientras se
    // arrastra todo cambia en cada fotograma: guardarlo no serviría de nada.
    final keep = view != null && !interacting;
    if (keep) {
      _record(scene);
      canvas.drawPicture(_under!);
    } else {
      _paintUnderLight(canvas, scene);
    }

    if (exposureMap && exposure != null) {
      _drawExposureMap(canvas, size, scene, lightKey);
    }
    final visible = Rect.fromLTWH(
      -offset.dx / scale,
      -offset.dy / scale,
      size.width / scale,
      size.height / scale,
    );
    final mapped = showBeams && !exposureMap && lightMap != null;
    if (mapped) {
      _drawLightLayer(canvas, scene, visible, dimmed, lightKey, draft: draft);
    }
    if (showBeams && !exposureMap && !mapped && (ambient?.hasSun ?? false)) {
      PlanSunPainter.paint(
        canvas,
        scene,
        ambient!,
        Rect.fromLTWH(
          -offset.dx / scale,
          -offset.dy / scale,
          size.width / scale,
          size.height / scale,
        ),
      );
    }
    // Los haces van debajo de todo lo demás. Con el mapa de exposición no
    // se pintan: el mapa ya dice cuánta luz hay en cada sitio.
    // En la planta de luz de un documento, cada foco lleva su haz
    // contorneado en vez de la mancha (P.4).
    final cones = _documentCones && !exposureMap && !mapped;
    if (cones) _drawDocumentLightShapes(canvas, scene);
    for (final light
        in exposureMap || mapped || !showBeams || cones
            ? const <SceneLight>[]
            : scene.lights) {
      _drawBeam(
        canvas,
        scene,
        light,
        strength: dimmed.contains(light.fixture?.element)
            ? inheritedOpacity
            : 1,
      );
    }

    if (keep) {
      canvas.drawPicture(_over!);
    } else {
      _paintOverLight(canvas);
    }

    _drawOverlays(canvas);
    canvas.restore();

    if (drawing != null) {
      canvas.drawRect(
        drawing.deflate(0.25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5
          ..color = _CanvasColors.inkSecondary.withValues(alpha: 0.35),
      );
    }
    if (documentMarks) _drawDocumentLabels(canvas, size);
    if (metersPerUnit != null) _drawScaleBar(canvas, size);
    if (exposureMap && exposure != null) _drawExposureLegend(canvas, size);
    if (ambient?.hasSun ?? false) _drawSunCompass(canvas, size);
    if (mapped && lightView == LightView.camera) {
      _drawExposureReference(canvas, size);
    }
    final legendBottom = gearLabels ? _drawGearLegend(canvas, size) : 0.0;
    if (colorByType) _drawTypeLegend(canvas, size, top: legendBottom);
  }

  Map<PlanElement, int> _units = const {};

  // ── Reconocer cada elemento (F6.20 A3) ─────────────────────────────────

  /// Debajo del elemento, el color de su categoría: un halo en lo que es un
  /// punto, una franja a lo largo de paredes, telas y truss.
  void _drawCategoryTint(Canvas canvas, PlanElement el) {
    if (PlanTerrainPainter.isTerrain(el) ||
        RigTypeCodec.of(el) == RigType.hall) {
      return;
    }
    final color = PlanCategory.of(el).color;
    final band = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (PlanSegment.isSegment(el)) {
      const steps = 16;
      final path = Path();
      for (var k = 0; k <= steps; k++) {
        final p = PlanSegment.pointAt(el, k / steps);
        k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, band);
      return;
    }
    if (PlanTruss.isTruss(el)) {
      canvas.drawLine(PlanTruss.start(el), PlanTruss.end(el), band);
      return;
    }
    canvas.drawCircle(
      el.position,
      26,
      Paint()..color = color.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      el.position,
      26,
      Paint()
        ..color = color.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  /// Dónde va la etiqueta de un elemento: en su sitio o, en lo que es un
  /// tramo, en su centro.
  static Offset _anchorOf(PlanElement el) {
    if (PlanSegment.isSegment(el)) return PlanSegment.pointAt(el, 0.5);
    if (PlanTruss.isTruss(el)) {
      return (PlanTruss.start(el) + PlanTruss.end(el)) / 2;
    }
    return el.position;
  }

  /// Encima del elemento, su nombre con la marca de su categoría.
  void _drawNameTag(Canvas canvas, PlanElement el) {
    if (PlanTerrainPainter.isTerrain(el) || PlanOpening.isOpening(el)) return;
    final text = el.displayLabel;
    if (text.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Color(0xFFF2F4F6),
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 140);
    final at = _anchorOf(el) + const Offset(0, -34);
    final rect = Rect.fromCenter(
      center: at,
      width: tp.width + 16,
      height: tp.height + 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(5)),
      Paint()..color = const Color(0xD9101418),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(rect.left, rect.top + 3, 3, rect.height - 6),
        const Radius.circular(1.5),
      ),
      Paint()..color = PlanCategory.of(el).color,
    );
    tp.paint(canvas, Offset(rect.left + 10, rect.top + 3));
  }

  /// La cenital de su asset de Unreal, si la hay: a escala (lo que cubre
  /// la foto, centrada en el punto de apoyo) y girada con el elemento.
  ui.Image? _assetTopOf(PlanElement el) {
    if (!assetView) return null;
    final key = UnrealAssetRef.of(el)?.thumbTop;
    return key == null ? null : thumbOf?.call(key);
  }

  void _drawAssetTop(Canvas canvas, PlanElement el) {
    final image = _assetTopOf(el);
    if (image == null) return;
    final ref = UnrealAssetRef.of(el)!;
    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    final spanCm =
        ref.topSpanCm ??
        (ref.sizeCm == null
            ? 100.0
            : math.max(ref.sizeCm![0], ref.sizeCm![1]) * 1.08);
    final side = spanCm / 100 / mpu;
    canvas.save();
    canvas.translate(el.position.dx, el.position.dy);
    canvas.rotate(el.rotation * math.pi / 180);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromCenter(center: Offset.zero, width: side, height: side),
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  /// «UE» junto al elemento que tiene asset de Unreal.
  void _drawUnrealBadge(Canvas canvas) {
    const at = Offset(18, -18);
    canvas.drawCircle(at, 8, Paint()..color = const Color(0xFF101418));
    canvas.drawCircle(
      at,
      8,
      Paint()
        ..color = const Color(0xFFF2F4F6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final tp = TextPainter(
      text: const TextSpan(
        text: 'UE',
        style: TextStyle(
          color: Color(0xFFF2F4F6),
          fontSize: 7,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  /// La leyenda de tipos: solo los que hay en la planta, con su color y
  /// cuántos.
  void _drawTypeLegend(Canvas canvas, Size size, {double top = 0}) {
    final counts = <PlanCategory, int>{};
    for (final el in elements) {
      if (PlanTerrainPainter.isTerrain(el)) continue;
      final c = PlanCategory.of(el);
      counts[c] = (counts[c] ?? 0) + 1;
    }
    if (counts.isEmpty) return;
    const pad = 10.0, dot = 8.0;
    final rows = [
      for (final c in PlanCategory.values)
        if (counts[c] case final n?)
          (
            c,
            TextPainter(
              text: TextSpan(
                text: '${c.label} · $n',
                style: const TextStyle(
                  color: _CanvasColors.inkSecondary,
                  fontSize: 10,
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout(),
          ),
    ];
    final width = rows.fold(0.0, (w, r) => math.max(w, r.$2.width)) + dot + 6;
    final height = rows.fold(0.0, (h, r) => h + r.$2.height + 3);
    final origin = Offset(16, top + 16);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx, origin.dy, width + pad * 2, height + pad * 2),
        const Radius.circular(8),
      ),
      Paint()..color = _CanvasColors.background.withValues(alpha: 0.88),
    );
    var y = origin.dy + pad;
    for (final (c, tp) in rows) {
      canvas.drawCircle(
        Offset(origin.dx + pad + dot / 2, y + tp.height / 2),
        dot / 2,
        Paint()..color = c.color,
      );
      tp.paint(canvas, Offset(origin.dx + pad + dot + 6, y));
      y += tp.height + 3;
    }
  }

  /// Arriba a la izquierda, la leyenda de equipo: cada modelo con su
  /// cantidad, potencia, luz y unidades, y el total encendido.
  double _drawGearLegend(Canvas canvas, Size size) {
    final legend = LightLegend.of([...inheritedElements, ...elements]);
    if (legend.isEmpty) return 0;
    const pad = 10.0;
    final lines = <(String, TextStyle)>[
      (
        'Equipo de luz',
        const TextStyle(
          color: _CanvasColors.ink,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      for (final row in legend.rows)
        (
          '${row.count}× ${row.name} · ${formatWatts(row.watts)} · '
              '${formatLumens(row.lumens)}   ${row.unitsLabel}',
          const TextStyle(color: _CanvasColors.inkSecondary, fontSize: 10),
        ),
      (
        legend.totalLabel,
        const TextStyle(
          color: _CanvasColors.ink,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    ];
    final painters = [
      for (final (text, style) in lines)
        TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: math.min(340, size.width - 48)),
    ];
    final width = painters.fold(0.0, (w, p) => math.max(w, p.width));
    final height = painters.fold(0.0, (h, p) => h + p.height + 3);
    const origin = Offset(16, 16);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx, origin.dy, width + pad * 2, height + pad * 2),
        const Radius.circular(8),
      ),
      Paint()..color = _CanvasColors.background.withValues(alpha: 0.88),
    );
    var y = origin.dy + pad;
    for (final (i, tp) in painters.indexed) {
      if (i == painters.length - 1) {
        canvas.drawLine(
          Offset(origin.dx + pad, y),
          Offset(origin.dx + pad + width, y),
          Paint()
            ..color = _CanvasColors.inkTertiary
            ..strokeWidth = 0.5,
        );
        y += 3;
      }
      tp.paint(canvas, Offset(origin.dx + pad, y));
      y += tp.height + 3;
    }
    return origin.dy + height + pad * 2;
  }

  /// Arriba a la derecha, de dónde viene el sol.
  void _drawSunCompass(Canvas canvas, Size size) {
    final env = ambient!;
    final centre = Offset(size.width - 44, 44);
    const sun = Color(0xFFFFD27A);
    canvas.drawCircle(
      centre,
      26,
      Paint()..color = _CanvasColors.background.withValues(alpha: 0.85),
    );
    canvas.drawCircle(
      centre,
      26,
      Paint()
        ..color = _CanvasColors.inkTertiary
        ..style = PaintingStyle.stroke,
    );
    final at = centre + env.towardSun * 17;
    canvas.drawCircle(at, 6, Paint()..color = sun);
    // La flecha va del sol hacia la planta: por ahí entra la luz.
    canvas.drawLine(
      at,
      centre - env.towardSun * 14,
      Paint()
        ..color = sun
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: '${env.sunElevation.round()}°',
        style: const TextStyle(color: _CanvasColors.inkSecondary, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, centre + Offset(-tp.width / 2, 30));
  }

  /// La planta vista por la luz, calculada una vez por pintado.
  LightScene? _scene;

  /// Lectura de fotómetro en un punto, con los ajustes de la cámara.
  MeterReading? _readingAt(Offset point) {
    final scene = _scene;
    final settings = exposure;
    if (scene == null || settings == null) return null;
    return MeterReading.at(
      scene,
      point,
      exposure: settings,
      targetStop: targetStop,
    );
  }

  /// Mapa de exposición: cada celda, del color de los stops que le sobran
  /// o le faltan respecto al diafragma de trabajo.
  ///
  /// Las celdas van fijas sobre la planta y miden unos 26 puntos de
  /// pantalla, en potencias de dos: así sus lux se guardan por clave de luz
  /// (ver [PlanLightMapCache.exposureCells]) y mover la vista, hacer zoom
  /// dentro del mismo tamaño o cambiar la exposición no las recalcula.
  void _drawExposureMap(
    Canvas canvas,
    Size size,
    LightScene scene,
    int lightKey,
  ) {
    final settings = exposure!;
    final cell = math
        .pow(2, (math.log(26 / scale) / math.ln2).round())
        .toDouble();
    final view = Rect.fromLTWH(
      -offset.dx / scale,
      -offset.dy / scale,
      size.width / scale,
      size.height / scale,
    );
    final cells = lightMap?.exposureCells(lightKey, cell) ?? <int, double>{};
    final paint = Paint();
    for (var row = (view.top / cell).floor(); row * cell < view.bottom; row++) {
      for (
        var col = (view.left / cell).floor();
        col * cell < view.right;
        col++
      ) {
        final rect = Rect.fromLTWH(col * cell, row * cell, cell, cell);
        final lux = cells[Object.hash(col, row)] ??= scene.luxAt(rect.center);
        if (lux < 0.5) continue;
        final stops = stopsBetweenApertures(settings.stopFor(lux), targetStop);
        paint.color = exposureColor(stops).withValues(alpha: 0.55);
        canvas.drawRect(rect, paint);
      }
    }
  }

  /// Ajustes con los que se pinta la luz cuando no hay cámara que diga
  /// otros: ISO 800, 180° a 24 fps y T2.8.
  static const fallbackExposure = ExposureSettings();

  /// Lux que salen bien expuestos y a media luz, o `null` en «Ver todo».
  double? get _exposedKeyLux => lightView == LightView.camera
      ? (exposure ?? fallbackExposure).luxFor(targetStop)
      : null;

  /// Abajo, junto a la escala: a qué exposición se está pintando la luz.
  void _drawExposureReference(Canvas canvas, Size size) {
    final e = exposure ?? fallbackExposure;
    String n(double v) =>
        v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    final nd = e.ndStops > 0 ? ' · ND ${n(e.ndStops)}' : '';
    final tp = TextPainter(
      text: TextSpan(
        text:
            'Luz a ${formatStop(targetStop)} · ISO ${n(e.iso)} · '
            '${n(e.shutterDeg)}° a ${n(e.fps)} fps$nd',
        style: const TextStyle(color: _CanvasColors.inkTertiary, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = Offset(16, size.height - 50);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(at.dx - 6, at.dy - 3, tp.width + 12, tp.height + 6),
        const Radius.circular(6),
      ),
      Paint()..color = _CanvasColors.background.withValues(alpha: 0.8),
    );
    tp.paint(canvas, at);
  }

  void _drawExposureLegend(Canvas canvas, Size size) {
    const steps = [-4.0, -3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0, 4.0];
    const w = 26.0;
    final origin = Offset(size.width - steps.length * w - 16, size.height - 46);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx - 8, origin.dy - 20, steps.length * w + 16, 58),
        const Radius.circular(8),
      ),
      Paint()..color = _CanvasColors.background.withValues(alpha: 0.85),
    );
    void text(String value, Offset at, {bool bold = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            color: _CanvasColors.inkSecondary,
            fontSize: 10,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, at);
    }

    text(
      'Stops respecto a ${formatStop(targetStop)}',
      origin + const Offset(0, -16),
      bold: true,
    );
    for (var i = 0; i < steps.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(origin.dx + i * w, origin.dy, w - 1.5, 10),
        Paint()..color = exposureColor(steps[i]),
      );
      text(
        steps[i] == 0 ? '0' : formatStopDifference(steps[i]),
        origin + Offset(i * w + 4, 14),
      );
    }
  }

  /// Calles y relieve debajo, luego las paredes y encima todo lo demás:
  /// así una puerta o una ventana puede abrir su hueco en la pared.
  static List<PlanElement> _paintOrder(List<PlanElement> elements) {
    bool isWall(PlanElement e) =>
        PlanSegment.isSegment(e) && PlanSegment.kind(e) == PlanSegment.kindWall;
    // Forjados y volúmenes (AM.2), debajo de todo: son el suelo de lo
    // demás. Una entreplanta, a trazos, va con la estructura.
    bool isGround(PlanElement e) =>
        ArchTerrain.isTerrain(e) ||
        (ArchSolid.isSolid(e) && !ArchSolid.isOverhead(e)) ||
        (ArchSweep.isSweep(e) && !ArchSweep.isOverhead(e)) ||
        ArchStair.isStair(e);
    bool isRig(PlanElement e) => RigTypeCodec.of(e) != null && !isGround(e);
    return [
      // El terreno (AM.7), lo primero: todo lo demás está encima.
      ...elements.where(ArchTerrain.isTerrain),
      ...elements.where((e) => isGround(e) && !ArchTerrain.isTerrain(e)),
      ...elements.where((e) => PlanSegment.isSegment(e) && !isWall(e)),
      ...elements.where(isWall),
      // Truss, pilares y motores, debajo de las luces que cuelgan de ellos.
      ...elements.where((e) => !PlanSegment.isSegment(e) && isRig(e)),
      ...elements.where(
        (e) => !PlanSegment.isSegment(e) && !isRig(e) && !isGround(e),
      ),
    ];
  }

  /// Tramo en curso, medida y asas de la zona.
  void _drawOverlays(Canvas canvas) {
    final area = marquee;
    if (area != null) {
      canvas.drawRect(
        area,
        Paint()..color = _CanvasColors.accent.withValues(alpha: 0.10),
      );
      canvas.drawRect(
        area,
        Paint()
          ..color = _CanvasColors.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / scale,
      );
    }
    final preview = segmentPreview;
    if (preview != null && preview.kind.startsWith('arch-')) {
      // Forjado o volumen (AM.2): el rectángulo de esquina a esquina, con
      // su ancho y su fondo.
      final r = Rect.fromPoints(preview.from, preview.to);
      canvas.drawRect(r, Paint()..color = const Color(0x3348A0D8));
      canvas.drawRect(
        r,
        Paint()
          ..color = _CanvasColors.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / scale,
      );
      _drawLengthLabel(canvas, r.topCenter, r.width);
      _drawLengthLabel(canvas, r.centerLeft, r.height);
    } else if (preview != null) {
      final ghost = PlanSegment.create(
        start: preview.from,
        end: preview.to,
        kind: preview.kind,
      );
      canvas.saveLayer(null, Paint()..color = const Color(0x99FFFFFF));
      _drawSegment(canvas, ghost, selected: false);
      canvas.restore();
      _drawLengthLabel(
        canvas,
        (preview.from + preview.to) / 2,
        (preview.to - preview.from).distance,
      );
    }

    final m = measure;
    if (m != null) {
      final paint = Paint()
        ..color = _CanvasColors.accent
        ..strokeWidth = 1.5 / scale;
      canvas.drawLine(m.from, m.to, paint);
      for (final p in [m.from, m.to]) {
        canvas.drawCircle(p, 4 / scale, Paint()..color = _CanvasColors.accent);
      }
      _drawLengthLabel(
        canvas,
        (m.from + m.to) / 2,
        (m.to - m.from).distance,
        color: _CanvasColors.accent,
      );
    }

    final zone = zoneHandles;
    if (zone != null) {
      for (final corner in [
        zone.topLeft,
        zone.topRight,
        zone.bottomRight,
        zone.bottomLeft,
      ]) {
        canvas.drawCircle(corner, 7 / scale, Paint()..color = Colors.white);
        canvas.drawCircle(
          corner,
          7 / scale,
          Paint()
            ..color = _CanvasColors.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 / scale,
        );
      }
    }
  }

  void _drawLengthLabel(
    Canvas canvas,
    Offset at,
    double units, {
    Color color = _CanvasColors.ink,
  }) {
    final mpu = metersPerUnit;
    if (mpu == null || units < 1) return;
    final tp = TextPainter(
      text: TextSpan(
        text: formatMeters(units, mpu),
        style: TextStyle(
          color: color,
          fontSize: 12 / scale,
          fontWeight: FontWeight.w600,
          backgroundColor: _CanvasColors.background.withValues(alpha: 0.8),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at + Offset(-tp.width / 2, -tp.height - 6 / scale));
  }

  /// Barra de escala, abajo a la izquierda, con una longitud redonda.
  void _drawScaleBar(Canvas canvas, Size size) {
    final mpu = metersPerUnit!;
    const candidates = [0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0];
    var meters = candidates.last;
    for (final c in candidates) {
      if (c / mpu * scale >= 70) {
        meters = c;
        break;
      }
    }
    final width = meters / mpu * scale;
    final origin = Offset(16, size.height - 18);
    final paint = Paint()
      ..color = _CanvasColors.inkSecondary
      ..strokeWidth = 1.5;
    canvas.drawLine(origin, origin + Offset(width, 0), paint);
    canvas.drawLine(origin + const Offset(0, -5), origin, paint);
    canvas.drawLine(
      origin + Offset(width, -5),
      origin + Offset(width, 0),
      paint,
    );
    final label = meters < 1
        ? '${(meters * 100).round()} cm'
        : '${meters.round()} m';
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(color: _CanvasColors.inkSecondary, fontSize: 11),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, origin + const Offset(4, -18));
  }

  /// Pared, calle o relieve dibujados punto a punto.
  /// La luz de la planta. Cada fuente pinta su mancha exacta (su caída
  /// real, recortada por lo que la tapa y con su penumbra), y todas se
  /// mezclan en una capa sin pisarse: donde ya hay mucha luz, otra fuente
  /// añade poco. El brillo se mide contra lo más iluminado de la planta, y
  /// bajo techo contra lo más iluminado de dentro.
  ///
  /// En borrador ([draft]) se graba con menos detalle y se pinta tal cual,
  /// con un solo desenfoque para toda la capa.
  void _drawLightLayer(
    Canvas canvas,
    LightScene scene,
    Rect view,
    Set<PlanElement> dimmed,
    int lightKey, {
    bool draft = false,
  }) {
    final cache = lightMap!;
    // «Ver todo»: el brillo se mide contra lo más iluminado de la planta.
    // Solo hacen falta esos dos números; la rejilla es pequeña.
    final keys = _exposedKeyLux != null
        ? null
        : cache.resolve(scene, lightKey, _lightRect(scene), draft: draft);
    final layerKey = Object.hash(
      lightKey,
      dimmed.length,
      inheritedOpacity,
      _exposedKeyLux,
      keys?.keyLux,
      keys?.indoorKeyLux,
    );
    if (draft) {
      final picture = cache.draftPicture(layerKey, () {
        final recorder = ui.PictureRecorder();
        _paintLight(Canvas(recorder), scene, dimmed, keys, draft: true);
        return recorder.endRecording();
      });
      final blur = draftBlurM / scene.metersPerUnit;
      // Algo más que la vista: el desenfoque no oscurece sus bordes.
      canvas.saveLayer(
        view.inflate(blur * 3),
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: blur,
            sigmaY: blur,
            tileMode: TileMode.decal,
          ),
      );
      canvas.drawPicture(picture);
      canvas.restore();
      return;
    }
    final layer = cache.layer(
      layerKey,
      unitsPerPixel: _layerGrain(scene.metersPerUnit),
      metersPerUnit: scene.metersPerUnit,
      record: () {
        final recorder = ui.PictureRecorder();
        final painted = _paintLight(Canvas(recorder), scene, dimmed, keys);
        return PlanLightRecording(
          picture: recorder.endRecording(),
          bounds: painted.bounds,
          focus: _planBounds().inflate(8 / scene.metersPerUnit),
          open: painted.open,
        );
      },
    );
    layer.paint(canvas, view);
  }

  /// Brillo por debajo del cual una fuente no necesita capa propia: entre
  /// luces tan bajas, sumar y mezclar «sin pisarse» dan casi lo mismo.
  static const double weakPeak = 0.25;

  /// Los haces de todas las fuentes, medidos contra [keyLux].
  ///
  /// Los aparatos y lo que no es pared, cada uno en su capa con su
  /// desenfoque. Los rebotes de pared y las fuentes débiles van en una capa
  /// común por cada desenfoque (todos los paños de un tamaño comparten el
  /// mismo): cada rebote fuerte se mezcla en ella sin pisarse, en su capa
  /// sin desenfoque, y los débiles se suman. Así se desenfoca una vez por
  /// grupo y no una por paño. Devuelve hasta dónde llegan.
  Rect? _drawBeams(
    Canvas canvas,
    LightScene scene,
    Set<PlanElement> dimmed, {
    required double keyLux,
    bool exposed = false,
    bool draft = false,
  }) {
    Rect? bounds;
    void take(Rect? box) {
      if (box != null) bounds = bounds?.expandToInclude(box) ?? box;
    }

    final weak = <double, List<SceneLight>>{};
    for (final light in scene.lights) {
      final atOneMetre = light.source.illuminance(
        math.max(1.0, light.source.sizeM),
      );
      final peak = exposed
          ? PlanLightMap.exposedBrightness(atOneMetre, keyLux)
          : PlanLightMap.brightnessFor(atOneMetre, keyLux);
      // Lo que ni de cerca llega a verse no se pinta.
      if (peak < 0.03) continue;
      if (peak < weakPeak || _isWallBounce(light)) {
        (weak[_beamBlurM(light.source.sizeM)] ??= []).add(light);
        continue;
      }
      take(
        _cachedBeam(
          canvas,
          scene,
          light,
          strength: _strengthOf(light, dimmed),
          keyLux: keyLux,
          exposed: exposed,
          draft: draft,
        ),
      );
    }
    for (final MapEntry(key: blurM, value: lights) in weak.entries) {
      final recorder = ui.PictureRecorder();
      final group = Canvas(recorder);
      Rect? extent;
      for (final light in lights) {
        final box = _cachedBeam(
          group,
          scene,
          light,
          strength: _strengthOf(light, dimmed),
          keyLux: keyLux,
          exposed: exposed,
          draft: draft,
          grouped: true,
          screened: !_isWeak(light, keyLux, exposed),
        );
        if (box != null) extent = extent?.expandToInclude(box) ?? box;
      }
      final picture = recorder.endRecording();
      if (extent != null) {
        final blur = blurM / scene.metersPerUnit;
        canvas.saveLayer(
          extent,
          Paint()
            ..blendMode = BlendMode.screen
            ..imageFilter = draft
                ? null
                : ui.ImageFilter.blur(
                    sigmaX: blur,
                    sigmaY: blur,
                    tileMode: TileMode.decal,
                  ),
        );
        canvas.drawPicture(picture);
        canvas.restore();
        take(extent);
      }
      picture.dispose();
    }
    return bounds;
  }

  static bool _isWallBounce(SceneLight light) =>
      light.isSecondary && light.surface?.element?.type == ElementType.wall;

  static bool _isWeak(SceneLight light, double keyLux, bool exposed) {
    final atOneMetre = light.source.illuminance(
      math.max(1.0, light.source.sizeM),
    );
    return (exposed
            ? PlanLightMap.exposedBrightness(atOneMetre, keyLux)
            : PlanLightMap.brightnessFor(atOneMetre, keyLux)) <
        weakPeak;
  }

  double _strengthOf(SceneLight light, Set<PlanElement> dimmed) =>
      dimmed.contains(light.fixture?.element) ? inheritedOpacity : 1;

  /// Desenfoque del haz de una fuente de [sizeM] metros, en metros: funde
  /// los pasos entre muestras y quita el filo geométrico del borde. Va en
  /// pasos de 5 cm, para que las fuentes débiles parecidas compartan capa.
  static double _beamBlurM(double sizeM) =>
      ((0.05 + sizeM * 0.12) / 0.05).round() * 0.05;

  /// [_drawBeam] grabado aparte y guardado (ver
  /// [PlanLightMapCache.beam]): si la fuente no ha cambiado, no se vuelve a
  /// grabar.
  Rect? _cachedBeam(
    Canvas canvas,
    LightScene scene,
    SceneLight light, {
    double strength = 1,
    double? keyLux,
    bool exposed = false,
    bool draft = false,
    bool grouped = false,
    bool screened = false,
  }) {
    final source = light.source;
    final key = Object.hash(
      Object.hash(
        light.position,
        light.aim,
        light.z,
        light.overheadM,
        light.tiltDeg,
        light.frontOnly,
        light.surface == null ? -1 : scene.blockers.indexOf(light.surface!),
        light.isSecondary,
        light.surface?.element?.type,
      ),
      Object.hash(
        source.candela,
        source.beamDeg,
        source.sizeM,
        source.cct,
        source.rgb,
        source.lambertian,
        source.tubeM,
        source.tubeM != null && light.tubeLies,
      ),
      scene.obstacleKey,
      scene.metersPerUnit,
      strength,
      keyLux,
      exposed,
      Object.hash(draft, grouped, screened),
    );
    final beam = lightMap!.beam(key, () {
      final recorder = ui.PictureRecorder();
      final bounds = _drawBeam(
        Canvas(recorder),
        scene,
        light,
        strength: strength,
        keyLux: keyLux,
        exposed: exposed,
        draft: draft,
        grouped: grouped,
        screened: screened,
      );
      return (picture: recorder.endRecording(), bounds: bounds);
    });
    if (beam.bounds != null) canvas.drawPicture(beam.picture);
    return beam.bounds;
  }

  /// Desenfoque de toda la capa en borrador, en metros: el de un aparato
  /// mediano, en lugar del de cada fuente.
  static const double draftBlurM = 0.1;

  /// Grano de la imagen de la luz, en unidades del lienzo por píxel: de 2
  /// a 4 cm, según el zoom. Solo cambia al cruzar un umbral.
  double _layerGrain(double mpu) {
    final cm = mpu * 100 / scale;
    final grain = cm <= 2
        ? 2
        : cm <= 3
        ? 3
        : 4;
    return grain / 100 / mpu;
  }

  /// Graba la luz de la planta: a la exposición de la cámara o, con [map],
  /// contra lo más iluminado de la planta («Ver todo»).
  ///
  /// Devuelve hasta dónde llega lo pintado y, si es de día, el color del
  /// aire libre sin nada delante: lo que hay más allá.
  ({Rect bounds, Color? open}) _paintLight(
    Canvas canvas,
    LightScene scene,
    Set<PlanElement> dimmed,
    PlanLightMap? map, {
    bool draft = false,
  }) {
    final env = ambient;
    // Se dibuja para toda la planta, no solo para lo que se ve ahora.
    const view = Rect.fromLTRB(-2e5, -2e5, 2e5, 2e5);
    var bounds = _planBounds().inflate(1 / scene.metersPerUnit);
    void take(Rect? box) {
      if (box != null) bounds = bounds.expandToInclude(box);
    }

    // Al aire libre y sin nada delante, de día: el sol o, sin él, el cielo.
    Color? openFor(double against, bool exposed) => env == null || !env.day
        ? null
        : env.hasSun
        ? PlanLightMap.colorFor(
            env.condition.sunLux,
            env.condition.sunCct,
            against,
            exposed: exposed,
          )
        : env.hasSky
        ? PlanLightMap.colorFor(
            env.skyLux * 0.8,
            env.skyCct,
            against,
            exposed: exposed,
          )
        : null;

    // A la exposición de la cámara: una sola referencia para todo, dentro
    // y fuera. Una práctica y un 5K, o una sala y la calle, conservan los
    // stops que los separan.
    final exposed = _exposedKeyLux;
    if (exposed != null) {
      take(
        _drawBeams(
          canvas,
          scene,
          dimmed,
          keyLux: exposed,
          exposed: true,
          draft: draft,
        ),
      );
      if (env != null && env.day) {
        take(
          PlanSunPainter.paintKeyed(
            canvas,
            scene,
            env,
            view,
            key: exposed,
            indoorKey: exposed,
            exposed: true,
          ),
        );
      }
      return (bounds: bounds, open: openFor(exposed, true));
    }

    final key = map!.keyLux;
    final indoorKey = map.indoorKeyLux;

    void beams(double against) =>
        take(_drawBeams(canvas, scene, dimmed, keyLux: against, draft: draft));

    final roofed = [
      for (final room in scene.rooms)
        if (room.roofed) room,
    ];
    if (roofed.isEmpty || indoorKey > key * 0.85) {
      beams(key);
    } else {
      // Fuera, contra lo más iluminado de la planta; bajo techo, contra lo
      // más iluminado de dentro.
      canvas.save();
      canvas.clipPath(PlanSunPainter.outdoors(scene, view));
      beams(key);
      canvas.restore();
      final inside = Path();
      for (final room in roofed) {
        inside.addPath(room.room.path, Offset.zero);
      }
      canvas.save();
      canvas.clipPath(inside);
      beams(indoorKey);
      canvas.restore();
    }
    // El sol y el cielo, al final y quedándose con lo más claro: donde da
    // el sol, el rebote de una pared ya no añade nada que se vea; a la
    // sombra, sí.
    if (env != null && env.day) {
      take(
        PlanSunPainter.paintKeyed(
          canvas,
          scene,
          env,
          view,
          key: key,
          indoorKey: indoorKey,
        ),
      );
    }
    return (bounds: bounds, open: openFor(key, false));
  }

  /// Lo que ocupa la planta: la posición de cada elemento y el final de
  /// cada tramo.
  Rect _planBounds() {
    Rect? bounds;
    void take(Offset p) {
      final at = Rect.fromCircle(center: p, radius: 1);
      bounds = bounds?.expandToInclude(at) ?? at;
    }

    for (final el in _lit) {
      take(el.position);
      if (PlanSegment.isSegment(el)) take(PlanSegment.end(el));
    }
    return bounds ?? Rect.zero;
  }

  /// Zona que cubre el mapa de luz: lo que hay en la planta, con margen
  /// para que se vea hasta dónde llega cada luz.
  Rect _lightRect(LightScene scene) {
    final mpu = scene.metersPerUnit;
    final box = _planBounds().inflate(7 / mpu);
    // Hasta 90 m de lado: más allá el grano sería demasiado grueso.
    final limit = 90 / mpu;
    return Rect.fromCenter(
      center: box.center,
      width: math.min(box.width, limit),
      height: math.min(box.height, limit),
    );
  }

  /// Calle, talud o colina: el suelo.
  void _drawTerrain(Canvas canvas, PlanElement el) {
    if (PlanSegment.isSegment(el)) {
      _drawSegment(canvas, el, selected: false);
      return;
    }
    PlanTerrainPainter.hill(
      canvas,
      el,
      metersPerUnit: metersPerUnit ?? defaultMetersPerUnit,
      scale: scale,
      towardSun: (ambient?.hasSun ?? false) ? ambient!.towardSun : null,
    );
  }

  /// La calle a su ancho real (CA.6): calzada, aceras, bordillo y
  /// fachadas.
  void _drawStreet(Canvas canvas, PlanElement el, Path axis) {
    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    final profile = StreetProfile.of(el);
    Path poly(List<Offset> pts) => Path()..addPolygon(pts, true);
    for (final band in profile.bands(el, mpu)) {
      canvas.drawPath(
        poly(band.outline),
        Paint()
          ..color = band.kind == 'road'
              ? const Color(0xFF3A3A44)
              : (profile.singleLevel
                    ? const Color(0xFF5E5A54)
                    : const Color(0xFF8A847A)),
      );
    }
    final edge = Paint()
      ..color = profile.singleLevel
          ? const Color(0x66FFFFFF)
          : const Color(0xFFE8E4DC)
      ..style = PaintingStyle.stroke
      ..strokeWidth = profile.singleLevel ? 1 : 2.5;
    for (final side in const [1.0, -1.0]) {
      final walk = side > 0 ? profile.walkLeftM : profile.walkRightM;
      if (walk <= 0) continue;
      final line = StreetProfile.offsetLine(el, side * profile.roadM / 2, mpu);
      canvas.drawPath(Path()..addPolygon(line, false), edge);
    }
    // Eje discontinuo en las calles de dos carriles.
    if (!profile.singleLevel && profile.roadM >= 5) {
      _drawDashedPath(
        canvas,
        axis,
        Paint()
          ..color = _CanvasColors.inkTertiary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    for (final f in profile.facades(el, mpu)) {
      canvas.drawPath(
        Path()..addPolygon(f.line, false),
        Paint()
          ..color = _CanvasColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = StreetProfile.facadeThicknessM / mpu
          ..strokeCap = StrokeCap.square,
      );
    }
  }

  /// Contornos de las paredes con sus esquinas unidas (AM.4). Se hacen una
  /// vez por repintado.
  Map<PlanElement, WallOutline>? _wallOutlines;

  Map<PlanElement, WallOutline> get wallOutlines => _wallOutlines ??=
      WallJoints.of(elements, metersPerUnit ?? defaultMetersPerUnit);

  /// La pared a su grosor real, con las esquinas a inglete; si es muy fina
  /// para verse, una raya.
  void _drawWallBody(Canvas canvas, PlanElement el, Path axis) {
    final outline = wallOutlines[el];
    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    final thick = PlanSegment.thicknessM(el) / mpu;
    if (outline == null || thick * scale < 2.5) {
      canvas.drawPath(
        axis,
        Paint()
          ..color = _CanvasColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(thick, 2.5 / scale)
          ..strokeCap = StrokeCap.round,
      );
      return;
    }
    final body = outline.path;
    canvas
      ..drawPath(body, Paint()..color = _CanvasColors.ink)
      // Un filo del mismo color tapa la costura del inglete.
      ..drawPath(
        body,
        Paint()
          ..color = _CanvasColors.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8 / scale,
      );
    // Cada cara con su material, si tiene uno distinto en cada lado.
    final faces = WallFaces.colors(el);
    if (faces == null) return;
    final w = math.max(1.2 / scale, thick * 0.18);
    for (final (line, other, color) in [
      (outline.left, outline.right, faces.$1),
      (outline.right, outline.left, faces.$2),
    ]) {
      // La raya va por dentro de la pared, pegada a su cara.
      final inset = [
        for (var k = 0; k < line.length; k++)
          line[k] +
              (other[k] - line[k]) /
                  math.max((other[k] - line[k]).distance, 1e-6) *
                  (w / 2),
      ];
      canvas.drawPath(
        Path()..addPolygon(inset, false),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = w,
      );
    }
  }

  void _drawSegment(
    Canvas canvas,
    PlanElement el, {
    required bool selected,
    bool body = true,
  }) {
    final path = PlanSegment.path(el);
    if (body) {
      switch (PlanSegment.kind(el)) {
        case PlanSegment.kindStreet:
          _drawStreet(canvas, el, path);
        case PlanSegment.kindRelief:
          PlanTerrainPainter.slope(canvas, el, scale: scale);
        default:
          _drawWallBody(canvas, el, path);
      }
    }

    if (!selected) return;
    canvas.drawPath(
      path,
      Paint()
        ..color = _CanvasColors.accent.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 / scale,
    );
    void handle(Offset at, {bool hollow = false}) {
      canvas.drawCircle(
        at,
        6 / scale,
        Paint()
          ..color = hollow ? _CanvasColors.background : _CanvasColors.accent,
      );
      canvas.drawCircle(
        at,
        6 / scale,
        Paint()
          ..color = hollow ? _CanvasColors.accent : Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / scale,
      );
    }

    handle(PlanSegment.start(el));
    handle(PlanSegment.end(el));
    handle(PlanSegment.midpoint(el), hollow: true);
    _drawLengthLabel(canvas, PlanSegment.midpoint(el), PlanSegment.length(el));
  }

  /// Truss, motor, torre, pilar, nave o tela, y su selección: la tela con
  /// las asas de un tramo, el truss con las de sus extremos.
  void _drawRig(
    Canvas canvas,
    PlanElement el, {
    required bool selected,
    required bool ringed,
  }) {
    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    RigPainter.paint(
      canvas,
      el,
      mpu,
      color: _CanvasColors.ink,
      selected: selected || ringed,
      asFloor:
          activeLevelM != null &&
          PlanLevels.isLevelSlab(el) &&
          (PlanLevels.slabFloorM(el) - activeLevelM!).abs() <=
              PlanLevels.tolerance,
    );
    if (!selected && !ringed) return;
    if (PlanDrape.isDrape(el)) {
      if (selected) _drawSegment(canvas, el, selected: true, body: false);
      return;
    }
    if (PlanTruss.isTruss(el)) {
      if (!selected) return;
      for (final at in [PlanTruss.start(el), PlanTruss.end(el)]) {
        canvas
          ..drawCircle(at, 6 / scale, Paint()..color = _CanvasColors.accent)
          ..drawCircle(
            at,
            6 / scale,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5 / scale,
          );
      }
      _drawLengthLabel(
        canvas,
        PlanTruss.pointAt(el, 0.5),
        PlanTruss.length(el),
      );
      return;
    }
    // Un forjado o un volumen se marca con su contorno.
    if (ArchSolid.isSolid(el) ||
        ArchStair.isStair(el) ||
        ArchSweep.isSweep(el) ||
        ArchTerrain.isTerrain(el) ||
        RigTypeCodec.of(el) == RigType.section) {
      return;
    }
    canvas.drawCircle(
      el.position,
      24,
      Paint()
        ..color = _CanvasColors.accent.withValues(alpha: selected ? 0.9 : 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 / scale,
    );
  }

  void _drawCanvasBackground(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = _CanvasColors.background,
    );
    final image = documentBackdrop;
    if (image == null) return;
    // La imagen llena el lienzo y se oscurece para que la planta se lea.
    final source = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, source, size);
    canvas.drawImageRect(
      image,
      Alignment.center.inscribe(fitted.source, Offset.zero & source),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = _CanvasColors.background.withValues(alpha: _backdropVeil),
    );
  }

  static const _backdropVeil = 0.55;

  void _drawPlanImage(Canvas canvas, PlanImageDraw draw) {
    final rect = draw.rect;
    canvas.save();
    if (draw.rotation != 0) {
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.rotate(draw.rotation);
      canvas.translate(-rect.center.dx, -rect.center.dy);
    }
    final image = draw.image;
    if (image == null) {
      // Aún cargando (o sin archivo en este equipo): su hueco.
      canvas.drawRect(rect, Paint()..color = const Color(0x33FFFFFF));
    } else {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Colors.white.withValues(alpha: draw.opacity.clamp(0, 1)),
      );
    }
    if (draw.hasComments) {
      final at = rect.topRight + Offset(-10 / scale, 10 / scale);
      canvas.drawCircle(
        at,
        7 / scale,
        Paint()..color = const Color(0xFFFAC775),
      );
    }
    canvas.restore();
  }

  /// Línea discontinua de la imagen a la cámara del plano que la enseña.
  void _drawImageLink(Canvas canvas, PlanImageDraw draw) {
    final from = draw.linkTo!;
    final rect = draw.rect;
    // Al borde de la imagen más cercano a la cámara.
    final to = Offset(
      from.dx.clamp(rect.left, rect.right),
      from.dy.clamp(rect.top, rect.bottom),
    );
    final paint = Paint()
      ..color = const Color(0xFFEF9F27)
      ..strokeWidth = 1.5 / scale;
    final length = (to - from).distance;
    if (length <= 0) return;
    final dir = (to - from) / length;
    final dash = 8 / scale;
    for (var d = 0.0; d < length; d += dash * 1.8) {
      canvas.drawLine(
        from + dir * d,
        from + dir * math.min(d + dash, length),
        paint,
      );
    }
  }

  /// Marco de la imagen elegida, con sus asas en las esquinas.
  void _drawImageSelection(Canvas canvas, PlanImageDraw draw) {
    final rect = draw.rect;
    canvas.save();
    if (draw.rotation != 0) {
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.rotate(draw.rotation);
      canvas.translate(-rect.center.dx, -rect.center.dy);
    }
    final line = Paint()
      ..color = const Color(0xFF378ADD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 / scale;
    canvas.drawRect(rect, line);
    final fill = Paint()..color = Colors.white;
    for (final corner in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ]) {
      canvas.drawCircle(corner, 6 / scale, fill);
      canvas.drawCircle(corner, 6 / scale, line);
    }
    canvas.restore();
  }

  void _drawBackgroundImage(Canvas canvas) {
    final image = backgroundImage;
    final rect = backgroundRect;
    if (image == null || rect == null) return;

    final paint = Paint()
      ..color = Colors.white.withValues(alpha: backgroundOpacity);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      rect,
      paint,
    );
  }

  /// Rejilla que cubre siempre la parte visible, se desplace lo que se
  /// desplace el lienzo.
  void _drawGrid(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _CanvasColors.grid
      ..strokeWidth = 0.5 / scale;
    const step = 40.0;
    final left = -offset.dx / scale;
    final top = -offset.dy / scale;
    final right = left + size.width / scale;
    final bottom = top + size.height / scale;

    for (var x = (left / step).floor() * step; x <= right; x += step) {
      canvas.drawLine(Offset(x, top), Offset(x, bottom), paint);
    }
    for (var y = (top / step).floor() * step; y <= bottom; y += step) {
      canvas.drawLine(Offset(left, y), Offset(right, y), paint);
    }
  }

  void _drawZone(Canvas canvas, PlanZone zone) {
    final fill = Paint()
      ..color = zone.color.withValues(alpha: zone.active ? 0.10 : 0.05);
    canvas.drawRect(zone.rect, fill);
    final stroke = Paint()
      ..color = zone.color.withValues(alpha: zone.active ? 1 : 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (zone.active ? 2.5 : 1.5) / scale;
    _drawDashedPath(canvas, Path()..addRect(zone.rect), stroke);

    final tp = TextPainter(
      text: TextSpan(
        text: zone.label,
        style: TextStyle(
          color: zone.color,
          fontSize: 13 / scale,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, zone.rect.topLeft + Offset(6 / scale, 4 / scale));
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    const dashLength = 6.0;
    const gapLength = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dashLength + gapLength;
      }
    }
  }

  static const pathPointHitRadius = 14.0;

  /// Índice del punto de trayectoria bajo [canvasPos], o null.
  static int? pathPointAt(
    PlanElement camera,
    Offset canvasPos, {
    double scale = 1,
  }) {
    if (!PlanMarks.canMark(camera) || camera.pathPoints.isEmpty) {
      return null;
    }
    // La marca lleva la figura dibujada: se coge por todo su cuerpo.
    final r = math.max(pathPointHitRadius, 18.0) / math.min(1.0, scale);
    for (var i = camera.pathPoints.length - 1; i >= 0; i--) {
      if ((camera.pathPoints[i] - canvasPos).distance <= r) return i;
    }
    return null;
  }

  /// Las posiciones de un actor o de una cámara: la figura atenuada en
  /// cada marca, mirando hacia donde mira allí, con su número y el camino
  /// entre ellas. De una cámara se ve además qué encuadra desde cada sitio.
  void _drawCameraPath(
    Canvas canvas,
    PlanElement camera, {
    int? highlightPathIndex,
    bool showHandles = false,
  }) {
    if (camera.pathPoints.isEmpty) return;
    if (documentMarks) {
      _drawDocumentPath(canvas, camera);
      return;
    }

    final camColor = _pathColor(camera);
    final pathPaint = Paint()
      ..color = camColor.withValues(alpha: 0.65)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final allPoints = [camera.position, ...camera.pathPoints];
    final path = Path()..moveTo(allPoints[0].dx, allPoints[0].dy);
    for (final p in allPoints.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    _drawDashedPath(canvas, path, pathPaint);
    for (int i = 0; i < allPoints.length - 1; i++) {
      final a = allPoints[i];
      final b = allPoints[i + 1];
      final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
      final angle = math.atan2(b.dy - a.dy, b.dx - a.dx);
      _drawArrowHead(canvas, mid, angle, pathPaint);
    }

    const badge = Offset(20, -20);
    _drawPathWaypoint(
      canvas,
      camera.position + badge,
      label: '1',
      color: camColor,
      highlighted: false,
    );
    for (int i = 0; i < camera.pathPoints.length; i++) {
      final at = camera.pathPoints[i];
      final rotation = PlanMarks.rotationAt(camera, i);
      final picked = highlightPathIndex == i;
      // La figura en esa marca, atenuada salvo la que se está tocando.
      canvas.saveLayer(
        null,
        Paint()..color = Color.fromRGBO(255, 255, 255, picked ? 0.9 : 0.5),
      );
      if (camera.type == ElementType.light) {
        // Un foco en caliente: el aparato en esa marca, como queda en ella.
        _drawElement(canvas, PlanMarks.atPosition(camera, i + 1));
      } else {
        canvas.translate(at.dx, at.dy);
        canvas.rotate(rotation * math.pi / 180);
        if (camera.type == ElementType.camera) {
          _drawCamera(canvas, camera);
        } else {
          _drawActor(canvas, camera, rotation: rotation);
        }
      }
      canvas.restore();
      if (picked) {
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.rotate(rotation * math.pi / 180);
        canvas.drawCircle(
          Offset.zero,
          30,
          Paint()
            ..color = camColor.withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        if (showRotationHandle) {
          _drawRotationHandle(canvas, camColor, rotation);
        }
        canvas.restore();
      }
      _drawPathWaypoint(
        canvas,
        at + badge,
        label: '${i + 2}',
        color: camColor,
        highlighted: picked,
      );
    }
  }

  /// El recorrido en papel: el grosor y las flechas no encogen con la
  /// planta, y cada parada enseña la figura hacia donde mira.
  void _drawDocumentPath(Canvas canvas, PlanElement el) {
    final color = _pathColor(el);
    final point = 1 / scale;
    final stops = [el.position, ...el.pathPoints];
    // Los tramos, apartados de los de otro recorrido que vayan por encima.
    final spans =
        _document.spans[el] ??
        [
          for (var i = 0; i < stops.length - 1; i++)
            (a: stops[i], b: stops[i + 1]),
        ];
    final route = Path();
    for (final span in spans) {
      route
        ..moveTo(span.a.dx, span.a.dy)
        ..lineTo(span.b.dx, span.b.dy);
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Un filo oscuro la separa de las manchas de luz.
    canvas.drawPath(
      route,
      stroke
        ..color = _CanvasColors.background.withValues(alpha: 0.8)
        ..strokeWidth = 3.4 * point,
    );
    final isCamera = el.type == ElementType.camera;
    // El camino del actor importa menos que dónde se para: línea fina.
    stroke
      ..color = isCamera ? color : color.withValues(alpha: 0.6)
      ..strokeWidth = (isCamera ? 1.7 : 1.1) * point;
    {
      // A trazos, como en el editor.
      final dash = isCamera ? 5.0 : 3.5;
      final gap = isCamera ? 3.5 : 3.0;
      for (final s in spans) {
        final span = s.b - s.a;
        if (span.distance == 0) continue;
        final dir = span / span.distance;
        for (
          var along = 0.0;
          along < span.distance;
          along += (dash + gap) * point
        ) {
          canvas.drawLine(
            s.a + dir * along,
            s.a + dir * math.min(along + dash * point, span.distance),
            stroke,
          );
        }
      }
    }

    final head = Paint()
      ..color = isCamera ? color : color.withValues(alpha: 0.7);
    final arrow = isCamera ? 1.0 : 0.75;
    for (final s in spans) {
      final span = s.b - s.a;
      if (span.distance * scale < 14) continue;
      final dir = span / span.distance;
      final side = Offset(-dir.dy, dir.dx);
      // La punta, donde no tape una figura ni un número; si no hay sitio,
      // el tramo se queda sin ella.
      final along = _documentArrowSpot(s.a, span);
      if (along == null) continue;
      final tip = s.a + span * along + dir * 4.5 * point * arrow;
      final back = tip - dir * 8 * point * arrow;
      final wing = 3.8 * point * arrow;
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(back.dx + side.dx * wing, back.dy + side.dy * wing)
          ..lineTo(back.dx - side.dx * wing, back.dy - side.dy * wing)
          ..close(),
        head,
      );
    }
  }

  /// Un foco en caliente en papel: el aparato en cada marca y su rótulo,
  /// «2 · 50 % → 100 %».
  void _drawDocumentLightStops(Canvas canvas, PlanElement el) {
    final point = 1 / scale;
    final color = _pathColor(el);
    for (var i = 0; i < el.pathPoints.length; i++) {
      final at = el.pathPoints[i];
      canvas.saveLayer(null, Paint()..color = const Color(0xCCFFFFFF));
      _drawElement(canvas, PlanMarks.atPosition(el, i + 1));
      canvas.restore();
      final text = [
        '${i + 2}',
        ...PlanMarks.lightChangeLabels(el, i),
      ].join(' · ');
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color,
            fontSize: 8.5 * point,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final origin = at + Offset(-tp.width / 2, 14 * point);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (origin & tp.size).inflate(2 * point),
          Radius.circular(2 * point),
        ),
        Paint()..color = _CanvasColors.background.withValues(alpha: 0.85),
      );
      tp.paint(canvas, origin);
    }
  }

  /// En cada posición de [el], la figura mirando hacia donde mira allí.
  void _drawDocumentStopFigures(Canvas canvas, PlanElement el) {
    final isCamera = el.type == ElementType.camera;
    final grow = _documentFigureScale(el);
    for (final (i, at) in el.pathPoints.indexed) {
      final rotation = PlanMarks.rotationAt(el, i);
      canvas.saveLayer(
        null,
        Paint()..color = Color.fromRGBO(255, 255, 255, isCamera ? 0.92 : 0.8),
      );
      canvas.translate(at.dx, at.dy);
      canvas.rotate(rotation * math.pi / 180);
      canvas.scale(grow);
      if (isCamera) {
        _drawCameraBody(canvas, el, cameraColorForLetter(el.cameraLetter));
      } else {
        _drawActor(canvas, el, rotation: rotation);
      }
      canvas.restore();
    }
  }

  /// Planta de cámara y actores de un documento.
  bool get _documentStage => documentMarks && !documentLightOnly;

  /// Media apertura del encuadre de [el], en radianes, según su focal y
  /// su sensor.
  double _cameraHalfAngle(PlanElement el) {
    final fov =
        cameraFovDegrees(
          el.lens,
          sensorWidthMm: cameraFrameWidthMm(el.props),
        ) ??
        40;
    return fov.clamp(4, 170) * math.pi / 360;
  }

  /// Hacia dónde mira [el] en su posición [stop] (0 es la de partida).
  static double _rotationAtStop(PlanElement el, int stop) =>
      stop == 0 ? el.rotation : PlanMarks.rotationAt(el, stop - 1);

  Color _pathColor(PlanElement el) => switch (el.type) {
    ElementType.camera => cameraColorForLetter(el.cameraLetter),
    ElementType.light => LightBeam.of(el)?.color ?? const Color(0xFFFFB300),
    _ => el.actorColor,
  };

  static const _documentStopRadius = 4.4;

  /// Qué es una figura de documento: lo que no debe taparse nunca.
  bool _isFigure(PlanElement el) =>
      el.type == ElementType.camera || el.type == ElementType.actor;

  /// Hoja que se está pintando: los números se quedan dentro.
  Size _sheet = Size.zero;

  /// Lo que ocupa cada marca en la hoja (centro y radio) y los números de
  /// los recorridos ya colocados. Se calcula una vez: las flechas, los
  /// números y los rótulos se apartan de lo mismo.
  late final _DocumentLayout _document = _layoutDocument();

  _DocumentLayout _layoutDocument() {
    final figures = <(Offset, double)>[];
    final moving = <PlanElement>[];
    for (final el in [...inheritedElements, ...elements]) {
      if (PlanTerrainPainter.isTerrain(el)) continue;
      if (!_growsInDocument(el)) continue;
      final body = _documentBodyRadius(el);
      figures.add((offset + el.position * scale, body));
      if (!documentLightOnly &&
          PlanMarks.supports(el) &&
          el.pathPoints.isNotEmpty) {
        moving.add(el);
        // En cada posición va la figura: nada se pone encima.
        for (final p in el.pathPoints) {
          figures.add((offset + p * scale, body));
        }
      }
    }
    final bounds = documentDrawing ?? (Offset.zero & _sheet);
    // Los recorridos que van por el mismo sitio, en carriles: en la hoja,
    // para que la separación no dependa de la escala.
    final separated = separatePaths([
      for (final el in moving)
        [for (final p in [el.position, ...el.pathPoints]) offset + p * scale],
    ]);
    Offset back(Offset q) => (q - offset) / scale;
    return _DocumentLayout(
      figures,
      _layoutDocumentStops(moving, figures, bounds),
      {
        for (final (i, el) in moving.indexed)
          el: [
            for (final span in separated[i]) (a: back(span.a), b: back(span.b)),
          ],
      },
    );
  }

  /// Radio de la figura de [el] en la hoja: la cámara con su objetivo, el
  /// actor con sus hombros, la luz con su disco.
  double _documentBodyRadius(PlanElement el) =>
      (el.type == ElementType.camera ? 22.0 : _documentMarkRadius) *
      _documentFigureScale(el) *
      scale;

  /// Fracción del tramo [span] desde [from] donde va la punta de flecha, o
  /// nula si en todo el tramo tapa algo.
  double? _documentArrowSpot(Offset from, Offset span) {
    const clearance = 4.5;
    for (final f in const [0.5, 0.38, 0.62, 0.28, 0.72]) {
      final at = offset + (from + span * f) * scale;
      final free =
          _document.figures.every(
            (fig) => (fig.$1 - at).distance >= fig.$2 + clearance,
          ) &&
          _document.stops.every(
            (st) =>
                (st.center - at).distance >= _documentStopRadius + clearance,
          );
      if (free) return f;
    }
    return null;
  }

  /// Los números de orden de los recorridos, sin tapar ninguna figura ni
  /// otro número: cada uno en su parada si está libre y, si no, al lado,
  /// hacia donde no va el camino. El primero, fuera de su figura.
  static List<_DocumentStop> _layoutStopsAround(
    List<
      ({
        List<Offset> points,
        Color color,
        bool square,
        double body,
        List<double>? facings,
        int first,
      })
    >
    routes,
    List<(Offset, double)> figures,
    Rect bounds,
  ) {
    const r = _documentStopRadius;
    const apart = r * 2 + 0.8;
    final inside = bounds.deflate(r + 0.5);
    final stops = <_DocumentStop>[];
    double clearance(Offset c) {
      var worst = double.infinity;
      for (final (at, radius) in figures) {
        worst = math.min(worst, (at - c).distance - radius - r);
      }
      for (final s in stops) {
        worst = math.min(worst, (s.center - c).distance - apart);
      }
      return worst;
    }

    final directions = [
      for (var k = 0; k < 8; k++)
        Offset(math.cos(k * math.pi / 4), math.sin(k * math.pi / 4)),
    ];
    for (final route in routes) {
      final points = route.points;
      for (final (i, at) in points.indexed) {
        final ways = <Offset>[
          if (i > 0 && points[i - 1] != at) points[i - 1] - at,
          if (i < points.length - 1 && points[i + 1] != at) points[i + 1] - at,
        ].map((w) => w / w.distance).toList();
        // Tampoco hacia donde mira: ahí va el encuadre o la nariz.
        final facing = route.facings?[i];
        if (facing != null) {
          ways.add(Offset(math.sin(facing), -math.cos(facing)));
        }
        double along(Offset d) =>
            ways.fold(-1.0, (m, w) => math.max(m, d.dx * w.dx + d.dy * w.dy));
        final sorted = [...directions]
          ..sort((a, b) => along(a).compareTo(along(b)));
        // En cada parada hay una figura: el número va a su lado.
        final first = route.body + r + 1;
        final candidates = [
          for (final ring in [first, first + r * 1.3, first + r * 2.8])
            for (final d in sorted) at + d * ring,
        ];
        Offset? chosen;
        var best = double.negativeInfinity;
        for (final c in candidates) {
          if (!inside.contains(c)) continue;
          final room = clearance(c);
          if (room >= 0.6) {
            chosen = c;
            break;
          }
          if (room > best) {
            best = room;
            chosen = c;
          }
        }
        stops.add(
          _DocumentStop(
            chosen ?? at,
            i + route.first,
            route.color,
            square: route.square,
            anchor: at,
          ),
        );
      }
    }
    return stops;
  }

  List<_DocumentStop> _layoutDocumentStops(
    List<PlanElement> moving,
    List<(Offset, double)> figures,
    Rect bounds,
  ) => _layoutStopsAround(
    [
      for (final el in moving)
        (
          points: [
            for (final p in [el.position, ...el.pathPoints]) offset + p * scale,
          ],
          color: _pathColor(el),
          square: el.type == ElementType.camera,
          body: _documentBodyRadius(el),
          facings: [
            for (var i = 0; i <= el.pathPoints.length; i++)
              _rotationAtStop(el, i) * math.pi / 180,
          ],
          // En una viñeta de un tramo, sus números de verdad (2 → 3).
          first: 1 + ((el.props[PlanMarks.fromKey] as num?)?.toInt() ?? 0),
        ),
    ],
    figures,
    bounds,
  );

  /// Para los tests: coloca los números de [routes] como en un documento.
  @visibleForTesting
  static List<({Offset center, Offset anchor, int number})> debugLayoutStops(
    List<({List<Offset> points, double body})> routes,
    List<(Offset, double)> figures,
    Rect bounds,
  ) => [
    for (final s in _layoutStopsAround(
      [
        for (final r in routes)
          (
            points: r.points,
            color: const Color(0xFF000000),
            square: false,
            body: r.body,
            facings: null,
            first: 1,
          ),
      ],
      figures,
      bounds,
    ))
      (center: s.center, anchor: s.anchor, number: s.number),
  ];

  static const debugStopRadius = _documentStopRadius;

  /// El número de cada luz, encima de su aparato: blanco sobre negro para
  /// no confundirse con los números de los recorridos, que van en color.
  /// Hacia dónde apunta un foco, en la hoja; nulo si alumbra a todos lados,
  /// cuelga del techo o está apagado.
  (Offset, Color)? _aimOf(PlanElement el) {
    if (el.type != ElementType.light || _isGripBar(el)) return null;
    final beam = LightBeam.of(el);
    if (beam == null || beam.off) return null;
    if (beam.spread >= 300 || PlanLight.isOverhead(el)) return null;
    final a = el.rotation * math.pi / 180;
    return (Offset(math.sin(a), -math.cos(a)), beam.color);
  }

  /// Una flecha desde el aparato hacia donde apunta, del color de su luz y
  /// con filo oscuro para verse sobre el haz y sobre el suelo.
  static List<Offset> _drawLightAim(
    Canvas canvas,
    Offset light,
    double markRadius,
    Offset aim,
    Color color,
  ) {
    final body = math.max(markRadius, 5.0) * 1.05;
    final length = math.max(markRadius * 1.5, 11.0);
    final head = (length * 0.42).clamp(4.0, 7.0).toDouble();
    final from = light + aim * body;
    final tip = light + aim * (body + length);
    final side = Offset(-aim.dy, aim.dx);
    final base = tip - aim * head;
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo((base + side * head * 0.6).dx, (base + side * head * 0.6).dy)
      ..lineTo((base - side * head * 0.6).dx, (base - side * head * 0.6).dy)
      ..close();
    final edge = const Color(0xFF111114);
    canvas.drawLine(
      from,
      base,
      Paint()
        ..color = edge
        ..strokeWidth = 3.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      arrow,
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawLine(
      from,
      base,
      Paint()
        ..color = color
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(arrow, Paint()..color = color);
    return [Offset.lerp(from, tip, 0.5)!, tip];
  }

  void _drawDocumentLightNumbers(
    Canvas canvas,
    List<_DocumentLightMark> numbered,
    Rect bounds,
  ) {
    // Luces iguales pegadas (una tira de prácticas) llevan un solo número.
    final drawn = <(Offset, int)>[];
    final spots = <(Offset, double)>[];
    // Primero las flechas: los números se colocan sin taparlas.
    if (documentLightOnly) {
      for (final mark in numbered) {
        final aim = mark.aim;
        if (aim == null) continue;
        final points = _drawLightAim(
          canvas,
          mark.at,
          mark.radius,
          aim.$1,
          aim.$2,
        );
        for (final p in points) {
          spots.add((p, 3));
        }
      }
      // Ningún número encima de otro aparato.
      for (final mark in numbered) {
        spots.add((mark.at, math.max(mark.radius, 5.0) * 0.8));
      }
    }
    for (final mark in numbered) {
      final light = mark.at;
      final markRadius = mark.radius;
      final number = mark.number;
      final r = (markRadius * 0.8).clamp(4.6, 6.5).toDouble();
      if (drawn.any((d) => d.$2 == number && (d.$1 - light).distance < r * 3)) {
        continue;
      }
      drawn.add((light, number));
      // Dos números distintos que se tocan: el segundo se aparta lo justo,
      // con una rayita a su aparato.
      bool free(Offset c) =>
          bounds.deflate(r).contains(c) &&
          spots.every((sp) => (sp.$1 - c).distance >= sp.$2 + r + 1);
      final aim = documentLightOnly ? mark.aim?.$1 : null;
      var at = light;
      if (documentLightOnly) {
        // En la planta de luz el número va al lado del aparato, sin taparlo:
        // se ve el foco, cuál es y, si apunta, hacia dónde (el número va
        // detrás, lejos de la flecha).
        final ring = math.max(markRadius, 5.0) * 0.9 + r + 1.5;
        final start = aim == null ? -math.pi / 4 : math.atan2(-aim.dy, -aim.dx);
        final angles = [
          for (final k in [0, 1, -1, 2, -2, 3, -3]) start + k * math.pi / 6,
          if (aim == null)
            for (final k in [4, -4, 5, -5, 6]) start + k * math.pi / 6,
        ];
        at = light + Offset(math.cos(start), math.sin(start)) * ring;
        search:
        for (final scale in [1.0, 1.4, 1.9]) {
          for (final t in angles) {
            final c = light + Offset(math.cos(t), math.sin(t)) * ring * scale;
            if (free(c)) {
              at = c;
              break search;
            }
          }
        }
      } else if (!free(at)) {
        search:
        for (final ring in [r * 2.2, r * 3.4, r * 4.6]) {
          for (var k = 0; k < 8; k++) {
            final c =
                light +
                Offset(math.cos(k * math.pi / 4), math.sin(k * math.pi / 4)) *
                    ring;
            if (free(c)) {
              at = c;
              break search;
            }
          }
        }
      }
      spots.add((at, r + 0.7));
      if (at != light && !documentLightOnly) {
        canvas.drawLine(
          light,
          at,
          Paint()
            ..color = Colors.white
            ..strokeWidth = 0.8,
        );
      }
      canvas.drawCircle(at, r + 0.7, Paint()..color = Colors.white);
      canvas.drawCircle(at, r, Paint()..color = const Color(0xFF111114));
      final text = TextPainter(
        text: TextSpan(
          text: '$number',
          style: TextStyle(
            color: Colors.white,
            fontSize: number > 9 ? r * 1.05 : r * 1.3,
            fontWeight: FontWeight.w800,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }

  /// Encima de todas las figuras. Las cámaras, con número cuadrado.
  void _drawDocumentStops(Canvas canvas, List<_DocumentStop> stops) {
    const r = _documentStopRadius;
    for (final stop in stops) {
      if ((stop.center - stop.anchor).distance > r * 1.2) {
        canvas.drawCircle(stop.anchor, 1.4, Paint()..color = stop.color);
        canvas.drawLine(
          stop.anchor,
          stop.center,
          Paint()
            ..color = stop.color
            ..strokeWidth = 0.8,
        );
      }
    }
    for (final stop in stops) {
      final rim = Paint()..color = _CanvasColors.background;
      final fill = Paint()..color = stop.color;
      if (stop.square) {
        canvas.drawRect(
          Rect.fromCircle(center: stop.center, radius: r * 0.86 + 0.6),
          rim,
        );
        canvas.drawRect(
          Rect.fromCircle(center: stop.center, radius: r * 0.86),
          fill,
        );
      } else {
        canvas.drawCircle(stop.center, r + 0.6, rim);
        canvas.drawCircle(stop.center, r, fill);
      }
      final number = TextPainter(
        text: TextSpan(
          text: '${stop.number}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 6,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      number.paint(
        canvas,
        stop.center - Offset(number.width / 2, number.height / 2),
      );
      number.dispose();
    }
  }

  void _drawPathWaypoint(
    Canvas canvas,
    Offset pt, {
    required String label,
    required Color color,
    required bool highlighted,
  }) {
    if (highlighted) {
      canvas.drawCircle(
        pt,
        12,
        Paint()
          ..color = _CanvasColors.accent.withValues(alpha: 0.35)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        pt,
        12,
        Paint()
          ..color = _CanvasColors.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    canvas.drawCircle(pt, 8, Paint()..color = color);
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pt.translate(-tp.width / 2, -tp.height / 2));
  }

  void _drawArrowHead(Canvas canvas, Offset tip, double angle, Paint paint) {
    const size = 7.0;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(
        tip.dx - size * math.cos(angle - 0.45),
        tip.dy - size * math.sin(angle - 0.45),
      )
      ..lineTo(
        tip.dx - size * math.cos(angle + 0.45),
        tip.dy - size * math.sin(angle + 0.45),
      )
      ..close();
    canvas.drawPath(path, paint..style = PaintingStyle.fill);
  }

  /// Cuánto crecen las marcas de un documento para verse a [_documentMarkSize]
  /// veces su tamaño, por mucho que se aleje la planta.
  double get _documentMarkScale => documentMarks
      ? (_documentMarkSize / scale)
            .clamp(_documentMarkMin, _documentMarkMax)
            .toDouble()
      : 1;

  /// Tamaño de las marcas: el mayor que deja separadas las que están más
  /// juntas, para que un rincón lleno de luces no sea una sola mancha.
  late final double _documentMarkSize = _fitDocumentMarkSize();

  double _fitDocumentMarkSize() {
    final points = [
      for (final el in _lit)
        if (_growsInDocument(el)) el.position * scale,
      // Cada posición de un recorrido lleva su figura: también cuenta.
      if (!documentLightOnly)
        for (final el in _lit)
          if (PlanMarks.supports(el))
            for (final p in el.pathPoints) p * scale,
    ];
    if (points.length < 2) return _documentMarkLargest;
    final nearest = [
      for (final a in points)
        points
            .where((b) => !identical(a, b))
            .map((b) => (a - b).distance)
            .reduce(math.min),
    ]..sort();
    final typical = nearest[nearest.length ~/ 4];
    return (typical / (_documentMarkRadius * 2) * 1.1)
        .clamp(_documentMarkSmallest, _documentMarkLargest)
        .toDouble();
  }

  /// Cámaras y personajes del plano son pocos y lo primero que se busca:
  /// van mayores que las luces. Los heredados (figuración) no.
  double _documentFigureScale(PlanElement el) =>
      _documentMarkScale *
      ((el.type == ElementType.camera || el.type == ElementType.actor) &&
              !_inheritedSet.contains(el)
          ? 1.35
          : 1);

  late final Set<PlanElement> _inheritedSet = {...inheritedElements};

  bool _growsInDocument(PlanElement el) =>
      el.type == ElementType.camera ||
      el.type == ElementType.actor ||
      (el.type == ElementType.light && !_isGripBar(el));

  /// Separación entre el dibujo y los rótulos de sus márgenes.
  static const _documentGutterGap = 4.0;

  static const _documentMarkLargest = 0.52;
  static const _documentMarkSmallest = 0.26;
  static const _documentMarkRadius = 18.0;
  static const _documentMarkMax = 3.0;

  /// Una planta de documento se acerca hasta llenar su hueco: las marcas
  /// guardan su tamaño en la hoja en vez de crecer con el decorado.
  static const _documentMarkMin = 0.15;

  /// Texto, color y si puede omitirse del rótulo de [el] en un documento.
  (String, Color, bool)? _documentLabelOf(PlanElement el) {
    switch (el.type) {
      case ElementType.camera:
        final tag = el.props['shotTag'] as String?;
        final detail = '${el.stabilization ?? ''} ${el.lens ?? ''}'.trim();
        return (
          [
            el.customName ?? tag ?? el.cameraLabel,
            if (detail.isNotEmpty) detail,
          ].join(' · '),
          cameraColorForLetter(el.cameraLetter),
          false,
        );
      case ElementType.light:
        final lines = _lightLabelLines(el);
        return lines.isEmpty
            ? null
            : (lines.join(' · '), _CanvasColors.ink, false);
      case ElementType.actor:
        return el.label?.isNotEmpty == true
            ? (el.displayLabel, _CanvasColors.ink, false)
            : null;
      case ElementType.prop:
      case ElementType.wall:
        if (PlanOpening.isOpening(el)) return null;
        if (el.label == null || el.label!.isEmpty) return null;
        final text = el.displayLabel;
        return text == 'Rectángulo' || text == 'Pared'
            ? null
            : (text, _CanvasColors.inkSecondary, true);
    }
  }

  /// Las luces de [all] numeradas para la leyenda de un documento: las que
  /// dicen lo mismo comparten número. Se numeran de arriba abajo y de
  /// izquierda a derecha, como se lee la planta.
  static List<PlanLightLegendEntry> documentLightLegend(List<PlanElement> all) {
    final byText = <String, List<PlanElement>>{};
    for (final el in all) {
      if (el.type != ElementType.light || _isGripBar(el)) continue;
      if (PlanTerrainPainter.isTerrain(el)) continue;
      final lines = _lightLabelLines(el);
      if (lines.isEmpty) continue;
      byText.putIfAbsent(lines.join(' · '), () => []).add(el);
    }
    Offset first(List<PlanElement> list) => list
        .map((e) => e.position)
        .reduce(
          (a, b) => (a.dy < b.dy || (a.dy == b.dy && a.dx < b.dx)) ? a : b,
        );
    final groups = byText.entries.toList()
      ..sort((a, b) {
        final pa = first(a.value);
        final pb = first(b.value);
        // Por franjas de altura, para que dos luces casi a la par se lean
        // de izquierda a derecha.
        final row = (pa.dy / 40).floor().compareTo((pb.dy / 40).floor());
        return row != 0 ? row : pa.dx.compareTo(pb.dx);
      });
    return [
      for (final (i, group) in groups.indexed)
        PlanLightLegendEntry(i + 1, group.key, group.value),
    ];
  }

  late final Map<PlanElement, int> _lightNumbers = {
    if (documentMarks && documentLightNumbers)
      for (final entry in documentLightLegend(_lit))
        for (final el in entry.elements) el: entry.number,
  };

  /// Los rótulos de un documento, colocados entre todos para que no se
  /// pisen entre ellos ni tapen las marcas.
  void _drawDocumentLabels(Canvas canvas, Size size) {
    final entries = <_DocumentLabelEntry>[];
    final layout = _document;
    final marks = <Rect>[
      for (final (at, radius) in layout.figures)
        Rect.fromCircle(center: at, radius: radius),
    ];
    final numbered = <_DocumentLightMark>[];
    for (final el in [...inheritedElements, ...elements]) {
      if (PlanTerrainPainter.isTerrain(el)) continue;
      final at = offset + el.position * scale;
      final grows = _growsInDocument(el);
      final radius = grows ? _documentBodyRadius(el) : 0.0;
      // En la planta de luz, cámaras y actores son solo referencia.
      if (documentLightOnly && _isFigure(el)) continue;
      final number = _lightNumbers[el];
      if (number != null && documentLightOnly) {
        // Cada foco, con su número y su nombre corto al margen, unido a él
        // por una línea en su color, como los actores en la de cámara. El
        // haz ya dice hacia dónde apunta; sin haz, una flecha (P.4).
        if (!_documentCones) {
          if (_aimOf(el) case (final aim, final color)) {
            for (final p in _drawLightAim(canvas, at, radius, aim, color)) {
              marks.add(Rect.fromCircle(center: p, radius: 3));
            }
          }
        }
        final tag = documentLightTag(number, _lightLabelLines(el).first);
        final same = entries.where((e) => e.text == tag).firstOrNull;
        if (same != null) {
          same.anchors.add(at);
        } else {
          entries.add(
            _DocumentLabelEntry(tag, _documentInkOf(el), false, [at], radius),
          );
        }
        continue;
      }
      if (number != null) {
        numbered.add(_DocumentLightMark(at, radius, number, _aimOf(el)));
        continue;
      }
      final found = _documentLabelOf(el);
      if (found == null) continue;
      final (text, color, optional) = found;
      // Aparatos iguales y cercanos comparten rótulo.
      _DocumentLabelEntry? same;
      if (el.type == ElementType.light) {
        for (final entry in entries) {
          if (entry.text == text &&
              entry.anchors.any((a) => (a - at).distance < 120)) {
            same = entry;
            break;
          }
        }
      }
      if (same != null) {
        same.anchors.add(at);
      } else {
        entries.add(_DocumentLabelEntry(text, color, optional, [at], radius));
      }
    }
    final stops = layout.stops;
    marks.addAll([
      for (final stop in stops)
        Rect.fromCircle(center: stop.center, radius: _documentStopRadius),
    ]);
    _drawDocumentLightNumbers(
      canvas,
      numbered,
      documentDrawing ?? Offset.zero & size,
    );
    _drawDocumentStops(canvas, stops);
    if (entries.isEmpty) return;

    const padding = EdgeInsets.symmetric(horizontal: 3, vertical: 1);
    final base = (size.width * 0.0155).clamp(6.5, 9.0).toDouble();
    final drawing = documentDrawing;
    // Con márgenes, el rótulo cabe en el suyo, partido en dos líneas.
    final labelWidth = drawing != null
        ? (math.min(drawing.left, size.width - drawing.right) -
                  _documentGutterGap -
                  4)
              .clamp(30.0, 140.0)
              .toDouble()
        : math.max(120.0, size.width * 0.36);
    final painters = <DocumentLabel, (TextPainter, _DocumentLabelEntry)>{};
    late List<PlacedDocumentLabel> placed;
    for (final shrink in const [1.0, 0.88, 0.76]) {
      for (final (painter, _) in painters.values) {
        painter.dispose();
      }
      painters.clear();
      final labels = <DocumentLabel>[];
      for (final entry in entries) {
        final copies = entry.anchors.length;
        final painter = TextPainter(
          text: TextSpan(
            text: copies > 1 ? '${entry.text} ×$copies' : entry.text,
            style: TextStyle(
              color: entry.color,
              fontSize: base * shrink * (entry.optional ? 0.85 : 1),

              fontWeight: entry.optional ? FontWeight.w400 : FontWeight.w600,
              height: 1.1,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 2,
          ellipsis: '…',
        )..layout(maxWidth: labelWidth);
        final label = DocumentLabel(
          anchors: entry.anchors,
          radius: entry.radius,
          size: Size(
            painter.width + padding.horizontal,
            painter.height + padding.vertical,
          ),
          optional: entry.optional,
        );
        labels.add(label);
        painters[label] = (painter, entry);
      }
      final result = layoutDocumentLabels(
        labels,
        size,
        marks: marks,
        drawing: drawing,
        gap: _documentGutterGap,
      );
      placed = result.placed;
      if (!result.overflow) break;
    }

    // Primero las líneas: ningún rótulo queda cruzado por una.
    for (final item in placed.where((p) => p.leader)) {
      final color = painters[item.label]!.$2.color;
      final line = Paint()
        ..color = color.withValues(alpha: 0.9)
        ..strokeWidth = 0.7;
      final edge = Paint()
        ..color = _CanvasColors.background.withValues(alpha: 0.7)
        ..strokeWidth = 1.9;
      final start = item.leaderStart;
      for (final anchor in item.label.anchors) {
        final span = start - anchor;
        if (span.distance <= item.label.radius) continue;
        final end = anchor + span / span.distance * item.label.radius;
        canvas.drawLine(start, end, edge);
        canvas.drawLine(start, end, line);
        canvas.drawCircle(end, 1.1, Paint()..color = color);
      }
    }
    for (final item in placed) {
      final (painter, entry) = painters[item.label]!;
      if (!entry.optional) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(item.rect, const Radius.circular(2)),
          Paint()..color = _CanvasColors.background.withValues(alpha: 0.85),
        );
      }
      painter.paint(canvas, item.rect.topLeft + padding.topLeft);
    }
    for (final (painter, _) in painters.values) {
      painter.dispose();
    }
  }

  /// Planta de luz de un documento con los haces contorneados (P.4).
  bool get _documentCones => documentMarks && documentLightOnly && showBeams;

  /// El color con que se dibuja un foco en un documento.
  Color _documentInkOf(PlanElement el) => switch (LightBeam.of(el)) {
    final beam? when !beam.off => documentLightInk(beam),
    _ => _CanvasColors.inkSecondary,
  };

  /// El haz de cada foco del documento, contorneado en su color: hasta los
  /// actores a los que alumbra o, si no alumbra a nadie, con tope.
  void _drawDocumentLightShapes(Canvas canvas, LightScene scene) {
    final targets = [
      for (final el in _lit)
        if (el.type == ElementType.actor) ...[el.position, ...el.pathPoints],
    ];
    for (final light in scene.lights) {
      final el = light.fixture?.element;
      if (el == null || _isGripBar(el)) continue;
      final shape = DocumentLightShape.of(
        light,
        metersPerUnit: scene.metersPerUnit,
        targets: targets,
      );
      if (shape == null) continue;
      paintDocumentLight(
        canvas,
        shape,
        _documentInkOf(el),
        stroke: 1.1 / scale,
      );
    }
  }

  /// Pintando un fantasma: no se vuelve a envolver.
  bool _ghosting = false;

  void _drawElement(
    Canvas canvas,
    PlanElement el, {
    bool selected = false,
    bool ringed = false,

    /// `false` = solo lo que va encima (selección, asas, rótulo): el
    /// cuerpo ya se pintó con el suelo.
    bool body = true,
  }) {
    // Un foco del set que este plano no usa: en fantasma, para volver a
    // usarlo con un toque (PL.2).
    // De otro nivel (AM.6), o un foco del set que este plano no usa: en
    // fantasma.
    final offLevel = _offLevel(el);
    if (!_ghosting && (offLevel || LightOverrides.isUnused(el))) {
      _ghosting = true;
      canvas.saveLayer(
        null,
        Paint()
          ..color = const Color(
            0xFFFFFFFF,
          ).withValues(alpha: offLevel ? 0.16 : 0.22),
      );
      try {
        _drawElement(canvas, el, selected: selected, ringed: ringed, body: body);
      } finally {
        canvas.restore();
        _ghosting = false;
      }
      return;
    }
    // Estructuras y telas: con su símbolo de rigging.
    if (PlanDrape.isDrape(el) || RigTypeCodec.of(el) != null) {
      _drawRig(canvas, el, selected: selected, ringed: ringed);
      return;
    }
    if (PlanSegment.isSegment(el)) {
      _drawSegment(canvas, el, selected: selected || ringed, body: body);
      return;
    }
    if (ringed && !selected) {
      canvas.drawCircle(
        el.position,
        30,
        Paint()
          ..color = _CanvasColors.accent.withValues(alpha: 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final grows = _growsInDocument(el);
    final marks = documentMarks ? _documentFigureScale(el) : 1.0;
    canvas.save();
    canvas.translate(el.position.dx, el.position.dy);
    canvas.rotate(el.rotation * math.pi / 180);
    if (grows && marks != 1) canvas.scale(marks);

    switch (el.type) {
      case ElementType.camera:
        _drawCamera(canvas, el);
      case ElementType.actor:
        _drawActor(canvas, el);
      case ElementType.light:
        _drawLight(canvas, el);
      case ElementType.prop:
        if (body && _assetTopOf(el) == null) _drawProp(canvas, el);
      case ElementType.wall:
        if (PlanOpening.isOpening(el)) {
          _drawOpening(canvas, el);
        } else {
          _drawArchitecture(canvas, el);
        }
    }

    if (selected) {
      final handleColor = el.type == ElementType.camera
          ? cameraColorForLetter(el.cameraLetter)
          : _CanvasColors.accent;
      canvas.drawCircle(
        Offset.zero,
        30,
        Paint()
          ..color = handleColor.withValues(alpha: 0.2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      // Con una de sus posiciones seleccionada, el asa es la de esa
      // posición.
      final onMark = selectedPathIndex != null && PlanMarks.canMark(el);
      if (showRotationHandle &&
          !onMark &&
          !isAttachedOpening(el, [...inheritedElements, ...elements])) {
        _drawRotationHandle(canvas, handleColor, el.rotation);
      }
    }

    canvas.restore();

    // Los rótulos no giran con el elemento: siempre se leen del derecho.
    canvas.save();
    canvas.translate(el.position.dx, el.position.dy);
    if (el.type != ElementType.wall && marks != 1) canvas.scale(marks);
    if (PlanCategory.hasUnrealAsset(el)) _drawUnrealBadge(canvas);
    // En un documento los rótulos se colocan al final, todos a la vez.
    if (!documentMarks) {
      switch (el.type) {
        case ElementType.camera:
          final camColor = cameraColorForLetter(el.cameraLetter);
          // Con varias cámaras de distintos planos en la misma planta, cada
          // una se rotula con su plano.
          final tag = el.props['shotTag'] as String?;
          final labelText =
              '${el.customName ?? tag ?? el.cameraLabel}\n'
                      '${el.stabilization ?? ''} ${el.lens ?? ''}'
                  .trim();
          if (labelText.isNotEmpty) {
            _drawLabelBelow(canvas, labelText, camColor, yOffset: 28);
          }
        case ElementType.light:
          _drawLightLabel(canvas, el);
        case ElementType.actor:
          // Con lecturas, el actor enseña el diafragma que le llega.
          final reading = showReadings ? _readingAt(el.position) : null;
          final name = el.label?.isNotEmpty == true ? el.displayLabel : null;
          // Con varias posiciones, el diafragma de cada una: se ve si el
          // actor cambia de exposición al moverse.
          final marks = showReadings && el.pathPoints.isNotEmpty
              ? [
                  for (final (i, at) in [el.position, ...el.pathPoints].indexed)
                    if (_readingAt(at) case final r?)
                      '${i + 1}: ${r.lux > 0.5 ? formatStop(r.stop) : 'sin luz'}',
                ].join(' · ')
              : null;
          final text = [
            ?name,
            if (marks != null && marks.isNotEmpty)
              marks
            else if (reading != null && reading.lux > 0.5)
              '${formatStop(reading.stop)} '
                  '(${formatStopDifference(reading.stopsOverTarget)})',
          ].join('\n');
          if (text.isNotEmpty) {
            _drawLabelBelow(
              canvas,
              text,
              _CanvasColors.inkSecondary,
              maxWidth: marks == null ? 110 : 220,
            );
          }
        case ElementType.prop:
          if (el.propType == PropType.meter) {
            final reading = _readingAt(el.position);
            _drawLabelBelow(
              canvas,
              reading == null
                  ? 'Fotómetro'
                  : reading.lux < 0.05
                  ? 'sin luz'
                  : '${reading.shortLabel}\n'
                        '${formatStopDifference(reading.stopsOverTarget)} stops',
              _CanvasColors.accent,
              yOffset: 16,
              maxWidth: 130,
            );
          } else if (el.label != null && el.label!.isNotEmpty) {
            _drawLabelBelow(
              canvas,
              el.displayLabel,
              _CanvasColors.inkSecondary,
            );
          }
        case ElementType.wall:
          // Puertas y ventanas se entienden solas: sin rótulo.
          if (PlanOpening.isOpening(el)) break;
          if (el.label != null && el.label!.isNotEmpty) {
            _drawLabelBelow(
              canvas,
              el.displayLabel,
              _CanvasColors.inkSecondary,
            );
          }
      }
    }

    canvas.restore();
  }

  void _drawLabelBelow(
    Canvas canvas,
    String text,
    Color color, {
    double yOffset = 22,
    double maxWidth = 90,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: maxWidth);
    tp.paint(canvas, Offset(-tp.width / 2, yOffset));
  }

  /// Dónde van ya los rótulos de luces en este fotograma (en coordenadas de
  /// la planta): uno que choca con otro no se pinta (UI.9).
  final List<Rect> _lightLabelBoxes = [];

  /// Cuántos rótulos de luces se pintaron en el último fotograma.
  @visibleForTesting
  int get debugLightLabels => _lightLabelBoxes.length;

  /// Pinta [text] debajo de la luz si no pisa otro rótulo de luz.
  void _drawLightLabelBelow(
    Canvas canvas,
    PlanElement el,
    String text, {
    required double maxWidth,
    bool force = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(color: _CanvasColors.inkSecondary, fontSize: 10),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: maxWidth);
    const yOffset = 20.0;
    // Fuera de un documento las figuras van a escala 1: el rótulo mide lo
    // que se pinta.
    final box = Rect.fromLTWH(
      el.position.dx - tp.width / 2,
      el.position.dy + yOffset,
      tp.width,
      tp.height,
    );
    if (!force && _lightLabelBoxes.any((b) => b.overlaps(box))) return;
    _lightLabelBoxes.add(box);
    tp.paint(canvas, Offset(-tp.width / 2, yOffset));
  }

  void _drawLightLabel(Canvas canvas, PlanElement el) {
    if (!lightLabels) return;
    final picked = identical(el, selectedElement);
    final base =
        el.customName ??
        (el.props['name'] as String?) ??
        el.lightType?.label ??
        el.label;
    if (base == null || base.isEmpty) return;
    final beam = LightBeam.of(el);
    final light = PlanLight.of(el);
    final filters = light == null
        ? ''
        : light.modifiers.map((m) => m.name).join(' + ');
    final unit = _units[el];
    if (gearLabels && unit != null && beam != null && light != null) {
      _drawLightLabelBelow(
        canvas,
        el,
        force: picked,
        [
          'U$unit · $base',
          '${formatWatts(light.watts)} · ${formatLumens(light.lumens)}',
          if (beam.off)
            'apagada'
          else
            '${light.colorLabel} · '
                '${beam.spread >= 359 ? 'omni' : '${beam.spread.round()}°'} · '
                '${beam.intensity.round()}%',
          if (filters.isNotEmpty) filters,
          if (PlanLight.isOverhead(el))
            'techo · ${PlanLight.heightOf(el).toStringAsFixed(1)} m',
        ].join('\n'),
        maxWidth: 130,
      );
      return;
    }
    // El nombre; el color, la intensidad y los filtros, al seleccionarla.
    final lines = _lightLabelLines(el);
    _drawLightLabelBelow(
      canvas,
      el,
      (picked ? lines : lines.take(1)).join('\n'),
      maxWidth: 110,
      force: picked,
    );
  }

  /// Nombre, filtros, color e intensidad de una luz; vacío si no tiene nombre.
  static List<String> _lightLabelLines(PlanElement el) {
    final base =
        el.customName ??
        (el.props['name'] as String?) ??
        el.lightType?.label ??
        el.label;
    if (base == null || base.isEmpty) return const [];
    final beam = LightBeam.of(el);
    final light = PlanLight.of(el);
    if (beam == null || light == null) return [base];
    if (beam.off) return [base, 'apagada'];
    final filters = light.modifiers.map((m) => m.name).join(' + ');
    return [
      base,
      if (filters.isNotEmpty) filters,
      '${light.colorLabel} · ${beam.intensity.round()}%',
      if (PlanLight.isOverhead(el))
        'techo · ${PlanLight.heightOf(el).toStringAsFixed(1)} m',
    ];
  }

  void _drawRotationHandle(Canvas canvas, Color color, double degrees) {
    final handleOffset = Offset(0, -rotationHandleDistance(scale));
    final radius = rotationHandleRadius(scale);
    canvas.drawLine(
      Offset.zero,
      handleOffset,
      Paint()
        ..color = color.withValues(alpha: 0.5)
        ..strokeWidth = 1.5 / math.min(1.0, scale),
    );
    canvas.drawCircle(handleOffset, radius, Paint()..color = color);
    canvas.drawCircle(
      handleOffset,
      radius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 / math.min(1.0, scale),
    );
    if (!rotating) return;
    // Los grados, del derecho aunque el elemento esté girado.
    canvas.save();
    canvas.translate(handleOffset.dx, handleOffset.dy - radius * 2.4);
    canvas.rotate(-degrees * math.pi / 180);
    final tp = TextPainter(
      text: TextSpan(
        text: '${(degrees % 360).round()}°',
        style: TextStyle(
          color: Colors.white,
          fontSize: 12 / math.min(1.0, scale),
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  void _drawCamera(Canvas canvas, PlanElement el) {
    final camColor = cameraColorForLetter(el.cameraLetter);
    // Cono de visión según la focal y el sensor.
    final half = _cameraHalfAngle(el);
    // En la planta de cámara de un documento, el encuadre de cada posición
    // bien marcado y sin pisar el de otra.
    // En un documento, sin cono: el objetivo dice hacia dónde encuadra,
    // como en el editor, y no tapa a nadie.
    if (documentMarks) {
      _drawCameraBody(canvas, el, camColor);
      return;
    }
    // Seleccionada, el encuadre entero; si no, solo un apunte corto y
    // tenue para no tapar la escena.
    final picked = selectedElement?.id == el.id;
    final reach = picked
        ? 260.0
        : documentMarks
        ? 44.0
        : 70.0;
    final left = Offset(-math.sin(half) * reach, -math.cos(half) * reach);
    final right = Offset(math.sin(half) * reach, -math.cos(half) * reach);
    final cone = Path()
      ..moveTo(0, 0)
      ..lineTo(left.dx, left.dy)
      ..arcToPoint(right, radius: Radius.circular(reach))
      ..close();
    canvas.drawPath(
      cone,
      Paint()
        ..shader = ui.Gradient.radial(Offset.zero, reach, [
          camColor.withValues(
            alpha: picked
                ? 0.16
                : documentMarks
                ? 0.07
                : 0.10,
          ),
          camColor.withValues(alpha: 0),
        ]),
    );
    final fovPaint = Paint()
      ..color = camColor.withValues(alpha: picked ? 0.45 : 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    _drawDashedPath(
      canvas,
      Path()
        ..moveTo(0, 0)
        ..lineTo(left.dx, left.dy),
      fovPaint,
    );
    _drawDashedPath(
      canvas,
      Path()
        ..moveTo(0, 0)
        ..lineTo(right.dx, right.dy),
      fovPaint,
    );

    _drawCameraBody(canvas, el, camColor);
  }

  /// La cámara vista desde arriba: el objetivo marca hacia dónde mira.
  void _drawCameraBody(Canvas canvas, PlanElement el, Color camColor) {
    final lens = Path()
      ..moveTo(-5, -8)
      ..lineTo(5, -8)
      ..lineTo(9, -19)
      ..lineTo(-9, -19)
      ..close();
    canvas.drawPath(lens, Paint()..color = camColor.withValues(alpha: 0.9));
    final housing = RRect.fromRectAndRadius(
      const Rect.fromLTRB(-13, -8, 13, 14),
      const Radius.circular(3),
    );
    canvas.drawRRect(housing, Paint()..color = _CanvasColors.body);
    canvas.drawRRect(
      housing,
      Paint()
        ..color = camColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final tp = TextPainter(
      text: TextSpan(
        text: el.cameraLetter,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(-tp.width / 2, 3 - tp.height / 2));
  }

  /// Una persona vista desde arriba: hombros, cabeza y nariz, que marca
  /// hacia dónde mira. Sentada, con las piernas por delante; tumbada, con
  /// el cuerpo estirado.
  void _drawActor(Canvas canvas, PlanElement el, {double? rotation}) {
    final colour = el.actorColor;
    final fill = Paint()..color = colour;
    final dark = Paint()..color = Color.lerp(colour, Colors.black, 0.35)!;
    final outline = Paint()
      ..color = _CanvasColors.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    void shape(Path path, Paint paint) {
      canvas.drawPath(path, paint);
      canvas.drawPath(path, outline);
    }

    Path rounded(Rect rect, double radius) =>
        Path()
          ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));

    switch (PlanMarks.pose(el)) {
      case PlanMarks.poseSit:
        // Los muslos, hacia delante.
        for (final x in const [-9.0, 2.0]) {
          shape(rounded(Rect.fromLTWH(x, -20, 7, 18), 3.5), dark);
        }
      case PlanMarks.poseLie:
        // El cuerpo y las piernas, hacia atrás.
        shape(rounded(const Rect.fromLTWH(-9, 2, 18, 30), 7), dark);
        for (final x in const [-8.0, 1.0]) {
          shape(rounded(Rect.fromLTWH(x, 30, 7, 26), 3.5), dark);
        }
      default:
        break;
    }
    // Hombros.
    shape(
      Path()..addOval(
        Rect.fromCenter(center: const Offset(0, 2), width: 34, height: 15),
      ),
      fill,
    );
    // Nariz: hacia dónde mira.
    shape(
      Path()
        ..moveTo(-3.5, -7)
        ..lineTo(0, -13)
        ..lineTo(3.5, -7)
        ..close(),
      fill,
    );
    // Cabeza.
    shape(
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 8.5)),
      Paint()..color = Color.lerp(colour, Colors.white, 0.25)!,
    );

    if (el.label != null && el.label!.isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(
          text: el.label![0].toUpperCase(),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      // La inicial no gira con la figura.
      canvas.save();
      canvas.rotate(-(rotation ?? el.rotation) * math.pi / 180);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }
  }

  /// Lux por debajo de los cuales el haz deja de dibujarse.
  static const double _beamFloorLux = 20;

  /// Haz de una fuente, calculado: llega hasta donde la luz baja de
  /// [_beamFloorLux], se apaga con el cuadrado de la distancia y se corta en
  /// lo que encuentra. Vale igual para un aparato que para lo que devuelve
  /// un rebote, una tela o una pared.
  ///
  /// La luz no sale de un punto: sale de una superficie. Por eso el haz se
  /// pinta varias veces, desde distintos puntos a lo ancho de la fuente, y
  /// las sombras salen con penumbra: nítidas con un fresnel desnudo, anchas
  /// y blandas con una tela de dos metros, y más abiertas cuanto más lejos
  /// del objeto que las hace.
  /// Devuelve hasta dónde llega lo pintado (con brillo medido), o `null`.
  Rect? _drawBeam(
    Canvas canvas,
    LightScene scene,
    SceneLight light, {
    double strength = 1,

    /// Lux que se pintan con todo el brillo. Con él, la mancha se mide
    /// contra la planta y se mezcla con las demás sin pisarse; sin él
    /// (miniaturas), se pinta con el brillo fijo de antes.
    double? keyLux,

    /// [keyLux] son los lux bien expuestos de la cámara: lo que sobra se
    /// quema hacia blanco y lo que falta se apaga.
    bool exposed = false,

    /// Borrador: una sola muestra, un cuarto de los rayos y sin desenfoque
    /// propio (lo pone la capa entera).
    bool draft = false,

    /// Va con otras en una capa común (ver [_drawBeams]), que pone el
    /// desenfoque. Con [screened] abre su capa, sin desenfoque, para
    /// mezclarse en ella sin pisar a las demás; sin él, se suma.
    bool grouped = false,
    bool screened = false,
  }) {
    final source = light.source;
    if (source.candela <= 0) return null;
    final floorLux = keyLux == null
        ? _beamFloorLux
        : exposed
        ? PlanLightMap.cutoffForExposure(keyLux) * 2
        : keyLux / math.pow(2, PlanLightMap.rangeStops);
    final mpu = scene.metersPerUnit;
    final drop = light.overheadM;
    final color = LightBeam.colorOf(source.cct, source.rgb);

    // Lux a una distancia sobre el plano y, colgada del techo, a lo que eso
    // equivale en diagonal y en ángulo.
    // Inclinada, el charco se centra donde su eje toca el plano y se
    // alarga hacia allí.
    final tilt = drop == null
        ? 0.0
        : light.tiltDeg.clamp(0.0, 75.0) * math.pi / 180;
    final pool = drop == null
        ? light.position
        : light.position + light.aim * (drop * math.tan(tilt) / mpu);
    final side = Offset(-light.aim.dy, light.aim.dx);
    double luxAtFlat(double meters) => drop == null
        ? scene.luxFrom(light, meters / mpu, 0)
        : scene.luxOf(light, pool + side * (meters / mpu));

    double alphaFor(double lux) {
      if (keyLux != null && exposed) {
        return PlanLightMap.exposedBrightness(lux, keyLux) *
            PlanLightMap.maxExposedAlpha *
            strength;
      }
      if (keyLux != null) {
        return PlanLightMap.brightnessFor(lux, keyLux) *
            PlanLightMap.maxAlpha *
            strength;
      }
      final stops =
          math.log(math.max(lux, _beamFloorLux) / _beamFloorLux) / math.ln2;
      if (documentMarks) {
        return math.pow((stops / 11).clamp(0.0, 1.0), 1.15).toDouble() *
            0.85 *
            strength;
      }
      return math.pow((stops / 16).clamp(0.0, 1.0), 1.7).toDouble() *
          0.5 *
          strength;
    }

    // Quemado, el tinte se va a blanco: se ve que sobra, no solo que hay
    // luz.
    Color tintFor(double lux) {
      if (!exposed || keyLux == null) return color;
      final burn = PlanLightMap.burnFor(lux, keyLux);
      return burn <= 0
          ? color
          : Color.lerp(color, const Color(0xFFFFFFFF), burn * 0.75)!;
    }

    // Hasta dónde llega.
    double reachM;
    if (drop == null) {
      reachM = source.distanceFor(floorLux).clamp(0.0, 80.0);
    } else {
      // El charco de luz bajo el aparato: se busca dónde baja del suelo.
      reachM = 0;
      for (var r = 0.25; r <= 40; r += 0.25) {
        if (luxAtFlat(r) < floorLux) break;
        reachM = r;
      }
    }
    if (reachM < 0.15) return null;
    final reach = reachM / mpu;

    // Bastantes pasos: la caída con la distancia se tiene que ver.
    const fractions = [0.0, 0.03, 0.07, 0.12, 0.2, 0.3, 0.45, 0.65, 0.85, 1.0];
    ui.Shader shaderAt(Offset centre, double amount) =>
        ui.Gradient.radial(centre, reach, [
          for (final f in fractions)
            if (drop == null
                    ? source.illuminance(math.max(reachM * f, 0.05))
                    : luxAtFlat(reachM * f)
                case final lux)
              tintFor(lux).withValues(alpha: alphaFor(lux) * amount),
        ], fractions);

    // Cuántos puntos de la fuente se muestrean: más cuanto más grande.
    final sizeM = source.sizeM;
    // El rebote de una pared es tenue y ancho: con un punto basta, y así
    // una sala con muchas paredes no se hace lenta de pintar.
    final ambientBounce =
        light.isSecondary && light.surface?.element?.type == ElementType.wall;
    final samples = ambientBounce || draft
        ? 1
        : sizeM >= 1.2
        ? 7
        : sizeM >= 0.5
        ? 5
        : sizeM >= 0.2
        ? 3
        : 1;
    final across = Offset(-light.aim.dy, light.aim.dx);
    final halfSize = sizeM / 2 / mpu;
    // Un desenfoque corto funde los pasos entre muestras y quita el filo
    // geométrico del borde del haz.
    final blur = (0.05 + sizeM * 0.12) / mpu;
    final rotation = math.atan2(light.aim.dx, -light.aim.dy);

    // El haz no tiene un borde: se apaga hacia fuera siguiendo su perfil.
    // Se pinta en capas, de la más ancha y tenue a la más estrecha.
    final layers = <(double, double)>[];
    if (keyLux != null &&
        (light.frontOnly || (drop == null && !source.isOmni))) {
      // Cuñas de más ancha a más estrecha que, sumadas, siguen el perfil
      // real de la fuente (el coseno de una tela, la campana de un haz):
      // sin bandas a la vista.
      double shape(double offAxisDeg) {
        final part = source.profile(offAxisDeg);
        if (part <= 0) return 0;
        final v = 1 + math.log(part) / math.ln2 / PlanLightMap.rangeStops;
        return v <= 0 ? 0 : v * v;
      }

      final widest = light.frontOnly
          ? 89.0
          : math.min(170.0, source.beamDeg * 1.4);
      const count = 16;
      var previous = 1.0;
      for (var k = 1; k <= count; k++) {
        final half = widest * k / count;
        final here = k == count ? 0.0 : shape(half);
        if (previous - here > 0.002) {
          layers.add((half * 2, previous - here));
        }
        previous = here;
      }
    } else if (light.frontOnly) {
      layers.addAll(
        ambientBounce
            ? const [(178, 0.45), (110, 0.4)]
            : const [(178, 0.3), (150, 0.25), (110, 0.25), (70, 0.2)],
      );
    } else if (drop == null && !source.isOmni) {
      final b = source.beamDeg;
      layers.addAll([
        (b * 2.0, 0.10),
        (b * 1.6, 0.14),
        (b * 1.25, 0.20),
        (b * 0.9, 0.26),
        (b * 0.55, 0.30),
      ]);
    }

    // Lo que ve cada muestra: lo que queda a la sombra no se pinta.
    final origins = [
      for (var k = 0; k < samples; k++)
        light.position +
            across *
                (halfSize * (samples == 1 ? 0.0 : 2 * k / (samples - 1) - 1)),
    ];
    final visibles = [
      for (final origin in origins)
        scene.blockers.isEmpty
            ? null
            : lightMap?.visibleArea(
                    scene,
                    origin,
                    reach,
                    ignore: light.surface,
                    fromAbove: drop != null,
                    z: light.z,
                    rays: draft ? 60 : 240,
                  ) ??
                  scene.visibleArea(
                    origin,
                    reach,
                    ignore: light.surface,
                    fromAbove: drop != null,
                    z: light.z,
                    rays: draft ? 60 : 240,
                  ),
    ];

    // Hasta dónde llega: el círculo de su alcance, recortado por lo que ve
    // (una luz dentro de una sala no pasa de sus paredes).
    var extent = Rect.fromCircle(
      center: pool,
      radius: reach / math.cos(tilt) + halfSize + blur * 4,
    );
    if (visibles.every((v) => v != null)) {
      var seen = visibles.first!.getBounds();
      for (final v in visibles.skip(1)) {
        seen = seen.expandToInclude(v!.getBounds());
      }
      extent = extent.intersect(seen.inflate(blur * 4));
      if (extent.isEmpty) return null;
    }

    // Las muestras de una misma fuente se suman entre sí; la fuente entera
    // se mezcla con las demás sin pisarlas.
    final ownLayer = keyLux != null && (!grouped || screened);
    if (ownLayer) {
      canvas.saveLayer(
        extent,
        Paint()
          ..blendMode = BlendMode.screen
          ..imageFilter = draft || grouped
              ? null
              : ui.ImageFilter.blur(
                  sigmaX: blur,
                  sigmaY: blur,
                  tileMode: TileMode.decal,
                ),
      );
    }
    for (var k = 0; k < samples; k++) {
      final origin = origins[k];
      final visible = visibles[k];

      // Con brillo medido, la zona visible recorta el lienzo una vez por
      // muestra (rápido) y el borde lo ablanda el desenfoque de la capa.
      if (keyLux != null && visible != null) {
        canvas.save();
        canvas.clipPath(visible);
      }
      void paintShape(Path shape, double amount, [Offset? glow]) {
        final centre = glow ?? origin;
        if (keyLux != null) {
          canvas.drawPath(
            shape,
            Paint()
              ..blendMode = BlendMode.plus
              ..shader = shaderAt(centre, amount / samples),
          );
          return;
        }
        var path = shape;
        if (visible != null) {
          try {
            path = Path.combine(PathOperation.intersect, shape, visible);
          } catch (_) {
            // Si la intersección falla, el recorte hace el mismo trabajo.
            canvas.save();
            canvas.clipPath(visible);
            canvas.drawPath(
              shape,
              Paint()
                ..blendMode = BlendMode.plus
                ..shader = shaderAt(centre, amount / samples),
            );
            canvas.restore();
            return;
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..blendMode = BlendMode.plus
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur)
            ..shader = shaderAt(centre, amount / samples),
        );
      }

      if (layers.isEmpty) {
        // En todas direcciones: una práctica, o el charco de luz de un
        // aparato colgado del techo.
        final centre = origin + (pool - light.position);
        final oval = Path()
          ..addOval(Rect.fromCircle(center: Offset.zero, radius: reach));
        final stretch = Matrix4.identity()
          ..translateByDouble(centre.dx, centre.dy, 0, 1)
          ..rotateZ(math.atan2(light.aim.dy, light.aim.dx))
          ..scaleByDouble(1 / math.cos(tilt), 1, 1, 1);
        paintShape(oval.transform(stretch.storage), 1, centre);
        if (keyLux != null && visible != null) canvas.restore();
        continue;
      }
      for (final (degrees, amount) in layers) {
        final sweep = math.min(degrees, 340.0) * math.pi / 180;
        final start = rotation - math.pi / 2 - sweep / 2;
        paintShape(
          Path()
            ..moveTo(origin.dx, origin.dy)
            ..arcTo(
              Rect.fromCircle(center: origin, radius: reach),
              start,
              sweep,
              false,
            )
            ..close(),
          amount,
        );
      }
      if (keyLux != null && visible != null) canvas.restore();
    }
    if (ownLayer) canvas.restore();
    return extent;
  }

  /// Sombras del sol: de cada pared y de cada persona, hacia el lado
  /// contrario al sol y tan largas como diga su altura. Con ellas se ve de
  /// dónde viene y cómo de bajo está.
  /// El suelo de cada recinto: los que tienen techo, con su tono; los que
  /// están a cielo abierto, con el borde punteado.
  void _drawRooms(Canvas canvas, LightScene scene) {
    for (final room in scene.rooms) {
      final path = room.room.path;
      final picked = selectedRoom != null && room.room.contains(selectedRoom!);
      if (room.roofed) {
        canvas.drawPath(path, Paint()..color = const Color(0xFF15151B));
      } else {
        _drawDashedPath(
          canvas,
          path,
          Paint()
            ..color = _CanvasColors.inkTertiary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
      if (picked) {
        canvas.drawPath(
          path,
          Paint()..color = _CanvasColors.accent.withValues(alpha: 0.10),
        );
      }
    }
  }

  /// Medio grosor, en el lienzo, de la pared en la que está el hueco.
  double _hostHalfThickness(PlanElement opening) {
    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    var best = 0.0, bestD = 14.0;
    for (final w in wallOutlines.keys) {
      final d = PlanSegment.distanceTo(w, opening.position);
      if (d < bestD) {
        bestD = d;
        best = PlanSegment.thicknessM(w) / 2 / mpu;
      }
    }
    return best;
  }

  /// Puerta, ventana o abertura: abre su hueco en la pared y dibuja lo que
  /// hay en él. Se pinta en coordenadas del elemento (ya trasladado y
  /// girado): la pared va a lo largo del eje x.
  void _drawOpening(Canvas canvas, PlanElement el) {
    final half = PlanOpening.width(el) / 2;
    // El hueco: se borra la pared que haya debajo, a todo su grosor.
    final depth = math.max(5.0, _hostHalfThickness(el) + 1);
    canvas.drawRect(
      Rect.fromLTRB(-half, -depth, half, depth),
      Paint()..color = _CanvasColors.background,
    );
    final jamb = Paint()
      ..color = _CanvasColors.ink
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(-half, -depth), Offset(-half, depth), jamb);
    canvas.drawLine(Offset(half, -depth), Offset(half, depth), jamb);

    if (PlanOpening.isWindow(el)) {
      // Cerrada, el cristal; abierta, el hueco limpio y sus hojas.
      if (PlanOpening.openDeg(el) <= 3) {
        final glass = Rect.fromLTRB(-half, -3, half, 3);
        canvas.drawRect(
          glass,
          Paint()..color = const Color(0xFF7EC8F0).withValues(alpha: 0.35),
        );
        canvas.drawRect(
          glass,
          Paint()
            ..color = _CanvasColors.ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        // Lo que lleve pegado el cristal.
        final ids = el.props[PlanLight.modifiersKey] as List? ?? const [];
        if (ids.isNotEmpty &&
            PlanOpening.filterSide(el) == PlanOpening.sideGlass) {
          canvas.drawLine(
            Offset(-half, 0),
            Offset(half, 0),
            Paint()
              ..color = Colors.white.withValues(alpha: 0.7)
              ..strokeWidth = 2,
          );
        }
      }
    }

    // Qué lado es el de dentro: el que da a un recinto con techo.
    final rot = el.rotation * math.pi / 180;
    final normal = Offset(-math.sin(rot), math.cos(rot));
    final scene = _scene;
    final inside =
        scene != null &&
            scene.isRoofed(el.position - normal * 10) &&
            !scene.isRoofed(el.position + normal * 10)
        ? -1.0
        : 1.0;
    final filters = [
      for (final id in (el.props[PlanLight.modifiersKey] as List? ?? const []))
        ?LightModifier.byId(id?.toString()),
    ];
    final filterSide = PlanOpening.filterSide(el);
    final onGlass =
        PlanOpening.isWindow(el) && filterSide == PlanOpening.sideGlass;
    Color filterColour() {
      if (filters.any((m) => m.kind == ModifierKind.diffusion)) {
        return Colors.white.withValues(alpha: 0.85);
      }
      if (filters.any((m) => m.kind == ModifierKind.correction)) {
        final warm = filters.any((m) => m.miredShift > 0);
        return (warm ? const Color(0xFFFFB45E) : const Color(0xFF7FB6FF))
            .withValues(alpha: 0.9);
      }
      return const Color(0xFF8A8A96);
    }

    // Filtros en un marco, por dentro o por fuera.
    if (filters.isNotEmpty && !onGlass) {
      final y =
          inside *
          (filterSide == PlanOpening.sideOut ? -1 : 1) *
          PlanOpening.frameOffset;
      final frame = Paint()
        ..color = filterColour()
        ..strokeWidth = 2.5;
      canvas.drawLine(Offset(-half, y), Offset(half, y), frame);
      for (final x in [-half, half]) {
        canvas.drawLine(Offset(x, y - 2.5), Offset(x, y + 2.5), frame);
      }
    }

    {
      // La cortina, sobre la parte del ancho que tapa y al lado que
      // cuelga.
      final covered = PlanOpening.curtain(el);
      if (covered > 0.01) {
        final cloth = PlanOpening.curtainMaterial(el);
        final y =
            inside *
            (PlanOpening.curtainSide(el) == PlanOpening.sideOut ? -1 : 1) *
            PlanOpening.curtainOffset;
        final end = -half + 2 * half * covered;
        final wave = Path()..moveTo(-half, y);
        for (var x = -half; x < end; x += 6) {
          wave.quadraticBezierTo(x + 1.5, y - 3, x + 3, y);
          wave.quadraticBezierTo(x + 4.5, y + 3, math.min(x + 6, end), y);
        }
        canvas.drawPath(
          wave,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = cloth.transmission < 0.2 ? 3.5 : 2
            ..color = cloth.transmission <= 0
                ? const Color(0xFF6B6B76)
                : Colors.white.withValues(
                    alpha: 0.45 + 0.5 * (1 - cloth.transmission),
                  ),
        );
      }
    }

    if (PlanOpening.hasLeaves(el)) {
      // Las hojas están en coordenadas del plano: se pasan a las de la
      // puerta deshaciendo su giro.
      final rad = -el.rotation * math.pi / 180;
      Offset local(Offset world) {
        final d = world - el.position;
        return Offset(
          d.dx * math.cos(rad) - d.dy * math.sin(rad),
          d.dx * math.sin(rad) + d.dy * math.cos(rad),
        );
      }

      // La hoja de una ventana es de cristal; la de una puerta, maciza.
      final glazed = PlanOpening.isWindow(el);
      final leaf = Paint()
        ..color = glazed
            ? (filters.isNotEmpty && onGlass
                  ? filterColour()
                  : const Color(0xFF7EC8F0))
            : _CanvasColors.ink
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      final swing = Paint()
        ..color = _CanvasColors.inkTertiary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      for (final (hinge, tip) in PlanOpening.leaves(el)) {
        final h = local(hinge);
        final t = local(tip);
        canvas.drawLine(h, t, leaf);
        // Recorrido de la hoja, del cierre a donde está.
        final length = (t - h).distance;
        final closed = Offset(h.dx < 0 ? h.dx + length : h.dx - length, 0);
        if ((closed - t).distance > 2) {
          final from = math.atan2(closed.dy - h.dy, closed.dx - h.dx);
          var sweep = math.atan2(t.dy - h.dy, t.dx - h.dx) - from;
          if (sweep > math.pi) sweep -= 2 * math.pi;
          if (sweep < -math.pi) sweep += 2 * math.pi;
          _drawDashedPath(
            canvas,
            Path()
              ..addArc(Rect.fromCircle(center: h, radius: length), from, sweep),
            swing,
          );
        }
      }
      return;
    }
    if (PlanOpening.isWindow(el)) return;

    if (el.architectureType == ArchitectureType.prisonBars) {
      for (var x = -half + 6; x < half; x += 8) {
        canvas.drawLine(
          Offset(x, -6),
          Offset(x, 6),
          Paint()
            ..color = _CanvasColors.inkSecondary
            ..strokeWidth = 2,
        );
      }
    }
  }

  /// Negro, cortador, rebote, tela, red o gelatina: una barra con su largo
  /// real, a lo largo del eje x del elemento.
  void _drawGrip(Canvas canvas, PlanElement el) {
    final half = LightScene.lengthOf(el) / 2;
    final a = Offset(-half, 0);
    final b = Offset(half, 0);
    Paint line(Color color, double width) => Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.butt
      ..style = PaintingStyle.stroke;

    switch (el.lightType) {
      case LightType.flag || LightType.cutter:
        final width = el.lightType == LightType.flag ? 7.0 : 4.0;
        canvas.drawLine(a, b, line(_CanvasColors.inkSecondary, width + 2));
        canvas.drawLine(a, b, line(const Color(0xFF050506), width));
      case LightType.bounce:
        final material = SurfaceMaterial.byId(
          el.props[LightScene.materialKey] as String?,
          kBounceMaterials,
        );
        final tint = LightBeam.colorForCct(
          1e6 / (1e6 / 5600 + material.miredShift),
        );
        canvas.drawLine(a, b, line(tint, 6));
        canvas.drawLine(
          a + const Offset(0, 4),
          b + const Offset(0, 4),
          line(_CanvasColors.inkTertiary, 2),
        );
      case LightType.diffusionFrame:
        canvas.drawLine(a, b, line(Colors.white.withValues(alpha: 0.55), 7));
        for (var x = -half + 4; x < half; x += 7) {
          canvas.drawLine(
            Offset(x - 2, 4),
            Offset(x + 2, -4),
            line(_CanvasColors.background.withValues(alpha: 0.7), 1),
          );
        }
      case LightType.net:
        _drawDashedPath(
          canvas,
          Path()
            ..moveTo(a.dx, 0)
            ..lineTo(b.dx, 0),
          line(_CanvasColors.inkSecondary, 5),
        );
      case LightType.gel:
        final gel = LightModifier.byId(
          ((el.props[PlanLight.modifiersKey] as List?)?.firstOrNull)
              ?.toString(),
        );
        final warm = (gel?.miredShift ?? 81) >= 0;
        canvas.drawLine(
          a,
          b,
          line(
            (warm ? const Color(0xFFFF9E3D) : const Color(0xFF5AA9FF))
                .withValues(alpha: 0.75),
            6,
          ),
        );
      default:
        break;
    }
    // Los pies del marco.
    for (final end in [a, b]) {
      canvas.drawCircle(end, 3, Paint()..color = _CanvasColors.inkSecondary);
    }
  }

  /// ¿Se dibuja como una barra de grip con su largo real?
  static bool _isGripBar(PlanElement el) => switch (el.lightType) {
    LightType.flag ||
    LightType.cutter ||
    LightType.bounce ||
    LightType.diffusionFrame ||
    LightType.net ||
    LightType.gel => true,
    _ => false,
  };

  void _drawLight(Canvas canvas, PlanElement el) {
    if (_isGripBar(el)) {
      _drawGrip(canvas, el);
      return;
    }
    if (PlanLight.isOverhead(el)) {
      // Colgada del techo: un aro discontinuo alrededor del aparato.
      _drawDashedPath(
        canvas,
        Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 20)),
        Paint()
          ..color = _CanvasColors.inkSecondary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
    final beam = LightBeam.of(el);
    final lit = beam != null && !beam.off;
    if (documentMarks && lit) {
      // En papel, un disco del color de la luz la distingue del decorado.
      canvas.drawCircle(
        Offset.zero,
        18,
        Paint()..color = beam.color.withValues(alpha: 0.45),
      );
      canvas.drawCircle(
        Offset.zero,
        18,
        Paint()
          ..color = beam.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      // Una punta hacia donde apunta el foco, salvo si alumbra a todos lados.
      if (beam.spread < 300 && !PlanLight.isOverhead(el)) {
        canvas.drawPath(
          Path()
            ..moveTo(0, -31)
            ..lineTo(-7.5, -19.5)
            ..lineTo(7.5, -19.5)
            ..close(),
          Paint()..color = beam.color,
        );
      }
    }
    final stroke = lit
        ? Color.lerp(LightSymbolColors.darkStroke, beam.color, 0.35)!
        : beam != null
        ? _CanvasColors.inkTertiary
        : LightSymbolColors.darkStroke;
    if (el.lightType != null) {
      LightSymbols.draw(
        canvas,
        el.lightType!,
        stroke: stroke,
        fill: LightSymbolColors.darkFill,
      );
    } else {
      canvas.drawCircle(
        Offset.zero,
        12,
        Paint()
          ..color = stroke
          ..style = PaintingStyle.stroke
          ..strokeWidth = LightSymbolColors.strokeWidth,
      );
      canvas.drawCircle(
        Offset.zero,
        6,
        Paint()..color = LightSymbolColors.darkFill,
      );
    }
    if (el.lukaCompatible) {
      final badge = TextPainter(
        text: const TextSpan(
          text: 'LUKA',
          style: TextStyle(
            color: Color(0xFF007AFF),
            fontSize: 7,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      badge.paint(canvas, Offset(-badge.width / 2, 14));
    }
  }

  void _drawProp(Canvas canvas, PlanElement el) {
    final paint = Paint()
      ..color = _CanvasColors.inkSecondary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final mpu = metersPerUnit ?? defaultMetersPerUnit;
    // Los muebles a su tamaño (F6.21.3): ancho de lado y fondo hacia donde
    // miran (arriba en el lienzo sin girar).
    final size = LightScene.furnitureSizeM(el);
    final w = size.width / mpu, d = size.depth / mpu;
    final body = Rect.fromCenter(center: Offset.zero, width: w, height: d);
    switch (el.propType) {
      case PropType.table:
        canvas.drawRect(body, paint);
      case PropType.chair:
        // El asiento delante y el respaldo detrás.
        canvas.drawRect(body, paint);
        canvas.drawRect(
          Rect.fromLTWH(body.left, body.bottom - d * 0.2, w, d * 0.2),
          paint,
        );
      case PropType.sofa:
        canvas.drawRRect(
          RRect.fromRectAndRadius(body, Radius.circular(math.min(w, d) * 0.1)),
          paint,
        );
        canvas.drawRect(
          Rect.fromLTWH(body.left, body.bottom - d * 0.22, w, d * 0.22),
          paint,
        );
      case PropType.bed:
        canvas.drawRect(body, paint);
        // La almohada, en la cabecera (detrás).
        canvas.drawRect(
          Rect.fromLTWH(body.left, body.bottom - d * 0.15, w, d * 0.15),
          paint..style = PaintingStyle.fill,
        );
      case PropType.meter:
        // Fotómetro: la semiesfera blanca sobre su cuerpo.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(-5, -2, 10, 14),
            const Radius.circular(3),
          ),
          Paint()..color = _CanvasColors.body,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(-5, -2, 10, 14),
            const Radius.circular(3),
          ),
          paint..color = _CanvasColors.accent,
        );
        canvas.drawCircle(
          const Offset(0, -5),
          6,
          Paint()..color = Colors.white,
        );
        canvas.drawCircle(
          const Offset(0, -5),
          6,
          Paint()
            ..color = _CanvasColors.accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      case PropType.tree:
        // La copa, a su tamaño: tapa la luz y deja pasar una parte.
        final crown = PlanTerrainPainter.blob(
          LightScene.propSizeM(el) / mpu,
          el.id.hashCode,
        );
        canvas.drawPath(
          crown,
          Paint()..color = const Color(0xFF2E7D32).withValues(alpha: 0.38),
        );
        canvas.drawPath(
          PlanTerrainPainter.blob(
            LightScene.propSizeM(el) / mpu * 0.55,
            el.id.hashCode + 3,
          ),
          Paint()..color = const Color(0xFF43A047).withValues(alpha: 0.30),
        );
        canvas.drawPath(crown, paint..color = const Color(0xFF66BB6A));
        canvas.drawCircle(
          Offset.zero,
          4,
          Paint()..color = const Color(0xFF8D6E63),
        );
      case PropType.rock:
        final rock = PlanTerrainPainter.blob(
          LightScene.propSizeM(el) / mpu,
          el.id.hashCode + 11,
          rough: 0.22,
        );
        canvas.drawPath(
          rock,
          Paint()..color = const Color(0xFF6B6B76).withValues(alpha: 0.5),
        );
        canvas.drawPath(rock, paint);
      case PropType.hill:
        // Se pinta con el suelo (ver `_drawTerrain`).
        break;
      case PropType.vehicle:
        final body = RRect.fromRectAndRadius(
          const Rect.fromLTWH(-18, -38, 36, 76),
          const Radius.circular(8),
        );
        canvas.drawRRect(body, paint);
        canvas.drawRect(const Rect.fromLTWH(-14, -20, 28, 12), paint);
      case PropType.rectangle:
      case null:
        // La barra curva (CA.8): su contorno hasta la pared.
        final curve = PropBox.curve(el, elements, mpu);
        if (curve != null) {
          final pts = curve.outline(size.depth);
          canvas.drawPath(
            Path()..addPolygon([for (final p in pts) p / mpu], true),
            paint,
          );
        } else {
          canvas.drawRect(body, paint);
        }
        if (PropBox.shapeOf(el) == PropBox.bar) {
          // Una flecha pequeña marca el lado de los clientes.
          final y = body.top - 4;
          canvas.drawPath(
            Path()
              ..moveTo(-5, y)
              ..lineTo(0, y - 6)
              ..lineTo(5, y),
            paint,
          );
        }
    }
  }

  void _drawArchitecture(Canvas canvas, PlanElement el) {
    final wallPaint = Paint()
      ..color = _CanvasColors.ink
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    switch (el.architectureType) {
      case ArchitectureType.wall:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
      case ArchitectureType.window:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
        canvas.drawRect(
          const Rect.fromLTWH(-14, -8, 28, 16),
          Paint()
            ..color = const Color(0xFF87CEEB).withValues(alpha: 0.5)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRect(
          const Rect.fromLTWH(-14, -8, 28, 16),
          Paint()
            ..color = _CanvasColors.inkSecondary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        canvas.drawLine(
          const Offset(0, -8),
          const Offset(0, 8),
          wallPaint..strokeWidth = 1,
        );
      case ArchitectureType.doorOpen:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
        canvas.drawArc(
          const Rect.fromLTWH(-20, -20, 40, 40),
          math.pi,
          math.pi / 2,
          false,
          Paint()
            ..color = _CanvasColors.inkSecondary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        canvas.drawLine(
          const Offset(-20, 0),
          const Offset(-20, -20),
          wallPaint..strokeWidth = 2,
        );
      case ArchitectureType.doorClosed:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
        canvas.drawRect(
          const Rect.fromLTWH(-10, -18, 20, 18),
          Paint()
            ..color = const Color(0xFFD4A574)
            ..style = PaintingStyle.fill,
        );
        canvas.drawRect(
          const Rect.fromLTWH(-10, -18, 20, 18),
          Paint()
            ..color = _CanvasColors.inkSecondary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      case ArchitectureType.doubleDoor:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
        for (final left in [-18.0, 2.0]) {
          canvas.drawRect(
            Rect.fromLTWH(left, -18, 16, 18),
            Paint()
              ..color = const Color(0xFFD4A574)
              ..style = PaintingStyle.fill,
          );
          canvas.drawRect(
            Rect.fromLTWH(left, -18, 16, 18),
            Paint()
              ..color = _CanvasColors.inkSecondary
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1,
          );
        }
      case ArchitectureType.opening:
        canvas.drawLine(const Offset(-30, 0), const Offset(-10, 0), wallPaint);
        canvas.drawLine(const Offset(10, 0), const Offset(30, 0), wallPaint);
        canvas.drawLine(
          const Offset(-10, 0),
          const Offset(10, 0),
          Paint()
            ..color = _CanvasColors.inkTertiary
            ..strokeWidth = 1
            ..strokeCap = StrokeCap.round,
        );
      case ArchitectureType.prisonBars:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
        for (var x = -24.0; x <= 24; x += 8) {
          canvas.drawLine(
            Offset(x, -14),
            Offset(x, 14),
            Paint()
              ..color = _CanvasColors.inkSecondary
              ..strokeWidth = 2,
          );
        }
      case null:
        canvas.drawLine(const Offset(-30, 0), const Offset(30, 0), wallPaint);
    }
  }

  /// Posición mundial del asa de rotación para un elemento.
  /// Distancia del asa de giro al centro: al alejar el zoom no encoge en
  /// pantalla.
  static double rotationHandleDistance(double scale) =>
      math.max(36.0, 44 / scale);

  static double rotationHandleRadius(double scale) => math.max(7.0, 8 / scale);

  /// Una puerta o ventana sobre una pared: su ángulo es el de la pared.
  static bool isAttachedOpening(PlanElement el, Iterable<PlanElement> all) =>
      PlanOpening.isOpening(el) &&
      PlanOpening.nearestWall(el.position, all, within: 4) != null;

  static Offset rotationHandleWorld(PlanElement el, [double scale = 1]) =>
      rotationHandleAt(el.position, el.rotation, scale);

  /// Asa de giro de algo centrado en [centre] y girado [rotation] grados.
  static Offset rotationHandleAt(
    Offset centre,
    double rotation, [
    double scale = 1,
  ]) {
    final handleLocal = Offset(0, -rotationHandleDistance(scale));
    final rad = rotation * math.pi / 180;
    return centre +
        Offset(
          handleLocal.dx * math.cos(rad) - handleLocal.dy * math.sin(rad),
          handleLocal.dx * math.sin(rad) + handleLocal.dy * math.cos(rad),
        );
  }

  @override
  bool shouldRepaint(CameraPlanPainter old) =>
      old._contents != _contents ||
      old.elements != elements ||
      old.viewPosition != viewPosition ||
      old.activeLevelM != activeLevelM ||
      old.images != images ||
      old.inheritedElements != inheritedElements ||
      old.inheritedOpacity != inheritedOpacity ||
      old.showBeams != showBeams ||
      !setEquals(old.hiddenClasses, hiddenClasses) ||
      old.interacting != interacting ||
      old.showGrid != showGrid ||
      old.zones != zones ||
      old.alsoSelected != alsoSelected ||
      old.marquee != marquee ||
      old.rotating != rotating ||
      old.selectedRoom != selectedRoom ||
      old.segmentPreview != segmentPreview ||
      old.measure != measure ||
      old.zoneHandles != zoneHandles ||
      old.metersPerUnit != metersPerUnit ||
      old.exposure != exposure ||
      old.targetStop != targetStop ||
      old.ambient != ambient ||
      old.showReadings != showReadings ||
      old.exposureMap != exposureMap ||
      old.lightView != lightView ||
      old.gearLabels != gearLabels ||
      old.lightLabels != lightLabels ||
      old.colorByType != colorByType ||
      old.showNames != showNames ||
      old.assetView != assetView ||
      old.thumbOf != thumbOf ||
      old.selectedElement?.id != selectedElement?.id ||
      old.selectedPathIndex != selectedPathIndex ||
      old.view != view ||
      old.scale != scale ||
      old.offset != offset ||
      old.palette != palette ||
      old.backgroundImage != backgroundImage ||
      old.backgroundRect != backgroundRect ||
      old.backgroundOpacity != backgroundOpacity;
}

/// Un rótulo de documento antes de medirlo: puede señalar varios aparatos.
class _DocumentLabelEntry {
  final String text;
  final Color color;
  final bool optional;
  final List<Offset> anchors;
  final double radius;

  _DocumentLabelEntry(
    this.text,
    this.color,
    this.optional,
    this.anchors,
    this.radius,
  );
}

/// Número de una parada de un recorrido, ya colocado.
/// Una línea de la leyenda de luces de un documento: su número en la
/// planta, lo que es y las luces que lo llevan.
class PlanLightLegendEntry {
  final int number;
  final String text;
  final List<PlanElement> elements;

  const PlanLightLegendEntry(this.number, this.text, this.elements);

  int get count => elements.length;

  /// «Nanlite PavoTube II 15X · 3300K · 100% ×2».
  String get label => count > 1 ? '$text ×$count' : text;
}

class _DocumentStop {
  final Offset center;
  final int number;
  final Color color;
  final bool square;

  /// La parada de verdad: si el número se apartó, una rayita la une.
  final Offset anchor;

  const _DocumentStop(
    this.center,
    this.number,
    this.color, {
    this.square = false,
    required this.anchor,
  });
}

/// Lo que se aparta de todo en un documento: las figuras y los números de
/// los recorridos.
class _DocumentLayout {
  final List<(Offset, double)> figures;
  final List<_DocumentStop> stops;

  /// Los tramos de cada recorrido, ya separados de los que van por el
  /// mismo sitio, en unidades de la planta.
  final Map<PlanElement, List<PathSpan>> spans;

  const _DocumentLayout(this.figures, this.stops, [this.spans = const {}]);
}

/// Un foco con número en la planta de luz y, si apunta a algún sitio, hacia
/// dónde y de qué color es su luz.
class _DocumentLightMark {
  final Offset at;
  final double radius;
  final int number;
  final (Offset, Color)? aim;

  const _DocumentLightMark(this.at, this.radius, this.number, this.aim);
}
