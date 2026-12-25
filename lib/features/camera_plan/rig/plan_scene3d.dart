import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:crypto/crypto.dart';

import '../plan_lens_coverage.dart';
import '../plan_marks.dart';
import '../camera_plan_constants.dart';
import '../camera_plan_element_model.dart';
import '../light/ambient.dart';
import '../light/exposure.dart';
import '../set_environment.dart';
import '../light/light_scene.dart';
import '../plan_category.dart';
import '../../unreal_link/unreal_asset_ref.dart';
import '../../unreal_link/unreal_library.dart';
import '../light/plan_grip.dart';
import '../camera_aim.dart';
import '../light/meter.dart';
import '../light/plan_light.dart';
import '../light/surfaces.dart';
import '../light/wall_mount.dart';
import '../arch/arch_material.dart';
import '../arch/photo_texture.dart';
import '../arch/arch_solid.dart';
import '../arch/arch_stair.dart';
import '../arch/arch_sweep.dart';
import '../arch/arch_terrain.dart';
import '../arch/wall_faces.dart';
import '../arch/wall_joints.dart';
import '../plan_classes.dart';
import '../light_beam.dart';
import '../light_overrides.dart';
import '../plan_opening.dart';
import '../plan_seats.dart';
import '../plan_segment.dart';
import '../plan_street.dart';
import '../prop_box.dart';
import '../light/street_lamp.dart';
import 'plan_drape.dart';
import 'plan_hall.dart';
import 'plan_rig.dart';

/// La planta resuelta en 3D: metros, z hacia arriba, todo ya calculado
/// (alturas, catenarias, huecos, hacia dónde apunta cada luz). La leen el
/// visor 3D y, más adelante, la hoja PDF y las exportaciones a glTF y MVR.
/// No se guarda: sale siempre de la planta.
///
/// Ejes: x igual que el lienzo, y al revés que el lienzo (hacia arriba en
/// la pantalla), z hacia arriba. Formato `iris.scene3d` versión 1.
class PlanScene3d {
  PlanScene3d._();

  static const format = 'iris.scene3d';
  static const version = 1;

  /// Altura de una pared suelta sin nave.
  static const double defaultWallM = 2.5;

  /// Distancia del lienzo a la que un hueco se considera puesto en una
  /// pared.
  static const double _openingTolerance = 24;

