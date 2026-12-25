import '../../features/camera_plan/shot_route.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart'
    show BooleanExpressionOperators, InsertMode, OrderingTerm, Value, Variable;

import '../../shared/visual_bible/bible_image_links.dart';
import '../database/app_database.dart';
import '../database/shoot_uids.dart';
import 'media_entity_keys.dart';
import 'media_slots.dart';
import 'material_bundle.dart';
import 'notebook_bundle.dart';
import 'rental_bundle.dart';

int? bundleInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

int bundleIntOr(dynamic value, int fallback) => bundleInt(value) ?? fallback;

/// El `uid` que trae el bundle; si no lo trae (bundles anteriores a B1), la
/// fila recibe uno nuevo.
Value<String?> bundleUid(dynamic value) =>
    value is String && value.isNotEmpty ? Value(value) : const Value.absent();

DateTime? bundleDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value);
  return null;
}

/// Resumen cuantitativo del contenido de un proyecto.
class ContentSyncSummary {
  final int sceneCount;
  final int shotCount;
  final int locationSiteCount;
  final int locationSetCount;
  final int shootDocumentCount;
  final int equipmentCount;

  const ContentSyncSummary({
    this.sceneCount = 0,
    this.shotCount = 0,
    this.locationSiteCount = 0,
    this.locationSetCount = 0,
    this.shootDocumentCount = 0,
    this.equipmentCount = 0,
  });

  bool get isEmpty =>
      sceneCount == 0 &&
      shotCount == 0 &&
      locationSiteCount == 0 &&
      locationSetCount == 0 &&
      shootDocumentCount == 0 &&
      equipmentCount == 0;

  @override
  bool operator ==(Object other) =>
      other is ContentSyncSummary &&
      other.sceneCount == sceneCount &&
      other.shotCount == shotCount &&
      other.locationSiteCount == locationSiteCount &&
      other.locationSetCount == locationSetCount &&
      other.shootDocumentCount == shootDocumentCount &&
      other.equipmentCount == equipmentCount;

  @override
  int get hashCode => Object.hash(
    sceneCount,
    shotCount,
    locationSiteCount,
    locationSetCount,
    shootDocumentCount,
    equipmentCount,
  );

  String get label =>
      '$sceneCount escenas · $shotCount planos · $locationSetCount sets · $shootDocumentCount docs';

  factory ContentSyncSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ContentSyncSummary();
    return ContentSyncSummary(
      sceneCount: bundleIntOr(json['sceneCount'], 0),
      shotCount: bundleIntOr(json['shotCount'], 0),
      locationSiteCount: bundleIntOr(json['locationSiteCount'], 0),
      locationSetCount: bundleIntOr(json['locationSetCount'], 0),
      shootDocumentCount: bundleIntOr(json['shootDocumentCount'], 0),
      equipmentCount: bundleIntOr(json['equipmentCount'], 0),
    );
  }

  Map<String, dynamic> toJson() => {
    'sceneCount': sceneCount,
    'shotCount': shotCount,
    'locationSiteCount': locationSiteCount,
    'locationSetCount': locationSetCount,
    'shootDocumentCount': shootDocumentCount,
    'equipmentCount': equipmentCount,
  };
}

/// Exporta e importa el contenido completo de un proyecto como JSON.
/// El proyecto en la nube es de una versión de IRIS más nueva que esta.
class BundleTooNewException implements Exception {
  const BundleTooNewException();

  @override
  String toString() =>
      'Este proyecto se guardó con una versión más nueva de IRIS. '
      'Actualiza IRIS en este equipo para seguir sincronizándolo.';
}

class ProjectContentBundle {
  /// v5: obturación, fps, descripción, numeración y planta de cada plano, y
  /// localización y set de los esquemas de luz de la biblia.
  /// v6: `uid` permanente de escenas, planos e imágenes.
  /// v7: también de esquemas de luz, sets, localizaciones, evidencias,
  /// pruebas de cámara, PDF anotados y muestras ópticas (sus archivos viajan).
  /// v9: grupos de sets (`setGroups`, `setGroupKey`), cambios de entorno y
  /// orden de rodaje de cada set, y cómo ordena sus sets la localización.
  /// Los campos nuevos solo van si tienen valor: la huella de los proyectos
  /// que no los usan no cambia.
  static const bundleVersion = 9;