  static Map<String, dynamic> build(
    List<PlanElement> elements, {
    required double metersPerUnit,
    String? name,

    /// Sol y cielo del esquema de luz, si lo hay.
    PlanAmbient? ambient,

    /// La cámara con la que se mide (ISO, obturador, ND) y su diafragma:
    /// el 3D y Unreal exponen igual que el fotómetro (F6.21.4).
    ExposureSettings? exposure,
    double? stop,

    /// Plató, interior o exterior (F6.21.1).
    SetEnvironment? environment,
  }) {
    final mpu = metersPerUnit;
    List<double> xy(Offset p) => [_r(p.dx * mpu), _r(-p.dy * mpu)];
    final halls = <String, (PlanElement, HallRecipe)>{};
    for (final el in elements) {
      if (!PlanHall.isHall(el)) continue;
      final recipe = PlanHall.recipeOf(el);
      final uid = LightOverrides.uidOf(el);
      if (recipe != null && uid != null) halls[uid] = (el, recipe);
    }
    // Las esquinas de las paredes, unidas (AM.4).
    final joints = WallJoints.of(elements, mpu);
    // Altura de la cubierta de una nave en un punto del lienzo.
    double? roofAt(String? hallUid, Offset canvas) {
      final h = halls[hallUid];
      if (h == null) return null;
      return h.$2.roofAt((canvas - h.$1.position) * mpu);
    }

    final out = <String, dynamic>{
      'format': format,
      'version': version,
      'units': 'm',
      'name': ?name,
      // Colores por categoría: los mismos que en la planta 2D.
      'palette': PlanCategory.palette,
      if (ambient != null &&
          ambient.hasSun &&
          !(environment?.isStudio ?? false))
        'sun': _sun(ambient),
      'environment': ?environment?.toScene(),
      if (ambient != null && !(environment?.isStudio ?? false))
        'sky': ambient.skyToScene(),
      if (!(ambient?.wallBounce ?? true)) 'bounce': false,
      if (ambient != null && ambient.hasFog)
        'fog': {
          'pct': ambient.fogPct,
          'kind': ambient.fogKind.name,
          'day': ambient.day,
        },
      if (exposure != null && stop != null && stop > 0)
        'exposure': exposureOf(exposure, stop),
      'halls': [
        for (final MapEntry(key: uid, value: (el, r)) in halls.entries)
          _hall(uid, el, r, mpu),
      ],
    };

    final openings = elements.where(PlanOpening.isOpening).toList();
    final surfaces = <Map<String, dynamic>>[];
    final loads = RigLoads.of(elements, mpu);
    final walls = <Map<String, dynamic>>[];
    final drapes = <Map<String, dynamic>>[];
    final pillars = <Map<String, dynamic>>[];
    final trusses = <Map<String, dynamic>>[];
    final rigging = <Map<String, dynamic>>[];
    final fixtures = <Map<String, dynamic>>[];
    final people = <Map<String, dynamic>>[];
    final scans = <Map<String, dynamic>>[];
    final cameras = <Map<String, dynamic>>[];
    final props = <Map<String, dynamic>>[];
    final solids = <Map<String, dynamic>>[];
    final stairs = <Map<String, dynamic>>[];
    final sweeps = <Map<String, dynamic>>[];
    final terrains = <Map<String, dynamic>>[];

    // Techos de los recintos, solo si alguna luz cuelga sin altura propia.
    LightScene? lit;
    LightScene litScene() =>
        lit ??= LightScene.from(elements, metersPerUnit: mpu, ambient: ambient);
    double? ceilingAt(Offset p) => LightScene.ceilingAt(litScene().rooms, p);
    // La cota del terreno (AM.7) o de una colina: muebles, personas y
    // cámaras se apoyan en ella, como en la luz.
    final hilly = elements.any(
      (e) => ArchTerrain.isTerrain(e) || e.propType == PropType.hill,
    );
    double groundAt(Offset p) => hilly ? litScene().groundAt(p) : 0;

    // El alto de cada asiento, para sentar a quien está en él (F6.1.9b).
    final seatH = <String, double>{
      for (final el in elements)
        if (PlanSeats.isSeat(el))
          if (LightOverrides.uidOf(el) case final u?)
            u: PlanSeats.seatHeightM(el),
    };

    for (final (i, el) in elements.indexed) {
      final level = PlanLevel.of(el);
      final uid = idOf(el, i);
      if (PlanDrape.isDrape(el)) {
        drapes.add(_drape(el, uid, mpu, level, xy));
        continue;
      }
      // La calle con su perfil (CA.6): calzada, aceras y fachadas.
      if (StreetProfile.isStreet(el)) {
        final profile = StreetProfile.of(el);
        for (final band in profile.bands(el, mpu)) {
          surfaces.add({
            'id': '$uid:${band.kind}${surfaces.length}',
            'kind': band.kind,
            'cls': PlanClass.architecture.name,
            'mat': ArchMaterials.streetMat(
              el,
              band.kind == 'road'
                  ? ArchMaterials.roadKey
                  : ArchMaterials.walkKey,
            ),
            'outline': [for (final p in band.outline) xy(p)],
            'z0': level,
            'top': _r(band.topM),
          });
        }
        for (final f in profile.facades(el, mpu)) {
          walls.add(
            _wall(
              el,
              '$uid:${f.side}',
              openings,
              mpu,
              level,
              xy,
              roofAt,
              points: f.line,
              heightM: f.heightM,
              thickM: StreetProfile.facadeThicknessM,
              name: 'Fachada ${f.side == 'left' ? 'izquierda' : 'derecha'}',
            ),
          );
        }
        continue;
      }
      if (PlanSegment.isSegment(el)) {
        if (PlanSegment.kind(el) != PlanSegment.kindWall) continue;
        walls.add({
          ..._wall(
            el,
            uid,
            openings,
            mpu,
            level,
            xy,
            roofAt,
            joint: joints[el],
          ),
          ...?_linked(el),
        });
        continue;
      }
      // Una pared suelta de las de antes (un sello de tamaño fijo): la luz
      // ya la tenía en cuenta; ahora también el 3D y Unreal (AM.4).
      if (el.type == ElementType.wall &&
          !PlanOpening.isOpening(el) &&
          el.architectureType == ArchitectureType.wall) {
        final (a, b) = LightScene.legacyWallSpan(el);
        walls.add({
          ..._wall(el, uid, openings, mpu, level, xy, roofAt, points: [a, b]),
          ...?_linked(el),
        });
        continue;
      }
      switch (RigTypeCodec.of(el)) {
        case RigType.pillar:
          pillars.add({
            'id': uid,
            'name': el.displayLabel,
            'cat': PlanCategory.of(el).name,
            'at': xy(el.position),
            'z0': level,
            'shape': PlanPillar.isRound(el) ? 'round' : 'square',
            // Un pilar cuadrado gira con el elemento (AM.4).
            if (!PlanPillar.isRound(el) && el.rotation != 0)
              'rotDeg': _r(el.rotation),
            'cls': PlanClass.of(el).name,
            'sizeM': PlanPillar.sizeM(el),
            'heightM': _r(
              roofAt(PlanHall.hallUidOf(el), el.position) ??
                  PlanPillar.heightM(el),
            ),
            ...?_linked(el),
          });
        case RigType.truss:
          trusses.add({
            'id': uid,
            'name': el.displayLabel,
            'cat': PlanCategory.of(el).name,
            'from': xy(PlanTruss.start(el)),
            'to': xy(PlanTruss.end(el)),
            'z': _r(level + PlanTruss.lowM(el)),
            'profile': PlanTruss.profile(el).name,
            'sizeCm': PlanTruss.sizeCm(el),
            if (el.props[PlanTruss.apexDownKey] == true) 'apexDown': true,
            'pieces': PlanTruss.pieces(el, mpu).pieces,
          });
        case RigType.motor || RigType.groundSupport:
          rigging.add({
            'id': uid,
            'name': el.displayLabel,
            'cat': PlanCategory.of(el).name,
            'type': RigTypeCodec.of(el)!.name,
            'at': xy(el.position),
            'z0': level,
            'truss': el.props[PlanRigPoint.trussKey],
            'wllKg': PlanRigPoint.wllKg(el),
            if (loads[LightOverrides.uidOf(el)] case final load?)
              'loadKg': _r(load),
          });
        case RigType.scan:
          if (PlanScan.file(el) case final file?) {
            scans.add({
              'id': uid,
              'name': el.displayLabel,
              'cat': PlanCategory.of(el).name,
              'file': file,
              'format': PlanScan.format(el),
              'at': xy(el.position),
              'z0': _r(level + PlanScan.offsetZ(el)),
              'yawDeg': el.rotation,
              'scale': PlanScan.scale(el),
            });
          }
        case RigType.slab || RigType.volume:
          // Forjado o volumen (AM.2): su contorno estirado de su cota de
          // abajo a la de arriba, con su material.
          solids.add({
            'id': uid,
            'name': el.displayLabel,
            'cat': PlanCategory.of(el).name,
            'cls': PlanClass.of(el).name,
            'kind': RigTypeCodec.of(el)!.name,
            'outline': [for (final p in ArchSolid.outline(el, mpu)) xy(p)],
            if (ArchSolid.holes(el, mpu) case final hs when hs.isNotEmpty)
              'holes': [
                for (final h in hs) [for (final p in h) xy(p)],
              ],
            'z0': _r(level + ArchSolid.bottomM(el)),
            'z1': _r(level + ArchSolid.topM(el)),
            'mat': ArchSolid.material(el).id,
            if (PhotoTexture.fileOf(el) case final photo?) 'photo': photo,
            ...?_solidRoof(el, mpu, level, xy),
            ...?_linked(el),
          });
        case RigType.stair:
          // Escalera o rampa (AM.6): la malla de sus peldaños, ya en
          // metros del mundo.
          final local = ArchStair.mesh(el);
          final tris = <double>[];
          for (var k = 0; k + 2 < local.length; k += 3) {
            tris
              ..addAll(
                xy(ArchStair.toCanvas(el, Offset(local[k], local[k + 1]), mpu)),
              )
              ..add(_r(level + local[k + 2]));
          }
          stairs.add({
            'id': uid,
            'name': el.displayLabel,
            'cat': PlanCategory.of(el).name,
            'cls': PlanClass.of(el).name,
            'shape': ArchStair.shape(el).name,
            'mat': ArchStair.material(el).id,
            'tris': tris,
            ...?_linked(el),
          });
          // Su barandilla, de metal: otra pieza para Unreal.
          final rail = ArchStair.railMesh(el);
          if (rail.isNotEmpty) {
            stairs.add({
              'id': uid,
              'uid': '$uid:rail',
              'name': '${el.displayLabel} · barandilla',
              'cat': PlanCategory.of(el).name,
              'cls': PlanClass.of(el).name,
              'shape': 'rail',
              'mat': ArchStair.railMat,
              'tris': [
                for (var k = 0; k + 2 < rail.length; k += 3) ...[
                  ...xy(
                    ArchStair.toCanvas(el, Offset(rail[k], rail[k + 1]), mpu),
                  ),
                  _r(level + rail[k + 2]),
                ],
              ],
            });
          }
        case RigType.sweep:
          // Barrido (AM.5): una malla por material, cada una con su
          // nombre de pieza para Unreal (`uid:material`).
          for (final MapEntry(key: mat, value: local) in ArchSweep.mesh(
            el,
            mpu,
          ).entries) {
            final tris = <double>[];
            for (var k = 0; k + 2 < local.length; k += 3) {
              tris
                ..addAll(xy(Offset(local[k], local[k + 1])))
                ..add(_r(level + local[k + 2]));
            }
            sweeps.add({
              'id': uid,
              'uid': '$uid:$mat',
              'name': el.displayLabel,
              'cat': PlanCategory.of(el).name,
              'cls': PlanClass.of(el).name,
              'kind': ArchSweep.kind(el).name,
              'mat': mat,
              'tris': tris,
            });
          }
        case RigType.terrain:
          // Terreno (AM.7): una malla lisa por material y el agua, cada
          // una con su nombre de pieza para Unreal (`uid:material`).
          for (final MapEntry(key: mat, value: m) in ArchTerrain.mesh(
            el,
            mpu,
          ).entries) {
            final tris = <double>[];
            for (var k = 0; k + 2 < m.tris.length; k += 3) {
              tris
                ..addAll(xy(Offset(m.tris[k], m.tris[k + 1])))
                ..add(_r(level + m.tris[k + 2]));
            }
            terrains.add({
              'id': uid,
              'uid': '$uid:$mat',
              'name': el.displayLabel,
              'cat': PlanCategory.of(el).name,
              'cls': PlanClass.of(el).name,
              'mat': mat,
              'water': mat == ArchTerrain.waterMat,
              'tris': tris,
              // Como las posiciones: la y de la planta, hacia el norte.
              'norms': [
                for (var k = 0; k + 2 < m.normals.length; k += 3) ...[
                  _r(m.normals[k]),
                  _r(-m.normals[k + 1]),
                  _r(m.normals[k + 2]),
                ],
              ],
            });
          }
        case RigType.hall || RigType.section || RigType.recipe || null:
          break;
      }
      switch (el.type) {
        case ElementType.light:
          final f = _fixture(
            el,
            uid,
            mpu,
            level + groundAt(el.position),
            xy,
            ceilingAt,
          );
          if (f != null) fixtures.add(f);
        // Una pieza de rigging o de arquitectura (truss, nave, volumen…) no
        // es atrezzo, aunque su etiqueta se lea como «rectángulo».
        case ElementType.prop
            when furniture.contains(el.propType) && RigTypeCodec.of(el) == null:
          props.add({
            'id': uid,
            'name': el.customName ?? el.propType!.label,
            'cat': PlanCategory.of(el).name,
            'type': el.propType!.name,
            'at': xy(el.position),
            'z0': _r(level + groundAt(el.position)),
            'yawDeg': el.rotation,
            'sizeM': _r(LightScene.propSizeM(el)),
            'widthM': _r(LightScene.furnitureSizeM(el).width),
            'depthM': _r(LightScene.furnitureSizeM(el).depth),
            'heightM': _r(LightScene.propHeightM(el)),
            // La forma del rectángulo (CA.7–CA.8).
            if (PropBox.isBox(el)) ...{
              'shape': PropBox.shapeOf(el),
              if (PropBox.hasBottles(el)) 'bottles': true,
              // La barra curva: su eje en metros (x a lo ancho, y hacia
              // atrás) hasta la pared.
              if (PropBox.curve(el, elements, mpu) case final c?)
                'curve': {
                  'radiusM': _r(c.radiusM),
                  if (c.leftReachM case final m?) 'left': _r(m),
                  if (c.rightReachM case final m?) 'right': _r(m),
                  'path': [
                    for (final p in c.centerline) [_r(p.dx), _r(p.dy)],
                  ],
                },
            },
            'asset': ?UnrealAssetRef.of(el)?.toPayload(),
            // Miniatura 3/4 del asset (F6.20 B4): el visor la pone de cartel.
            'thumb': ?UnrealAssetRef.of(el)?.thumb34,
          });
        case ElementType.actor:
          people.add({
            'id': uid,
            'name': el.label ?? 'Actor',
            'cat': PlanCategory.of(el).name,
            'at': xy(el.position),
            'z0': _r(level + groundAt(el.position)),
            'yawDeg': _r(el.rotation),
            'pose': PlanMarks.pose(el),
            'heightM': _r(PlanMarks.heightM(el)),
            // Hacia dónde mira (como la cámara) y el alto de su asiento.
            'dir': [
              _r(math.sin(el.rotation * math.pi / 180)),
              _r(math.cos(el.rotation * math.pi / 180)),
            ],
            if (PlanSeats.of(el) case final s?)
              if (seatH[s.uid] case final h?) 'seatM': h,
          });
        case ElementType.camera:
          final rad = el.rotation * math.pi / 180;
          final sensorMm =
              (el.props['sensorWidthMm'] as num?)?.toDouble() ?? 24.89;
          cameras.add({
            'id': uid,
            'name': el.customName ?? el.cameraLabel,
            'cat': PlanCategory.of(el).name,
            'lens': ?el.lens,
            'at': xy(el.position),
            'z0': _r(level + groundAt(el.position)),
            // Altura del objetivo: la guardada o la de cámara en mano.
            'z': _r(CameraAim.heightM(el)),
            'dir': [_r(math.sin(rad)), _r(math.cos(rad))],
            // Inclinación, giro sobre su eje y foco (F6.22.4).
            'tiltDeg': CameraAim.tiltDeg(el),
            'rollDeg': CameraAim.rollDeg(el),
            'focusM': _r(CameraAim.focusM(el, elements, mpu)),
            // Su exposición: la misma que usa el fotómetro.
            // Sin ISO propio, el que expone la escena (el nativo del equipo
            // o el de Ajustes).
            'iso':
                (el.props[CameraExposure.isoKey] as num?)?.toDouble() ??
                exposure?.iso ??
                CameraExposure.settingsOf(el).iso,
            'shutterS': CameraExposure.settingsOf(el).exposureTime,
            // Para los datos del visor (como el de una ARRI).
            'fps':
                (el.props[CameraExposure.fpsKey] as num?)?.toDouble() ??
                exposure?.fps ??
                24,
            'shutterDeg':
                (el.props[CameraExposure.shutterKey] as num?)?.toDouble() ??
                exposure?.shutterDeg ??
                180,
            'nd': CameraExposure.settingsOf(el).ndStops,
            'tStop': CameraExposure.stopOf(el, stop),
            'hfovDeg': _r(
              cameraFovDegrees(
                    el.lens,
                    sensorWidthMm: cameraFrameWidthMm(el.props),
                  ) ??
                  40,
            ),
            'sensorMm': sensorMm,
            'sensorHeightMm': ?(el.props['sensorHeightMm'] as num?)?.toDouble(),
            'squeeze': ?(el.props[kLensSqueezeKey] as num?)?.toDouble(),
            // La cobertura de la lente (UI.14): su círculo y el modo.
            'imageCircleMm': ?PlanLensCoverage.circleOf(el),
            'sensorMode': ?(el.props[PlanLensCoverage.modeKey] as String?),
            // El sensor entero, si el modo recorta, y lo que graba (UI.16).
            if (PlanLensCoverage.fullSensorOf(el) case (final fw, final fh))
              'sensorFull': [_r(fw), _r(fh)],
            'modePx': ?(el.props[PlanLensCoverage.pixelsKey] as String?),
            'asset': ?UnrealAssetRef.of(el)?.toPayload(),
          });
        default:
          break;
      }
    }
    out
      ..['walls'] = walls
      ..['surfaces'] = surfaces
      ..['solids'] = solids
      ..['stairs'] = stairs
      ..['sweeps'] = sweeps
      ..['terrains'] = terrains
      ..['drapes'] = drapes
      ..['pillars'] = pillars
      ..['trusses'] = trusses
      ..['rigging'] = rigging
      ..['fixtures'] = fixtures
      ..['people'] = people
      ..['cameras'] = cameras
      ..['scans'] = scans
      ..['props'] = props
      ..['grip'] = [
        for (final (i, el) in elements.indexed)
          if (PlanGrip.isGrip(el)) _gripPanel(el, idOf(el, i), mpu, xy),
      ]
      ..['soft'] = _softSources(elements, mpu, ambient, xy)
      ..['assets'] = [
        for (final (i, el) in elements.indexed) ?_asset(el, idOf(el, i), mpu),
      ];
    final rooms = _rooms(litScene().rooms, elements, fixtures, mpu, xy);
    // El rebote va por salas (R.3), también en un plató o sin techo.
    out['rooms'] = [for (final (room, _) in rooms) room];
    if (ambient != null && !(environment?.isStudio ?? false)) {
      out['ceilings'] = [
        for (final (room, drawn) in rooms)
          if (room['roofed'] == true && !drawn)
            {'outline': room['outline'], 'z': room['z']},
      ];
    }
    out['materials'] = materialsOf(out);
    return out;
  }

  /// Las salas cerradas por paredes, y si su techo ya es una pieza dibujada
  /// (nave o forjado). A las demás el visor les pone el que el fotómetro da
  /// por puesto: sin él, el cielo entraría por arriba.
  static List<(Map<String, dynamic>, bool)> _rooms(
    List<SceneRoom> rooms,
    List<PlanElement> elements,
    List<Map<String, dynamic>> fixtures,
    double mpu,
    List<double> Function(Offset) xy,
  ) {
    final slabs = elements.where(ArchSolid.isSlab).toList();
    final halls = elements.where(PlanHall.isHall).toList();
    bool drawn(SceneRoom room) {
      final p = room.room.interiorPoint;
      return slabs.any(
            (s) =>
                PlanLevel.of(s) + ArchSolid.bottomM(s) > 1.8 &&
                ArchSolid.contains(s, p, mpu),
          ) ||
          halls.any(
            (h) =>
                PlanHall.recipeOf(h)?.contains((p - h.position) * mpu) ?? false,
          );
    }

    return [
      for (final room in rooms)
        (
          {
            'roofed': room.roofed,
            'floor': _r(room.groundM),
            'outline': [for (final p in room.room.polygon) xy(p)],
            // Por encima de lo que cuelga dentro, para no taparlo.
            'z': _r(
              fixtures
                  .where((f) {
                    final at = f['pos'] as List;
                    return room.room.contains(
                      Offset((at[0] as num) / mpu, -(at[1] as num) / mpu),
                    );
                  })
                  .fold(
                    room.groundM + room.ceilingM,
                    (z, f) => math.max(
                      z,
                      ((f['pos'] as List)[2] as num).toDouble() + 0.15,
                    ),
                  ),
            ),
          },
          drawn(room),
        ),
    ];
  }