  static Future<Map<String, dynamic>> export(
    AppDatabase db,
    int projectId,
  ) async {
    final project = await db.getProject(projectId);
    if (project == null) {
      throw StateError('Proyecto $projectId no encontrado');
    }

    final sites =
        await (db.select(db.locationSites)
              ..where((s) => s.projectId.equals(projectId))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();
    final siteKeyById = <int, String>{
      for (final s in sites) s.id: 'site:${s.sortOrder}:${s.name}',
    };

    final siteImages = <Map<String, dynamic>>[];
    for (final site in sites) {
      final imgs = await (db.select(
        db.siteImages,
      )..where((i) => i.siteId.equals(site.id))).get();
      for (final img in imgs) {
        siteImages.add({
          'uid': img.uid,
          'siteKey': siteKeyById[site.id],
          'imagePath': img.imagePath,
          'mediaKey': MediaEntityKeys.forImage(
            img.uid,
            () => MediaEntityKeys.siteImage(
              siteKey: siteKeyById[site.id]!,
              sortOrder: img.sortOrder,
            ),
          ),
          'caption': img.caption,
          'kind': img.kind,
          'timeOfDay': img.timeOfDay,
          'sortOrder': img.sortOrder,
        });
      }
    }

    final sets =
        await (db.select(db.locationBasePlans)
              ..where((l) => l.projectId.equals(projectId))
              ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
            .get();
    final setKeyById = <int, String>{
      for (final s in sets) s.id: 'set:${s.sortOrder}:${s.locationName}',
    };

    final locationImages = <Map<String, dynamic>>[];
    for (final set in sets) {
      final imgs = await (db.select(
        db.locationImages,
      )..where((i) => i.locationId.equals(set.id))).get();
      for (final img in imgs) {
        locationImages.add({
          'uid': img.uid,
          'setKey': setKeyById[set.id],
          'imagePath': img.imagePath,
          'mediaKey': MediaEntityKeys.forImage(
            img.uid,
            () => MediaEntityKeys.locationImage(
              setKey: setKeyById[set.id]!,
              sortOrder: img.sortOrder,
            ),
          ),
          'caption': img.caption,
          'kind': img.kind,
          'timeOfDay': img.timeOfDay,
          'sortOrder': img.sortOrder,
        });
      }
    }

    final scenes =
        await (db.select(db.scenes)
              ..where((s) => s.projectId.equals(projectId))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();
    // La clave de escena es su número. Dos escenas pueden compartirlo (una
    // fuera del guion conserva el suyo): la repetida lleva un sufijo, para
    // que sus planos no acaben en la otra al importar.
    final sceneKeyById = <int, String>{};
    final seenSceneNumbers = <String, int>{};
    for (final s in scenes) {
      final times = seenSceneNumbers.update(
        '${s.number}${s.numberSuffix ?? ''}',
        (n) => n + 1,
        ifAbsent: () => 1,
      );
      final label = '${s.number}${s.numberSuffix ?? ''}';
      sceneKeyById[s.id] = times == 1 ? 'scene:$label' : 'scene:$label#$times';
    }

    final sceneById = {for (final s in scenes) s.id: s};
    // Un plano cuya escena ya no existe no tiene a qué volver al importar: se
    // deja fuera en vez de romper la exportación.
    final shots = [
      for (final shot
          in await (db.select(db.shots)
                ..where((s) => s.projectId.equals(projectId))
                ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
              .get())
        if (sceneById.containsKey(shot.sceneId)) shot,
    ];
    final shotKeyById = <int, String>{};

    // La clave del plano sale de la de su escena: dos escenas con el mismo
    // número (13A y 13B, o una fuera del guion) no mezclan sus planos.
    for (final shot in shots) {
      final sceneKey = sceneKeyById[shot.sceneId]!;
      shotKeyById[shot.id] =
          'shot:${sceneKey.substring('scene:'.length)}:${shot.number}';
    }

    final shotReferences = <Map<String, dynamic>>[];
    for (final shot in shots) {
      final refs = await (db.select(
        db.shotReferences,
      )..where((r) => r.shotId.equals(shot.id))).get();
      for (final ref in refs) {
        shotReferences.add({
          'uid': ref.uid,
          'shotKey': shotKeyById[shot.id],
          'imagePath': ref.imagePath,
          'mediaKey': MediaEntityKeys.forImage(
            ref.uid,
            () => MediaEntityKeys.shotReference(
              shotKey: shotKeyById[shot.id]!,
              sortOrder: ref.sortOrder,
            ),
          ),
          'source': ref.source,
          'sortOrder': ref.sortOrder,
        });
      }
    }

    final cameraElements = <Map<String, dynamic>>[];
    final cameraPathPoints = <Map<String, dynamic>>[];
    for (final shot in shots) {
      final shotKey = shotKeyById[shot.id]!;
      final elements = await db.getCameraPlanElementsForShot(shot.id);
      for (final el in elements) {
        final elKey = '$shotKey/el:${el.sortOrder}:${el.type}';
        cameraElements.add({
          'shotKey': shotKey,
          'elementKey': elKey,
          'type': el.type,
          'x': el.x,
          'y': el.y,
          'rotation': el.rotation,
          'label': el.label,
          'color': el.color,
          'cameraStabilization': el.cameraStabilization,
          'cameraLens': el.cameraLens,
          'cameraLetter': el.cameraLetter,
          'cameraNumber': el.cameraNumber,
          'lightType': el.lightType,
          'lukaCompatible': el.lukaCompatible,
          'lukaFixtureId': el.lukaFixtureId,
          'externalMappingJson': el.externalMappingJson,
          'propsJson': el.propsJson,
          'sortOrder': el.sortOrder,
        });
        final points = await db.getPathPointsForElement(el.id);
        for (final p in points) {
          cameraPathPoints.add({
            'elementKey': elKey,
            'x': p.x,
            'y': p.y,
            'pointNumber': p.pointNumber,
          });
        }
      }
    }

    final shootDocs = await (db.select(
      db.shootDocuments,
    )..where((d) => d.projectId.equals(projectId))).get();
    final docKeyById = <int, String>{
      for (final d in shootDocs) d.id: 'doc:${d.id}:${d.name}',
    };

    final shootBlocks = <Map<String, dynamic>>[];
    for (final doc in shootDocs) {
      final blocks =
          await (db.select(db.shootDocumentBlocks)
                ..where((b) => b.documentId.equals(doc.id))
                ..orderBy([(b) => OrderingTerm.asc(b.sortOrder)]))
              .get();
      for (final b in blocks) {
        shootBlocks.add({
          if (b.uid != null) 'uid': b.uid,
          'documentKey': docKeyById[doc.id],
          'blockType': b.blockType,
          'sortOrder': b.sortOrder,
          'sceneKey': b.sceneId != null ? sceneKeyById[b.sceneId!] : null,
          'shotKey': b.shotId != null ? shotKeyById[b.shotId!] : null,
          'scriptExcerpt': b.scriptExcerpt,
          'customLabel': b.customLabel,
          'noteBody': b.noteBody,
          'imagePath': b.imagePath,
          'charactersJson': b.charactersJson,
          'durationSeconds': b.durationSeconds,
          'visibilityJson': b.visibilityJson,
          'contentOverridesJson': b.contentOverridesJson,
        });
      }
    }

    final equipment = await (db.select(
      db.projectEquipment,
    )..where((e) => e.projectId.equals(projectId))).get();

    final moodGroups = await (db.select(
      db.moodboardGroups,
    )..where((g) => g.projectId.equals(projectId))).get();
    final groupKeyById = <int, String>{
      for (final g in moodGroups) g.id: 'mbg:${g.sortOrder}:${g.name}',
    };

    final moodImages = await (db.select(
      db.moodboardImages,
    )..where((m) => m.projectId.equals(projectId))).get();
    final moodboardKeyById = <int, String>{
      for (final m in moodImages)
        m.id: MediaEntityKeys.forImage(
          m.uid,
          () => MediaEntityKeys.moodboard(
            groupKey: m.groupId != null ? groupKeyById[m.groupId!] : null,
            sortOrder: m.sortOrder,
          ),
        ),
    };

    final lookBibles = await (db.select(
      db.lookBibles,
    )..where((l) => l.projectId.equals(projectId))).get();

    final visualBibles = await (db.select(
      db.visualBibles,
    )..where((v) => v.projectId.equals(projectId))).get();
    final vbKeyById = <int, String>{
      for (final v in visualBibles) v.id: 'vb:${v.id}',
    };

    final vbVersions = <Map<String, dynamic>>[];
    final vbColorBlocks = <Map<String, dynamic>>[];
    final vbLocationRefs = <Map<String, dynamic>>[];
    final bibleSectionGroups = <Map<String, dynamic>>[];
    final bibleSectionDefinitions = <Map<String, dynamic>>[];
    final bibleComments = <Map<String, dynamic>>[];
    final exposureBlocks = <Map<String, dynamic>>[];
    final lightingSetups = <Map<String, dynamic>>[];
    // Fichas de luz de la biblia por id: sus dibujos viajan con su uid.
    final lightingKeyById = <int, String>{};
    final cameraTests = <Map<String, dynamic>>[];
    final visualBibleDocuments = <Map<String, dynamic>>[];
    final narrativeCards = <Map<String, dynamic>>[];
    final sectionEvidence = <Map<String, dynamic>>[];
    for (final vb in visualBibles) {
      final vbKey = vbKeyById[vb.id]!;
      final cards = await (db.select(
        db.visualBibleNarrativeCards,
      )..where((c) => c.bibleId.equals(vb.id))).get();
      for (final card in cards) {
        narrativeCards.add({
          'bibleKey': vbKey,
          'sectionId': card.sectionId,
          'kind': card.kind,
          'title': card.title,
          'body': card.body,
          'coverImageLocalId': card.coverMoodboardImageId,
          'setKey': card.locationBasePlanId != null
              ? setKeyById[card.locationBasePlanId!]
              : null,
          'metaJson': card.metaJson,
          'sortOrder': card.sortOrder,
        });
      }
      final evidence = await (db.select(
        db.bibleSectionEvidence,
      )..where((e) => e.bibleId.equals(vb.id))).get();
      for (final item in evidence) {
        sectionEvidence.add({
          'uid': item.uid,
          'bibleKey': vbKey,
          'sectionId': item.sectionId,
          'targetType': item.targetType,
          'targetId': item.targetId,
          'imagePath': item.imagePath,
          'caption': item.caption,
          'equipmentRefJson': item.equipmentRefJson,
          'sortOrder': item.sortOrder,
        });
      }
      final versions = await (db.select(
        db.visualBibleVersions,
      )..where((v) => v.bibleId.equals(vb.id))).get();
      for (final ver in versions) {
        vbVersions.add({'bibleKey': vbKey, ...ver.toJson()});
      }
      final blocks = await (db.select(
        db.visualBibleColorBlocks,
      )..where((b) => b.bibleId.equals(vb.id))).get();
      for (final b in blocks) {
        vbColorBlocks.add({'bibleKey': vbKey, ...b.toJson()});
      }
      final locRefs = await (db.select(
        db.visualBibleLocationRefs,
      )..where((r) => r.bibleId.equals(vb.id))).get();
      for (final r in locRefs) {
        vbLocationRefs.add({
          'bibleKey': vbKey,
          'siteKey': r.locationSiteId != null
              ? siteKeyById[r.locationSiteId!]
              : null,
          'setKey': r.locationBasePlanId != null
              ? setKeyById[r.locationBasePlanId!]
              : null,
          ...r.toJson(),
        });
      }
      final groups = await (db.select(
        db.bibleSectionGroups,
      )..where((g) => g.bibleId.equals(vb.id))).get();
      for (final g in groups) {
        bibleSectionGroups.add({'bibleKey': vbKey, ...g.toJson()});
      }
      final sections = await (db.select(
        db.bibleSectionDefinitions,
      )..where((s) => s.bibleId.equals(vb.id))).get();
      for (final s in sections) {
        bibleSectionDefinitions.add({'bibleKey': vbKey, ...s.toJson()});
      }
      final comments = await (db.select(
        db.bibleComments,
      )..where((c) => c.bibleId.equals(vb.id))).get();
      for (final c in comments) {
        bibleComments.add({'bibleKey': vbKey, ...c.toJson()});
      }
      final exposures = await (db.select(
        db.exposureBlocks,
      )..where((e) => e.bibleId.equals(vb.id))).get();
      for (final exposure in exposures) {
        exposureBlocks.add({
          'bibleKey': vbKey,
          'blockName': exposure.blockName,
          'highlightStrategy': exposure.highlightStrategy,
          'shadowStrategy': exposure.shadowStrategy,
          'keyFillRatio': exposure.keyFillRatio,
          'narrativeIntent': exposure.narrativeIntent,
          'referenceImages': exposure.referenceImages,
          'sortOrder': exposure.sortOrder,
        });
      }
      final setups = await (db.select(
        db.lightingSetups,
      )..where((s) => s.bibleId.equals(vb.id))).get();
      for (final setup in setups) {
        if (setup.uid != null) lightingKeyById[setup.id] = setup.uid!;
        lightingSetups.add({
          'uid': setup.uid,
          'bibleKey': vbKey,
          'setupName': setup.setupName,
          'narrativeNote': setup.narrativeNote,
          'diagramJson': setup.diagramJson,
          'planSetupId': setup.planSetupId,
          if (setup.locationSiteId != null)
            'locationSiteKey': siteKeyById[setup.locationSiteId!],
          if (setup.locationBasePlanId != null)
            'locationSetKey': setKeyById[setup.locationBasePlanId!],
          'gelNotes': setup.gelNotes,
          'practicalMotivation': setup.practicalMotivation,
          'referenceImagePath': setup.referenceImagePath,
          'sortOrder': setup.sortOrder,
        });
      }
      final tests = await (db.select(
        db.cameraTests,
      )..where((t) => t.bibleId.equals(vb.id))).get();
      for (final test in tests) {
        cameraTests.add({
          'uid': test.uid,
          'bibleKey': vbKey,
          'testName': test.testName,
          'cameraId': test.cameraId,
          'lensId': test.lensId,
          'lutName': test.lutName,
          'lightCondition': test.lightCondition,
          'notes': test.notes,
          'imagePaths': test.imagePaths,
          'testedAt': test.testedAt?.toIso8601String(),
          'sortOrder': test.sortOrder,
        });
      }
      final documents = await (db.select(
        db.visualBibleDocuments,
      )..where((d) => d.bibleId.equals(vb.id))).get();
      for (final document in documents) {
        visualBibleDocuments.add({
          'bibleKey': vbKey,
          'documentJson': document.documentJson,
          'documentSchemaVersion': document.documentSchemaVersion,
          'updatedAt': document.updatedAt.toIso8601String(),
        });
      }
    }

    final annotatedPdfs = await (db.select(
      db.projectAnnotatedPdfs,
    )..where((p) => p.projectId.equals(projectId))).get();
    final planImageRows = await (db.select(
      db.planImages,
    )..where((i) => i.projectId.equals(projectId))).get();
    final captureRows = await (db.select(
      db.locationCaptures,
    )..where((c) => c.projectId.equals(projectId))).get();
    final annotationDocuments = await (db.select(
      db.projectAnnotationDocuments,
    )..where((a) => a.projectId.equals(projectId))).get();

    final opticsSamples = await (db.select(
      db.opticsLabSamples,
    )..where((o) => o.projectId.equals(projectId))).get();

    final lightSetupRows = await db.getLightSetupsForProject(projectId);
    // Bocetos que enseña un plano (`setup:<id>`): viajan con el uid del
    // boceto, que es el mismo en todos los equipos.
    final lightSetupUidById = {
      for (final s in await db.getLightSetupsForProject(projectId))
        if (s.uid != null) s.id: s.uid!,
    };
    final lightSetupKeyById = {
      for (var i = 0; i < lightSetupRows.length; i++)
        lightSetupRows[i].id: 'lightSetup:$i',
    };
    final setGroupRows = await db.getSetGroupsForProject(projectId);
    // `setGroupKey`, no `groupKey`: esa ya es la del moodboard.
    final setGroupKeyById = {
      for (var i = 0; i < setGroupRows.length; i++)
        setGroupRows[i].id: 'setGroup:$i',
    };
    for (final row in lightingSetups) {
      final planSetupId = row.remove('planSetupId') as int?;
      row['planSetupKey'] = planSetupId != null
          ? lightSetupKeyById[planSetupId]
          : null;
    }

    return {
      'version': bundleVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'summary': summarizeFromCounts(
        sceneCount: scenes.length,
        shotCount: shots.length,
        locationSiteCount: sites.length,
        locationSetCount: sets.length,
        shootDocumentCount: shootDocs.length,
        equipmentCount: equipment.length,
      ).toJson(),
      'projectFields': {
        'characterColorsJson': project.characterColorsJson,
        'shootingStartDate': project.shootingStartDate,
        'shootingEndDate': project.shootingEndDate,
        'scriptFileName': project.scriptFileName,
        // Solo si hay: no cambia la huella de los proyectos que no lo usan.
        if (project.moodboardCatalogJson != null)
          'moodboardCatalogJson': project.moodboardCatalogJson,
        if (project.cardMetricsJson != null)
          'cardMetricsJson': project.cardMetricsJson,
        if (project.cardColor != null) 'cardColor': project.cardColor,
        if (project.cardSize != null) 'cardSize': project.cardSize,
      },
      'locationSites': sites
          .map(
            (s) => {
              'uid': s.uid,
              'siteKey': siteKeyById[s.id],
              'name': s.name,
              'description': s.description,
              'notes': s.notes,
              'floorPlanJson': s.floorPlanJson,
              'scanPath': s.scanPath,
              'scanSource': s.scanSource,
              'scanMetadataJson': s.scanMetadataJson,
              'sortOrder': s.sortOrder,
              'latitude': s.latitude,
              'longitude': s.longitude,
              'placeLabel': s.placeLabel,
              if (s.setOrderMode != null) 'setOrderMode': s.setOrderMode,
            },
          )
          .toList(),
      'siteImages': siteImages,
      'locationBasePlans': sets
          .map(
            (s) => {
              'uid': s.uid,
              'setKey': setKeyById[s.id],
              'siteKey': s.siteId != null ? siteKeyById[s.siteId!] : null,
              'locationName': s.locationName,
              'description': s.description,
              'imagePath': s.imagePath,
              'color': s.color,
              'notes': s.notes,
              'model3dPath': s.model3dPath,
              'floorPlanJson': s.floorPlanJson,
              'sitePlacementJson': s.sitePlacementJson,
              'scanPath': s.scanPath,
              'scanSource': s.scanSource,
              'scanMetadataJson': s.scanMetadataJson,
              'sortOrder': s.sortOrder,
            },
          )
          .toList(),
      if (setGroupRows.isNotEmpty)
        'setGroups': [
          for (final g in setGroupRows)
            {
              'uid': g.uid,
              'setGroupKey': setGroupKeyById[g.id],
              'siteKey': g.locationSiteId != null
                  ? siteKeyById[g.locationSiteId!]
                  : null,
              'name': g.name,
              'planJson': g.planJson,
              'sortOrder': g.sortOrder,
            },
        ],
      'lightSetups': lightSetupRows
          .map(
            (s) => {
              'uid': s.uid,
              'lightSetupKey': lightSetupKeyById[s.id],
              'siteKey': s.locationSiteId != null
                  ? siteKeyById[s.locationSiteId!]
                  : null,
              'setKey': s.locationBasePlanId != null
                  ? setKeyById[s.locationBasePlanId!]
                  : null,
              'name': s.name,
              'status': s.status,
              'origin': s.origin,
              'category': s.category,
              'planJson': s.planJson,
              'sketchJson': s.sketchJson,
              'sketchImagePath': s.sketchImagePath,
              'sortOrder': s.sortOrder,
              'kind': s.kind,
              'sceneKey': s.sceneId != null ? sceneKeyById[s.sceneId!] : null,
              if (s.groupId != null) 'setGroupKey': setGroupKeyById[s.groupId!],
              if (s.envOverridesJson != null)
                'envOverridesJson': s.envOverridesJson,
              if (s.shootOrder != null) 'shootOrder': s.shootOrder,
            },
          )
          .toList(),
      'locationImages': locationImages,
      'scenes': scenes
          .map(
            (s) => {
              'uid': s.uid,
              'sceneKey': sceneKeyById[s.id],
              'number': s.number,
              'numberSuffix': s.numberSuffix,
              'name': s.name,
              'locationCanonical': s.locationCanonical,
              'locationPureName': s.locationPureName,
              'siteKey': s.locationSiteId != null
                  ? siteKeyById[s.locationSiteId!]
                  : null,
              'setKey': s.locationId != null ? setKeyById[s.locationId!] : null,
              'intExt': s.intExt,
              'dayNight': s.dayNight,
              'locationColor': s.locationColor,
              'charactersJson': s.charactersJson,
              'description': s.description,
              'actionText': s.actionText,
              'sourceStartIndex': s.sourceStartIndex,
              'durationMinutes': s.durationMinutes,
              'autoNumbering': s.autoNumbering,
              'sortOrder': s.sortOrder,
              'scriptLinked': s.scriptLinked,
              'scriptHeadingKey': s.scriptHeadingKey,
              'scriptTextHash': s.scriptTextHash,
              'offScript': s.offScript,
            },
          )
          .toList(),
      'shots': shots.map((shot) {
        final scene = sceneById[shot.sceneId]!;
        return {
          'uid': shot.uid,
          'shotKey': shotKeyById[shot.id],
          'sceneKey': sceneKeyById[scene.id],
          'number': shot.number,
          'framing': shot.framing,
          'lens': shot.lens,
          'angle': shot.angle,
          'movement': shot.movement,
          'fStop': shot.fStop,
          'action': shot.action,
          'notes': shot.notes,
          'notesHighlight': shot.notesHighlight,
          'referenceImagePath': shot.referenceImagePath,
          // La principal es una de sus referencias: viaja como cuál es, no
          // como otra imagen (si no, al bajar salía dos veces).
          if (_primaryReferenceUid(shot, shotReferences, shotKeyById)
              case final uid?)
            'primaryReferenceUid': uid,
          'charactersJson': shot.charactersJson,
          'durationSeconds': shot.durationSeconds,
          'scriptAnchorIndex': shot.scriptAnchorIndex,
          'sortOrder': shot.sortOrder,
          'lightOverridesJson': shot.lightOverridesJson,
          'storyboardImagePath': shot.storyboardImagePath,
          'cellStylesJson': shot.cellStylesJson,
          // Solo con valor: así un proyecto que no los usa conserva la
          // huella que tenía antes de que viajaran.
          if (shot.shutterAngle != null) 'shutterAngle': shot.shutterAngle,
          if (shot.fps != null) 'fps': shot.fps,
          if (shot.description != null) 'description': shot.description,
          if (!shot.autoNumbering) 'autoNumbering': false,
          if (shot.exportLayoutJson != null)
            'exportLayoutJson': shot.exportLayoutJson,
          if (shot.coverImage != null) 'coverImage': shot.coverImage,
          if (shot.planViewJson != null) 'planViewJson': shot.planViewJson,
          if (shot.cameraPlanImagePath != null)
            'cameraPlanImagePath': _sketchLinksOut(
              shot.cameraPlanImagePath!,
              lightSetupUidById,
            ),
          'lightSetupKey': shot.lightSetupId != null
              ? lightSetupKeyById[shot.lightSetupId!]
              : null,
          'shotSetKey': shot.locationBasePlanId != null
              ? setKeyById[shot.locationBasePlanId!]
              : null,
          // El recorrido de una secuencia, con claves en vez de ids.
          'route': [
            for (final leg in ShotRoute.decode(shot.routeJson))
              {
                'siteKey': leg.siteId != null ? siteKeyById[leg.siteId!] : null,
                'setKey': leg.setId != null ? setKeyById[leg.setId!] : null,
                'lightSetupKey': leg.lightSetupId != null
                    ? lightSetupKeyById[leg.lightSetupId!]
                    : null,
              },
          ],
        };
      }).toList(),
      'shotReferences': shotReferences,
      'cameraPlanElements': cameraElements,
      'cameraPathPoints': cameraPathPoints,
      'shootDocuments': shootDocs
          .map(
            (d) => {
              if (d.uid != null) 'uid': d.uid,
              'documentKey': docKeyById[d.id],
              'name': d.name,
              'description': d.description,
              'defaultVisibilityJson': d.defaultVisibilityJson,
              'layoutPreset': d.layoutPreset,
              'shootDate': d.shootDate,
              'isPrimaryOnSet': d.isPrimaryOnSet,
              'includeCoverInPdf': d.includeCoverInPdf,
              'kind': d.kind,
              'siteKey': d.locationSiteId != null
                  ? siteKeyById[d.locationSiteId!]
                  : null,
              'shootFromTime': d.shootFromTime,
              'shootToTime': d.shootToTime,
              'weatherOptionsJson': d.weatherOptionsJson,
              'weatherSnapshotJson': d.weatherSnapshotJson,
              if (d.dayOrder != null) 'dayOrder': d.dayOrder,
            },
          )
          .toList(),
      'shootDocumentBlocks': shootBlocks,
      ...await RentalBundle.export(db, projectId),
      ...await MaterialBundle.export(db, projectId),
      ...await NotebookBundle.export(db, projectId),
      'projectEquipment': equipment
          .map(
            (e) => {
              'equipmentType': e.equipmentType,
              'equipmentId': e.equipmentId,
              'source': e.source,
              'status': e.status,
              'notes': e.notes,
              'sortOrder': e.sortOrder,
            },
          )
          .toList(),
      'moodboardGroups': moodGroups
          .map(
            (g) => {
              'groupKey': groupKeyById[g.id],
              'category': g.category,
              'name': g.name,
              'sortOrder': g.sortOrder,
            },
          )
          .toList(),
      'moodboardImages': moodImages
          .map(
            (m) => {
              'groupKey': m.groupId != null ? groupKeyById[m.groupId!] : null,
              // Id en el dispositivo de origen: el contenido de la biblia
              // enlaza imágenes por id y al importar hay que rehacerlos.
              'localId': m.id,
              'uid': m.uid,
              'bibleId': m.bibleId,
              'bibleKey': m.bibleId != null ? vbKeyById[m.bibleId!] : null,
              'imagePath': m.imagePath,
              'mediaKey': moodboardKeyById[m.id],
              'source': m.source,
              'category': m.category,
              'caption': m.caption,
              'filmReference': m.filmReference,
              'linkedSceneId': m.linkedSceneId,
              'linkedLocationName': m.linkedLocationName,
              'setKey': m.linkedLocationBasePlanId != null
                  ? setKeyById[m.linkedLocationBasePlanId!]
                  : null,
              'assignedSections': m.assignedSections,
              'assignedCardIds': m.assignedCardIds,
              'metaJson': m.metaJson,
              'sortOrder': m.sortOrder,
            },
          )
          .toList(),
      'lookBibles': lookBibles.map((l) => l.toJson()).toList(),
      'visualBibles': visualBibles.map((v) => v.toJson()).toList(),
      'visualBibleVersions': vbVersions,
      'visualBibleColorBlocks': vbColorBlocks,
      'visualBibleLocationRefs': vbLocationRefs,
      'bibleSectionGroups': bibleSectionGroups,
      'bibleSectionDefinitions': bibleSectionDefinitions,
      'bibleComments': bibleComments,
      'exposureBlocks': exposureBlocks,
      'lightingSetups': lightingSetups,
      'cameraTests': cameraTests,
      'visualBibleDocuments': visualBibleDocuments,
      'visualBibleNarrativeCards': narrativeCards,
      'bibleSectionEvidence': sectionEvidence,
      'projectAnnotatedPdfs': annotatedPdfs.map((p) => p.toJson()).toList(),
      'planImages': [
        for (final image in planImageRows)
          if (_planImageExport(
                image,
                siteKeyById: siteKeyById,
                setKeyById: setKeyById,
                shotKeyById: shotKeyById,
                lightSetupKeyById: lightSetupKeyById,
              )
              case final exported?)
            exported,
      ],
      'locationCaptures': [
        for (final c in captureRows)
          {
            'uid': c.uid,
            'siteKey': c.siteId != null ? siteKeyById[c.siteId!] : null,
            'setKey': c.setId != null ? setKeyById[c.setId!] : null,
            'name': c.name,
            'photoCount': c.photoCount,
            'bytes': c.bytes,
            'status': c.status,
            'progress': c.progress,
            'originInstallId': c.originInstallId,
            'builderInstallId': c.builderInstallId,
            'error': c.error,
            'createdAt': c.createdAt.toIso8601String(),
            'updatedAt': c.updatedAt.toIso8601String(),
          },
      ],
      'projectAnnotationDocuments': [
        for (final document in annotationDocuments)
          if (_annotationExport(
                document,
                siteKeyById: siteKeyById,
                setKeyById: setKeyById,
                shotKeyById: shotKeyById,
                moodboardKeyById: moodboardKeyById,
                lightSetupKeyById: lightSetupKeyById,
                lightingKeyById: lightingKeyById,
              )
              case final exported?)
            exported,
      ],
      'opticsLabSamples': opticsSamples.map((o) => o.toJson()).toList(),
    };
  }

  /// Tipos de dibujo cuyo destino es una fila del proyecto: viajan con la
  /// clave de esa fila, no con su id local.
  static const _keyedAnnotationTargets = {
    'camera_plan_site',
    'camera_plan_set',
    'camera_plan_shot',
    'camera_plan_light_setup',
    'moodboard_image',
    'lighting_setup',
  };

  /// Una imagen de la planta para el bundle, con la clave de su capa en vez
  /// del id local; nula si su capa ya no existe.
  static Map<String, dynamic>? _planImageExport(
    PlanImage image, {
    required Map<int, String> siteKeyById,
    required Map<int, String> setKeyById,
    required Map<int, String> shotKeyById,
    required Map<int, String> lightSetupKeyById,
  }) {
    final targetKey = switch (image.targetType) {
      'site' => siteKeyById[image.targetId],
      'set' => setKeyById[image.targetId],
      'lightSetup' => lightSetupKeyById[image.targetId],
      'shot' => shotKeyById[image.targetId],
      _ => null,
    };
    if (targetKey == null) return null;
    return {
      'uid': image.uid,
      'targetType': image.targetType,
      'targetKey': targetKey,
      'path': image.path,
      'source': image.source,
      'caption': image.caption,
      'x': image.x,
      'y': image.y,
      'w': image.w,
      'h': image.h,
      'rotation': image.rotation,
      'opacity': image.opacity,
      'above': image.above,
      'locked': image.locked,
      'terrain': image.terrain,
      'linkedShotKey': image.linkedShotId == null
          ? null
          : shotKeyById[image.linkedShotId!],
      'commentsJson': image.commentsJson,
      'sortOrder': image.sortOrder,
    };
  }

  /// Un documento de dibujo para el bundle, o nulo si su destino ya no
  /// existe (un dibujo huérfano no tiene adónde volver al importar y antes
  /// hacía chocar la importación entera).
  static Map<String, dynamic>? _annotationExport(
    ProjectAnnotationDocument document, {
    required Map<int, String> siteKeyById,
    required Map<int, String> setKeyById,
    required Map<int, String> shotKeyById,
    required Map<int, String> moodboardKeyById,
    required Map<int, String> lightSetupKeyById,
    required Map<int, String> lightingKeyById,
  }) {
    final numericTargetId = int.tryParse(document.targetId);
    final targetKey = switch (document.targetType) {
      'camera_plan_site' =>
        numericTargetId != null ? siteKeyById[numericTargetId] : null,
      'camera_plan_set' =>
        numericTargetId != null ? setKeyById[numericTargetId] : null,
      'camera_plan_shot' =>
        numericTargetId != null ? shotKeyById[numericTargetId] : null,
      'moodboard_image' =>
        numericTargetId != null ? moodboardKeyById[numericTargetId] : null,
      'camera_plan_light_setup' =>
        numericTargetId != null ? lightSetupKeyById[numericTargetId] : null,
      'lighting_setup' =>
        numericTargetId != null ? lightingKeyById[numericTargetId] : null,
      _ => null,
    };
    if (_keyedAnnotationTargets.contains(document.targetType) &&
        targetKey == null) {
      return null;
    }
    return {
      'targetType': document.targetType,
      'targetId': document.targetId,
      'targetKey': targetKey,
      'documentJson': document.documentJson,
      'documentSchemaVersion': document.documentSchemaVersion,
      'createdAt': document.createdAt.toIso8601String(),
      'updatedAt': document.updatedAt.toIso8601String(),
    };
  }

  static ContentSyncSummary summarizeFromCounts({
    required int sceneCount,
    required int shotCount,
    required int locationSiteCount,
    required int locationSetCount,
    required int shootDocumentCount,
    required int equipmentCount,
  }) => ContentSyncSummary(
    sceneCount: sceneCount,
    shotCount: shotCount,
    locationSiteCount: locationSiteCount,
    locationSetCount: locationSetCount,
    shootDocumentCount: shootDocumentCount,
    equipmentCount: equipmentCount,
  );

  static ContentSyncSummary summarize(Map<String, dynamic> bundle) =>
      ContentSyncSummary.fromJson(bundle['summary'] as Map<String, dynamic>?);

  static Future<ContentSyncSummary> summarizeLocal(
    AppDatabase db,
    int projectId,
  ) async {
    final scenes = await (db.select(
      db.scenes,
    )..where((s) => s.projectId.equals(projectId))).get();
    final shots = await (db.select(
      db.shots,
    )..where((s) => s.projectId.equals(projectId))).get();
    final sites = await (db.select(
      db.locationSites,
    )..where((s) => s.projectId.equals(projectId))).get();
    final sets = await (db.select(
      db.locationBasePlans,
    )..where((l) => l.projectId.equals(projectId))).get();
    final docs = await (db.select(
      db.shootDocuments,
    )..where((d) => d.projectId.equals(projectId))).get();
    final equip = await (db.select(
      db.projectEquipment,
    )..where((e) => e.projectId.equals(projectId))).get();
    return summarizeFromCounts(
      sceneCount: scenes.length,
      shotCount: shots.length,
      locationSiteCount: sites.length,
      locationSetCount: sets.length,
      shootDocumentCount: docs.length,
      equipmentCount: equip.length,
    );
  }

  /// Huella del contenido: SHA-256 del JSON canónico, igual en cualquier
  /// plataforma y versión de Dart.
  ///
  /// Sin las rutas de los archivos: son de cada equipo (en iOS, la carpeta de
  /// la app cambia con cada instalación) y los archivos viajan por su lado.
  /// Con ellas, cada build nueva del iPad hacía parecer que había cambios.
  /// Sí cuenta si hay archivo o no (y cuántos, en las listas): así llegan
  /// a los demás un dibujo nuevo y uno borrado.
  static String hashBundle(Map<String, dynamic> bundle) =>
      sha256.convert(utf8.encode(_canonicalJson(bundle))).toString();

  /// La huella de antes, sin nada de las rutas: solo para reconocer huellas
  /// que se guardaron así.
  static String _hashWithoutPathPresence(Map<String, dynamic> bundle) => sha256
      .convert(utf8.encode(_canonicalJson(bundle, pathPresence: false)))
      .toString();

  /// Lo que cuenta de una ruta en la huella y en la mezcla: si hay archivo
  /// (o cuántos, en una lista), no dónde está.
  static Object? pathPresence(Object? value) {
    if (value == null) return null;
    if (value is List) return value.length;
    if (value is String) {
      if (value.isEmpty) return null;
      if (value.trimLeft().startsWith('['))
        return decodeSlotPaths(value).length;
      return 1;
    }
    return 1;
  }

  /// La huella SHA-256 de antes, con las rutas: solo para reconocer huellas
  /// que se guardaron así.
  static String _hashWithPaths(Map<String, dynamic> bundle) => sha256
      .convert(utf8.encode(_canonicalJson(bundle, withPaths: true)))
      .toString();

  /// Huella de versiones anteriores (`String.hashCode`, 32 bits y sin
  /// garantía entre versiones de Dart). Solo para comparar con huellas que se
  /// guardaron así, hasta que el proyecto vuelva a sincronizarse.
  static String legacyHashBundle(Map<String, dynamic> bundle) =>
      _canonicalJson(bundle, withPaths: true).hashCode.toRadixString(16);

  static bool isLegacyHash(String hash) => hash.length != 64;

  /// Si las filas de [local] tienen los mismos uid que las de [cloud], lista a
  /// lista. Solo cuenta lo que la nube trae con uid (bundles desde la v6).
  static bool uidsMatch(
    Map<String, dynamic> local,
    Map<String, dynamic> cloud,
  ) {
    for (final entry in cloud.entries) {
      final cloudRows = entry.value;
      final localRows = local[entry.key];
      if (cloudRows is! List || localRows is! List) continue;
      Set<String> uids(List rows) => {
        for (final r in rows)
          if (r is Map && r['uid'] is String) r['uid'] as String,
      };
      final cloudUids = uids(cloudRows);
      if (cloudUids.isEmpty) continue;
      if (!cloudUids.containsAll(uids(localRows)) ||
          !uids(localRows).containsAll(cloudUids)) {
        return false;
      }
    }
    return true;
  }

  /// Si [bundle] es el contenido de [hash], sea la huella nueva o la antigua.
  static bool bundleMatchesHash(Map<String, dynamic> bundle, String hash) =>
      isLegacyHash(hash)
      ? legacyHashBundle(bundle) == hash
      : hashBundle(bundle) == hash ||
            _hashBeforeReferenceImages(bundle) == hash ||
            _hashWithoutPathPresence(bundle) == hash ||
            _hashWithPaths(bundle) == hash;

  /// Claves que guardan rutas de archivos de este equipo: en la huella y en
  /// la mezcla solo cuenta si hay archivo. `referenceImages` (listas de los
  /// bloques de color, exposición y localización de la biblia) entró
  /// después: antes viajaba como contenido y una ruta del Mac no era la
  /// misma «cosa» que la del PC.
  static final _pathKey = RegExp(r'(Path|Paths|referenceImages)$');
  static final _pathKeyBeforeReferenceImages = RegExp(r'(Path|Paths)$');

  static bool isPathKey(String key) => _pathKey.hasMatch(key);

  /// La huella de antes de tratar `referenceImages` como ruta: solo para
  /// reconocer huellas que se guardaron así.
  static String _hashBeforeReferenceImages(Map<String, dynamic> bundle) =>
      sha256
          .convert(
            utf8.encode(
              _canonicalJson(bundle, pathKey: _pathKeyBeforeReferenceImages),
            ),
          )
          .toString();

  static String _canonicalJson(
    Map<String, dynamic> bundle, {
    bool withPaths = false,
    bool pathPresence = true,
    RegExp? pathKey,
  }) {
    final isPath = pathKey ?? _pathKey;
    final copy = Map<String, dynamic>.from(bundle);
    // De los stills cuentan sus datos (título, notas, asignaciones), no su
    // ruta local ni su id.
    final stills = bundle['moodboardImages'];
    for (final key in _hashVolatileTopKeys) {
      copy.remove(key);
    }
    // Los dibujos se identifican por la clave de su destino; el id local
    // cambia de un equipo a otro.
    final docs = copy['projectAnnotationDocuments'];
    if (docs is List) {
      copy['projectAnnotationDocuments'] = [
        for (final d in docs)
          d is Map && d['targetKey'] != null
              ? (Map<String, dynamic>.from(d)..remove('targetId'))
              : d,
      ];
    }
    // El uid no es contenido: quitarlo evita que, al actualizar, todos los
    // proyectos salgan como modificados (cada dispositivo pone el suyo hasta
    // que recibe los de la nube).
    for (final key in copy.keys.toList()) {
      final rows = copy[key];
      if (rows is List) {
        copy[key] = [
          for (final row in rows)
            row is Map
                ? withPaths
                      ? (Map<String, dynamic>.from(row)..remove('uid'))
                      : {
                          for (final e in row.entries)
                            if (e.key != 'uid' &&
                                !(e.key is String &&
                                    isPath.hasMatch(e.key as String)))
                              e.key: e.value
                            else if (pathPresence &&
                                e.key is String &&
                                isPath.hasMatch(e.key as String))
                              e.key: ProjectContentBundle.pathPresence(e.value),
                        }
                : row,
        ];
      }
    }
    if (stills is List) {
      copy['moodboardData'] = [
        for (final still in stills)
          if (still is Map)
            {
              'mediaKey': still['mediaKey'],
              'caption': still['caption'],
              'filmReference': still['filmReference'],
              'category': still['category'],
              'assignedSections': still['assignedSections'],
              'metaJson': still['metaJson'],
            },
      ];
    }
    return jsonEncode(_canonicalize(copy));
  }

  /// Campos excluidos del hash (rutas locales, media, metadatos volátiles).
  static const _hashVolatileTopKeys = {
    'exportedAt',
    'version',
    'summary',
    'moodboardImages',
    'siteImages',
    'locationImages',
    'shotReferences',
    'opticsLabSamples',
    'projectAnnotatedPdfs',
  };

  /// Compara hash local con fila de snapshot en nube.
  static bool contentMatchesSnapshot(
    String localHash,
    Map<String, dynamic>? snapshotRow,
  ) {
    if (snapshotRow == null) return false;
    final cloudHash = snapshotRow['content_hash'] as String?;
    if (cloudHash != null && cloudHash == localHash) return true;
    final content = snapshotRow['content'];
    if (content is Map) {
      final fromCloud = hashBundle(Map<String, dynamic>.from(content));
      if (fromCloud == localHash) return true;
    }
    return false;
  }

  static Future<String> computeLocalHash(AppDatabase db, int projectId) async {
    final bundle = await export(db, projectId);
    return hashBundle(bundle);
  }

  static dynamic _canonicalize(dynamic value) {
    if (value is num) {
      if (value is int) return value;
      final rounded = value.roundToDouble();
      if (value == rounded) return value.toInt();
      return value;
    }
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {for (final k in keys) k: _canonicalize(value[k])};
    }
    if (value is List) {
      return value.map(_canonicalize).toList();
    }
    return value;
  }

  static bool hasMeaningfulContent(Map<String, dynamic> bundle) {
    bool hasRows(String key) {
      final value = bundle[key];
      return value is List && value.isNotEmpty;
    }

    return hasRows('scenes') ||
        hasRows('shots') ||
        hasRows('locationSites') ||
        hasRows('locationBasePlans') ||
        hasRows('lightSetups') ||
        hasRows('shootDocuments') ||
        hasRows('visualBibles') ||
        hasRows('lookBibles') ||
        hasRows('projectAnnotationDocuments');
  }

  /// El proyecto tiene en este dispositivo algo que una descarga borraría.
  static Future<bool> hasLocalContent(AppDatabase db, int projectId) async =>
      hasMeaningfulContent(await export(db, projectId));

  /// Reemplaza todo el contenido del proyecto (mantiene la fila Projects).
  /// Un bundle de una versión de IRIS más nueva no se toca: aplicarlo o
  /// mezclarlo perdería lo que este equipo no sabe leer.
  static void assertReadable(Map<String, dynamic> bundle) {
    final version = bundle['version'];
    if (version is num && version > bundleVersion) {
      throw const BundleTooNewException();
    }
  }

  static Future<void> importBundle(
    AppDatabase db,
    int projectId,
    Map<String, dynamic> bundle,
  ) async {
    assertReadable(bundle);
    if (!hasMeaningfulContent(bundle)) return;
    // Todo o nada: si la importación falla a medias, el contenido anterior
    // sigue ahí.
    // Los archivos que este equipo ya tiene se quedan: la misma fila (uid)
    // vuelve con la ruta de aquí, no con la del otro equipo, y no hay que
    // bajar una copia de lo que ya está en disco.
    final localFiles = await _localFilesByUid(db, projectId);
    await AppDatabase.applyingCloud(() async {
      await db.transaction(() async {
        await _replaceContent(db, projectId, bundle);
        await _restoreLocalFiles(db, projectId, localFiles);
        await RentalBundle.import(db, projectId, bundle);
        await MaterialBundle.import(db, projectId, bundle);
        await NotebookBundle.import(db, projectId, bundle);
      });
      await _clearMissingSlotPaths(db, projectId);
    });
  }

  /// Tablas con archivo por fila: (tabla, columna, SELECT id, uid, ruta del
  /// proyecto) — las de siempre más los huecos ([kMediaSlots]).
  static List<(String, String, String, bool)> get _fileColumns => [
    (
      'shot_references',
      'image_path',
      'SELECT r.id, r.uid, r.image_path AS path FROM shot_references r '
          'JOIN shots s ON s.id = r.shot_id WHERE s.project_id = ?',
      false,
    ),
    (
      'moodboard_images',
      'image_path',
      'SELECT id, uid, image_path AS path FROM moodboard_images '
          'WHERE project_id = ?',
      false,
    ),
    (
      'site_images',
      'image_path',
      'SELECT i.id, i.uid, i.image_path AS path FROM site_images i '
          'JOIN location_sites s ON s.id = i.site_id WHERE s.project_id = ?',
      false,
    ),
    (
      'location_images',
      'image_path',
      'SELECT i.id, i.uid, i.image_path AS path FROM location_images i '
          'JOIN location_base_plans b ON b.id = i.location_id '
          'WHERE b.project_id = ?',
      false,
    ),
    for (final slot in kMediaSlots)
      (slot.table, slot.column, slot.selectForProject, slot.isList),
  ];

  static String _fileKey(String table, String column, String uid) =>
      '$table.$column.$uid';

  /// Ruta (o lista de rutas) de cada fila con archivo de este proyecto, por
  /// uid, solo si algo de ella existe en disco.
  static Future<Map<String, String>> _localFilesByUid(
    AppDatabase db,
    int projectId,
  ) async {
    final out = <String, String>{};
    for (final (table, column, select, isList) in _fileColumns) {
      final rows = await db
          .customSelect(select, variables: [Variable.withInt(projectId)])
          .get();
      for (final row in rows) {
        final uid = row.read<String?>('uid');
        final raw = row.read<String?>('path');
        if (uid == null || raw == null || raw.isEmpty) continue;
        final paths = isList ? decodeSlotPaths(raw) : [raw];
        if (paths.any((p) => File(p).existsSync())) {
          out[_fileKey(table, column, uid)] = raw;
        }
      }
    }
    return out;
  }

  /// Tras importar: donde el bundle trae una ruta que aquí no existe y la
  /// fila (por uid) tenía un archivo aquí, vuelve el de aquí. En las listas,
  /// posición a posición. La principal de cada plano sigue a su referencia.
  static Future<void> _restoreLocalFiles(
    AppDatabase db,
    int projectId,
    Map<String, String> localFiles,
  ) async {
    if (localFiles.isEmpty) return;
    for (final (table, column, select, isList) in _fileColumns) {
      final rows = await db
          .customSelect(select, variables: [Variable.withInt(projectId)])
          .get();
      for (final row in rows) {
        final uid = row.read<String?>('uid');
        final imported = row.read<String?>('path');
        if (uid == null) continue;
        final local = localFiles[_fileKey(table, column, uid)];
        if (local == null) continue;
        final String? value;
        // Sin ruta en lo que llega: se borró en el otro equipo. No se
        // recupera la de aquí (antes volvía y el borrado no llegaba nunca).
        if (imported == null || imported.isEmpty) continue;
        if (isList) {
          final here = decodeSlotPaths(local);
          final there = decodeSlotPaths(imported);
          // Solo las posiciones que siguen: lo que se quitó allí no vuelve.
          final merged = [
            for (var i = 0; i < there.length; i++)
              File(there[i]).existsSync()
                  ? there[i]
                  : i < here.length && File(here[i]).existsSync()
                  ? here[i]
                  : there[i],
          ];
          value = jsonEncode(merged);
          if (value == imported) continue;
        } else {
          if (File(imported).existsSync()) continue;
          if (!File(local).existsSync()) continue;
          value = local;
        }
        await db.customUpdate(
          'UPDATE $table SET $column = ? WHERE id = ?',
          variables: [
            Variable.withString(value),
            Variable.withInt(row.read<int>('id')),
          ],
          updates: {
            for (final t in db.allTables)
              if (t.actualTableName == table) t,
          },
        );
        if (table == 'shot_references') {
          await db.customUpdate(
            'UPDATE shots SET reference_image_path = ? '
            'WHERE reference_image_path = ? AND project_id = ?',
            variables: [
              Variable.withString(value),
              Variable.withString(imported),
              Variable.withInt(projectId),
            ],
            updates: {db.shots},
          );
        }
      }
    }
  }

  /// El bundle trae rutas del dispositivo de origen. Las que no existen aquí
  /// se vacían: la descarga de medios pone después el archivo de verdad, y
  /// mientras tanto la app no intenta abrir una ruta de otro equipo.
  /// El uid de la referencia del plano que es su principal, si lo es.
  static String? _primaryReferenceUid(
    Shot shot,
    List<Map<String, dynamic>> shotReferences,
    Map<int, String> shotKeyById,
  ) {
    final primary = shot.referenceImagePath;
    if (primary == null) return null;
    final key = shotKeyById[shot.id];
    for (final r in shotReferences) {
      if (r['shotKey'] == key && r['imagePath'] == primary) {
        return r['uid'] as String?;
      }
    }
    return null;
  }

  /// `setup:<id>` → `setupUid:<uid>` en la lista de bocetos de un plano.
  /// Cada entrada conserva su sitio (la descarga de archivos va posición a
  /// posición): lo que no se puede traducir se queda como estaba.
  static String _sketchLinksOut(String raw, Map<int, String> uidById) {
    final entries = decodeSlotPaths(raw);
    if (!entries.any((e) => e.startsWith('setup:'))) return raw;
    return jsonEncode([
      for (final e in entries)
        if (e.startsWith('setup:') &&
            uidById[int.tryParse(e.substring(6))] != null)
          'setupUid:${uidById[int.tryParse(e.substring(6))]}'
        else
          e,
    ]);
  }

  /// Al importar, `setupUid:<uid>` vuelve a `setup:<id>` de este equipo;
  /// el resto, en su sitio.
  static String? _sketchLinksIn(String? raw, Map<String, int> idByUid) {
    if (raw == null) return null;
    final entries = decodeSlotPaths(raw);
    if (!entries.any((e) => e.startsWith('setupUid:'))) return raw;
    return jsonEncode([
      for (final e in entries)
        if (e.startsWith('setupUid:') && idByUid[e.substring(9)] != null)
          'setup:${idByUid[e.substring(9)]}'
        else
          e,
    ]);
  }

  static bool _looksLikeFilePath(String value) =>
      value.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value);

  static Future<void> _clearMissingSlotPaths(
    AppDatabase db,
    int projectId,
  ) async {
    for (final slot in kMediaSlots) {
      if (!slot.nullable) continue;
      final rows = await db
          .customSelect(
            slot.selectForProject,
            variables: [Variable.withInt(projectId)],
          )
          .get();
      for (final row in rows) {
        final raw = row.read<String?>('path');
        if (raw == null || raw.isEmpty) continue;
        // Una sola ruta que aquí no existe se deja tal cual hasta que la
        // descarga la cambie: si se vaciara, la huella diría que aquí se
        // borró y el borrado subiría a los demás.
        if (!slot.isList) continue;
        final paths = decodeSlotPaths(raw);
        // Lo que no es ruta (p. ej. `setup:<id>`, un boceto dibujado) se
        // queda; las rutas que no existen aquí dejan su sitio vacío (la
        // lista conserva su largo), para que la descarga sepa dónde va cada
        // archivo.
        final here = [
          for (final p in paths)
            if (!_looksLikeFilePath(p) || File(p).existsSync()) p else '',
        ];
        if (here.join('\u0000') == paths.join('\u0000')) continue;
        final value = jsonEncode(here);
        await db.customUpdate(
          'UPDATE ${slot.table} SET ${slot.column} = ? WHERE id = ?',
          variables: [
            Variable.withString(value),
            Variable.withInt(row.read<int>('id')),
          ],
          updates: {
            for (final t in db.allTables)
              if (t.actualTableName == slot.table) t,
          },
        );
      }
    }
  }

  /// Todas las filas del bundle tienen uid, y sin repetir.
  static bool _uidsUsable(Object? rows) {
    if (rows == null) return true;
    if (rows is! List) return false;
    return _uniqueUids([
      for (final r in rows) r is Map ? r['uid'] as String? : null,
    ]);
  }

  static bool _uniqueUids(Iterable<String?> uids) {
    final seen = <String>{};
    for (final uid in uids) {
      if (uid == null || uid.isEmpty || !seen.add(uid)) return false;
    }
    return true;
  }

  /// Escribe la escena sobre la que ya existe ([existingId]) o la crea, y
  /// devuelve su id. Sin pasar por los métodos de la app: una importación no
  /// marca el proyecto como editado aquí.
  static Future<int> _upsertScene(
    AppDatabase db,
    int? existingId,
    ScenesCompanion row,
  ) async {
    if (existingId == null) return db.into(db.scenes).insert(row);
    await (db.update(
      db.scenes,
    )..where((s) => s.id.equals(existingId))).write(row);
    return existingId;
  }

  /// Como [_upsertScene], para un plano.
  static Future<int> _upsertShot(
    AppDatabase db,
    int? existingId,
    ShotsCompanion row,
  ) async {
    if (existingId == null) return db.into(db.shots).insert(row);
    await (db.update(
      db.shots,
    )..where((s) => s.id.equals(existingId))).write(row);
    return existingId;
  }

  static Future<void> _replaceContent(
    AppDatabase db,
    int projectId,
    Map<String, dynamic> bundle,
  ) async {
    // Escenas y planos se actualizan en su sitio por uid: así no cambian de
    // id y lo que esté abierto (visor de storyboard, planta, deshacer) sigue
    // apuntando a ellos. Sin uid en todos, como antes: se borran y se crean.
    final localScenes = await (db.select(
      db.scenes,
    )..where((s) => s.projectId.equals(projectId))).get();
    final localShots = await (db.select(
      db.shots,
    )..where((s) => s.projectId.equals(projectId))).get();
    final inPlace =
        _uidsUsable(bundle['scenes']) &&
        _uidsUsable(bundle['shots']) &&
        _uniqueUids(localScenes.map((s) => s.uid)) &&
        _uniqueUids(localShots.map((s) => s.uid));
    final sceneIdByUid = inPlace
        ? {for (final s in localScenes) s.uid!: s.id}
        : <String, int>{};
    final shotIdByUid = inPlace
        ? {for (final s in localShots) s.uid!: s.id}
        : <String, int>{};
    // Las jornadas, igual: en su sitio por uid, para que En set y la
    // jornada abierta sigan apuntando a sus filas (plan R).
    final localDocs = await (db.select(
      db.shootDocuments,
    )..where((d) => d.projectId.equals(projectId))).get();
    final localBlocks = localDocs.isEmpty
        ? const <ShootDocumentBlock>[]
        : await (db.select(db.shootDocumentBlocks)..where(
                (b) => b.documentId.isIn([for (final d in localDocs) d.id]),
              ))
              .get();
    final docsInPlace =
        _uidsUsable(bundle['shootDocuments']) &&
        _uidsUsable(bundle['shootDocumentBlocks']) &&
        _uniqueUids(localDocs.map((d) => d.uid)) &&
        _uniqueUids(localBlocks.map((b) => b.uid));
    final docIdByUid = docsInPlace
        ? {for (final d in localDocs) d.uid!: d.id}
        : <String, int>{};
    final blockIdByUid = docsInPlace
        ? {for (final b in localBlocks) b.uid!: b.id}
        : <String, int>{};
    await db.deleteProjectContentOnly(
      projectId,
      keepScenesAndShots: inPlace,
      keepShootDocuments: docsInPlace,
    );

    final projectFields =
        bundle['projectFields'] as Map<String, dynamic>? ?? {};
    final existing = await db.getProject(projectId);
    if (existing != null) {
      await db.updateProject(
        existing.copyWith(
          characterColorsJson: Value(
            projectFields['characterColorsJson'] as String?,
          ),
          shootingStartDate: Value(
            projectFields['shootingStartDate'] as String?,
          ),
          shootingEndDate: Value(projectFields['shootingEndDate'] as String?),
          scriptFileName: Value(projectFields['scriptFileName'] as String?),
          moodboardCatalogJson:
              projectFields.containsKey('moodboardCatalogJson')
              ? Value(projectFields['moodboardCatalogJson'] as String?)
              : const Value.absent(),
          cardMetricsJson: projectFields.containsKey('cardMetricsJson')
              ? Value(projectFields['cardMetricsJson'] as String?)
              : const Value.absent(),
          cardColor: projectFields.containsKey('cardColor')
              ? Value(bundleInt(projectFields['cardColor']))
              : const Value.absent(),
          cardSize: projectFields.containsKey('cardSize')
              ? Value(projectFields['cardSize'] as String?)
              : const Value.absent(),
        ),
      );
    }

    final siteKeyToId = <String, int>{};
    for (final row in bundle['locationSites'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final id = await db
          .into(db.locationSites)
          .insert(
            LocationSitesCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              name: m['name'] as String,
              description: Value(m['description'] as String?),
              notes: Value(m['notes'] as String?),
              floorPlanJson: Value(m['floorPlanJson'] as String?),
              scanPath: Value(m['scanPath'] as String?),
              scanSource: Value(m['scanSource'] as String?),
              scanMetadataJson: Value(m['scanMetadataJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
              latitude: Value((m['latitude'] as num?)?.toDouble()),
              longitude: Value((m['longitude'] as num?)?.toDouble()),
              placeLabel: Value(m['placeLabel'] as String?),
              setOrderMode: Value(m['setOrderMode'] as String?),
            ),
          );
      siteKeyToId[m['siteKey'] as String] = id;
    }

    for (final row in bundle['siteImages'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final siteId = siteKeyToId[m['siteKey'] as String];
      if (siteId == null) continue;
      await db.insertSiteImage(
        SiteImagesCompanion.insert(
          uid: bundleUid(m['uid']),
          siteId: siteId,
          imagePath: m['imagePath'] as String,
          caption: Value(m['caption'] as String?),
          kind: Value(m['kind'] as String? ?? 'reference'),
          timeOfDay: Value(m['timeOfDay'] as String?),
          sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
        ),
      );
    }

    final setKeyToId = <String, int>{};
    for (final row in bundle['locationBasePlans'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final siteKey = m['siteKey'] as String?;
      final id = await db
          .into(db.locationBasePlans)
          .insert(
            LocationBasePlansCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              siteId: Value(siteKey != null ? siteKeyToId[siteKey] : null),
              locationName: m['locationName'] as String,
              description: Value(m['description'] as String?),
              imagePath: Value(m['imagePath'] as String?),
              color: Value(m['color'] as String? ?? '#94A3B8'),
              notes: Value(m['notes'] as String?),
              model3dPath: Value(m['model3dPath'] as String?),
              floorPlanJson: Value(m['floorPlanJson'] as String?),
              sitePlacementJson: Value(m['sitePlacementJson'] as String?),
              scanPath: Value(m['scanPath'] as String?),
              scanSource: Value(m['scanSource'] as String?),
              scanMetadataJson: Value(m['scanMetadataJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
      setKeyToId[m['setKey'] as String] = id;
    }

    // Grupos de sets (v9): antes que sus sets.
    final setGroupKeyToId = <String, int>{};
    for (final row in bundle['setGroups'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final siteKey = m['siteKey'] as String?;
      final id = await db
          .into(db.setGroups)
          .insert(
            SetGroupsCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              locationSiteId: Value(
                siteKey != null ? siteKeyToId[siteKey] : null,
              ),
              name: m['name'] as String? ?? 'Grupo',
              planJson: Value(m['planJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
      if (m['setGroupKey'] case final String key) setGroupKeyToId[key] = id;
    }

    final lightSetupKeyToId = <String, int>{};
    final lightSetupIdByUid = <String, int>{};
    // Bocetos y su escena: las escenas llegan después.
    final sketchSceneKeys = <int, String>{};
    for (final row in bundle['lightSetups'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final siteKey = m['siteKey'] as String?;
      final setKey = m['setKey'] as String?;
      final id = await db
          .into(db.lightSetups)
          .insert(
            LightSetupsCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              locationSiteId: Value(
                siteKey != null ? siteKeyToId[siteKey] : null,
              ),
              locationBasePlanId: Value(
                setKey != null ? setKeyToId[setKey] : null,
              ),
              name: m['name'] as String,
              status: Value(m['status'] as String? ?? 'boceto'),
              origin: Value(m['origin'] as String? ?? 'planta'),
              category: Value(m['category'] as String?),
              planJson: Value(m['planJson'] as String?),
              sketchJson: Value(m['sketchJson'] as String?),
              sketchImagePath: Value(m['sketchImagePath'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
              kind: Value(m['kind'] as String? ?? 'planta'),
              groupId: Value(setGroupKeyToId[m['setGroupKey']]),
              envOverridesJson: Value(m['envOverridesJson'] as String?),
              shootOrder: Value(bundleInt(m['shootOrder'])),
            ),
          );
      lightSetupKeyToId[m['lightSetupKey'] as String] = id;
      if (m['uid'] case final String uid) lightSetupIdByUid[uid] = id;
      if (m['sceneKey'] case final String sceneKey) {
        sketchSceneKeys[id] = sceneKey;
      }
    }

    for (final row in bundle['locationImages'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final setId = setKeyToId[m['setKey'] as String];
      if (setId == null) continue;
      await db.insertLocationImage(
        LocationImagesCompanion.insert(
          uid: bundleUid(m['uid']),
          locationId: setId,
          imagePath: m['imagePath'] as String,
          caption: Value(m['caption'] as String?),
          kind: Value(m['kind'] as String? ?? 'reference'),
          timeOfDay: Value(m['timeOfDay'] as String?),
          sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
        ),
      );
    }

    final sceneKeyToId = <String, int>{};
    final keptScenes = <int>{};
    for (final row in bundle['scenes'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final siteKey = m['siteKey'] as String?;
      final setKey = m['setKey'] as String?;
      final id = await _upsertScene(
        db,
        sceneIdByUid[m['uid']],
        ScenesCompanion.insert(
          uid: bundleUid(m['uid']),
          projectId: projectId,
          number: bundleIntOr(m['number'], 0),
          numberSuffix: Value(m['numberSuffix'] as String?),
          name: m['name'] as String,
          locationCanonical: m['locationCanonical'] as String,
          locationPureName: m['locationPureName'] as String,
          intExt: Value(m['intExt'] as String? ?? 'EXT'),
          dayNight: Value(m['dayNight'] as String? ?? 'DÍA'),
          locationColor: Value(m['locationColor'] as String?),
          charactersJson: Value(m['charactersJson'] as String?),
          description: Value(m['description'] as String?),
          actionText: Value(m['actionText'] as String?),
          sourceStartIndex: Value(bundleInt(m['sourceStartIndex'])),
          durationMinutes: Value(bundleIntOr(m['durationMinutes'], 0)),
          autoNumbering: Value(m['autoNumbering'] as bool? ?? true),
          locationSiteId: Value(siteKey != null ? siteKeyToId[siteKey] : null),
          locationId: Value(setKey != null ? setKeyToId[setKey] : null),
          sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
          scriptLinked: Value(m['scriptLinked'] as bool? ?? false),
          scriptHeadingKey: Value(m['scriptHeadingKey'] as String?),
          scriptTextHash: Value(m['scriptTextHash'] as String?),
          offScript: Value(m['offScript'] as bool? ?? false),
        ),
      );
      keptScenes.add(id);
      sceneKeyToId[m['sceneKey'] as String] = id;
    }
    for (final MapEntry(key: setupId, value: sceneKey)
        in sketchSceneKeys.entries) {
      final sceneId = sceneKeyToId[sceneKey];
      if (sceneId == null) continue;
      await (db.update(db.lightSetups)..where((s) => s.id.equals(setupId)))
          .write(LightSetupsCompanion(sceneId: Value(sceneId)));
    }
    if (inPlace) {
      await (db.delete(db.scenes)..where(
            (s) => s.projectId.equals(projectId) & s.id.isNotIn(keptScenes),
          ))
          .go();
    }

    final shotKeyToId = <String, int>{};
    final keptShots = <int>{};
    for (final row in bundle['shots'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final sceneId = sceneKeyToId[m['sceneKey'] as String];
      if (sceneId == null) continue;
      final id = await _upsertShot(
        db,
        shotIdByUid[m['uid']],
        ShotsCompanion.insert(
          uid: bundleUid(m['uid']),
          sceneId: sceneId,
          projectId: projectId,
          number: bundleIntOr(m['number'], 0),
          framing: Value(m['framing'] as String?),
          lens: Value(m['lens'] as String?),
          angle: Value(m['angle'] as String?),
          movement: Value(m['movement'] as String?),
          fStop: Value(m['fStop'] as String?),
          action: Value(m['action'] as String?),
          notes: Value(m['notes'] as String?),
          notesHighlight: Value(m['notesHighlight'] as String?),
          referenceImagePath: Value(m['referenceImagePath'] as String?),
          charactersJson: Value(m['charactersJson'] as String?),
          durationSeconds: Value(bundleInt(m['durationSeconds'])),
          scriptAnchorIndex: Value(bundleInt(m['scriptAnchorIndex'])),
          sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
          lightSetupId: Value(lightSetupKeyToId[m['lightSetupKey']]),
          lightOverridesJson: Value(m['lightOverridesJson'] as String?),
          shutterAngle: Value(m['shutterAngle'] as String?),
          fps: Value(bundleInt(m['fps'])),
          description: Value(m['description'] as String?),
          autoNumbering: Value(m['autoNumbering'] as bool? ?? true),
          cameraPlanImagePath: Value(
            _sketchLinksIn(
              m['cameraPlanImagePath'] as String?,
              lightSetupIdByUid,
            ),
          ),
          storyboardImagePath: Value(m['storyboardImagePath'] as String?),
          cellStylesJson: Value(m['cellStylesJson'] as String?),
          exportLayoutJson: Value(m['exportLayoutJson'] as String?),
          planViewJson: Value(m['planViewJson'] as String?),
          coverImage: Value(m['coverImage'] as String?),
          locationBasePlanId: Value(setKeyToId[m['shotSetKey']]),
          routeJson: Value(
            ShotRoute.encode([
              for (final leg in m['route'] as List? ?? const [])
                if (leg is Map)
                  ShotLeg(
                    siteId: siteKeyToId[leg['siteKey']],
                    setId: setKeyToId[leg['setKey']],
                    lightSetupId: lightSetupKeyToId[leg['lightSetupKey']],
                  ),
            ]),
          ),
        ),
      );
      keptShots.add(id);
      shotKeyToId[m['shotKey'] as String] = id;
    }
    if (inPlace) {
      await (db.delete(db.shots)..where(
            (s) => s.projectId.equals(projectId) & s.id.isNotIn(keptShots),
          ))
          .go();
    }

    for (final row in bundle['shotReferences'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final shotId = shotKeyToId[m['shotKey'] as String];
      if (shotId == null) continue;
      await db.insertShotReference(
        ShotReferencesCompanion.insert(
          uid: bundleUid(m['uid']),
          shotId: shotId,
          imagePath: m['imagePath'] as String,
          source: Value(m['source'] as String? ?? 'manual'),
          sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
        ),
      );
    }

    // La principal de cada plano apunta a su referencia importada.
    for (final row in bundle['shots'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final primaryUid = m['primaryReferenceUid'] as String?;
      final shotId = shotKeyToId[m['shotKey']];
      if (primaryUid == null || shotId == null) continue;
      final reference =
          await (db.select(db.shotReferences)..where(
                (r) => r.shotId.equals(shotId) & r.uid.equals(primaryUid),
              ))
              .getSingleOrNull();
      if (reference == null) continue;
      await (db.update(db.shots)..where((s) => s.id.equals(shotId))).write(
        ShotsCompanion(referenceImagePath: Value(reference.imagePath)),
      );
    }

    final elementKeyToId = <String, int>{};
    for (final row in bundle['cameraPlanElements'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final shotId = shotKeyToId[m['shotKey'] as String];
      if (shotId == null) continue;
      final elKey = m['elementKey'] as String;
      final id = await db.insertCameraPlanElement(
        CameraPlanElementsCompanion.insert(
          shotId: shotId,
          type: m['type'] as String,
          x: Value((m['x'] as num?)?.toDouble() ?? 0),
          y: Value((m['y'] as num?)?.toDouble() ?? 0),
          rotation: Value((m['rotation'] as num?)?.toDouble() ?? 0),
          label: Value(m['label'] as String?),
          color: Value(m['color'] as String?),
          cameraStabilization: Value(m['cameraStabilization'] as String?),
          cameraLens: Value(m['cameraLens'] as String?),
          cameraLetter: Value(m['cameraLetter'] as String? ?? 'A'),
          cameraNumber: Value(bundleIntOr(m['cameraNumber'], 1)),
          lightType: Value(m['lightType'] as String?),
          lukaCompatible: Value(m['lukaCompatible'] as bool? ?? false),
          lukaFixtureId: Value(m['lukaFixtureId'] as String?),
          externalMappingJson: Value(m['externalMappingJson'] as String?),
          propsJson: Value(m['propsJson'] as String?),
          sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
        ),
      );
      elementKeyToId[elKey] = id;
    }

    for (final row in bundle['cameraPathPoints'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final elId = elementKeyToId[m['elementKey'] as String];
      if (elId == null) continue;
      await db
          .into(db.cameraPathPoints)
          .insert(
            CameraPathPointsCompanion.insert(
              elementId: elId,
              x: (m['x'] as num).toDouble(),
              y: (m['y'] as num).toDouble(),
              pointNumber: bundleIntOr(m['pointNumber'] ?? m['sortOrder'], 0),
            ),
          );
    }

    final docKeyToId = <String, int>{};
    final keptDocs = <int>{};
    for (final row in bundle['shootDocuments'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final uid = m['uid'] as String?;
      final companion = ShootDocumentsCompanion.insert(
        // Sin uid (de una versión anterior) se rellena luego como en la
        // migración, igual en todos los equipos.
        uid: Value(uid),
        projectId: projectId,
        name: m['name'] as String,
        description: Value(m['description'] as String?),
        defaultVisibilityJson: Value(m['defaultVisibilityJson'] as String?),
        layoutPreset: Value(m['layoutPreset'] as String? ?? 'freeform'),
        shootDate: Value(m['shootDate'] as String?),
        isPrimaryOnSet: Value(m['isPrimaryOnSet'] as bool? ?? false),
        includeCoverInPdf: Value(m['includeCoverInPdf'] as bool? ?? true),
        kind: Value(m['kind'] as String? ?? 'freeform'),
        locationSiteId: Value(siteKeyToId[m['siteKey']]),
        shootFromTime: Value(m['shootFromTime'] as String?),
        shootToTime: Value(m['shootToTime'] as String?),
        weatherOptionsJson: Value(m['weatherOptionsJson'] as String?),
        weatherSnapshotJson: Value(m['weatherSnapshotJson'] as String?),
        dayOrder: Value(m['dayOrder'] as int?),
      );
      final existing = docIdByUid[uid];
      final int id;
      if (existing == null) {
        id = await db.into(db.shootDocuments).insert(companion);
      } else {
        await (db.update(
          db.shootDocuments,
        )..where((d) => d.id.equals(existing))).write(companion);
        id = existing;
      }
      keptDocs.add(id);
      docKeyToId[m['documentKey'] as String] = id;
    }

    final keptBlocks = <int>{};
    for (final row in bundle['shootDocumentBlocks'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final docId = docKeyToId[m['documentKey'] as String];
      if (docId == null) continue;
      final uid = m['uid'] as String?;
      final companion = ShootDocumentBlocksCompanion.insert(
        uid: Value(uid),
        documentId: docId,
        blockType: m['blockType'] as String,
        sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
        sceneId: Value(
          m['sceneKey'] != null ? sceneKeyToId[m['sceneKey'] as String] : null,
        ),
        shotId: Value(
          m['shotKey'] != null ? shotKeyToId[m['shotKey'] as String] : null,
        ),
        scriptExcerpt: Value(m['scriptExcerpt'] as String?),
        customLabel: Value(m['customLabel'] as String?),
        noteBody: Value(m['noteBody'] as String?),
        imagePath: Value(m['imagePath'] as String?),
        charactersJson: Value(m['charactersJson'] as String?),
        durationSeconds: Value(m['durationSeconds'] as int?),
        visibilityJson: Value(m['visibilityJson'] as String?),
        contentOverridesJson: Value(m['contentOverridesJson'] as String?),
      );
      final existing = blockIdByUid[uid];
      if (existing == null) {
        keptBlocks.add(await db.into(db.shootDocumentBlocks).insert(companion));
      } else {
        await (db.update(
          db.shootDocumentBlocks,
        )..where((b) => b.id.equals(existing))).write(companion);
        keptBlocks.add(existing);
      }
    }
    if (docsInPlace) {
      // Lo que ya no está en la nube se va, con sus bloques.
      final goneBlocks = [
        for (final b in localBlocks)
          if (!keptBlocks.contains(b.id)) b.id,
      ];
      if (goneBlocks.isNotEmpty) {
        await (db.delete(
          db.shootDocumentBlocks,
        )..where((b) => b.id.isIn(goneBlocks))).go();
      }
      final goneDocs = [
        for (final d in localDocs)
          if (!keptDocs.contains(d.id)) d.id,
      ];
      if (goneDocs.isNotEmpty) {
        await (db.delete(
          db.shootDocumentBlocks,
        )..where((b) => b.documentId.isIn(goneDocs))).go();
        await (db.delete(
          db.shootDocuments,
        )..where((d) => d.id.isIn(goneDocs))).go();
      }
    }
    await ShootUids.backfill(db);

    for (final row in bundle['projectEquipment'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final equipmentId = bundleInt(m['equipmentId']);
      if (equipmentId == null) continue;
      await db
          .into(db.projectEquipment)
          .insert(
            ProjectEquipmentCompanion.insert(
              projectId: projectId,
              equipmentType: m['equipmentType'] as String? ?? 'unknown',
              equipmentId: equipmentId,
              source: Value(m['source'] as String? ?? 'rental'),
              status: Value(m['status'] as String? ?? 'available'),
              notes: Value(m['notes'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    final groupKeyToId = <String, int>{};
    for (final row in bundle['moodboardGroups'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final id = await db
          .into(db.moodboardGroups)
          .insert(
            MoodboardGroupsCompanion.insert(
              projectId: projectId,
              category: m['category'] as String,
              name: m['name'] as String,
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
      groupKeyToId[m['groupKey'] as String] = id;
    }

    final moodboardKeyToId = <String, int>{};
    // Id de cada still en el dispositivo de origen → id recién creado.
    final moodboardIdMap = <int, int>{};
    final moodboardBibleKeys = <int, String>{};
    for (final row in bundle['moodboardImages'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final groupKey = m['groupKey'] as String?;
      final setKey = m['setKey'] as String?;
      final id = await db
          .into(db.moodboardImages)
          .insert(
            MoodboardImagesCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              imagePath: m['imagePath'] as String,
              bibleId: Value(bundleInt(m['bibleId'])),
              source: Value(m['source'] as String? ?? 'manual'),
              category: Value(m['category'] as String?),
              groupId: Value(groupKey != null ? groupKeyToId[groupKey] : null),
              caption: Value(m['caption'] as String?),
              filmReference: Value(m['filmReference'] as String?),
              linkedSceneId: Value(bundleInt(m['linkedSceneId'])),
              linkedLocationName: Value(m['linkedLocationName'] as String?),
              linkedLocationBasePlanId: Value(
                setKey != null ? setKeyToId[setKey] : null,
              ),
              assignedSections: Value(m['assignedSections'] as String?),
              assignedCardIds: Value(m['assignedCardIds'] as String?),
              metaJson: Value(m['metaJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
      final mediaKey = m['mediaKey'] as String?;
      if (mediaKey != null) moodboardKeyToId[mediaKey] = id;
      final localId = bundleInt(m['localId']);
      if (localId != null) moodboardIdMap[localId] = id;
      final bibleKey =
          m['bibleKey'] as String? ??
          (bundleInt(m['bibleId']) != null
              ? 'vb:${bundleInt(m['bibleId'])}'
              : null);
      if (bibleKey != null) moodboardBibleKeys[id] = bibleKey;
    }

    for (final row in bundle['lookBibles'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      m.remove('id');
      m.remove('projectId');
      await db
          .into(db.lookBibles)
          .insert(
            LookBiblesCompanion.insert(
              projectId: projectId,
              visualConcept: Value(m['visualConcept'] as String?),
              colorPalette: Value(m['colorPalette'] as String?),
              lutName: Value(m['lutName'] as String?),
              filmReferences: Value(m['filmReferences'] as String?),
              lightingPhilosophy: Value(m['lightingPhilosophy'] as String?),
              contrastStyle: Value(m['contrastStyle'] as String?),
              actOneNotes: Value(m['actOneNotes'] as String?),
              actTwoNotes: Value(m['actTwoNotes'] as String?),
              actThreeNotes: Value(m['actThreeNotes'] as String?),
              moodboardImages: Value(m['moodboardImages'] as String?),
            ),
          );
    }

    final vbKeyToId = <String, int>{};
    for (final row in bundle['visualBibles'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final oldId = bundleInt(m['id']);
      m.remove('id');
      m.remove('projectId');
      final vb = VisualBible.fromJson({
        ...m,
        'id': 0,
        'projectId': projectId,
        'updatedAt': (bundleDateTime(m['updatedAt']) ?? DateTime.now())
            .toIso8601String(),
      });
      final id = await db
          .into(db.visualBibles)
          .insert(vb.toCompanion(true).copyWith(id: const Value.absent()));
      if (oldId != null) vbKeyToId['vb:$oldId'] = id;
      vbKeyToId['vb:$id'] = id;
    }

    // Los stills se crean antes que la biblia: ahora se enlazan a la nueva.
    for (final entry in moodboardBibleKeys.entries) {
      await (db.update(
        db.moodboardImages,
      )..where((m) => m.id.equals(entry.key))).write(
        MoodboardImagesCompanion(bibleId: Value(vbKeyToId[entry.value])),
      );
    }

    for (final row in bundle['visualBibleVersions'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      m.remove('bibleKey');
      m.remove('id');
      m.remove('bibleId');
      await db
          .into(db.visualBibleVersions)
          .insert(
            VisualBibleVersionsCompanion.insert(
              bibleId: bibleId,
              label: m['label'] as String,
              snapshotJson: m['snapshotJson'] as String,
              changeNote: Value(m['changeNote'] as String?),
            ),
          );
    }

    for (final row in bundle['visualBibleColorBlocks'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      m.remove('bibleKey');
      m.remove('id');
      m.remove('bibleId');
      await db
          .into(db.visualBibleColorBlocks)
          .insert(
            VisualBibleColorBlocksCompanion.insert(
              bibleId: bibleId,
              blockName: m['blockName'] as String,
              dominantColors: m['dominantColors'] as String,
              emotionalIntent: Value(m['emotionalIntent'] as String?),
              accentColors: Value(m['accentColors'] as String?),
              prohibitedColors: Value(m['prohibitedColors'] as String?),
              colorTempKelvin: Value(bundleInt(m['colorTempKelvin'])),
              referenceImages: Value(m['referenceImages'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    for (final row in bundle['visualBibleLocationRefs'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      final siteKey = m['siteKey'] as String?;
      final setKey = m['setKey'] as String?;
      m.remove('bibleKey');
      m.remove('siteKey');
      m.remove('setKey');
      m.remove('id');
      m.remove('bibleId');
      m.remove('locationSiteId');
      m.remove('locationBasePlanId');
      await db
          .into(db.visualBibleLocationRefs)
          .insert(
            VisualBibleLocationRefsCompanion.insert(
              bibleId: bibleId,
              locationName: m['locationName'] as String,
              locationSiteId: Value(
                siteKey != null ? siteKeyToId[siteKey] : null,
              ),
              locationBasePlanId: Value(
                setKey != null ? setKeyToId[setKey] : null,
              ),
              lightingNote: Value(m['lightingNote'] as String?),
              colorNote: Value(m['colorNote'] as String?),
              stagingNote: Value(m['stagingNote'] as String?),
              referenceImages: Value(m['referenceImages'] as String?),
              linkedShotIds: Value(m['linkedShotIds'] as String?),
              solarOrientation: Value(m['solarOrientation'] as String?),
              availableLightHours: Value(m['availableLightHours'] as String?),
              existingPracticals: Value(m['existingPracticals'] as String?),
              estimatedColorTempKelvin: Value(
                bundleInt(m['estimatedColorTempKelvin']),
              ),
            ),
          );
    }

    for (final row in bundle['bibleSectionGroups'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      m.remove('bibleKey');
      m.remove('bibleId');
      await db
          .into(db.bibleSectionGroups)
          .insert(
            BibleSectionGroupsCompanion.insert(
              id: m['id'] as String,
              bibleId: bibleId,
              label: m['label'] as String,
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
              isBuiltIn: Value(m['isBuiltIn'] as bool? ?? true),
            ),
          );
    }

    for (final row in bundle['bibleSectionDefinitions'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      m.remove('bibleKey');
      m.remove('bibleId');
      await db
          .into(db.bibleSectionDefinitions)
          .insert(
            BibleSectionDefinitionsCompanion.insert(
              id: m['id'] as String,
              bibleId: bibleId,
              groupId: m['groupId'] as String,
              label: m['label'] as String,
              iconKey: Value(m['iconKey'] as String? ?? 'article'),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
              isBuiltIn: Value(m['isBuiltIn'] as bool? ?? true),
              isHidden: Value(m['isHidden'] as bool? ?? false),
              template: Value(m['template'] as String? ?? 'standard'),
              contentJson: Value(
                BibleImageLinks.remap(
                  m['contentJson'] as String?,
                  moodboardIdMap,
                ),
              ),
            ),
          );
    }

    for (final row in bundle['visualBibleNarrativeCards'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      final setKey = m['setKey'] as String?;
      await db
          .into(db.visualBibleNarrativeCards)
          .insert(
            VisualBibleNarrativeCardsCompanion.insert(
              bibleId: bibleId,
              sectionId: m['sectionId'] as String,
              kind: m['kind'] as String,
              title: m['title'] as String,
              body: Value(m['body'] as String?),
              coverMoodboardImageId: Value(
                moodboardIdMap[bundleInt(m['coverImageLocalId'])],
              ),
              locationBasePlanId: Value(
                setKey != null ? setKeyToId[setKey] : null,
              ),
              metaJson: Value(m['metaJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    for (final row in bundle['bibleSectionEvidence'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      await db
          .into(db.bibleSectionEvidence)
          .insert(
            BibleSectionEvidenceCompanion.insert(
              uid: bundleUid(m['uid']),
              bibleId: bibleId,
              sectionId: m['sectionId'] as String,
              imagePath: m['imagePath'] as String,
              targetType: Value(m['targetType'] as String? ?? 'section'),
              targetId: Value(bundleInt(m['targetId'])),
              caption: Value(m['caption'] as String?),
              equipmentRefJson: Value(m['equipmentRefJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    for (final row in bundle['bibleComments'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      m.remove('bibleKey');
      m.remove('id');
      m.remove('bibleId');
      await db
          .into(db.bibleComments)
          .insert(
            BibleCommentsCompanion.insert(
              bibleId: bibleId,
              authorRole: m['authorRole'] as String,
              targetType: m['targetType'] as String,
              targetId: Value(bundleInt(m['targetId'])),
              comment: m['comment'] as String,
            ),
          );
    }

    for (final row in bundle['exposureBlocks'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      await db
          .into(db.exposureBlocks)
          .insert(
            ExposureBlocksCompanion.insert(
              bibleId: bibleId,
              blockName: m['blockName'] as String,
              highlightStrategy: Value(m['highlightStrategy'] as String?),
              shadowStrategy: Value(m['shadowStrategy'] as String?),
              keyFillRatio: Value(m['keyFillRatio'] as String?),
              narrativeIntent: Value(m['narrativeIntent'] as String?),
              referenceImages: Value(m['referenceImages'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    final lightingKeyToId = <String, int>{};
    for (final row in bundle['lightingSetups'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      final lightingId = await db
          .into(db.lightingSetups)
          .insert(
            LightingSetupsCompanion.insert(
              uid: bundleUid(m['uid']),
              bibleId: bibleId,
              setupName: m['setupName'] as String,
              narrativeNote: Value(m['narrativeNote'] as String?),
              diagramJson: m['diagramJson'] as String,
              gelNotes: Value(m['gelNotes'] as String?),
              practicalMotivation: Value(m['practicalMotivation'] as String?),
              referenceImagePath: Value(m['referenceImagePath'] as String?),
              planSetupId: Value(lightSetupKeyToId[m['planSetupKey']]),
              locationSiteId: Value(siteKeyToId[m['locationSiteKey']]),
              locationBasePlanId: Value(setKeyToId[m['locationSetKey']]),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
      if (m['uid'] case final String uid) lightingKeyToId[uid] = lightingId;
    }

    for (final row in bundle['cameraTests'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      await db
          .into(db.cameraTests)
          .insert(
            CameraTestsCompanion.insert(
              uid: bundleUid(m['uid']),
              bibleId: bibleId,
              testName: m['testName'] as String,
              cameraId: Value(bundleInt(m['cameraId'])),
              lensId: Value(bundleInt(m['lensId'])),
              lutName: Value(m['lutName'] as String?),
              lightCondition: Value(m['lightCondition'] as String?),
              notes: Value(m['notes'] as String?),
              imagePaths: m['imagePaths'] as String,
              testedAt: Value(bundleDateTime(m['testedAt'])),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    for (final row in bundle['visualBibleDocuments'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final bibleId = vbKeyToId[m['bibleKey'] as String];
      if (bibleId == null) continue;
      await db
          .into(db.visualBibleDocuments)
          .insert(
            VisualBibleDocumentsCompanion.insert(
              bibleId: bibleId,
              projectId: projectId,
              documentJson: m['documentJson'] as String,
              documentSchemaVersion: Value(
                bundleIntOr(m['documentSchemaVersion'], 1),
              ),
              updatedAt: Value(
                bundleDateTime(m['updatedAt']) ?? DateTime.now(),
              ),
            ),
          );
    }

    for (final row in bundle['projectAnnotatedPdfs'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      await db
          .into(db.projectAnnotatedPdfs)
          .insert(
            ProjectAnnotatedPdfsCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              moduleType: m['moduleType'] as String,
              pdfPath: m['pdfPath'] as String,
            ),
          );
    }

    for (final row in bundle['planImages'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final key = m['targetKey'] as String?;
      final targetType = m['targetType'] as String? ?? '';
      final targetId = switch (targetType) {
        'site' => siteKeyToId[key],
        'set' => setKeyToId[key],
        'lightSetup' => lightSetupKeyToId[key],
        'shot' => shotKeyToId[key],
        _ => null,
      };
      if (targetId == null) continue;
      double num0(Object? v, double or) => (v as num?)?.toDouble() ?? or;
      await db
          .into(db.planImages)
          .insert(
            PlanImagesCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              targetType: targetType,
              targetId: targetId,
              path: Value(m['path'] as String?),
              source: Value(m['source'] as String? ?? 'archivo'),
              caption: Value(m['caption'] as String?),
              x: num0(m['x'], 0),
              y: num0(m['y'], 0),
              w: num0(m['w'], 200),
              h: num0(m['h'], 150),
              rotation: Value(num0(m['rotation'], 0)),
              opacity: Value(num0(m['opacity'], 1)),
              above: Value(m['above'] as bool? ?? false),
              locked: Value(m['locked'] as bool? ?? false),
              terrain: Value(m['terrain'] as bool? ?? false),
              linkedShotId: Value(shotKeyToId[m['linkedShotKey']]),
              commentsJson: Value(m['commentsJson'] as String?),
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }

    for (final row in bundle['locationCaptures'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      await db
          .into(db.locationCaptures)
          .insert(
            LocationCapturesCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              siteId: Value(siteKeyToId[m['siteKey']]),
              setId: Value(setKeyToId[m['setKey']]),
              name: m['name'] as String? ?? 'Captura',
              photoCount: Value(bundleIntOr(m['photoCount'], 0)),
              bytes: Value(bundleIntOr(m['bytes'], 0)),
              status: Value(m['status'] as String? ?? 'en_iphone'),
              progress: Value((m['progress'] as num?)?.toDouble() ?? 0),
              originInstallId: Value(m['originInstallId'] as String?),
              builderInstallId: Value(m['builderInstallId'] as String?),
              error: Value(m['error'] as String?),
              createdAt: Value(
                bundleDateTime(m['createdAt']) ?? DateTime.now(),
              ),
              updatedAt: Value(
                bundleDateTime(m['updatedAt']) ?? DateTime.now(),
              ),
            ),
          );
    }

    for (final row in bundle['projectAnnotationDocuments'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      final targetType = m['targetType'] as String? ?? 'unknown';
      final targetKey = m['targetKey'] as String?;
      final remappedTargetId = switch (targetType) {
        'camera_plan_site' =>
          targetKey != null ? siteKeyToId[targetKey]?.toString() : null,
        'camera_plan_set' =>
          targetKey != null ? setKeyToId[targetKey]?.toString() : null,
        'camera_plan_shot' =>
          targetKey != null ? shotKeyToId[targetKey]?.toString() : null,
        'moodboard_image' =>
          targetKey != null ? moodboardKeyToId[targetKey]?.toString() : null,
        'camera_plan_light_setup' =>
          targetKey != null ? lightSetupKeyToId[targetKey]?.toString() : null,
        'lighting_setup' =>
          targetKey != null ? lightingKeyToId[targetKey]?.toString() : null,
        _ => null,
      };
      // Un dibujo de una fila que no ha llegado no tiene adónde ir: tomar el
      // id del otro equipo lo pegaría a otra cosa o chocaría con otro dibujo.
      if (_keyedAnnotationTargets.contains(targetType) &&
          remappedTargetId == null) {
        continue;
      }
      final targetId = remappedTargetId ?? m['targetId']?.toString();
      if (targetId == null) continue;
      await db
          .into(db.projectAnnotationDocuments)
          .insert(
            mode: InsertMode.insertOrIgnore,
            ProjectAnnotationDocumentsCompanion.insert(
              projectId: projectId,
              targetType: targetType,
              targetId: targetId,
              documentJson: m['documentJson'] as String? ?? '{}',
              documentSchemaVersion: Value(
                bundleIntOr(m['documentSchemaVersion'], 1),
              ),
              createdAt: Value(
                DateTime.tryParse(m['createdAt'] as String? ?? '') ??
                    DateTime.now(),
              ),
              updatedAt: Value(
                DateTime.tryParse(m['updatedAt'] as String? ?? '') ??
                    DateTime.now(),
              ),
            ),
          );
    }

    for (final row in bundle['opticsLabSamples'] as List? ?? []) {
      final m = Map<String, dynamic>.from(row as Map);
      await db
          .into(db.opticsLabSamples)
          .insert(
            OpticsLabSamplesCompanion.insert(
              uid: bundleUid(m['uid']),
              projectId: projectId,
              imagePath: m['imagePath'] as String,
              sortOrder: Value(bundleIntOr(m['sortOrder'], 0)),
            ),
          );
    }
  }
}