  /// La cubierta de un volumen (AM.3): el alero, su material y la malla
  /// ya en metros del mundo (cubierta y hastiales), en triángulos.
  static Map<String, dynamic>? _solidRoof(
    PlanElement el,
    double mpu,
    double level,
    List<double> Function(Offset) xy,
  ) {
    final roof = ArchSolid.roof(el);
    if (roof == null) return null;
    final eave = level + ArchSolid.heightM(el);
    final mesh = roof.mesh(ArchSolid.outlineM(el));
    List<double> world(List<double> local) {
      final out = <double>[];
      for (var i = 0; i + 2 < local.length; i += 3) {
        out
          ..addAll(
            xy(ArchSolid.toCanvas(el, Offset(local[i], local[i + 1]), mpu)),
          )
          ..add(_r(eave + local[i + 2]));
      }
      return out;
    }

    return {
      'eave': _r(eave),
      'roof': roof.kind.name,
      'roofMat': (ArchMaterials.byId(roof.mat) ?? ArchSolid.material(el)).id,
      'roofTris': world(mesh.roof),
      'gableTris': world(mesh.gables),
    };
  }

  /// Los materiales de la biblioteca (AM.1) que usa la escena, por `id`:
  /// el visor y el glTF de Unreal los construyen una vez.
  static Map<String, dynamic> materialsOf(Map<String, dynamic> scene) {
    final used = <String>{};
    for (final k in const [
      'walls',
      'surfaces',
      'drapes',
      'halls',
      'solids',
      'stairs',
      'sweeps',
      'terrains',
    ]) {
      for (final item in (scene[k] as List?) ?? const []) {
        if (item is! Map) continue;
        for (final key in const ['mat', 'matB', 'floorMat', 'roofMat']) {
          if (item[key] case final String id) used.add(id);
        }
      }
    }
    if (scene['environment'] case {'groundMat': final String id}) used.add(id);
    final links = UnrealLibrary.instance.materialPaths;
    return {
      for (final id in used.toList()..sort())
        if (ArchMaterials.byId(id) case final m?)
          id: {
            ...m.toScene(),
            // AM.U2: en Unreal lo hace este material de Fab, Megascans o
            // del proyecto.
            'unreal': ?links[id],
          },
    };
  }

  /// Un negro, corte, rebote, marco o palio como panel a su tamaño (F6.22.2):
  /// centrado en su sitio, girado con su tramo, de su alto y a su altura.
  static Map<String, dynamic> _gripPanel(
    PlanElement el,
    String uid,
    double mpu,
    List<double> Function(Offset) xy,
  ) {
    final span = PlanGrip.span(el, mpu);
    final (rgb, opacity) = switch (el.lightType) {
      LightType.flag || LightType.cutter => (0x111111, 1.0),
      LightType.bounce => (0xf4f4f0, 1.0),
      LightType.diffusionFrame => (0xf2f2f2, 0.45),
      LightType.net => (0x2a2a2a, 0.5),
      _ => (0xffa040, 0.35),
    };
    return {
      'id': uid,
      'name': el.displayLabel,
      'type': el.lightType!.dbValue,
      'at': xy(el.position),
      'z0': PlanLevel.of(el),
      'bottom': _r(span.bottom),
      'top': _r(span.top),
      'widthM': _r(PlanGrip.widthM(el, mpu)),
      'yawDeg': el.rotation,
      // Inclinación desde la vertical, alto y centro (F6.22.1).
      'tiltDeg': PlanGrip.tiltDeg(el),
      'heightM': _r(PlanGrip.heightM(el, mpu)),
      'centreM': _r(PlanGrip.centreM(el, mpu)),
      'rgb': rgb,
      'opacity': opacity,
      'format': ?PlanGrip.formatOf(el)?.name,
    };
  }

  /// La luz que sale de las telas y los rebotes, tal como la calcula el
  /// motor de luz (la que sale en el fotómetro): el 3D y Unreal la
  /// encienden como fuentes blandas (F6.22.2).
  static List<Map<String, dynamic>> _softSources(
    List<PlanElement> elements,
    double mpu,
    PlanAmbient? ambient,
    List<double> Function(Offset) xy,
  ) {
    final hasCloth = elements.any(
      (el) =>
          el.type == ElementType.light &&
          (el.lightType == LightType.diffusionFrame ||
              el.lightType == LightType.bounce),
    );
    if (!hasCloth) return const [];
    final scene = LightScene.from(
      elements,
      metersPerUnit: mpu,
      ambient: ambient,
    );
    final out = <Map<String, dynamic>>[];
    final count = <String, int>{};
    for (final light in scene.lights) {
      final el = light.surface?.element;
      if (el == null ||
          (el.lightType != LightType.diffusionFrame &&
              el.lightType != LightType.bounce)) {
        continue;
      }
      final uid = idOf(el, elements.indexOf(el));
      final n = count[uid] = (count[uid] ?? 0) + 1;
      final surface = light.surface!;
      out.add({
        'id': '$uid#luz$n',
        'name': light.label,
        'pos': [...xy(light.position), _r(light.z)],
        // La cara por la que sale, con los ejes de la escena: en horizontal
        // o, si cae desde arriba, con su ángulo.
        'dir': light.overheadM == null
            ? [_r(light.aim.dx), _r(-light.aim.dy), 0.0]
            : [
                _r(light.aim.dx * math.sin(light.tiltDeg * math.pi / 180)),
                _r(-light.aim.dy * math.sin(light.tiltDeg * math.pi / 180)),
                _r(-math.cos(light.tiltDeg * math.pi / 180)),
              ],
        'cd': _r(light.source.candela),
        'beamDeg': _r(light.source.beamDeg),
        'cct': _r(light.source.cct),
        'rgb': ?light.source.rgb,
        'widthM': _r(light.source.sizeM),
        'heightM': _r(surface.heightM - surface.baseM),
        'tilted': light.overheadM != null,
      });
    }
    return out;
  }

  /// Lo demás que tiene asset de Unreal (F6.20 B2): paredes, puertas y
  /// ventanas (en el centro del tramo, orientadas con él), actores, grip,
  /// pilares, rigging y truss. Focos, cámaras y atrezzo lo llevan en su
  /// propia lista.
  static Map<String, dynamic>? _asset(PlanElement el, String uid, double mpu) {
    final ref = UnrealAssetRef.of(el);
    if (ref == null) return null;
    if (el.type == ElementType.camera ||
        (el.type == ElementType.light && LightBeam.emits(el.lightType)) ||
        (el.type == ElementType.prop &&
            furniture.contains(el.propType) &&
            RigTypeCodec.of(el) == null)) {
      return null;
    }
    var at = el.position;
    var yaw = el.rotation;
    Offset? from, to;
    if (PlanSegment.isSegment(el)) {
      from = PlanSegment.pointAt(el, 0);
      to = PlanSegment.pointAt(el, 1);
    } else if (PlanTruss.isTruss(el)) {
      from = PlanTruss.start(el);
      to = PlanTruss.end(el);
    } else if (PlanOpening.isOpening(el)) {
      // Una puerta o una ventana: a lo largo de su pared.
      (from, to) = PlanOpening.span(el);
    } else if (ArchSolid.isSolid(el) && ArchSolid.outlineM(el).isNotEmpty) {
      // Un volumen: en el centro de su caja, no en su punto de anclaje.
      final pts = ArchSolid.outlineM(el);
      final xs = pts.map((p) => p.dx), ys = pts.map((p) => p.dy);
      final c = Offset(
        (xs.reduce(math.max) + xs.reduce(math.min)) / 2,
        (ys.reduce(math.max) + ys.reduce(math.min)) / 2,
      );
      at = ArchSolid.toCanvas(el, c, mpu);
    }
    if (from != null && to != null) {
      at = (from + to) / 2;
      final d = to - from;
      // Hacia dónde va el tramo, con el giro de la planta: (sin r, cos r)
      // con la y al revés que el lienzo.
      yaw = (math.atan2(d.dx, -d.dy) * 180 / math.pi + 360) % 360;
    }
    final fit = UnrealAssetRef.fits(el) ? fitOf(el, mpu) : null;
    return {
      'id': uid,
      'name': el.displayLabel,
      'cat': PlanCategory.of(el).name,
      'at': [_r(at.dx * mpu), _r(-at.dy * mpu)],
      'z0': _r(PlanLevel.of(el) + (fit?.zM ?? 0)),
      'yawDeg': _r(yaw),
      if (from != null && to != null) 'lengthM': _r((to - from).distance * mpu),
      // AM.U2: el asset se ajusta a las medidas de la pieza.
      if (fit != null) 'fitM': [for (final v in fit.sizeM) _r(v)],
      'asset': ref.toPayload(),
    };
  }

  /// Una pieza que en Unreal hace un asset (AM.U2): IRIS la sigue
  /// dibujando, pero no va en la estructura, para que no salga dos veces.
  static Map<String, dynamic>? _linked(PlanElement el) =>
      UnrealAssetRef.has(el) ? const {'linked': true} : null;

  /// Las medidas a las que se ajusta en Unreal el asset de una pieza de
  /// arquitectura (AM.U2), en metros y en los ejes de la pieza: a lo largo
  /// de hacia donde mira (en un tramo, su largo), de lado y en alto; un 0
  /// deja ese eje a su tamaño. `zM`: a qué altura sobre su nivel empieza.
  /// `null` si la pieza no tiene medidas a las que ajustarse.
  static ({List<double> sizeM, double zM})? fitOf(PlanElement el, double mpu) {
    if (PlanOpening.isOpening(el)) {
      final sill = PlanOpening.sill(el);
      return (
        sizeM: [
          PlanOpening.width(el) * mpu,
          0,
          math.max(0.1, PlanOpening.head(el) - sill),
        ],
        zM: sill,
      );
    }
    if (PlanSegment.isSegment(el) &&
        PlanSegment.kind(el) == PlanSegment.kindWall) {
      final from = PlanSegment.pointAt(el, 0), to = PlanSegment.pointAt(el, 1);
      return (
        sizeM: [
          (to - from).distance * mpu,
          PlanSegment.thicknessM(el),
          PlanSegment.maxTopM(el) ?? PlanSegment.heightM(el) ?? defaultWallM,
        ],
        zM: 0,
      );
    }
    if (PlanPillar.isPillar(el)) {
      final s = PlanPillar.sizeM(el);
      return (sizeM: [s, s, PlanPillar.heightM(el)], zM: 0);
    }
    if (ArchSolid.isSolid(el)) {
      final s = ArchSolid.sizeM(el);
      if (s.isEmpty) return null;
      // Con giro 0 la pieza mira hacia arriba de la planta: su fondo va a
      // lo largo de hacia donde mira.
      return (
        sizeM: [s.height, s.width, ArchSolid.topM(el) - ArchSolid.bottomM(el)],
        zM: ArchSolid.bottomM(el),
      );
    }
    return null;
  }

  /// El atrezzo que tiene cuerpo (lo demás de [PropType] son colinas,
  /// fotómetros o piezas de pared).
  static const furniture = {
    PropType.table,
    PropType.chair,
    PropType.rectangle,
    PropType.sofa,
    PropType.bed,
    PropType.tree,
    PropType.rock,
    PropType.vehicle,
  };

  /// Asset de Unreal (Fab, Megascans o propio) que hace de esta pieza en
  /// Unreal; en IRIS queda un sustituto con sus medidas. Ver
  /// [UnrealAssetRef], que también lee esta clave de antes.
  static const unrealAssetKey = UnrealAssetRef.legacyKey;

  /// Identificador de un elemento en la escena: su `uid`, que todos llevan
  /// desde F6.20 (`LightOverrides.ensureUids` al cargar y al guardar). La
  /// posición en la lista queda solo como red de seguridad.
  static String idOf(PlanElement el, int index) =>
      LightOverrides.uidOf(el) ?? 'n$index';

  /// La pose de un actor o una cámara para la animación del visor (UI.14):
  /// dónde está y hacia dónde mira, como en la escena.
  static Map<String, Object> poseOf(
    PlanElement posed,
    String id,
    double metersPerUnit,
  ) => {
    'id': id,
    'at': [
      _r(posed.position.dx * metersPerUnit),
      _r(-posed.position.dy * metersPerUnit),
    ],
    'dir': [
      _r(math.sin(posed.rotation * math.pi / 180)),
      _r(math.cos(posed.rotation * math.pi / 180)),
    ],
  };

  // ── Del 3D a la planta ──────────────────────────────────────────────────

  /// Un desplazamiento del 3D (metros, y al revés que el lienzo) en
  /// unidades del lienzo.
  static Offset canvasDelta(double dx, double dy, double metersPerUnit) =>
      Offset(dx / metersPerUnit, -dy / metersPerUnit);

  /// La cámara pilotada desde su visor en el 3D (ST.4): [x] e [y] en metros
  /// del 3D, [h] la altura del objetivo sobre su suelo, el rumbo como el
  /// giro de la planta (0 al norte) y la inclinación. Su recorrido, si
  /// tiene, la acompaña. Devuelve si ha cambiado algo.
  static bool applyCamPose(
    PlanElement el, {
    required double x,
    required double y,
    required double h,
    required double yawDeg,
    required double tiltDeg,
    required double metersPerUnit,
  }) {
    if (el.type != ElementType.camera) return false;
    double r(double v, int digits) => double.parse(v.toStringAsFixed(digits));
    final to = Offset(x / metersPerUnit, -y / metersPerUnit);
    final delta = to - el.position;
    final yaw = r((yawDeg % 360 + 360) % 360, 2);
    final height = r(h.clamp(0.05, 60.0), 3);
    final tilt = r(tiltDeg.clamp(-90.0, 90.0), 2);
    final same =
        delta.distance * metersPerUnit < 0.005 &&
        (yaw - el.rotation).abs() < 0.05 &&
        (height - CameraAim.heightM(el)).abs() < 0.005 &&
        (tilt - CameraAim.tiltDeg(el)).abs() < 0.05;
    if (same) return false;
    el
      ..position = to
      ..rotation = yaw
      ..pathPoints = [for (final p in el.pathPoints) p + delta];
    el.props[PlanLight.heightKey] = height;
    el.props[CameraAim.tiltKey] = tilt;
    return true;
  }

  /// Mueve un elemento lo que se ha arrastrado en el 3D. Un motor o una
  /// torre se quedan en su truss: se deslizan a lo largo de él. Devuelve si
  /// se ha movido algo.
  static bool moveBy(
    PlanElement el,
    double dx,
    double dy,
    List<PlanElement> elements,
    double metersPerUnit,
  ) {
    if (PlanSegment.isSegment(el)) return false;
    final target = el.position + canvasDelta(dx, dy, metersPerUnit);
    if (PlanRigPoint.isRigPoint(el)) {
      final uid = el.props[PlanRigPoint.trussKey];
      final truss = elements
          .where((t) => PlanTruss.isTruss(t) && LightOverrides.uidOf(t) == uid)
          .firstOrNull;
      if (truss != null) {
        final hit = TrussMagnet.nearest(target, [
          truss,
        ], within: double.infinity)!;
        el
          ..position = hit.point
          ..props[PlanRigPoint.alongKey] =
              hit.t * PlanTruss.length(truss) * metersPerUnit;
        return true;
      }
    }
    el.position = target;
    if (PlanTruss.isTruss(el)) return true;
    el.pathPoints = [
      for (final p in el.pathPoints) p + canvasDelta(dx, dy, metersPerUnit),
    ];
    return true;
  }

  /// Apunta una luz a un punto del 3D (metros): su giro en planta y, si
  /// cuelga, su inclinación desde la vertical.
  /// Huella de la estructura del set (F6.21.3): paredes y huecos, telas,
  /// pilares, truss, rigging y naves. Mover un foco o una cámara no la
  /// cambia; mover una pared, sí. `null` si no hay estructura.
  static String? structureKey(Map<String, dynamic> scene) {
    const kinds = [
      'walls',
      'drapes',
      'pillars',
      'trusses',
      'rigging',
      'halls',
      'solids',
      'stairs',
      'sweeps',
      'terrains',
    ];
    final parts = {
      for (final k in kinds)
        if ((scene[k] as List?)?.isNotEmpty ?? false) k: scene[k],
    };
    if (parts.isEmpty) return null;
    final hash = sha1.convert(utf8.encode(jsonEncode(parts))).toString();
    return hash.substring(0, 16);
  }

  /// La exposición para el 3D y Unreal: la de la cámara a [stop]. `ev100`
  /// es la del fotómetro (N² = E · ISO · t / C, con el ND) y `scale` lo que
  /// multiplica la luminancia (cd/m²) para que el gris medio de lo bien
  /// expuesto quede en el gris medio de la imagen: 1 / (1,2 · 2^EV100).
  static Map<String, dynamic> exposureOf(ExposureSettings e, double stop) {
    final t = e.exposureTime;
    final ev100 =
        math.log(stop * stop / t) / math.ln2 -
        math.log(e.iso / 100) / math.ln2 +
        e.ndStops;
    return {
      'iso': e.iso,
      'shutterS': t,
      'tStop': stop,
      'nd': e.ndStops,
      'ev100': (ev100 * 100).round() / 100,
      'scale': 1 / (1.2 * math.pow(2, ev100)),
    };
  }

  static void aimAt(
    PlanElement light,
    double x,
    double y,
    double z,
    double metersPerUnit,
  ) {
    final px = light.position.dx * metersPerUnit;
    final py = -light.position.dy * metersPerUnit;
    final hx = x - px, hy = y - py;
    final horizontal = math.sqrt(hx * hx + hy * hy);
    if (horizontal > 0.01) {
      // En el visor el eje del haz es (sin r, cos r).
      final deg = math.atan2(hx, hy) * 180 / math.pi;
      light.rotation = (deg % 360 + 360) % 360;
    }
    // La inclinación, para cualquier montaje: del foco al punto.
    final rise = z - (PlanLevel.of(light) + PlanLight.heightOf(light));
    PlanLight.setElevation(
      light,
      math.atan2(rise, math.max(horizontal, 0.001)) * 180 / math.pi,
    );
  }

  /// El sol: hacia dónde está (vector unitario con los ejes del visor),
  /// cuánta luz da y de qué color.
  static Map<String, dynamic> _sun(PlanAmbient a) {
    final az = a.sunAzimuth * math.pi / 180;
    final el = a.sunElevation.clamp(2.0, 89.0) * math.pi / 180;
    // En el lienzo el sol está hacia (sin az, −cos az); en el visor la y va
    // al revés.
    return {
      'dir': [
        _r(math.sin(az) * math.cos(el)),
        _r(math.cos(az) * math.cos(el)),
        _r(math.sin(el)),
      ],
      'lux': a.condition.sunLux,
      'cct': a.condition.sunCct,
      'skyLux': a.skyLux,
    };
  }

  static double _r(double v) => (v * 1000).roundToDouble() / 1000;

  static Map<String, dynamic> _hall(
    String uid,
    PlanElement el,
    HallRecipe r,
    double mpu,
  ) {
    // La cubierta se manda muestreada: una rejilla de alturas recortada al
    // perímetro. Así el visor no repite la geometría de la receta.
    final poly = r.polygon(stepM: 0.5);
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final p in poly) {
      minX = math.min(minX, p.dx);
      maxX = math.max(maxX, p.dx);
      minY = math.min(minY, p.dy);
      maxY = math.max(maxY, p.dy);
    }
    const cell = 0.5;
    final nx = math.max(2, ((maxX - minX) / cell).ceil());
    final ny = math.max(2, ((maxY - minY) / cell).ceil());
    final z = <double>[];
    for (var j = 0; j <= ny; j++) {
      for (var i = 0; i <= nx; i++) {
        final p = Offset(
          minX + (maxX - minX) * i / nx,
          minY + (maxY - minY) * j / ny,
        );
        z.add(_r(r.roofAt(p)));
      }
    }
    final origin = el.position * mpu;
    List<double> m(Offset p) => [_r(origin.dx + p.dx), _r(-(origin.dy + p.dy))];
    return {
      'id': uid,
      'cls': PlanClass.architecture.name,
      'floorMat':
          ArchMaterials.byId(
            el.props[ArchMaterials.hallFloorKey] as String?,
          )?.id ??
          ArchMaterials.defaultHallFloor,
      if (ArchMaterials.byId(el.props[ArchMaterials.hallRoofKey] as String?)
          case final roof? when r.roof != HallRoof.tensile)
        'roofMat': roof.id,
      'z0': r.levelM,
      'eaveM': r.eaveM,
      'roof': r.roof.name,
      'outline': [for (final p in poly) m(p)],
      // Fila j recorre la y del lienzo hacia abajo: en el visor, hacia -y.
      'roofGrid': {
        'origin': m(Offset(minX, minY)),
        'stepX': _r((maxX - minX) / nx),
        'stepY': _r(-(maxY - minY) / ny),
        'nx': nx,
        'ny': ny,
        'z': z,
      },
    };
  }

  static Map<String, dynamic> _wall(
    PlanElement el,
    String id,
    List<PlanElement> openings,
    double mpu,
    double level,
    List<double> Function(Offset) xy,
    double? Function(String?, Offset) roofAt, {
    // Para una fachada de calle (CA.6): su línea, su alto y su grosor.
    List<Offset>? points,
    double? heightM,
    double? thickM,
    String? name,
    WallOutline? joint,
  }) {
    final steps = PlanSegment.curve(el) == 0 ? 1 : 16;
    // Perfil propio (AM.4): un punto más en el pico del hastial.
    final profiled = points == null && PlanSegment.hasProfile(el);
    final ts = <double>{
      for (var k = 0; k <= steps; k++) k / steps,
      if (profiled) ...PlanSegment.profileTs(el),
    }.toList()..sort();
    final pts = points ?? [for (final t in ts) PlanSegment.pointAt(el, t)];
    final cum = <double>[0];
    for (var k = 1; k < pts.length; k++) {
      cum.add(cum.last + (pts[k] - pts[k - 1]).distance);
    }
    final hallUid = PlanHall.hallUidOf(el);
    final fixed =
        heightM ?? (el.props[PlanPillar.heightKey] as num?)?.toDouble();
    final tops = profiled
        ? [for (final t in ts) _r(PlanSegment.topAtM(el, t)!)]
        : [
            for (final p in pts)
              _r(roofAt(hallUid, p) ?? fixed ?? defaultWallM),
          ];
    final holes = <Map<String, dynamic>>[];
    for (final o in openings) {
      // Un hueco de otra planta (AM.8) no es de esta pared.
      if ((PlanLevel.of(o) - level).abs() > 0.05) continue;
      // Dónde cae el centro del hueco sobre la pared.
      var best = double.infinity, along = 0.0;
      for (var k = 1; k < pts.length; k++) {
        final a = pts[k - 1], ab = pts[k] - a;
        final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
        if (len2 == 0) continue;
        final t =
            (((o.position.dx - a.dx) * ab.dx + (o.position.dy - a.dy) * ab.dy) /
                    len2)
                .clamp(0.0, 1.0);
        final d = (o.position - (a + ab * t)).distance;
        if (d < best) {
          best = d;
          along = cum[k - 1] + (cum[k] - cum[k - 1]) * t;
        }
      }
      if (best > _openingTolerance) continue;
      final half = PlanOpening.width(o) / 2;
      holes.add({
        'from': _r(math.max(0, along - half) * mpu),
        'to': _r(math.min(cum.last, along + half) * mpu),
        'sill': PlanOpening.sill(o),
        'head': PlanOpening.head(o),
        // Arco (AM.4): la clave es `head`; arranca `rise` más abajo.
        if (PlanOpening.arch(o) case final arch?) ...{
          'arch': arch,
          'rise': _r(PlanOpening.archRiseM(o, mpu)),
        },
        ...?_linked(o),
        'kind': PlanOpening.isWindow(o)
            ? 'window'
            : PlanOpening.isDoor(o)
            ? 'door'
            : 'gap',
        if (PlanOpening.isWindow(o) && !PlanOpening.solidLeaves(o))
          'glass': true,
        // El marco y las hojas (CA.2): una puerta cerrada se ve cerrada.
        if (PlanOpening.isDoor(o) || PlanOpening.isWindow(o)) ...{
          'span': [
            ...xy(PlanOpening.span(o).$1),
            ...xy(PlanOpening.span(o).$2),
          ],
          'leaves': [
            if (PlanOpening.isDoor(o) || PlanOpening.solidLeaves(o))
              for (final (h, e) in PlanOpening.leaves(o, includeClosed: true))
                [...xy(h), ...xy(e)],
          ],
        },
      });
    }
    holes.sort((a, b) => (a['from'] as double).compareTo(b['from'] as double));
    return {
      'id': id,
      'name': name ?? el.displayLabel,
      'cat': PlanCategory.of(el).name,
      'points': [for (final p in pts) xy(p)],
      'z0': level,
      'tops': tops,
      'thick': _r(thickM ?? PlanSegment.thicknessM(el)),
      // Lo que se alarga cada cara en sus extremos para unirse a la pared
      // vecina: [inicio izq., inicio der., final izq., final der.].
      if (joint != null && joint.extendM.any((v) => v.abs() > 1e-4))
        'ext': [for (final v in joint.extendM) _r(v)],
      'openings': holes,
      // La foto de la localización enderezada sobre su cara (ST.2).
      if (PhotoTexture.fileOf(el) case final photo?) 'photo': photo,
      // Solo si se le ha elegido material: sin él, el color neutro de siempre.
      if (el.props[LightScene.materialKey] case final String material)
        'rgb': SurfaceMaterial.byId(material, kWallMaterials).albedoRgb,
      // El de la biblioteca (AM.1): textura y PBR en `materials`.
      if (ArchMaterials.ofWall(el) case final m?) ...{
        'mat': m.id,
        'rgb': m.albedoRgb,
      },
      // La otra cara, de otro material (AM.4).
      if (WallFaces.isTwoSided(el)) 'matB': WallFaces.back(el)!.id,
      // Para Unreal (AM.U1): cada pieza, un actor con su clase y su `id`.
      'cls': PlanClass.of(el).name,
    };
  }

  static Map<String, dynamic> _drape(
    PlanElement el,
    String id,
    double mpu,
    double level,
    List<double> Function(Offset) xy,
  ) {
    final c = PlanDrape.catenary(el, mpu);
    final n = math.max(8, (c.span * 6).ceil());
    final mat = PlanDrape.material(el);
    final color = PlanDrape.color(el);
    return {
      'id': id,
      'name': el.displayLabel,
      'cat': PlanCategory.of(el).name,
      'z0': level,
      'material': mat.id,
      'mat': 'drape-${mat.id}',
      'cls': PlanClass.rigging.name,
      'color':
          '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
      'transmission': mat.transmission,
      'fullness': PlanDrape.fullness(el),
      'sagM': _r(c.sag),
      'ropeM': _r(c.rope),
      'samples': [
        for (var k = 0; k <= n; k++)
          {
            'p': xy(PlanSegment.pointAt(el, k / n)),
            'top': _r(PlanDrape.topAt(el, k / n, c)),
            'bottom': _r(PlanDrape.bottomAt(el, k / n, c)),
          },
      ],
    };
  }

  /// Forma del aparato en el 3D (CA.3): tubo, panel, caja de luz,
  /// práctica o el foco de siempre.
  static String shapeOf(PlanElement el) => switch (el.lightType) {
    LightType.floSingle => 'tube',
    LightType.flo2Tubes ||
    LightType.flo4Tubes ||
    LightType.lightPanel ||
    LightType.led1x1 => 'panel',
    LightType.softbox || LightType.octagon || LightType.chimera => 'softbox',
    LightType.practical => StreetLamp.isOn(el) ? 'lamp' : 'practical',
    _ => 'can',
  };

  /// Largo de un tubo: el que se le ponga, el del catálogo o 1,2 m.
  static double tubeLengthM(PlanElement el, PlanLight? light) {
    final own = (el.props[PlanLight.sizeKey] as num?)?.toDouble();
    return PlanLight.tubeLengthFor(own ?? light?.source.sizeM);
  }

  static Map<String, dynamic>? _fixture(
    PlanElement el,
    String id,
    double mpu,
    double level,
    List<double> Function(Offset) xy,
    double? Function(Offset) ceilingAt,
  ) {
    final type = el.lightType;
    if (type == null || type == LightType.sun) return null;
    // Negros, telas, palios y rebotes no alumbran por sí mismos: van como
    // paneles (`grip`), no con cuerpo de foco.
    if (PlanGrip.isGrip(el)) return null;
    final beam = LightBeam.of(el);
    final rad = el.rotation * math.pi / 180;
    // Hacia dónde mira en planta, con los ejes del visor.
    final hx = math.sin(rad), hy = math.cos(rad);
    // Colgada sin altura propia: al techo de su recinto, como en el motor
    // de luz; con altura, sin atravesarlo.
    var h = PlanLight.heightOf(el);
    if (PlanLight.isOverhead(el) && TrussMagnet.trussUidOf(el) == null) {
      if (ceilingAt(el.position) case final c?) {
        h = el.props[PlanLight.heightKey] == null ? c : math.min(h, c);
      }
    }
    final z = level + h;
    // Paneo (el giro en planta) e inclinación desde la horizontal (F6.21.5),
    // igual para cualquier montaje.
    final tilt = PlanLight.elevationOf(el) * math.pi / 180;
    final dx = math.cos(tilt) * hx;
    final dy = math.cos(tilt) * hy;
    final dz = math.sin(tilt);
    // Apunta al suelo si llega; si no, a lo que alcanza el haz.
    final reach = (beam?.reach ?? 300) * mpu;
    // Una farola llega siempre al suelo.
    final t = dz < -0.02
        ? (StreetLamp.isOn(el)
              ? (z - level) / -dz
              : math.min((z - level) / -dz, reach))
        : reach;
    final p = xy(el.position);
    final light = PlanLight.of(el);
    return {
      'id': id,
      // «Principal · ARRI SkyPanel S60», o lo que tenga.
      'name': el.fullLabel,
      'cat': PlanCategory.of(el).name,
      'type': type.dbValue,
      // La forma del aparato en 3D (CA.3).
      'shape': shapeOf(el),
      if (shapeOf(el) == 'tube') ...{
        'lengthM': _r(tubeLengthM(el, light)),
        // De pie, o tumbado a lo largo de la pared (de lado al paneo).
        'axis': LightWallMount.tubeHorizontal(el)
            ? [_r(hy), _r(-hx), 0.0]
            : [0.0, 0.0, 1.0],
      },
      if (LightWallMount.isOn(el)) 'mount': PlanLight.mountWall,
      // La farola: de brazo, hacia la pared que tiene detrás; de báculo,
      // hasta el suelo.
      if (StreetLamp.isOn(el)) ...{
        'lampStyle': StreetLamp.isPole(el) ? 'pole' : 'arm',
        'back': [_r(-hx), _r(-hy)],
        'ground': _r(level),
      },
      'pos': [p[0], p[1], _r(z)],
      'aim': [_r(p[0] + dx * t), _r(p[1] + dy * t), _r(z + dz * t)],
      'beamDeg': beam?.spread ?? 360,
      'ies': ?PlanLight.iesCurveOf(el),
      'cct': beam?.cct ?? 3200,
      'rgb': ?beam?.rgb,
      'watts': ?light?.watts,
      'on': beam != null && !beam.off,
      // Lo que llega a la escena, con regulación, difusiones y gelatinas:
      // candelas en el eje, haz, color y tamaño de lo que emite. Es lo que
      // usan el motor de luz de IRIS y Unreal (IRIS Stage Link).
      if (light != null)
        'source': {
          'cd': _r(light.source.candela),
          'beamDeg': _r(light.source.beamDeg),
          'cct': _r(light.source.cct),
          'sizeM': _r(light.source.sizeM),
        },
      if (TrussMagnet.trussUidOf(el) != null)
        'truss': TrussMagnet.trussUidOf(el),
      'asset': ?UnrealAssetRef.of(el)?.toPayload(),
    };
  }
}
