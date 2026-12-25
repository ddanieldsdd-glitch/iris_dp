import 'dart:async';

import '../access/shared_edit_pause.dart';
import '../cloud/project_role.dart';
import 'database_journal.dart';
import 'local_database_backup.dart';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import '../storage/app_storage_config.dart';
import '../storage/ios_container_paths.dart';
import '../sync/sync_merge_store.dart';
import '../utils/error_log.dart';
import '../utils/media_storage.dart';
import '../utils/scene_color.dart';
import '../script/script_scene_matcher.dart';
import '../utils/scene_format.dart';
import '../utils/scene_text_parts.dart';
import '../../shared/visual_bible/bible_section_fields.dart';
import '../../shared/visual_bible/moodboard_association.dart';
import '../../shared/visual_bible/bible_layout.dart' as bible_layout;
import '../../shared/visual_bible/bible_section_ids.dart';
import '../../shared/visual_bible/narrative_card_kind.dart';
import '../../shared/visual_bible/sensor_mode_cascade.dart';
import '../templates/user_template_models.dart';
import 'seed_data.dart';
import '../../shared/equipment/catalog_importer.dart';
import 'plan_layer_migration.dart';
import 'shoot_block_overrides.dart';
import 'shoot_uids.dart';
import 'tables.dart';

part 'app_database.g.dart';

/// Escena del guion tal como la deja el espacio de trabajo de importación.
/// [sceneText] es su texto en el guion, de su cabecera a la siguiente.
typedef WorkspaceScene = ({
  String intExt,
  String dayNight,
  String location,
  String shootSet,
  String locationSite,
  String? name,
  String? description,
  String? locationColor,
  String? charactersJson,
  int? sourceStartIndex,
  String? sceneText,
});

@DriftDatabase(
  tables: [
    ProjectGroups,
    Projects,
    Scenes,
    Shots,
    ShootDocuments,
    ShootDocumentBlocks,
    ShotReferences,
    CameraPlanElements,
    CameraPathPoints,
    LightSetups,
    SetGroups,
    LocationSites,
    LocationBasePlans,
    LocationImages,
    SiteImages,
    Cameras,
    Lenses,
    Lights,
    ProjectEquipment,
    LookBibles,
    ProjectAnnotatedPdfs,
    ProjectAnnotationDocuments,
    VisualBibles,
    VisualBibleColorBlocks,
    VisualBibleLocationRefs,
    VisualBibleNarrativeCards,
    MoodboardGroups,
    MoodboardImages,
    BibleSectionGroups,
    BibleSectionDefinitions,
    UserTemplates,
    ExposureBlocks,
    LightingSetups,
    CameraTests,
    VisualBibleVersions,
    BibleComments,
    CatalogSyncMeta,
    BibleSectionEvidence,
    LukaSyncMeta,
    OpticsLabSamples,
    CloudSyncQueue,
    PendingMediaUploads,
    VisualBibleDocuments,
    PlanTrash,
    PlanImages,
    LocationCaptures,
    RentalHouses,
    RentalReservations,
    RentalItems,
    MaterialItems,
    MaterialMarks,
    MaterialIssues,
    RigPlans,
    Notebooks,
    NotebookSections,
    NotebookPages,
    NotebookImages,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.executor);

  final _readOnlyEdits = StreamController<Project>.broadcast();

  /// Alguien ha cambiado aquí un proyecto que solo consulta: no llegará a
  /// los demás. Lo que baja de la nube no cuenta ([applyingCloud]).
  Stream<Project> get readOnlyEdits => _readOnlyEdits.stream;

  static const _applyingCloudKey = #irisApplyingCloud;

  /// Hace [body] como descarga: sus cambios no son ediciones de nadie.
  static Future<T> applyingCloud<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_applyingCloudKey: true});

  @override
  Future<void> close() {
    unawaited(_readOnlyEdits.close());
    return super.close();
  }

  @override
  int get schemaVersion => kSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await SyncMergeTables.create(this);
      await importEmbeddedCatalog(this);
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await _addColumnIfMissing(m, projects, projects.scriptFilePath);
        await _addColumnIfMissing(m, projects, projects.scriptFileName);
        await _addColumnIfMissing(m, scenes, scenes.sourceStartIndex);
      }
      if (from < 3) {
        await _addColumnIfMissing(m, scenes, scenes.locationId);
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.description,
        );
        await m.createTable(locationImages);
      }
      if (from < 4) {
        await m.createTable(locationSites);
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.siteId,
        );
      }
      if (from < 5) {
        await _addColumnIfMissing(m, scenes, scenes.locationSiteId);
        await _wrapOrphanSetsInSites();
        await _backfillSceneLocationSites();
      }
      if (from < 6) {
        await m.createTable(siteImages);
      }
      if (from < 7) {
        await _ensureDefaultSetsForAllSites();
      }
      if (from < 8) {
        await _addColumnIfMissing(
          m,
          locationSites,
          locationSites.floorPlanJson,
        );
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.floorPlanJson,
        );
      }
      if (from < 9) {
        await m.createTable(cameras);
        await m.createTable(lenses);
        await m.createTable(lights);
        await m.createTable(projectEquipment);
        await _seedEquipmentCatalog();
      }
      if (from < 10) {
        await _addColumnIfMissing(m, locationSites, locationSites.scanPath);
        await _addColumnIfMissing(m, locationSites, locationSites.scanSource);
        await _addColumnIfMissing(
          m,
          locationSites,
          locationSites.scanMetadataJson,
        );
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.scanPath,
        );
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.scanSource,
        );
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.scanMetadataJson,
        );
      }
      if (from < 11) {
        await _addColumnIfMissing(
          m,
          cameraPlanElements,
          cameraPlanElements.externalMappingJson,
        );
      }
      if (from < 12) {
        await m.createTable(lookBibles);
        await m.createTable(projectAnnotatedPdfs);
      }
      if (from < 13) {
        await m.createTable(visualBibles);
        await m.createTable(visualBibleColorBlocks);
        await m.createTable(visualBibleLocationRefs);
        await m.createTable(moodboardImages);
        await _migrateLookBiblesToVisualBibles();
      }
      if (from < 14) {
        await _addColumnIfMissing(m, cameras, cameras.dynamicRangeStops);
        await _addColumnIfMissing(m, cameras, cameras.colorScience);
        await _addColumnIfMissing(m, cameras, cameras.nativeIso);
        await _addColumnIfMissing(m, cameras, cameras.logFormats);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.primaryCameraId,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.recordingFormat,
        );
        await _addColumnIfMissing(m, visualBibles, visualBibles.codec);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.resolutionNotes,
        );
        await _addColumnIfMissing(m, visualBibles, visualBibles.frameRateNotes);
        await _addColumnIfMissing(m, visualBibles, visualBibles.nativeIso);
        await _addColumnIfMissing(m, visualBibles, visualBibles.defaultTStop);
        await _addColumnIfMissing(m, visualBibles, visualBibles.ndNotes);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.deliveryColorSpace,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.captureResolution,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.deliveryResolution,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.workflowPipeline,
        );
        await _addColumnIfMissing(m, visualBibles, visualBibles.diffusionNotes);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.sensorShadowBehavior,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.colorScienceNotes,
        );
        await _addColumnIfMissing(m, visualBibles, visualBibles.lowLightNotes);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.opticCharacterNotes,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.filtrationNotes,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.cameraMovementsJson,
        );
        await _addColumnIfMissing(m, visualBibles, visualBibles.actVisualNotes);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.cameraNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.opticsNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.exposureNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.lightingNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.colorNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.formatNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.textureNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.conceptNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.solarOrientation,
        );
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.availableLightHours,
        );
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.existingPracticals,
        );
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.estimatedColorTempKelvin,
        );
        await m.createTable(exposureBlocks);
        await m.createTable(lightingSetups);
        await m.createTable(cameraTests);
        await m.createTable(visualBibleVersions);
        await m.createTable(bibleComments);
      }
      if (from < 15) {
        await _addColumnIfMissing(m, cameras, cameras.mountType);
        await _addColumnIfMissing(m, cameras, cameras.sensorModesJson);
        await _addColumnIfMissing(m, cameras, cameras.recordingResolutionsJson);
        await _addColumnIfMissing(m, cameras, cameras.weightKg);
        await _addColumnIfMissing(m, cameras, cameras.powerDrawW);
        await _addColumnIfMissing(m, cameras, cameras.heroImagePath);
        await _addColumnIfMissing(m, cameras, cameras.manufacturerUrl);
        await _addColumnIfMissing(m, cameras, cameras.externalId);
        await _addColumnIfMissing(m, cameras, cameras.catalogVersion);
        await _addColumnIfMissing(m, cameras, cameras.isCustom);
        await _addColumnIfMissing(m, lenses, lenses.mountType);
        await _addColumnIfMissing(m, lenses, lenses.imageCircleMm);
        await _addColumnIfMissing(m, lenses, lenses.isAnamorphic);
        await _addColumnIfMissing(m, lenses, lenses.squeezeRatio);
        await _addColumnIfMissing(m, lenses, lenses.closeFocusM);
        await _addColumnIfMissing(m, lenses, lenses.frontDiameterMm);
        await _addColumnIfMissing(m, lenses, lenses.lensType);
        await _addColumnIfMissing(m, lenses, lenses.heroImagePath);
        await _addColumnIfMissing(m, lenses, lenses.externalId);
        await _addColumnIfMissing(m, lenses, lenses.catalogVersion);
        await _addColumnIfMissing(m, lenses, lenses.isCustom);
        await _addColumnIfMissing(m, lights, lights.beamAngleDeg);
        await _addColumnIfMissing(m, lights, lights.cri);
        await _addColumnIfMissing(m, lights, lights.tlci);
        await _addColumnIfMissing(m, lights, lights.dimmingType);
        await _addColumnIfMissing(m, lights, lights.modifierCompatibilityJson);
        await _addColumnIfMissing(m, lights, lights.heroImagePath);
        await _addColumnIfMissing(m, lights, lights.externalId);
        await _addColumnIfMissing(m, lights, lights.catalogVersion);
        await _addColumnIfMissing(m, lights, lights.isCustom);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.opticsConfigJson,
        );
        await m.createTable(catalogSyncMeta);
        await m.createTable(bibleSectionEvidence);
        await _importEmbeddedCatalogIfNeeded();
      }
      if (from < 16) {
        await _addColumnIfMissing(m, cameras, cameras.series);
        await _addColumnIfMissing(m, cameras, cameras.vintage);
        await _addColumnIfMissing(m, cameras, cameras.rentalTagsJson);
        await _addColumnIfMissing(m, cameras, cameras.lukaCompatible);
        await _addColumnIfMissing(m, cameras, cameras.lukaProfileJson);
        await _addColumnIfMissing(m, lenses, lenses.series);
        await _addColumnIfMissing(m, lenses, lenses.vintage);
        await _addColumnIfMissing(m, lenses, lenses.rentalTagsJson);
        await _addColumnIfMissing(m, lenses, lenses.lukaCompatible);
        await _addColumnIfMissing(m, lenses, lenses.lukaProfileJson);
        await _addColumnIfMissing(m, lights, lights.series);
        await _addColumnIfMissing(m, lights, lights.vintage);
        await _addColumnIfMissing(m, lights, lights.rentalTagsJson);
        await _addColumnIfMissing(m, lights, lights.lukaProfileJson);
        await m.createTable(lukaSyncMeta);
        await _importEmbeddedCatalogIfNeeded();
      }
      if (from < 17) {
        await _addColumnIfMissing(m, scenes, scenes.charactersJson);
      }
      if (from < 18) {
        await _addColumnIfMissing(m, visualBibles, visualBibles.tone);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.creativeIntention,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.stagingApproach,
        );
        await _addColumnIfMissing(m, visualBibles, visualBibles.pointOfView);
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.directionNarrativeIntent,
        );
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.depthOfFieldNotes,
        );
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.stagingNote,
        );
      }
      if (from < 19) {
        await customStatement(
          "UPDATE moodboard_images SET source = 'manual' "
          "WHERE source = 'ai_generated'",
        );
        await customStatement(
          "UPDATE shot_references SET source = 'manual' "
          "WHERE source = 'ai_generated'",
        );
      }
      if (from < 20) {
        await m.createTable(opticsLabSamples);
      }
      if (from < 21) {
        await _addColumnIfMissing(
          m,
          projectEquipment,
          projectEquipment.sortOrder,
        );
      }
      if (from < 22) {
        await _addColumnIfMissing(
          m,
          moodboardImages,
          moodboardImages.assignedSections,
        );
      }
      if (from < 23) {
        await m.createTable(moodboardGroups);
        await _addColumnIfMissing(m, moodboardImages, moodboardImages.groupId);
      }
      if (from < 24) {
        await _migrateEvidenceToMoodboard();
      }
      if (from < 25) {
        await m.createTable(bibleSectionGroups);
        await m.createTable(bibleSectionDefinitions);
        await _seedBibleSectionDefinitionsForExistingBibles();
      }
      if (from < 26) {
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.locationSiteId,
        );
        await _addColumnIfMissing(
          m,
          visualBibleLocationRefs,
          visualBibleLocationRefs.locationBasePlanId,
        );
        await _addColumnIfMissing(
          m,
          moodboardImages,
          moodboardImages.linkedLocationBasePlanId,
        );
        await _backfillLocationForeignKeys();
      }
      if (from < 27) {
        await customStatement(
          "UPDATE bible_section_definitions SET label = 'Dirección' "
          "WHERE id = 'direction'",
        );
        await _seedBibleSectionFieldsJson();
      }
      if (from < 28) {
        await _addColumnIfMissing(m, projects, projects.cloudId);
        await _addColumnIfMissing(m, projects, projects.syncUpdatedAt);
        await m.createTable(cloudSyncQueue);
      }
      if (from < 29) {
        await _addColumnIfMissing(m, projects, projects.characterColorsJson);
      }
      if (from < 30) {
        await m.createTable(shootDocuments);
        await m.createTable(shootDocumentBlocks);
        await _addColumnIfMissing(m, shots, shots.charactersJson);
        await _addColumnIfMissing(m, shots, shots.durationSeconds);
        await _addColumnIfMissing(m, shots, shots.scriptAnchorIndex);
      }
      if (from < 31) {
        await _addColumnIfMissing(m, projects, projects.contentSyncUpdatedAt);
      }
      if (from < 32) {
        await m.createTable(userTemplates);
      }
      if (from < 33) {
        await m.createTable(pendingMediaUploads);
      }
      if (from < 34) {
        await m.createTable(visualBibleDocuments);
      }
      if (from < 35) {
        await _addColumnIfMissing(
          m,
          visualBibles,
          visualBibles.structureInitialized,
        );
        await customStatement(
          'UPDATE visual_bibles SET structure_initialized = 1 '
          'WHERE id IN (SELECT DISTINCT bible_id FROM bible_section_groups)',
        );
      }
      if (from < 36) {
        await m.createTable(projectAnnotationDocuments);
      }
      if (from < 37) {
        await _addColumnIfMissing(m, visualBibles, visualBibles.engineVersion);
      }
      if (from < 38) {
        await _addColumnIfMissing(
          m,
          lightingSetups,
          lightingSetups.locationBasePlanId,
        );
        await _addColumnIfMissing(
          m,
          lightingSetups,
          lightingSetups.locationSiteId,
        );
      }
      if (from < 39) {
        await _addColumnIfMissing(m, moodboardImages, moodboardImages.metaJson);
      }
      if (from < 40) {
        await _addColumnIfMissing(
          m,
          moodboardImages,
          moodboardImages.assignedCardIds,
        );
        await m.createTable(visualBibleNarrativeCards);
      }
      if (from < 41) {
        // Procedencia del catálogo y modelo óptico del master.
        await _addColumnIfMissing(m, cameras, cameras.dataStatus);
        await _addColumnIfMissing(m, cameras, cameras.confidence);
        await _addColumnIfMissing(m, cameras, cameras.verifiedFieldsJson);
        await _addColumnIfMissing(m, cameras, cameras.sourceLabel);
        await _addColumnIfMissing(m, cameras, cameras.sourceUrl);
        await _addColumnIfMissing(m, cameras, cameras.verifiedAt);
        await _addColumnIfMissing(m, lenses, lenses.dataStatus);
        await _addColumnIfMissing(m, lenses, lenses.confidence);
        await _addColumnIfMissing(m, lenses, lenses.verifiedFieldsJson);
        await _addColumnIfMissing(m, lenses, lenses.sourceLabel);
        await _addColumnIfMissing(m, lenses, lenses.sourceUrl);
        await _addColumnIfMissing(m, lenses, lenses.verifiedAt);
        await _addColumnIfMissing(m, lenses, lenses.projectionType);
        await _addColumnIfMissing(m, lenses, lenses.imageAreaWidthMm);
        await _addColumnIfMissing(m, lenses, lenses.imageAreaHeightMm);
        await _addColumnIfMissing(m, lenses, lenses.illuminationArea);
        await _addColumnIfMissing(m, lenses, lenses.vignettingStatus);
        await _addColumnIfMissing(m, lenses, lenses.shadingStatus);
        await _addColumnIfMissing(m, lenses, lenses.portholingStatus);
        await _addColumnIfMissing(m, lenses, lenses.specsJson);
        await _addColumnIfMissing(m, lights, lights.dataStatus);
        await _addColumnIfMissing(m, lights, lights.confidence);
        await _addColumnIfMissing(m, lights, lights.verifiedFieldsJson);
        await _addColumnIfMissing(m, lights, lights.sourceLabel);
        await _addColumnIfMissing(m, lights, lights.sourceUrl);
        await _addColumnIfMissing(m, lights, lights.verifiedAt);
        // El catálogo v7 trae estado y fuente, y deja de inferir el círculo
        // de imagen por formato.
        await _importEmbeddedCatalogIfNeeded();
      }
      if (from < 42) {
        // Planta por capas: esquemas de luz compartidos entre planos.
        await m.createTable(lightSetups);
        await _addColumnIfMissing(m, shots, shots.lightSetupId);
        await _addColumnIfMissing(
          m,
          cameraPlanElements,
          cameraPlanElements.propsJson,
        );
        await _addColumnIfMissing(
          m,
          locationBasePlans,
          locationBasePlans.sitePlacementJson,
        );
        await _addColumnIfMissing(
          m,
          lightingSetups,
          lightingSetups.planSetupId,
        );
        await PlanLayerMigration(this).run();
      }
      if (from < 43) {
        // Fotometría del catálogo y ajustes de luz por plano.
        await _addColumnIfMissing(m, lights, lights.photometryLux);
        await _addColumnIfMissing(m, lights, lights.photometryDistanceM);
        await _addColumnIfMissing(m, shots, shots.lightOverridesJson);
      }
      if (from < 44) {
        // Set por plano y recorrido de los planos secuencia.
        await _addColumnIfMissing(m, shots, shots.locationBasePlanId);
        await _addColumnIfMissing(m, shots, shots.routeJson);
      }
      // Desde aquí, cada columna se añade solo si falta: hay bases con
      // columnas sobrantes de pruebas antiguas (latitude y longitude en
      // location_sites) y una migración a medias no debe dejar la base
      // sin abrir.
      Future<void> add(TableInfo table, GeneratedColumn column) async {
        final rows = await customSelect(
          "SELECT 1 FROM pragma_table_info('${table.actualTableName}') "
          "WHERE name = '${column.name}'",
        ).get();
        if (rows.isEmpty) await _addColumnIfMissing(m, table, column);
      }

      if (from < 45) {
        // Vínculo de las escenas con el guion literario, e imagen de
        // storyboard y color de celda de los planos.
        await add(scenes, scenes.scriptLinked);
        await add(scenes, scenes.scriptHeadingKey);
        await add(scenes, scenes.scriptTextHash);
        await add(scenes, scenes.offScript);
        await add(shots, shots.storyboardImagePath);
        await add(shots, shots.cellStylesJson);
        // Las escenas que se detectaron en el guion ya venían de él.
        await customStatement(
          'UPDATE scenes SET script_linked = 1 '
          'WHERE source_start_index IS NOT NULL',
        );
      }
      if (from < 46) {
        // Ubicación de las localizaciones y jornadas de rodaje.
        await add(locationSites, locationSites.latitude);
        await add(locationSites, locationSites.longitude);
        await add(locationSites, locationSites.placeLabel);
        await add(shootDocuments, shootDocuments.kind);
        await add(shootDocuments, shootDocuments.locationSiteId);
        await add(shootDocuments, shootDocuments.shootFromTime);
        await add(shootDocuments, shootDocuments.shootToTime);
        await add(shootDocuments, shootDocuments.weatherOptionsJson);
        await add(shootDocuments, shootDocuments.weatherSnapshotJson);
      }
      if (from < 47) {
        // Identidad permanente de escenas, planos e imágenes (B1): la nube y
        // los demás dispositivos las reconocen aunque se reordenen.
        final withUid = <(TableInfo, GeneratedColumn)>[
          (scenes, scenes.uid),
          (shots, shots.uid),
          (shotReferences, shotReferences.uid),
          (siteImages, siteImages.uid),
          (locationImages, locationImages.uid),
          (moodboardImages, moodboardImages.uid),
        ];
        for (final (table, column) in withUid) {
          await add(table, column);
          await customStatement(
            'UPDATE ${table.actualTableName} '
            'SET uid = lower(hex(randomblob(16))) WHERE uid IS NULL',
          );
        }
      }
      if (from < 48) {
        // Huellas de sincronización y catálogo del moodboard: de las
        // preferencias del equipo a la base (B2). Se copian la primera vez
        // que se leen.
        await add(projects, projects.contentSyncBaseLocal);
        await add(projects, projects.contentSyncBaseCloud);
        await add(projects, projects.moodboardCatalogJson);
      }
      if (from < 49) {
        // Datos elegidos para la tarjeta del proyecto (B3).
        await add(projects, projects.cardMetricsJson);
      }
      if (from < 50) {
        // Color y tamaño de la tarjeta del proyecto (B3).
        await add(projects, projects.cardColor);
        await add(projects, projects.cardSize);
      }
      if (from < 51) {
        // Identidad permanente de lo que lleva archivos (sincronizarlos).
        final withUid = <(TableInfo, GeneratedColumn)>[
          (lightSetups, lightSetups.uid),
          (lightingSetups, lightingSetups.uid),
          (locationBasePlans, locationBasePlans.uid),
          (locationSites, locationSites.uid),
          (bibleSectionEvidence, bibleSectionEvidence.uid),
          (opticsLabSamples, opticsLabSamples.uid),
          (projectAnnotatedPdfs, projectAnnotatedPdfs.uid),
          (cameraTests, cameraTests.uid),
        ];
        for (final (table, column) in withUid) {
          await add(table, column);
          await customStatement(
            'UPDATE ${table.actualTableName} '
            'SET uid = lower(hex(randomblob(16))) WHERE uid IS NULL',
          );
        }
      }
      if (from < 52) {
        // Versiones de las imágenes: saber si un archivo cambió aquí o en
        // la nube aunque conserve la ruta.
        await add(pendingMediaUploads, pendingMediaUploads.fileStamp);
        await add(pendingMediaUploads, pendingMediaUploads.remoteHash);
      }
      if (from < 53) {
        // Mezcla por elemento: la base de cada proyecto y lo que descartó.
        await SyncMergeTables.create(this);
      }
      if (from < 54) {
        // Escenas partidas del guion técnico importado: 13A, 13B.
        await add(scenes, scenes.numberSuffix);
      }
      if (from < 55) {
        // Papelera de la planta: borrar o vaciar se puede deshacer.
        await m.createTable(planTrash);
      }
      if (from < 56) {
        // Bocetos por escena: con elementos o a mano alzada, sin planos.
        await add(lightSetups, lightSetups.kind);
        await add(lightSetups, lightSetups.sceneId);
      }
      if (from < 57) {
        // Imágenes sobre la planta, debajo o encima de los elementos.
        await m.createTable(planImages);
      }
      if (from < 58) {
        // Encuadres y refuerzos de cada plano al exportarlo.
        await add(shots, shots.exportLayoutJson);
      }
      if (from < 59) {
        // Capturas del iPhone que viajan al PC para hacerse escaneo.
        await m.createTable(locationCaptures);
      }
      if (from < 60) {
        // Qué imagen representa a cada plano: storyboard o referencia.
        await add(shots, shots.coverImage);
      }
      if (from < 61) {
        // Grupos de sets con luz compartida, cambios de entorno por set y
        // orden de rodaje.
        await m.createTable(setGroups);
        await add(lightSetups, lightSetups.groupId);
        await add(lightSetups, lightSetups.envOverridesJson);
        await add(lightSetups, lightSetups.shootOrder);
        await add(locationSites, locationSites.setOrderMode);
      }
      if (from < 62) {
        // Sección de planta por plano y orden de las jornadas.
        await add(shots, shots.planViewJson);
        await add(shootDocuments, shootDocuments.dayOrder);
      }
      if (from < 63) {
        // Reservas de material por casa de alquiler.
        await m.createTable(rentalHouses);
        await m.createTable(rentalReservations);
        await m.createTable(rentalItems);
      }
      if (from < 64) {
        // Jornadas seguras (plan R): uid en jornadas y bloques para mezclar
        // elemento a elemento. Las de antes, con el mismo uid en todos los
        // equipos.
        await add(shootDocuments, shootDocuments.uid);
        await add(shootDocumentBlocks, shootDocumentBlocks.uid);
        await ShootUids.backfill(this);
      }
      if (from < 65) {
        // Copias de consulta de los proyectos de invitados (plan IN).
        await add(projects, projects.mirrorCloudId);
      }
      if (from < 66) {
        // Tu papel en cada proyecto, para las páginas de inicio (LZ.2), y el
        // que te dieron al invitarte (LZ.3).
        await add(projects, projects.myRole);
        // Tu papel si te invitaron: abre la vista de eléctricos (LZ.3).
        await add(projects, projects.memberRole);
      }
      if (from < 67) {
        // Lista de material del proyecto y montajes por pasos.
        await m.createTable(materialItems);
        await m.createTable(rigPlans);
        // Cuadernos (docs/PLAN_BLOC.md).
        await m.createTable(notebooks);
        await m.createTable(notebookSections);
        await m.createTable(notebookPages);
        await m.createTable(notebookImages);
      }
      if (from < 68) {
        // Marcas del material y sus problemas (B.5).
        await m.createTable(materialMarks);
        await m.createTable(materialIssues);
      }
    },
    // Las tablas de la mezcla van en SQL directo y no las comprueba Drift:
    // hubo una base que llegó a 53 sin ellas (una build intermedia) y el
    // paso de arriba ya no vuelve a correr. Crearlas es idempotente.
    beforeOpen: (details) async {
      if (!details.wasCreated) {
        await _createMissingTables();
        await SyncMergeTables.create(this);
      }
      await _createQueryIndexes();
    },
  );

  /// Tablas del esquema que no están en la base. Vacío, salvo que una
  /// actualización se quedara a medias (ver [SchemaGuard]).
  Future<List<TableInfo>> missingTables() async {
    final rows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    ).get();
    final present = {for (final row in rows) row.read<String>('name')};
    return [
      for (final table in allTables)
        if (!present.contains(table.actualTableName)) table,
    ];
  }

  Future<void> _createMissingTables() async {
    final migrator = createMigrator();
    for (final table in await missingTables()) {
      await migrator.createTable(table);
    }
  }

  /// Termina una actualización que se quedó en el esquema [from]. Repite los
  /// pasos desde ahí, que no rehacen lo que ya está, y solo entonces anota la
  /// versión. Lo usa [SchemaGuard].
  Future<void> finishUpgrade(int from) async {
    if (from < kSchemaVersion) {
      await migration.onUpgrade(createMigrator(), from, kSchemaVersion);
    }
    await _createMissingTables();
    await SyncMergeTables.create(this);
    await _createQueryIndexes();
    await customStatement('PRAGMA user_version = $kSchemaVersion');
  }

  /// Índices de las consultas de cada pantalla: sin ellos, cada consulta por
  /// proyecto, escena o plano recorre la tabla entera. Cada escritura repite
  /// las consultas que la miran, así que se nota en todo el proyecto.
  ///
  /// Van aquí y no en una migración porque no cambian los datos: crearlos es
  /// idempotente, y solo cuesta la primera vez.
  Future<void> _createQueryIndexes() async {
    for (final (table, columns) in kQueryIndexes) {
      final name = 'idx_${table}_${columns.replaceAll(', ', '_')}';
      await customStatement(
        'CREATE INDEX IF NOT EXISTS $name ON $table ($columns)',
      );
    }
  }

  /// Añade la columna solo si no existe. `createTable` crea las tablas con
  /// todas las columnas de hoy, así que los pasos posteriores de una base
  /// antigua las encuentran ya puestas; y hay bases con columnas sobrantes de
  /// pruebas. Sin esto, la migración rompe con «duplicate column».
  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, dynamic> table,
    GeneratedColumn<Object> column,
  ) async {
    final existing = await customSelect(
      'PRAGMA table_info("${table.actualTableName}")',
    ).get();
    if (existing.any((r) => r.read<String>('name') == column.name)) return;
    await m.addColumn(table, column);
  }

  Future<void> _seedEquipmentCatalog() async {
    final existing = await select(cameras).get();
    if (existing.isNotEmpty) return;

    for (final c in kSeedCameras) {
      await into(cameras).insert(
        CamerasCompanion.insert(
          brand: c.brand,
          model: c.model,
          sensorWidthMm: c.sensorW,
          sensorHeightMm: c.sensorH,
        ),
      );
    }
    for (final l in kSeedLenses) {
      await into(lenses).insert(
        LensesCompanion.insert(
          brand: l.brand,
          model: l.model,
          focalLength: l.focalLength,
          focalMin: Value(l.focalMin),
          focalMax: Value(l.focalMax),
          minTStop: l.minTStop,
          formatCoverage: l.formatCoverage,
        ),
      );
    }
    for (final light in kSeedLights) {
      await into(lights).insert(
        LightsCompanion.insert(
          brand: light.brand,
          model: light.model,
          lightType: light.type,
          powerW: light.powerW,
          colorTempMin: light.cMin,
          colorTempMax: light.cMax,
          isLukaCompatible: Value(light.luka),
          lukaFixtureId: Value(light.lukaFixtureId),
        ),
      );
    }
  }

  /// Cada localización debe tener al menos un set (mismo nombre que el sitio).
  Future<void> _ensureDefaultSetsForAllSites() async {
    final sites = await select(locationSites).get();
    for (final site in sites) {
      await ensureDefaultSetForSite(projectId: site.projectId, site: site);
    }
  }

  Future<void> _wrapOrphanSetsInSites() async {
    final orphanSets = await (select(
      locationBasePlans,
    )..where((l) => l.siteId.isNull())).get();
    for (final set in orphanSets) {
      final sites = await (select(
        locationSites,
      )..where((s) => s.projectId.equals(set.projectId))).get();
      final siteId = await insertSite(
        LocationSitesCompanion.insert(
          projectId: set.projectId,
          name: set.locationName,
          description: Value(set.description),
          notes: Value(set.notes),
          sortOrder: Value(sites.length),
        ),
      );
      await updateLocation(set.copyWith(siteId: Value(siteId)));
    }
  }

  Future<void> _backfillSceneLocationSites() async {
    final sceneList = await select(scenes).get();
    for (final scene in sceneList) {
      if (scene.locationSiteId != null) continue;
      int? siteId;
      if (scene.locationId != null) {
        final set = await getLocationById(scene.locationId!);
        siteId = set?.siteId;
      }
      if (siteId == null && scene.locationPureName.isNotEmpty) {
        final site = await findSiteByName(
          scene.projectId,
          scene.locationPureName,
        );
        siteId = site?.id;
      }
      if (siteId != null) {
        await update(
          scenes,
        ).replace(scene.copyWith(locationSiteId: Value(siteId)));
      }
    }
  }

  // ── Grupos ─────────────────────────────────────
  Future<List<ProjectGroup>> getAllGroups() => (select(
    projectGroups,
  )..orderBy([(g) => OrderingTerm.asc(g.sortOrder)])).get();

  Stream<List<ProjectGroup>> watchAllGroups() => (select(
    projectGroups,
  )..orderBy([(g) => OrderingTerm.asc(g.sortOrder)])).watch();

  Future<int> insertGroup(ProjectGroupsCompanion g) =>
      into(projectGroups).insert(g);
  Future<bool> updateGroup(ProjectGroup g) => update(projectGroups).replace(g);
  Future<int> deleteGroup(int id) =>
      (delete(projectGroups)..where((g) => g.id.equals(id))).go();

  // ── Proyectos ─────────────────────────────────
  Stream<List<Project>> watchProjects() => (select(
    projects,
  )..orderBy([(p) => OrderingTerm.asc(p.sortOrder)])).watch();

  Stream<List<Project>> watchProjectsByGroup(int? groupId) {
    return (select(projects)
          ..where(
            (p) => groupId == null
                ? p.groupId.isNull()
                : p.groupId.equals(groupId),
          )
          ..orderBy([(p) => OrderingTerm.asc(p.sortOrder)]))
        .watch();
  }

  Future<int> insertProject(ProjectsCompanion project) =>
      into(projects).insert(project);
  Future<bool> updateProject(Project project) =>
      update(projects).replace(project);
  Future<int> deleteProject(int id) async {
    await deleteProjectFully(id);
    return 1;
  }

  /// Elimina proyecto, datos relacionados y archivos en disco.
  Future<void> deleteProjectFully(int id) async {
    await transaction(() async {
      // Sus imágenes pendientes de subir ya no tienen adónde ir.
      await (delete(
        pendingMediaUploads,
      )..where((u) => u.projectId.equals(id))).go();
      final projectShots = await (select(
        shots,
      )..where((s) => s.projectId.equals(id))).get();
      for (final shot in projectShots) {
        await (delete(
          shotReferences,
        )..where((r) => r.shotId.equals(shot.id))).go();
      }
      await (delete(shots)..where((s) => s.projectId.equals(id))).go();
      await (delete(scenes)..where((s) => s.projectId.equals(id))).go();
      await (update(lightingSetups)..where(
            (s) => s.planSetupId.isInQuery(
              selectOnly(lightSetups)
                ..addColumns([lightSetups.id])
                ..where(lightSetups.projectId.equals(id)),
            ),
          ))
          .write(const LightingSetupsCompanion(planSetupId: Value(null)));
      await (delete(lightSetups)..where((s) => s.projectId.equals(id))).go();
      await (delete(setGroups)..where((g) => g.projectId.equals(id))).go();
      await (delete(planImages)..where((i) => i.projectId.equals(id))).go();
      await (delete(
        locationCaptures,
      )..where((c) => c.projectId.equals(id))).go();
      await (delete(planTrash)..where((t) => t.projectId.equals(id))).go();
      await (delete(
        projectEquipment,
      )..where((e) => e.projectId.equals(id))).go();

      final sets = await (select(
        locationBasePlans,
      )..where((l) => l.projectId.equals(id))).get();
      for (final set in sets) {
        await (delete(
          locationImages,
        )..where((i) => i.locationId.equals(set.id))).go();
      }
      await (delete(
        locationBasePlans,
      )..where((l) => l.projectId.equals(id))).go();

      final sites = await (select(
        locationSites,
      )..where((s) => s.projectId.equals(id))).get();
      for (final site in sites) {
        await (delete(siteImages)..where((i) => i.siteId.equals(site.id))).go();
      }
      await (delete(locationSites)..where((s) => s.projectId.equals(id))).go();

      final shootDocs = await (select(
        shootDocuments,
      )..where((d) => d.projectId.equals(id))).get();
      for (final doc in shootDocs) {
        await (delete(
          shootDocumentBlocks,
        )..where((b) => b.documentId.equals(doc.id))).go();
      }
      await (delete(shootDocuments)..where((d) => d.projectId.equals(id))).go();

      await (delete(rigPlans)..where((r) => r.projectId.equals(id))).go();
      await (delete(notebooks)..where((r) => r.projectId.equals(id))).go();
      await (delete(
        notebookSections,
      )..where((r) => r.projectId.equals(id))).go();
      await (delete(notebookPages)..where((r) => r.projectId.equals(id))).go();
      await (delete(
        notebookImages,
      )..where((r) => r.projectId.equals(id))).go();
      await (delete(materialMarks)..where((r) => r.projectId.equals(id))).go();
      await (delete(
        materialIssues,
      )..where((r) => r.projectId.equals(id))).go();
      await (delete(materialItems)..where((r) => r.projectId.equals(id))).go();
      await (delete(rentalItems)..where((r) => r.projectId.equals(id))).go();
      await (delete(
        rentalReservations,
      )..where((r) => r.projectId.equals(id))).go();
      await (delete(rentalHouses)..where((r) => r.projectId.equals(id))).go();

      await (delete(projects)..where((p) => p.id.equals(id))).go();
    });
    await MediaStorage.deleteProjectDirectory(id);
  }

  /// Elimina todo el contenido del proyecto pero conserva la fila Projects.
  ///
  /// Con [keepScenesAndShots] se quedan las escenas y los planos (sus
  /// referencias y elementos de planta sí se borran): la importación los
  /// actualiza en su sitio para que no cambien de id con la pantalla abierta.
  Future<void> deleteProjectContentOnly(
    int id, {
    bool keepScenesAndShots = false,
    bool keepShootDocuments = false,
  }) async {
    await transaction(() async {
      final vbs = await (select(
        visualBibles,
      )..where((v) => v.projectId.equals(id))).get();
      await (delete(
        visualBibleDocuments,
      )..where((d) => d.projectId.equals(id))).go();
      for (final vb in vbs) {
        await (delete(
          bibleComments,
        )..where((c) => c.bibleId.equals(vb.id))).go();
        await (delete(
          bibleSectionDefinitions,
        )..where((s) => s.bibleId.equals(vb.id))).go();
        await (delete(
          bibleSectionGroups,
        )..where((g) => g.bibleId.equals(vb.id))).go();
        await (delete(
          visualBibleNarrativeCards,
        )..where((c) => c.bibleId.equals(vb.id))).go();
        await (delete(
          bibleSectionEvidence,
        )..where((e) => e.bibleId.equals(vb.id))).go();
        await (delete(
          exposureBlocks,
        )..where((e) => e.bibleId.equals(vb.id))).go();
        await (delete(
          lightingSetups,
        )..where((l) => l.bibleId.equals(vb.id))).go();
        await (delete(cameraTests)..where((c) => c.bibleId.equals(vb.id))).go();
        await (delete(
          visualBibleLocationRefs,
        )..where((r) => r.bibleId.equals(vb.id))).go();
        await (delete(
          visualBibleColorBlocks,
        )..where((b) => b.bibleId.equals(vb.id))).go();
        await (delete(
          visualBibleVersions,
        )..where((v) => v.bibleId.equals(vb.id))).go();
      }
      await (delete(visualBibles)..where((v) => v.projectId.equals(id))).go();
      await (delete(lookBibles)..where((l) => l.projectId.equals(id))).go();
      await (delete(
        moodboardImages,
      )..where((m) => m.projectId.equals(id))).go();
      await (delete(
        moodboardGroups,
      )..where((g) => g.projectId.equals(id))).go();
      await (delete(
        opticsLabSamples,
      )..where((o) => o.projectId.equals(id))).go();
      await (delete(
        projectAnnotatedPdfs,
      )..where((p) => p.projectId.equals(id))).go();
      await (delete(
        projectAnnotationDocuments,
      )..where((a) => a.projectId.equals(id))).go();

      final projectShots = await (select(
        shots,
      )..where((s) => s.projectId.equals(id))).get();
      for (final shot in projectShots) {
        final elements = await getCameraPlanElementsForShot(shot.id);
        for (final el in elements) {
          await deleteCameraPlanElement(el.id);
        }
        await (delete(
          shotReferences,
        )..where((r) => r.shotId.equals(shot.id))).go();
      }
      if (!keepScenesAndShots) {
        await (delete(shots)..where((s) => s.projectId.equals(id))).go();
        await (delete(scenes)..where((s) => s.projectId.equals(id))).go();
      }
      await (delete(lightSetups)..where((s) => s.projectId.equals(id))).go();
      await (delete(setGroups)..where((g) => g.projectId.equals(id))).go();
      // La papelera se queda: es de este equipo y sabe volver sola.
      await (delete(planImages)..where((i) => i.projectId.equals(id))).go();
      await (delete(
        locationCaptures,
      )..where((c) => c.projectId.equals(id))).go();
      await (delete(
        projectEquipment,
      )..where((e) => e.projectId.equals(id))).go();

      if (!keepShootDocuments) {
        final shootDocs = await (select(
          shootDocuments,
        )..where((d) => d.projectId.equals(id))).get();
        for (final doc in shootDocs) {
          await (delete(
            shootDocumentBlocks,
          )..where((b) => b.documentId.equals(doc.id))).go();
        }
        await (delete(
          shootDocuments,
        )..where((d) => d.projectId.equals(id))).go();
      }

      final sets = await (select(
        locationBasePlans,
      )..where((l) => l.projectId.equals(id))).get();
      for (final set in sets) {
        await (delete(
          locationImages,
        )..where((i) => i.locationId.equals(set.id))).go();
      }
      await (delete(
        locationBasePlans,
      )..where((l) => l.projectId.equals(id))).go();

      final sites = await (select(
        locationSites,
      )..where((s) => s.projectId.equals(id))).get();
      for (final site in sites) {
        await (delete(siteImages)..where((i) => i.siteId.equals(site.id))).go();
      }
      await (delete(locationSites)..where((s) => s.projectId.equals(id))).go();
    });
  }

  /// Marca el contenido del proyecto como modificado (sync cloud).
  Future<void> touchProjectContent(int projectId) async {
    await (update(projects)..where((p) => p.id.equals(projectId))).write(
      ProjectsCompanion(
        contentSyncUpdatedAt: Value(DateTime.now()),
        updatedAt: Value(DateTime.now()),
      ),
    );
    final project = await getProject(projectId);
    if (project != null &&
        (ProjectRole.isReadOnly(project.memberRole) ||
            SharedEditPause.appliesTo(project.memberRole)) &&
        Zone.current[_applyingCloudKey] != true &&
        !_readOnlyEdits.isClosed) {
      _readOnlyEdits.add(project);
    }
    if (project?.cloudId != null) {
      final pending =
          await (select(cloudSyncQueue)..where(
                (q) =>
                    q.entityType.equals('project_content') &
                    q.localEntityId.equals('$projectId') &
                    q.processed.equals(false),
              ))
              .get();
      if (pending.isEmpty) {
        await into(cloudSyncQueue).insert(
          CloudSyncQueueCompanion.insert(
            entityType: 'project_content',
            localEntityId: '$projectId',
            operation: 'upsert',
            payloadJson: Value('{"cloudId":"${project!.cloudId}"}'),
          ),
        );
      }
    }
  }

  Future<Project?> getProject(int id) =>
      (select(projects)..where((p) => p.id.equals(id))).getSingleOrNull();

  /// Tu papel en el proyecto (LZ.2). Es tuyo, no del proyecto: no toca
  /// `updatedAt`, para no pedir una subida. Entre tus aparatos lo lleva
  /// `ProjectMyRoleSync`, con los ajustes de la cuenta.
  Future<void> setProjectMyRole(int id, String? role) =>
      (update(projects)..where((p) => p.id.equals(id))).write(
        ProjectsCompanion(myRole: Value(role)),
      );

  /// Tu papel en la nube si te invitaron (LZ.3). Solo de este aparato.
  Future<void> setProjectMemberRole(int id, String? role) =>
      (update(projects)..where((p) => p.id.equals(id))).write(
        ProjectsCompanion(memberRole: Value(role)),
      );

  // Duplicar proyecto: copia escenas, planos, localizaciones e imágenes.
  Future<int> duplicateProject(int sourceId) async {
    final source = await getProject(sourceId);
    if (source == null) return -1;

    final newId = await insertProject(
      ProjectsCompanion.insert(
        name: '${source.name} (copia)',
        director: Value(source.director),
        description: Value(source.description),
        clientName: Value(source.clientName),
        status: Value(source.status),
        iconCode: Value(source.iconCode),
        groupId: Value(source.groupId),
        scriptFileName: Value(source.scriptFileName),
        myRole: Value(source.myRole),
      ),
    );

    if (source.scriptFilePath != null) {
      final scriptPath = await MediaStorage.duplicateScriptFile(
        sourceProjectId: sourceId,
        destProjectId: newId,
        sourcePath: source.scriptFilePath,
      );
      if (scriptPath != null) {
        final created = (await getProject(newId))!;
        await updateProject(
          created.copyWith(
            scriptFilePath: Value(scriptPath),
            scriptFileName: Value(source.scriptFileName),
          ),
        );
      }
    }

    final siteIdMap = <int, int>{};
    final sourceSites = await (select(
      locationSites,
    )..where((s) => s.projectId.equals(sourceId))).get();
    for (final site in sourceSites) {
      final newSiteId = await insertSite(
        LocationSitesCompanion.insert(
          projectId: newId,
          name: site.name,
          description: Value(site.description),
          notes: Value(site.notes),
          floorPlanJson: Value(site.floorPlanJson),
          scanPath: Value(site.scanPath),
          scanSource: Value(site.scanSource),
          scanMetadataJson: Value(site.scanMetadataJson),
          sortOrder: Value(site.sortOrder),
        ),
      );
      siteIdMap[site.id] = newSiteId;

      final siteImagesList = await (select(
        siteImages,
      )..where((i) => i.siteId.equals(site.id))).get();
      for (final img in siteImagesList) {
        final newPath = await MediaStorage.duplicateImageFile(
          destProjectId: newId,
          sourcePath: img.imagePath,
          subfolder: 'sites/$newSiteId',
          prefix: 'img',
        );
        if (newPath != null) {
          await insertSiteImage(
            SiteImagesCompanion.insert(
              siteId: newSiteId,
              imagePath: newPath,
              caption: Value(img.caption),
              kind: Value(img.kind),
              timeOfDay: Value(img.timeOfDay),
              sortOrder: Value(img.sortOrder),
            ),
          );
        }
      }
    }

    final setIdMap = <int, int>{};
    final sourceSets = await (select(
      locationBasePlans,
    )..where((l) => l.projectId.equals(sourceId))).get();
    for (final set in sourceSets) {
      final newSiteId = set.siteId != null ? siteIdMap[set.siteId!] : null;
      final newSetId = await insertLocation(
        LocationBasePlansCompanion.insert(
          projectId: newId,
          siteId: Value(newSiteId),
          locationName: set.locationName,
          description: Value(set.description),
          imagePath: Value(set.imagePath),
          color: Value(set.color),
          notes: Value(set.notes),
          model3dPath: Value(set.model3dPath),
          floorPlanJson: Value(set.floorPlanJson),
          sitePlacementJson: Value(set.sitePlacementJson),
          scanPath: Value(set.scanPath),
          scanSource: Value(set.scanSource),
          scanMetadataJson: Value(set.scanMetadataJson),
          sortOrder: Value(set.sortOrder),
        ),
      );
      setIdMap[set.id] = newSetId;

      final locImages = await (select(
        locationImages,
      )..where((i) => i.locationId.equals(set.id))).get();
      for (final img in locImages) {
        final newPath = await MediaStorage.duplicateImageFile(
          destProjectId: newId,
          sourcePath: img.imagePath,
          subfolder: 'locations/$newSetId',
          prefix: 'img',
        );
        if (newPath != null) {
          await insertLocationImage(
            LocationImagesCompanion.insert(
              locationId: newSetId,
              imagePath: newPath,
              caption: Value(img.caption),
              kind: Value(img.kind),
              timeOfDay: Value(img.timeOfDay),
              sortOrder: Value(img.sortOrder),
            ),
          );
        }
      }
    }

    final groupIdMap = <int, int>{};
    for (final group in await getSetGroupsForProject(sourceId)) {
      groupIdMap[group.id] = await insertSetGroup(
        SetGroupsCompanion.insert(
          projectId: newId,
          locationSiteId: Value(
            group.locationSiteId != null
                ? siteIdMap[group.locationSiteId!]
                : null,
          ),
          name: group.name,
          planJson: Value(group.planJson),
          sortOrder: Value(group.sortOrder),
        ),
      );
    }

    final lightSetupIdMap = <int, int>{};
    for (final setup in await getLightSetupsForProject(sourceId)) {
      lightSetupIdMap[setup.id] = await insertLightSetup(
        LightSetupsCompanion.insert(
          projectId: newId,
          locationSiteId: Value(
            setup.locationSiteId != null
                ? siteIdMap[setup.locationSiteId!]
                : null,
          ),
          locationBasePlanId: Value(
            setup.locationBasePlanId != null
                ? setIdMap[setup.locationBasePlanId!]
                : null,
          ),
          name: setup.name,
          status: Value(setup.status),
          origin: Value(setup.origin),
          category: Value(setup.category),
          planJson: Value(setup.planJson),
          sketchJson: Value(setup.sketchJson),
          sketchImagePath: Value(setup.sketchImagePath),
          sortOrder: Value(setup.sortOrder),
          groupId: Value(
            setup.groupId != null ? groupIdMap[setup.groupId!] : null,
          ),
          envOverridesJson: Value(setup.envOverridesJson),
          shootOrder: Value(setup.shootOrder),
        ),
      );
    }

    final sceneIdMap = <int, int>{};
    final sourceScenes = await (select(
      scenes,
    )..where((s) => s.projectId.equals(sourceId))).get();

    for (final scene in sourceScenes) {
      final newSceneId = await into(scenes).insert(
        ScenesCompanion.insert(
          projectId: newId,
          number: scene.number,
          name: scene.name,
          locationCanonical: scene.locationCanonical,
          locationPureName: scene.locationPureName,
          intExt: Value(scene.intExt),
          dayNight: Value(scene.dayNight),
          locationColor: Value(scene.locationColor),
          description: Value(scene.description),
          sourceStartIndex: Value(scene.sourceStartIndex),
          locationId: Value(
            scene.locationId != null ? setIdMap[scene.locationId!] : null,
          ),
          locationSiteId: Value(
            scene.locationSiteId != null
                ? siteIdMap[scene.locationSiteId!]
                : null,
          ),
          sortOrder: Value(scene.sortOrder),
        ),
      );
      sceneIdMap[scene.id] = newSceneId;

      final sourceShots = await (select(
        shots,
      )..where((s) => s.sceneId.equals(scene.id))).get();

      for (final shot in sourceShots) {
        String? refPath;
        if (shot.referenceImagePath != null) {
          refPath = await MediaStorage.duplicateImageFile(
            destProjectId: newId,
            sourcePath: shot.referenceImagePath!,
            subfolder: 'references',
            prefix: 'shot',
          );
        }

        final newShotId = await into(shots).insert(
          ShotsCompanion.insert(
            sceneId: newSceneId,
            projectId: newId,
            number: shot.number,
            framing: Value(shot.framing),
            lens: Value(shot.lens),
            angle: Value(shot.angle),
            movement: Value(shot.movement),
            fStop: Value(shot.fStop),
            action: Value(shot.action),
            notes: Value(shot.notes),
            notesHighlight: Value(shot.notesHighlight),
            referenceImagePath: Value(refPath ?? shot.referenceImagePath),
            sortOrder: Value(shot.sortOrder),
            lightSetupId: Value(
              shot.lightSetupId != null
                  ? lightSetupIdMap[shot.lightSetupId!]
                  : null,
            ),
            lightOverridesJson: Value(shot.lightOverridesJson),
          ),
        );

        await _copyCameraPlanElements(
          sourceShotId: shot.id,
          destShotId: newShotId,
        );
      }
    }
    return newId;
  }

  Future<void> _copyCameraPlanElements({
    required int sourceShotId,
    required int destShotId,
  }) async {
    final sourceElements = await getCameraPlanElementsForShot(sourceShotId);
    for (final el in sourceElements) {
      final pathRows = await getPathPointsForElement(el.id);
      final newElId = await insertCameraPlanElement(
        CameraPlanElementsCompanion.insert(
          shotId: destShotId,
          type: el.type,
          x: Value(el.x),
          y: Value(el.y),
          rotation: Value(el.rotation),
          label: Value(el.label),
          color: Value(el.color),
          cameraStabilization: Value(el.cameraStabilization),
          cameraLens: Value(el.cameraLens),
          cameraLetter: Value(el.cameraLetter),
          cameraNumber: Value(el.cameraNumber),
          lightType: Value(el.lightType),
          lukaCompatible: Value(el.lukaCompatible),
          lukaFixtureId: Value(el.lukaFixtureId),
          externalMappingJson: Value(el.externalMappingJson),
          propsJson: Value(el.propsJson),
          sortOrder: Value(el.sortOrder),
        ),
      );
      await replacePathPoints(
        newElId,
        pathRows.map((p) => (x: p.x, y: p.y)).toList(),
      );
    }
  }

  // ── Escenas ───────────────────────────────────
  Stream<List<Scene>> watchScenesForProject(int projectId) =>
      (select(scenes)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<int> insertScene(ScenesCompanion scene) async {
    final id = await into(scenes).insert(scene);
    await touchProjectContent(scene.projectId.value);
    return id;
  }

  Future<bool> updateScene(Scene scene) async {
    final ok = await update(scenes).replace(scene);
    await touchProjectContent(scene.projectId);
    return ok;
  }

  /// Borra la escena con sus planos y lo que cuelga de ellos. Los números de
  /// las demás escenas no cambian: son los del guion.
  Future<int> deleteScene(int id) async {
    final scene = await (select(
      scenes,
    )..where((s) => s.id.equals(id))).getSingleOrNull();
    final count = await transaction(() async {
      final sceneShots = await (select(
        shots,
      )..where((s) => s.sceneId.equals(id))).get();
      for (final shot in sceneShots) {
        await _deleteShotRows(shot.id);
      }
      await (delete(
        shootDocumentBlocks,
      )..where((b) => b.sceneId.equals(id))).go();
      await (update(moodboardImages)..where((m) => m.linkedSceneId.equals(id)))
          .write(const MoodboardImagesCompanion(linkedSceneId: Value(null)));
      return (delete(scenes)..where((s) => s.id.equals(id))).go();
    });
    if (scene != null) await touchProjectContent(scene.projectId);
    return count;
  }

  /// Reemplaza todas las escenas del proyecto (y sus planos) en el orden indicado.
  Future<void> replaceScenesForProject(
    int projectId,
    List<ScenesCompanion> newScenes,
  ) async {
    await transaction(() async {
      await (delete(shots)..where((s) => s.projectId.equals(projectId))).go();
      await (delete(scenes)..where((s) => s.projectId.equals(projectId))).go();
      for (final scene in newScenes) {
        await into(scenes).insert(scene);
      }
    });
    await touchProjectContent(projectId);
  }

  /// Empareja el guion del espacio de trabajo con las escenas del proyecto,
  /// por contenido. No cambia nada: sirve para revisar antes de aplicar.
  Future<ScriptSceneMatch> planScriptUpdate(
    int projectId,
    List<WorkspaceScene> items,
  ) async {
    final existing = _withoutSplitParts(await _scenesInScriptOrder(projectId));
    return matchScriptScenes(
      existing: [for (final s in existing) _existingScriptScene(s)],
      incoming: [for (final s in items) _incomingScriptScene(s)],
    );
  }

  /// Una escena dividida es una sola en el guion: para emparejar cuenta su
  /// primera parte; si no, 13B podría quedarse con la escena y 13A con otra.
  static List<Scene> _withoutSplitParts(List<Scene> scenes) {
    final seen = <String>{};
    return [
      for (final s in scenes)
        if (s.numberSuffix == null ||
            seen.add('${s.number}|${_existingScriptScene(s).headingKey}'))
          s,
    ];
  }

  Future<List<Scene>> _scenesInScriptOrder(int projectId) =>
      (select(scenes)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([
              (s) => OrderingTerm.asc(s.offScript),
              (s) => OrderingTerm.asc(s.sortOrder),
              (s) => OrderingTerm.asc(s.id),
            ]))
          .get();

  static ExistingScriptScene _existingScriptScene(Scene s) =>
      ExistingScriptScene(
        id: s.id,
        // Las escenas de antes del esquema 45 no la guardaban: sale de sus
        // propios datos.
        headingKey:
            s.scriptHeadingKey ??
            scriptHeadingKey(
              intExt: s.intExt,
              location: locationFromCanonical(s.locationCanonical),
              dayNight: s.dayNight,
            ),
        textHash: s.scriptTextHash,
        text: s.actionText,
      );

  static IncomingScriptScene _incomingScriptScene(WorkspaceScene s) =>
      IncomingScriptScene(
        headingKey: scriptHeadingKey(
          intExt: s.intExt,
          location: s.location,
          dayNight: s.dayNight,
        ),
        text: s.sceneText,
      );

  /// Parte una escena en dos: 13 pasa a 13A y nace 13B, justo detrás, con el
  /// mismo lugar y reparto. [shotIdsForSecond] se mueven a la nueva; el resto
  /// no se toca. Devuelve el id de la escena nueva.
  Future<int> splitScene({
    required int sceneId,
    required String firstText,
    required String secondText,
    Set<int> shotIdsForSecond = const {},
  }) async {
    final scene = await getSceneById(sceneId);
    if (scene == null) throw StateError('La escena ya no existe');
    final newId = await transaction(() async {
      final sameNumber =
          await (select(scenes)..where(
                (s) =>
                    s.projectId.equals(scene.projectId) &
                    s.number.equals(scene.number),
              ))
              .get();
      final letters = splitSceneSuffixes(
        scene.numberSuffix,
        sameNumber.map((s) => s.numberSuffix),
      );
      final later =
          await (select(scenes)..where(
                (s) =>
                    s.projectId.equals(scene.projectId) &
                    s.sortOrder.isBiggerThanValue(scene.sortOrder),
              ))
              .get();
      for (final s in later) {
        await (update(scenes)..where((row) => row.id.equals(s.id))).write(
          ScenesCompanion(sortOrder: Value(s.sortOrder + 1)),
        );
      }
      // La huella sigue siendo la de la escena entera: es lo que hay en el
      // guion, así que actualizarlo no la da por cambiada.
      final hash = scene.scriptTextHash;
      await (update(scenes)..where((s) => s.id.equals(scene.id))).write(
        ScenesCompanion(
          numberSuffix: Value(letters.first),
          actionText: Value(firstText),
        ),
      );
      final id = await into(scenes).insert(
        scene
            .toCompanion(false)
            .copyWith(
              id: const Value.absent(),
              uid: const Value.absent(),
              numberSuffix: Value(letters.second),
              actionText: Value(secondText),
              sortOrder: Value(scene.sortOrder + 1),
              scriptTextHash: Value(hash),
            ),
      );
      if (shotIdsForSecond.isNotEmpty) {
        final ids = shotIdsForSecond.toList();
        await (update(shots)..where((s) => s.id.isIn(ids))).write(
          ShotsCompanion(sceneId: Value(id)),
        );
        await (update(shootDocumentBlocks)..where((b) => b.shotId.isIn(ids)))
            .write(ShootDocumentBlocksCompanion(sceneId: Value(id)));
      }
      await _renumberShotsInScene(scene.id);
      await _renumberShotsInScene(id);
      return id;
    });
    await touchProjectContent(scene.projectId);
    return newId;
  }

  /// Lleva al proyecto las escenas del guion, en su orden.
  ///
  /// Cada escena del guion se une a la del proyecto que le corresponde
  /// ([links], una por elemento de [items]; si no se da, se emparejan por
  /// contenido). Las que no tienen pareja se crean. Las del proyecto que ya
  /// no están en el guion se conservan con sus planos, marcadas como fuera
  /// del guion; solo se borran las que no tienen ningún plano. Nunca se borra
  /// un plano.
  Future<void> syncScenesFromWorkspace(
    int projectId,
    List<WorkspaceScene> items, {
    List<int?>? links,
  }) async {
    assert(links == null || links.length == items.length);
    await transaction(() async {
      final existing = await _scenesInScriptOrder(projectId);
      final byId = {for (final s in existing) s.id: s};
      final resolved =
          links ??
          [
            for (final l in matchScriptScenes(
              existing: [
                for (final s in _withoutSplitParts(existing))
                  _existingScriptScene(s),
              ],
              incoming: [for (final s in items) _incomingScriptScene(s)],
            ).links)
              l.existingId,
          ];

      // Las partes de una escena dividida: el guion tiene una sola, que se une
      // a la primera; las demás la siguen, con su número y sus planos.
      final linkedIds = {...resolved.whereType<int>()};
      final followers = <int, List<Scene>>{};
      for (final old in existing) {
        if (old.numberSuffix == null || linkedIds.contains(old.id)) continue;
        final key = _existingScriptScene(old).headingKey;
        final parent = existing
            .where(
              (e) =>
                  linkedIds.contains(e.id) &&
                  e.numberSuffix != null &&
                  e.number == old.number &&
                  _existingScriptScene(e).headingKey == key,
            )
            .firstOrNull;
        if (parent != null) (followers[parent.id] ??= []).add(old);
      }
      final followerIds = {
        for (final list in followers.values)
          for (final s in list) s.id,
      };

      final matchedIds = <int>{};
      var position = 0;

      for (var i = 0; i < items.length; i++) {
        final order = i + 1;
        final sortAt = ++position;
        final s = items[i];
        final siteName = s.locationSite.trim().isEmpty
            ? s.shootSet.trim()
            : s.locationSite.trim();
        final site = await ensureSite(projectId: projectId, siteName: siteName);
        await ensureSiteAndSet(
          projectId: projectId,
          siteName: siteName,
          setName: s.shootSet.trim(),
          colorHex: s.locationColor,
        );
        final siteId = site.id;

        final linkedId = resolved[i];
        final match = linkedId != null && !matchedIds.contains(linkedId)
            ? byId[linkedId]
            : null;

        final name = s.name != null && s.name!.trim().isNotEmpty
            ? s.name!.trim()
            : formatSceneDefaultName(
                intExt: s.intExt,
                dayNight: s.dayNight,
                location: s.location,
              );
        final canonical = '${s.intExt}. ${s.location} - ${s.dayNight}';
        final headingKey = scriptHeadingKey(
          intExt: s.intExt,
          location: s.location,
          dayNight: s.dayNight,
        );
        final text = s.sceneText?.trim();
        final hasText = text != null && text.isNotEmpty;
        // Una escena detectada en el texto del guion queda vinculada a él.
        final fromScript = s.sourceStartIndex != null;

        if (match != null) {
          matchedIds.add(match.id);
          await update(scenes).replace(
            match.copyWith(
              number: order,
              name: name,
              locationCanonical: canonical,
              locationPureName: s.shootSet.trim(),
              locationSiteId: Value(siteId),
              intExt: s.intExt,
              dayNight: s.dayNight,
              locationColor: Value(s.locationColor),
              charactersJson: Value(s.charactersJson),
              description: Value(s.description),
              // Sin texto nuevo se conserva el que hubiera. Una escena
              // dividida guarda solo su parte, no el texto entero.
              actionText: hasText && !followers.containsKey(match.id)
                  ? Value(text)
                  : Value(match.actionText),
              sourceStartIndex: Value(s.sourceStartIndex),
              sortOrder: sortAt,
              scriptLinked: fromScript,
              scriptHeadingKey: Value(headingKey),
              scriptTextHash: hasText
                  ? Value(scriptTextHash(text))
                  : Value(match.scriptTextHash),
              offScript: false,
            ),
          );
          for (final follower in followers[match.id] ?? const <Scene>[]) {
            await (update(
              scenes,
            )..where((sc) => sc.id.equals(follower.id))).write(
              ScenesCompanion(
                number: Value(order),
                sortOrder: Value(++position),
                sourceStartIndex: Value(s.sourceStartIndex),
                scriptHeadingKey: Value(headingKey),
                scriptTextHash: hasText
                    ? Value(scriptTextHash(text))
                    : Value(follower.scriptTextHash),
                offScript: const Value(false),
              ),
            );
          }
        } else {
          await into(scenes).insert(
            ScenesCompanion.insert(
              projectId: projectId,
              number: order,
              name: name,
              locationCanonical: canonical,
              locationPureName: s.shootSet.trim(),
              locationSiteId: Value(siteId),
              intExt: Value(s.intExt),
              dayNight: Value(s.dayNight),
              locationColor: Value(s.locationColor),
              charactersJson: Value(s.charactersJson),
              description: Value(s.description),
              actionText: Value(hasText ? text : null),
              sourceStartIndex: Value(s.sourceStartIndex),
              sortOrder: Value(sortAt),
              scriptLinked: Value(fromScript),
              scriptHeadingKey: Value(headingKey),
              scriptTextHash: Value(hasText ? scriptTextHash(text) : null),
            ),
          );
        }
      }

      // Lo que ya no está en el guion: con planos se conserva aparte, al
      // final; vacío no tiene nada que guardar.
      var offOrder = position;
      for (final old in existing) {
        if (matchedIds.contains(old.id) || followerIds.contains(old.id)) {
          continue;
        }
        final shotCount =
            await (selectOnly(shots)
                  ..addColumns([shots.id.count()])
                  ..where(shots.sceneId.equals(old.id)))
                .map((row) => row.read(shots.id.count()) ?? 0)
                .getSingle();
        if (shotCount == 0) {
          await (delete(
            shootDocumentBlocks,
          )..where((b) => b.sceneId.equals(old.id))).go();
          await (update(
            moodboardImages,
          )..where((m) => m.linkedSceneId.equals(old.id))).write(
            const MoodboardImagesCompanion(linkedSceneId: Value(null)),
          );
          await (delete(scenes)..where((sc) => sc.id.equals(old.id))).go();
        } else {
          offOrder++;
          await (update(scenes)..where((sc) => sc.id.equals(old.id))).write(
            ScenesCompanion(
              offScript: const Value(true),
              sortOrder: Value(offOrder),
              sourceStartIndex: const Value(null),
            ),
          );
        }
      }

      await linkScenesToLocations(projectId);
    });
    await touchProjectContent(projectId);
  }

  // Localizaciones únicas de un proyecto (para dropdown)
  Future<List<String>> getUniqueLocations(int projectId) async {
    final allScenes = await (select(
      scenes,
    )..where((s) => s.projectId.equals(projectId))).get();
    final locs = allScenes.map((s) => s.locationPureName).toSet().toList();
    locs.sort();
    return locs;
  }

  // ── Planos ────────────────────────────────────
  Stream<List<Shot>> watchShotsForScene(int sceneId) =>
      (select(shots)
            ..where((s) => s.sceneId.equals(sceneId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<List<Shot>> getShotsForProject(int projectId) =>
      (select(shots)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .get();

  Stream<List<Shot>> watchShotsForProject(int projectId) =>
      (select(shots)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<int> insertShot(ShotsCompanion shot) async {
    final id = await into(shots).insert(shot);
    await touchProjectContent(shot.projectId.value);
    return id;
  }

  Future<bool> updateShot(Shot shot) async {
    final ok = await update(shots).replace(shot);
    await touchProjectContent(shot.projectId);
    return ok;
  }

  /// Escribe solo las columnas dadas. Para editar una celda sin pisar el
  /// resto del plano con una copia vieja (el orden o el número, por ejemplo).
  Future<void> updateShotFields(int id, Insertable<Shot> fields) async {
    final shot = await getShotById(id);
    if (shot == null) return;
    await (update(shots)..where((s) => s.id.equals(id))).write(fields);
    await touchProjectContent(shot.projectId);
  }

  /// Lo que el plano tiene ahora en las columnas que [fields] va a cambiar:
  /// escribirlo con [updateShotFields] deshace ese cambio.
  Future<Insertable<Shot>?> shotFieldsBefore(
    int id,
    ShotsCompanion fields,
  ) async {
    final shot = await getShotById(id);
    if (shot == null) return null;
    final now = shot.toCompanion(false).toColumns(false);
    return RawValuesInsertable({
      for (final column in fields.toColumns(false).keys)
        column: now[column] ?? const Constant<Object>(null),
    });
  }

  /// Los planos de la escena en su orden, para poder volver a él.
  Future<List<int>> shotOrderInScene(int sceneId) async {
    final rows =
        await (select(shots)
              ..where((s) => s.sceneId.equals(sceneId))
              ..orderBy([
                (s) => OrderingTerm.asc(s.sortOrder),
                (s) => OrderingTerm.asc(s.number),
              ]))
            .get();
    return [for (final s in rows) s.id];
  }

  /// Borra el plano con sus referencias, su planta y sus bloques en documentos
  /// de rodaje, y renumera los planos que quedan en la escena.
  Future<int> deleteShot(int id) async {
    final shot = await (select(
      shots,
    )..where((s) => s.id.equals(id))).getSingleOrNull();
    final count = await transaction(() async {
      final deleted = await _deleteShotRows(id);
      if (shot != null) await _renumberShotsInScene(shot.sceneId);
      return deleted;
    });
    if (shot != null) await touchProjectContent(shot.projectId);
    return count;
  }

  Future<int> _deleteShotRows(int id) async {
    final elements = await getCameraPlanElementsForShot(id);
    for (final el in elements) {
      await deleteCameraPlanElement(el.id);
    }
    await (delete(shotReferences)..where((r) => r.shotId.equals(id))).go();
    await (delete(shootDocumentBlocks)..where((b) => b.shotId.equals(id))).go();
    return (delete(shots)..where((s) => s.id.equals(id))).go();
  }

  /// Guarda el orden de los planos de una escena. El número de plano sigue al
  /// orden, salvo en los planos con numeración manual.
  Future<void> reorderShotsInScene(
    int sceneId,
    List<int> shotIdsInOrder,
  ) async {
    final scene = await getSceneById(sceneId);
    await transaction(() async {
      for (var i = 0; i < shotIdsInOrder.length; i++) {
        await (update(shots)..where(
              (s) => s.id.equals(shotIdsInOrder[i]) & s.sceneId.equals(sceneId),
            ))
            .write(ShotsCompanion(sortOrder: Value(i)));
      }
      await _renumberShotsInScene(sceneId);
    });
    if (scene != null) await touchProjectContent(scene.projectId);
  }

  /// Sube ([delta] negativo) o baja una escena que no viene del guion entre
  /// las demás. Las vinculadas al guion no se mueven: su orden es el suyo.
  Future<void> moveSceneBy(int sceneId, int delta) async {
    final scene = await getSceneById(sceneId);
    if (scene == null || scene.scriptLinked || scene.offScript) return;
    final ordered =
        await (select(scenes)
              ..where(
                (s) =>
                    s.projectId.equals(scene.projectId) &
                    s.offScript.equals(false),
              )
              ..orderBy([
                (s) => OrderingTerm.asc(s.sortOrder),
                (s) => OrderingTerm.asc(s.id),
              ]))
            .get();
    final from = ordered.indexWhere((s) => s.id == sceneId);
    final to = (from + delta).clamp(0, ordered.length - 1);
    if (from < 0 || to == from) return;
    ordered.insert(to, ordered.removeAt(from));
    await transaction(() async {
      for (var i = 0; i < ordered.length; i++) {
        if (ordered[i].sortOrder == i + 1) continue;
        await (update(scenes)..where((s) => s.id.equals(ordered[i].id))).write(
          ScenesCompanion(sortOrder: Value(i + 1)),
        );
      }
    });
    await touchProjectContent(scene.projectId);
  }

  /// Pasa todos los planos de una escena al final de otra, en su orden.
  Future<void> moveAllShotsToScene(int fromSceneId, int toSceneId) async {
    if (fromSceneId == toSceneId) return;
    final moving =
        await (select(shots)
              ..where((s) => s.sceneId.equals(fromSceneId))
              ..orderBy([
                (s) => OrderingTerm.asc(s.sortOrder),
                (s) => OrderingTerm.asc(s.id),
              ]))
            .get();
    for (final shot in moving) {
      await moveShotToScene(shot.id, toSceneId);
    }
  }

  /// Pasa un plano a otra escena, delante del plano que ocupa [beforeIndex]
  /// en ella (nulo = al final). Los planos de las dos escenas se renumeran y
  /// los bloques de documentos de rodaje del plano pasan a la escena nueva.
  Future<void> moveShotToScene(
    int shotId,
    int targetSceneId, {
    int? beforeIndex,
  }) async {
    final shot = await getShotById(shotId);
    final target = await getSceneById(targetSceneId);
    if (shot == null || target == null || shot.sceneId == targetSceneId) return;
    final sourceSceneId = shot.sceneId;
    await transaction(() async {
      final targetShots =
          await (select(shots)
                ..where((s) => s.sceneId.equals(targetSceneId))
                ..orderBy([
                  (s) => OrderingTerm.asc(s.sortOrder),
                  (s) => OrderingTerm.asc(s.id),
                ]))
              .get();
      final ids = [for (final s in targetShots) s.id];
      final at = (beforeIndex ?? ids.length).clamp(0, ids.length);
      ids.insert(at, shotId);
      await (update(shots)..where((s) => s.id.equals(shotId))).write(
        ShotsCompanion(sceneId: Value(targetSceneId)),
      );
      for (var i = 0; i < ids.length; i++) {
        await (update(shots)..where((s) => s.id.equals(ids[i]))).write(
          ShotsCompanion(sortOrder: Value(i)),
        );
      }
      await (update(shootDocumentBlocks)..where((b) => b.shotId.equals(shotId)))
          .write(ShootDocumentBlocksCompanion(sceneId: Value(targetSceneId)));
      await _renumberShotsInScene(targetSceneId);
      await _renumberShotsInScene(sourceSceneId);
    });
    await touchProjectContent(target.projectId);
  }

  Future<void> _renumberShotsInScene(int sceneId) async {
    final sceneShots =
        await (select(shots)
              ..where((s) => s.sceneId.equals(sceneId))
              ..orderBy([
                (s) => OrderingTerm.asc(s.sortOrder),
                (s) => OrderingTerm.asc(s.id),
              ]))
            .get();
    for (var i = 0; i < sceneShots.length; i++) {
      final shot = sceneShots[i];
      final number = shot.autoNumbering ? i + 1 : shot.number;
      if (shot.sortOrder == i && shot.number == number) continue;
      await (update(shots)..where((s) => s.id.equals(shot.id))).write(
        ShotsCompanion(sortOrder: Value(i), number: Value(number)),
      );
    }
  }

  Future<int> countShotsWithCameraPlan(int projectId) async {
    final projectShots = await getShotsForProject(projectId);
    if (projectShots.isEmpty) return 0;
    final shotIds = projectShots.map((s) => s.id).toList();
    final elements = await (select(
      cameraPlanElements,
    )..where((e) => e.shotId.isIn(shotIds))).get();
    return elements.map((e) => e.shotId).toSet().length;
  }

  // ── Documentos de rodaje ───────────────────────
  Stream<List<ShootDocument>> watchShootDocumentsForProject(int projectId) =>
      (select(shootDocuments)
            ..where((d) => d.projectId.equals(projectId))
            ..orderBy([
              (d) => OrderingTerm.desc(d.isPrimaryOnSet),
              (d) => OrderingTerm.desc(d.updatedAt),
            ]))
          .watch();

  Future<List<ShootDocument>> getShootDocumentsForProject(int projectId) =>
      (select(
        shootDocuments,
      )..where((d) => d.projectId.equals(projectId))).get();

  /// Bloques de todas las jornadas de un proyecto.
  JoinedSelectStatement<HasResultSet, dynamic> _shootDayBlocksQuery(
    int projectId,
  ) =>
      select(shootDocumentBlocks).join([
          innerJoin(
            shootDocuments,
            shootDocuments.id.equalsExp(shootDocumentBlocks.documentId),
          ),
        ])
        ..where(
          shootDocuments.projectId.equals(projectId) &
              shootDocuments.kind.equals('technical_day'),
        )
        ..orderBy([
          OrderingTerm.asc(shootDocumentBlocks.sortOrder),
          OrderingTerm.asc(shootDocumentBlocks.id),
        ]);

  Stream<List<ShootDocumentBlock>> watchShootDayBlocks(int projectId) =>
      _shootDayBlocksQuery(projectId).watch().map(
        (rows) => [for (final r in rows) r.readTable(shootDocumentBlocks)],
      );

  Future<List<ShootDocumentBlock>> getShootDayBlocks(int projectId) async => [
    for (final r in await _shootDayBlocksQuery(projectId).get())
      r.readTable(shootDocumentBlocks),
  ];

  /// Pone [blockIds] en la jornada [dayId], antes de [beforeBlockId] o al
  /// final, y deja el orden de esa jornada numerado de nuevo.
  Future<void> arrangeShootDayBlocks(
    int dayId,
    List<int> blockIds,
    int? beforeBlockId,
  ) async {
    await transaction(() async {
      final rest =
          await (select(shootDocumentBlocks)
                ..where(
                  (b) => b.documentId.equals(dayId) & b.id.isNotIn(blockIds),
                )
                ..orderBy([
                  (b) => OrderingTerm.asc(b.sortOrder),
                  (b) => OrderingTerm.asc(b.id),
                ]))
              .get();
      final order = [for (final b in rest) b.id];
      final at = beforeBlockId == null ? -1 : order.indexOf(beforeBlockId);
      order.insertAll(at < 0 ? order.length : at, blockIds);
      for (final (i, id) in order.indexed) {
        await (update(
          shootDocumentBlocks,
        )..where((b) => b.id.equals(id))).write(
          ShootDocumentBlocksCompanion(
            documentId: Value(dayId),
            sortOrder: Value(i),
          ),
        );
      }
    });
    final doc = await getShootDocument(dayId);
    if (doc != null) await touchProjectContent(doc.projectId);
  }

  /// Deja los bloques de las jornadas como estaban en [blocks].
  Future<void> restoreShootDayBlocks(
    int projectId,
    List<ShootDocumentBlock> blocks,
  ) async {
    await transaction(() async {
      final current = await getShootDayBlocks(projectId);
      await (delete(
        shootDocumentBlocks,
      )..where((b) => b.id.isIn([for (final c in current) c.id]))).go();
      final currentById = {for (final c in current) c.id: c};
      for (final block in blocks) {
        final now = currentById[block.id];
        await into(shootDocumentBlocks).insert(
          now == null
              ? block
              : block.copyWith(
                  contentOverridesJson: Value(
                    keepOnSetMark(
                      block.contentOverridesJson,
                      now.contentOverridesJson,
                    ),
                  ),
                ),
        );
      }
    });
    await touchProjectContent(projectId);
  }

  Future<void> setShootDayOrder(List<int> dayIds) async {
    await transaction(() async {
      for (final (i, id) in dayIds.indexed) {
        await (update(shootDocuments)..where((d) => d.id.equals(id))).write(
          ShootDocumentsCompanion(dayOrder: Value(i)),
        );
      }
    });
  }

  Future<ShootDocument?> getShootDocument(int id) =>
      (select(shootDocuments)..where((d) => d.id.equals(id))).getSingleOrNull();

  Future<int> insertShootDocument(ShootDocumentsCompanion doc) async {
    // Una copia hecha desde otra fila trae su uid: dos jornadas no pueden
    // compartirlo, o la nube las tomaría por la misma.
    if (doc.uid case Value(present: true, :final value?)) {
      final taken = await (select(shootDocuments)
            ..where(
              (d) => d.uid.equals(value) & d.projectId.equals(doc.projectId.value),
            )
            ..limit(1))
          .getSingleOrNull();
      if (taken != null) doc = doc.copyWith(uid: Value(newEntityUid()));
    }
    final id = await into(shootDocuments).insert(doc);
    await touchProjectContent(doc.projectId.value);
    return id;
  }

  Future<bool> updateShootDocument(ShootDocument doc) async {
    final ok = await update(shootDocuments).replace(doc);
    await touchProjectContent(doc.projectId);
    return ok;
  }

  Future<int> deleteShootDocument(int id) async {
    final doc = await getShootDocument(id);
    await (delete(
      shootDocumentBlocks,
    )..where((b) => b.documentId.equals(id))).go();
    final count = await (delete(
      shootDocuments,
    )..where((d) => d.id.equals(id))).go();
    if (doc != null) await touchProjectContent(doc.projectId);
    return count;
  }

  Future<void> setPrimaryShootDocument(int projectId, int documentId) async {
    await transaction(() async {
      await (update(shootDocuments)
            ..where((d) => d.projectId.equals(projectId)))
          .write(const ShootDocumentsCompanion(isPrimaryOnSet: Value(false)));
      await (update(shootDocuments)..where((d) => d.id.equals(documentId)))
          .write(const ShootDocumentsCompanion(isPrimaryOnSet: Value(true)));
    });
    await touchProjectContent(projectId);
  }

  Stream<List<ShootDocumentBlock>> watchBlocksForShootDocument(
    int documentId,
  ) =>
      (select(shootDocumentBlocks)
            ..where((b) => b.documentId.equals(documentId))
            ..orderBy([
              (b) => OrderingTerm.asc(b.sortOrder),
              (b) => OrderingTerm.asc(b.id),
            ]))
          .watch();

  Future<List<ShootDocumentBlock>> getBlocksForShootDocument(int documentId) =>
      (select(shootDocumentBlocks)
            ..where((b) => b.documentId.equals(documentId))
            ..orderBy([
              (b) => OrderingTerm.asc(b.sortOrder),
              (b) => OrderingTerm.asc(b.id),
            ]))
          .get();

  Future<int> insertShootDocumentBlock(
    ShootDocumentBlocksCompanion block,
  ) async {
    if (block.uid case Value(present: true, :final value?)) {
      // En el mismo proyecto: dos proyectos con jornadas iguales pueden
      // tener los mismos uid de relleno.
      final taken = await customSelect(
        'SELECT 1 FROM shoot_document_blocks b '
        'JOIN shoot_documents d ON d.id = b.document_id '
        'WHERE b.uid = ? AND d.project_id = '
        '(SELECT project_id FROM shoot_documents WHERE id = ?) LIMIT 1',
        variables: [
          Variable.withString(value),
          Variable.withInt(block.documentId.value),
        ],
      ).getSingleOrNull();
      if (taken != null) block = block.copyWith(uid: Value(newEntityUid()));
    }
    final id = await into(shootDocumentBlocks).insert(block);
    final doc = await getShootDocument(block.documentId.value);
    if (doc != null) await touchProjectContent(doc.projectId);
    return id;
  }

  Future<ShootDocumentBlock?> getShootDocumentBlock(int id) => (select(
    shootDocumentBlocks,
  )..where((b) => b.id.equals(id))).getSingleOrNull();

  Future<bool> updateShootDocumentBlock(ShootDocumentBlock block) async {
    final ok = await update(shootDocumentBlocks).replace(block);
    final doc = await getShootDocument(block.documentId);
    if (doc != null) await touchProjectContent(doc.projectId);
    return ok;
  }

  Future<int> deleteShootDocumentBlock(int id) async {
    final block = await (select(
      shootDocumentBlocks,
    )..where((b) => b.id.equals(id))).getSingleOrNull();
    final count = await (delete(
      shootDocumentBlocks,
    )..where((b) => b.id.equals(id))).go();
    if (block != null) {
      final doc = await getShootDocument(block.documentId);
      if (doc != null) await touchProjectContent(doc.projectId);
    }
    return count;
  }

  Future<void> reorderShootDocumentBlocks(
    int documentId,
    List<int> blockIdsInOrder,
  ) async {
    await transaction(() async {
      for (var i = 0; i < blockIdsInOrder.length; i++) {
        await (update(shootDocumentBlocks)..where(
              (b) =>
                  b.id.equals(blockIdsInOrder[i]) &
                  b.documentId.equals(documentId),
            ))
            .write(ShootDocumentBlocksCompanion(sortOrder: Value(i)));
      }
    });
    final doc = await getShootDocument(documentId);
    if (doc != null) await touchProjectContent(doc.projectId);
  }

  /// Numera la jornada con [blockIds] y guarda a la vez [overrides], el
  /// `contentOverridesJson` de los bloques que cambian con el orden.
  Future<void> applyShootDayOrder(
    int documentId,
    List<int> blockIds,
    Map<int, String?> overrides,
  ) async {
    await transaction(() async {
      for (final (i, id) in blockIds.indexed) {
        await (update(shootDocumentBlocks)
              ..where((b) => b.id.equals(id) & b.documentId.equals(documentId)))
            .write(
              ShootDocumentBlocksCompanion(
                sortOrder: Value(i),
                contentOverridesJson: overrides.containsKey(id)
                    ? Value(overrides[id])
                    : const Value.absent(),
              ),
            );
      }
    });
    final doc = await getShootDocument(documentId);
    if (doc != null) await touchProjectContent(doc.projectId);
  }

  // ── Localizaciones (contenedores) ───────────
  Stream<List<LocationSite>> watchSitesForProject(int projectId) =>
      (select(locationSites)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<LocationSite?> getSiteById(int id) =>
      (select(locationSites)..where((s) => s.id.equals(id))).getSingleOrNull();

  // Localizaciones, sets y plantas marcan el proyecto como modificado: sin
  // eso, la sincronización puede dar por más reciente la copia de la nube y
  // pisar lo local.
  Future<int> insertSite(LocationSitesCompanion site) async {
    final id = await into(locationSites).insert(site);
    await touchProjectContent(site.projectId.value);
    return id;
  }

  Future<bool> updateSite(LocationSite site) async {
    final ok = await update(locationSites).replace(site);
    await touchProjectContent(site.projectId);
    return ok;
  }

  /// Fija (o quita, con nulos) dónde está la localización en el mapa. La
  /// previsión guardada en sus jornadas era de otro punto y se borra.
  Future<void> setSitePlace(
    int siteId, {
    required double? latitude,
    required double? longitude,
    required String? placeLabel,
  }) async {
    final site = await getSiteById(siteId);
    if (site == null) return;
    await transaction(() async {
      await (update(locationSites)..where((s) => s.id.equals(siteId))).write(
        LocationSitesCompanion(
          latitude: Value(latitude),
          longitude: Value(longitude),
          placeLabel: Value(placeLabel),
        ),
      );
      await (update(
        shootDocuments,
      )..where((d) => d.locationSiteId.equals(siteId))).write(
        const ShootDocumentsCompanion(weatherSnapshotJson: Value(null)),
      );
    });
    await touchProjectContent(site.projectId);
  }

  Future<void> deleteSite(int id) async {
    final projectId = (await getSiteById(id))?.projectId;
    await transaction(() async {
      await (update(locationBasePlans)..where((l) => l.siteId.equals(id)))
          .write(const LocationBasePlansCompanion(siteId: Value(null)));
      // Los esquemas de luz de la localización pasan a plantas libres.
      await (update(lightSetups)..where((s) => s.locationSiteId.equals(id)))
          .write(const LightSetupsCompanion(locationSiteId: Value(null)));
      await (update(setGroups)..where((g) => g.locationSiteId.equals(id)))
          .write(const SetGroupsCompanion(locationSiteId: Value(null)));
      await (delete(locationSites)..where((s) => s.id.equals(id))).go();
    });
    if (projectId != null) await touchProjectContent(projectId);
  }

  Stream<List<LocationBasePlan>> watchSetsForSite(int siteId) =>
      (select(locationBasePlans)
            ..where((l) => l.siteId.equals(siteId))
            ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
          .watch();

  Future<int> countSetsForSite(int siteId) async {
    final rows = await (select(
      locationBasePlans,
    )..where((l) => l.siteId.equals(siteId))).get();
    return rows.length;
  }

  Future<LocationSite?> findSiteByName(int projectId, String name) async {
    final key = name.trim().toLowerCase();
    if (key.isEmpty) return null;
    final sites = await (select(
      locationSites,
    )..where((s) => s.projectId.equals(projectId))).get();
    for (final site in sites) {
      if (site.name.trim().toLowerCase() == key) return site;
    }
    return null;
  }

  Future<LocationBasePlan?> findSetInSite(int siteId, String setName) async {
    final key = setName.trim().toLowerCase();
    if (key.isEmpty) return null;
    final sets = await (select(
      locationBasePlans,
    )..where((l) => l.siteId.equals(siteId))).get();
    for (final set in sets) {
      if (set.locationName.trim().toLowerCase() == key) return set;
    }
    return null;
  }

  /// Garantiza que exista la localización contenedora.
  Future<LocationSite> ensureSite({
    required int projectId,
    required String siteName,
  }) async {
    final siteKey = siteName.trim();
    if (siteKey.isEmpty) {
      throw ArgumentError('siteName es obligatorio');
    }

    var site = await findSiteByName(projectId, siteKey);
    if (site == null) {
      final sites = await (select(
        locationSites,
      )..where((s) => s.projectId.equals(projectId))).get();
      final siteId = await insertSite(
        LocationSitesCompanion.insert(
          projectId: projectId,
          name: siteKey,
          sortOrder: Value(sites.length),
        ),
      );
      site = (await getSiteById(siteId))!;
    }

    await ensureDefaultSetForSite(projectId: projectId, site: site);
    return site;
  }

  /// Garantiza el set base de una localización (mismo nombre que el sitio).
  Future<LocationBasePlan> ensureDefaultSetForSite({
    required int projectId,
    required LocationSite site,
  }) async {
    var set = await findSetInSite(site.id, site.name);
    if (set != null) return set;

    final sets = await (select(
      locationBasePlans,
    )..where((l) => l.siteId.equals(site.id))).get();

    // Si ya hay sets pero ninguno coincide con el nombre del sitio, reutiliza el primero.
    if (sets.isNotEmpty) {
      return sets.first;
    }

    final baseHex = await _siteBaseHexForSite(projectId: projectId, site: site);
    final setId = await insertLocation(
      LocationBasePlansCompanion.insert(
        projectId: projectId,
        siteId: Value(site.id),
        locationName: site.name,
        color: Value(baseHex),
        sortOrder: const Value(0),
      ),
    );
    return (await getLocationById(setId))!;
  }

  Future<int> _siteIndexForSite({
    required int projectId,
    required LocationSite site,
  }) async {
    final sites =
        await (select(locationSites)
              ..where((s) => s.projectId.equals(projectId))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();
    final idx = sites.indexWhere((s) => s.id == site.id);
    return idx >= 0 ? idx : sites.length;
  }

  Future<String> _siteBaseHexForSite({
    required int projectId,
    required LocationSite site,
  }) async {
    final sites =
        await (select(locationSites)
              ..where((s) => s.projectId.equals(projectId))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();
    final idx = sites.indexWhere((s) => s.id == site.id);
    return siteBaseHexForIndex(idx >= 0 ? idx : sites.length);
  }

  /// Garantiza localización + set; crea lo que falte.
  Future<({LocationSite site, LocationBasePlan set})> ensureSiteAndSet({
    required int projectId,
    required String siteName,
    required String setName,
    String? colorHex,
  }) async {
    final siteKey = siteName.trim();
    final setKey = setName.trim();
    if (siteKey.isEmpty || setKey.isEmpty) {
      throw ArgumentError('siteName y setName son obligatorios');
    }

    final site = await ensureSite(projectId: projectId, siteName: siteKey);

    var set = await findSetInSite(site.id, setKey);
    if (set == null) {
      final sets = await (select(
        locationBasePlans,
      )..where((l) => l.siteId.equals(site.id))).get();
      final setCount = sets.length + 1;
      final siteIndex = await _siteIndexForSite(
        projectId: projectId,
        site: site,
      );
      final defaultHex = defaultSetHexForSite(
        siteIndex: siteIndex,
        setIndex: sets.length,
        totalSets: setCount,
        explicitHex: colorHex,
      );
      final setId = await insertLocation(
        LocationBasePlansCompanion.insert(
          projectId: projectId,
          siteId: Value(site.id),
          locationName: setKey,
          color: Value(defaultHex),
          sortOrder: Value(sets.length),
        ),
      );
      set = (await getLocationById(setId))!;
    } else if (colorHex != null && set.color != colorHex) {
      await updateLocation(set.copyWith(color: colorHex));
      set = (await getLocationById(set.id))!;
    }

    return (site: site, set: set);
  }

  /// Crea localización con un set inicial del mismo nombre (caso simple).
  Future<({LocationSite site, LocationBasePlan set})>
  createLocationWithDefaultSet(
    int projectId,
    String name, {
    String? colorHex,
  }) => ensureSiteAndSet(
    projectId: projectId,
    siteName: name,
    setName: name,
    colorHex: colorHex,
  );

  /// Convierte un set suelto en localización con varios sets (crea contenedor).
  Future<LocationSite> enableMultiSetForLocation(int setId) async {
    final set = await getLocationById(setId);
    if (set == null) throw StateError('Set no encontrado');
    if (set.siteId != null) {
      final site = await getSiteById(set.siteId!);
      if (site != null) return site;
    }

    final sites = await (select(
      locationSites,
    )..where((s) => s.projectId.equals(set.projectId))).get();

    final siteId = await insertSite(
      LocationSitesCompanion.insert(
        projectId: set.projectId,
        name: set.locationName,
        description: Value(set.description),
        notes: Value(set.notes),
        sortOrder: Value(sites.length),
      ),
    );

    await updateLocation(set.copyWith(siteId: Value(siteId)));
    return (await getSiteById(siteId))!;
  }

  Future<int> insertSetUnderSite({
    required int projectId,
    required int siteId,
    required String name,
    String? color,
    int? sortOrder,
  }) async {
    final site = await getSiteById(siteId);
    if (site == null) throw StateError('Localización no encontrada');

    final sets = await (select(
      locationBasePlans,
    )..where((l) => l.siteId.equals(siteId))).get();
    final siteIndex = await _siteIndexForSite(projectId: projectId, site: site);
    final defaultHex = defaultSetHexForSite(
      siteIndex: siteIndex,
      setIndex: sets.length,
      totalSets: sets.length + 1,
      explicitHex: color,
    );

    return insertLocation(
      LocationBasePlansCompanion.insert(
        projectId: projectId,
        siteId: Value(siteId),
        locationName: name,
        color: Value(defaultHex),
        sortOrder: Value(sortOrder ?? sets.length),
      ),
    );
  }

  // ── Sets de rodaje ────────────────────────────
  Stream<List<LocationBasePlan>> watchLocationsForProject(int projectId) =>
      (select(locationBasePlans)
            ..where((l) => l.projectId.equals(projectId))
            ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
          .watch();

  Future<LocationBasePlan?> getLocationById(int id) => (select(
    locationBasePlans,
  )..where((l) => l.id.equals(id))).getSingleOrNull();

  Future<Map<int, LocationBasePlan>> getLocationsMapForProject(
    int projectId,
  ) async {
    final list = await (select(
      locationBasePlans,
    )..where((l) => l.projectId.equals(projectId))).get();
    return {for (final l in list) l.id: l};
  }

  Future<int> insertLocation(LocationBasePlansCompanion loc) async {
    final id = await into(locationBasePlans).insert(loc);
    await touchProjectContent(loc.projectId.value);
    return id;
  }

  Future<bool> updateLocation(LocationBasePlan loc) async {
    final ok = await update(locationBasePlans).replace(loc);
    await touchProjectContent(loc.projectId);
    return ok;
  }

  Future<void> deleteLocation(int id) async {
    final projectId = (await getLocationById(id))?.projectId;
    await transaction(() async {
      await (update(scenes)..where((s) => s.locationId.equals(id))).write(
        const ScenesCompanion(locationId: Value(null)),
      );
      // Los planos que se rodaban en este set vuelven al de su escena.
      await (update(shots)..where((s) => s.locationBasePlanId.equals(id)))
          .write(const ShotsCompanion(locationBasePlanId: Value(null)));
      await (delete(
        locationImages,
      )..where((i) => i.locationId.equals(id))).go();
      // Los esquemas de luz del set pasan a plantas libres.
      await (update(lightSetups)..where((s) => s.locationBasePlanId.equals(id)))
          .write(const LightSetupsCompanion(locationBasePlanId: Value(null)));
      await (delete(locationBasePlans)..where((l) => l.id.equals(id))).go();
    });
    if (projectId != null) await touchProjectContent(projectId);
  }

  Future<int> deleteLocationAndUnlink(
    int projectId,
    String locationName,
  ) async {
    final loc =
        await (select(locationBasePlans)..where(
              (l) =>
                  l.projectId.equals(projectId) &
                  l.locationName.equals(locationName),
            ))
            .getSingleOrNull();
    if (loc == null) return 0;
    await deleteLocation(loc.id);
    return 1;
  }

  /// Crea localizaciones y sets a partir de escenas.
  Future<int> syncLocationsFromScenes(int projectId) async {
    final sceneList = await (select(
      scenes,
    )..where((s) => s.projectId.equals(projectId))).get();

    final grouped = <String, ({String siteName, Set<String> setNames})>{};

    for (final scene in sceneList) {
      final setName = scene.locationPureName.trim();
      if (setName.isEmpty) continue;

      final siteName = scene.locationSiteId != null
          ? (await getSiteById(scene.locationSiteId!))?.name ?? setName
          : setName;
      final key = siteName.trim().toLowerCase();
      final existing = grouped[key];
      if (existing == null) {
        grouped[key] = (siteName: siteName.trim(), setNames: {setName});
      } else {
        grouped[key] = (
          siteName: existing.siteName,
          setNames: {...existing.setNames, setName},
        );
      }
    }

    var created = 0;
    final siteOrder = <String>[];
    for (final entry in grouped.values) {
      final key = entry.siteName.trim().toLowerCase();
      if (!siteOrder.contains(key)) siteOrder.add(key);
    }

    for (final entry in grouped.values) {
      final existingSite = await findSiteByName(projectId, entry.siteName);
      final setsBefore = existingSite != null
          ? await countSetsForSite(existingSite.id)
          : 0;

      final site = await ensureSite(
        projectId: projectId,
        siteName: entry.siteName,
      );
      final setsAfter = await countSetsForSite(site.id);
      created += setsAfter - setsBefore;

      final normalizedSite = entry.siteName.trim().toLowerCase();
      final siteIdx = siteOrder.indexOf(normalizedSite);
      final siteSets =
          await (select(locationBasePlans)
                ..where((l) => l.siteId.equals(site.id))
                ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
              .get();
      var setIndex = siteSets.length;

      for (final setName in entry.setNames) {
        if (setName.trim().toLowerCase() == normalizedSite) continue;
        final existingSet = await findSetInSite(site.id, setName);
        if (existingSet != null) continue;
        final totalSets = setIndex + 1;
        await ensureSiteAndSet(
          projectId: projectId,
          siteName: entry.siteName,
          setName: setName,
          colorHex: defaultSetHexForSite(
            siteIndex: siteIdx >= 0 ? siteIdx : siteOrder.length,
            setIndex: setIndex,
            totalSets: totalSets,
          ),
        );
        setIndex++;
        created++;
      }
    }

    await linkScenesToLocations(projectId);
    return created;
  }

  /// Vincula escenas a sets por localización + nombre de set.
  Future<int> linkScenesToLocations(int projectId) async {
    final sceneList = await (select(
      scenes,
    )..where((s) => s.projectId.equals(projectId))).get();
    final sets = await (select(
      locationBasePlans,
    )..where((l) => l.projectId.equals(projectId))).get();
    final setsBySiteAndName = <String, int>{};
    for (final set in sets) {
      if (set.siteId == null) continue;
      final key = '${set.siteId}|${set.locationName.trim().toLowerCase()}';
      setsBySiteAndName[key] = set.id;
    }

    var linked = 0;
    for (final scene in sceneList) {
      final setKey = scene.locationPureName.trim().toLowerCase();

      int? siteId = scene.locationSiteId;
      if (siteId == null && setKey.isNotEmpty) {
        final site = await findSiteByName(
          projectId,
          scene.locationPureName.trim(),
        );
        siteId = site?.id;
      }
      if (siteId == null) continue;

      int? setId;
      if (setKey.isNotEmpty) {
        setId = setsBySiteAndName['$siteId|$setKey'];
      }
      if (setId == null) {
        final site = await getSiteById(siteId);
        if (site != null) {
          setId =
              setsBySiteAndName['$siteId|${site.name.trim().toLowerCase()}'];
        }
      }

      if (scene.locationSiteId == siteId && scene.locationId == setId) {
        continue;
      }

      await update(scenes).replace(
        scene.copyWith(locationSiteId: Value(siteId), locationId: Value(setId)),
      );
      linked++;
    }
    return linked;
  }

  /// Quita overrides de color en escenas vinculadas para heredar el set.
  Future<int> applyLocationColorToLinkedScenes(int locationId) async {
    final affected = await (select(
      scenes,
    )..where((s) => s.locationId.equals(locationId))).get();
    for (final scene in affected) {
      await update(
        scenes,
      ).replace(scene.copyWith(locationColor: const Value(null)));
    }
    return affected.length;
  }

  /// Quita overrides de escenas de una localización contenedora.
  Future<int> clearSceneColorOverridesForSite(int siteId) async {
    final affected = await (select(
      scenes,
    )..where((s) => s.locationSiteId.equals(siteId))).get();
    for (final scene in affected) {
      await update(
        scenes,
      ).replace(scene.copyWith(locationColor: const Value(null)));
    }
    return affected.length;
  }

  /// Color solo en una escena.
  Future<void> applySceneColorOverride(int sceneId, String? colorHex) async {
    final scene = await (select(
      scenes,
    )..where((s) => s.id.equals(sceneId))).getSingleOrNull();
    if (scene == null) return;
    await update(scenes).replace(
      scene.copyWith(locationColor: Value(persistSceneColor(colorHex))),
    );
  }

  /// Color en un set; limpia overrides de sus escenas.
  Future<void> applySetColorHex(int setId, String colorHex) async {
    final set = await getLocationById(setId);
    if (set == null) return;
    final hex = sceneColorForPicker(colorHex);
    await updateLocation(set.copyWith(color: hex));
    await applyLocationColorToLinkedScenes(setId);
  }

  /// Color base en localización: variantes en todos los sets.
  Future<void> applySiteColorFromBase(int siteId, String baseColorHex) async {
    final siteSets =
        await (select(locationBasePlans)
              ..where((l) => l.siteId.equals(siteId))
              ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
            .get();
    final variants = setVariantHexesForSiteBase(baseColorHex, siteSets.length);
    for (var i = 0; i < siteSets.length; i++) {
      await updateLocation(siteSets[i].copyWith(color: variants[i]));
    }
    await clearSceneColorOverridesForSite(siteId);
  }

  /// Actualiza o crea set por nombre y aplica su color.
  Future<void> upsertSetColor(
    int projectId,
    String siteName,
    String setName,
    String colorHex,
  ) async {
    final result = await ensureSiteAndSet(
      projectId: projectId,
      siteName: siteName.trim().isEmpty ? setName : siteName,
      setName: setName,
      colorHex: colorHex,
    );
    await linkScenesToLocations(projectId);
    await applyLocationColorToLinkedScenes(result.set.id);
  }

  Future<void> syncSetColorsFromWorkspace(
    int projectId,
    Map<String, String> colorsBySetKey,
    Map<String, String> siteBySetKey,
  ) async {
    for (final entry in colorsBySetKey.entries) {
      final compositeKey = entry.key;
      final pipe = compositeKey.indexOf('|');
      final setName = pipe >= 0
          ? compositeKey.substring(pipe + 1)
          : compositeKey;
      final siteName =
          siteBySetKey[compositeKey] ??
          (pipe >= 0 ? compositeKey.substring(0, pipe) : compositeKey);
      await upsertSetColor(projectId, siteName, setName, entry.value);
    }
  }

  Stream<List<Scene>> watchScenesForSite(int siteId) =>
      (select(scenes)
            ..where((s) => s.locationSiteId.equals(siteId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<int> countScenesForSite(int siteId) async {
    final rows = await (select(
      scenes,
    )..where((s) => s.locationSiteId.equals(siteId))).get();
    return rows.length;
  }

  Stream<List<Scene>> watchScenesForLocation(int locationId) =>
      (select(scenes)
            ..where((s) => s.locationId.equals(locationId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<int> countScenesForLocation(int locationId) async {
    final rows = await (select(
      scenes,
    )..where((s) => s.locationId.equals(locationId))).get();
    return rows.length;
  }

  /// Mueve una escena a otro set dentro de la misma localización.
  Future<void> moveSceneToSet({
    required Scene scene,
    required LocationBasePlan targetSet,
  }) async {
    if (targetSet.siteId == null) {
      throw ArgumentError('El set destino debe pertenecer a una localización');
    }
    await update(scenes).replace(
      scene.copyWith(
        locationId: Value(targetSet.id),
        locationSiteId: Value(targetSet.siteId),
        locationPureName: targetSet.locationName,
        locationColor: const Value(null),
      ),
    );
  }

  // ── Imágenes de localización ──────────────────
  Stream<List<LocationImage>> watchImagesForLocation(int locationId) =>
      (select(locationImages)
            ..where((i) => i.locationId.equals(locationId))
            ..orderBy([(i) => OrderingTerm.asc(i.sortOrder)]))
          .watch();

  Future<int> insertLocationImage(LocationImagesCompanion image) =>
      into(locationImages).insert(image);

  Future<int> deleteLocationImage(int id) =>
      (delete(locationImages)..where((i) => i.id.equals(id))).go();

  // ── Imágenes de localización (sitio) ──────────
  Stream<List<SiteImage>> watchImagesForSite(int siteId) =>
      (select(siteImages)
            ..where((i) => i.siteId.equals(siteId))
            ..orderBy([(i) => OrderingTerm.asc(i.sortOrder)]))
          .watch();

  Future<int> insertSiteImage(SiteImagesCompanion image) =>
      into(siteImages).insert(image);

  // ── Capturas del iPhone ──

  Stream<List<LocationCapture>> watchCapturesForProject(int projectId) =>
      (select(locationCaptures)
            ..where((c) => c.projectId.equals(projectId))
            ..orderBy([(c) => OrderingTerm.desc(c.createdAt)]))
          .watch();

  /// Capturas en cualquier proyecto con estos estados (el envío y la cola
  /// no miran un proyecto solo).
  Future<List<LocationCapture>> getCapturesWithStatus(List<String> statuses) =>
      (select(locationCaptures)
            ..where((c) => c.status.isIn(statuses))
            ..orderBy([(c) => OrderingTerm.asc(c.createdAt)]))
          .get();

  Future<LocationCapture?> getCaptureByUid(String uid) => (select(
    locationCaptures,
  )..where((c) => c.uid.equals(uid))).getSingleOrNull();

  Future<int> insertCapture(LocationCapturesCompanion capture) async {
    final id = await into(locationCaptures).insert(capture);
    await touchProjectContent(capture.projectId.value);
    return id;
  }

  /// Cambia estado, progreso o error. Por uid: al bajar la nube el proyecto
  /// se reimporta y los ids cambian en mitad de un envío o una construcción.
  /// [touch] marca el proyecto para sincronizar; el progreso fino no lo hace
  /// (lo haría cada segundo).
  Future<void> updateCapture(
    String uid,
    LocationCapturesCompanion changes, {
    bool touch = true,
  }) async {
    final row = await getCaptureByUid(uid);
    if (row == null) return;
    await (update(locationCaptures)..where((c) => c.uid.equals(uid))).write(
      changes.copyWith(updatedAt: Value(DateTime.now())),
    );
    if (touch) await touchProjectContent(row.projectId);
  }

  Future<void> deleteCapture(LocationCapture capture) async {
    await (delete(
      locationCaptures,
    )..where((c) => c.id.equals(capture.id))).go();
    await touchProjectContent(capture.projectId);
  }

  Future<int> deleteSiteImage(int id) =>
      (delete(siteImages)..where((i) => i.id.equals(id))).go();

  // ── Planta de cámara ─────────────────────────
  Future<List<CameraPlanElement>> getCameraPlanElementsForShot(int shotId) =>
      (select(cameraPlanElements)
            ..where((e) => e.shotId.equals(shotId))
            ..orderBy([(e) => OrderingTerm.asc(e.sortOrder)]))
          .get();

  Stream<List<CameraPlanElement>> watchCameraPlanElementsForShot(int shotId) =>
      (select(cameraPlanElements)
            ..where((e) => e.shotId.equals(shotId))
            ..orderBy([(e) => OrderingTerm.asc(e.sortOrder)]))
          .watch();

  Future<List<CameraPathPoint>> getPathPointsForElement(int elementId) =>
      (select(cameraPathPoints)
            ..where((p) => p.elementId.equals(elementId))
            ..orderBy([(p) => OrderingTerm.asc(p.pointNumber)]))
          .get();

  Future<int> insertCameraPlanElement(CameraPlanElementsCompanion row) =>
      into(cameraPlanElements).insert(row);

  Future<bool> updateCameraPlanElement(CameraPlanElement row) =>
      update(cameraPlanElements).replace(row);

  Future<void> replacePathPoints(
    int elementId,
    List<({double x, double y})> points,
  ) async {
    await (delete(
      cameraPathPoints,
    )..where((p) => p.elementId.equals(elementId))).go();
    for (var i = 0; i < points.length; i++) {
      await into(cameraPathPoints).insert(
        CameraPathPointsCompanion.insert(
          elementId: elementId,
          pointNumber: i + 1,
          x: points[i].x,
          y: points[i].y,
        ),
      );
    }
  }

  Future<int> deleteCameraPlanElement(int id) async {
    await (delete(cameraPathPoints)..where((p) => p.elementId.equals(id))).go();
    return (delete(cameraPlanElements)..where((e) => e.id.equals(id))).go();
  }

  Future<List<Shot>> getShotsForScene(int sceneId) =>
      (select(shots)
            ..where((s) => s.sceneId.equals(sceneId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .get();

  Future<void> saveFloorPlanToSet(int setId, String json) async {
    final set = await getLocationById(setId);
    if (set == null) return;
    await updateLocation(set.copyWith(floorPlanJson: Value(json)));
  }

  Future<void> saveFloorPlanToSite(int siteId, String json) async {
    final site = await getSiteById(siteId);
    if (site == null) return;
    await updateSite(site.copyWith(floorPlanJson: Value(json)));
  }

  // ── Esquemas de luz de la planta ──────────────
  Stream<List<LightSetup>> watchLightSetupsForProject(int projectId) =>
      (select(lightSetups)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([
              (s) => OrderingTerm.asc(s.sortOrder),
              (s) => OrderingTerm.asc(s.id),
            ]))
          .watch();

  Future<List<LightSetup>> getLightSetupsForProject(int projectId) =>
      (select(lightSetups)
            ..where((s) => s.projectId.equals(projectId))
            ..orderBy([
              (s) => OrderingTerm.asc(s.sortOrder),
              (s) => OrderingTerm.asc(s.id),
            ]))
          .get();

  Future<LightSetup?> getLightSetupById(int id) =>
      (select(lightSetups)..where((s) => s.id.equals(id))).getSingleOrNull();

  Future<int> insertLightSetup(LightSetupsCompanion row) async {
    final id = await into(lightSetups).insert(row);
    await touchProjectContent(row.projectId.value);
    return id;
  }

  Future<void> updateLightSetup(LightSetup row) async {
    await update(lightSetups).replace(row);
    await touchProjectContent(row.projectId);
  }

  /// Borra el esquema. Los planos y las fichas de la biblia que lo usaban
  /// se quedan sin esquema; no se borran.
  Future<void> deleteLightSetup(int id) async {
    final projectId = (await getLightSetupById(id))?.projectId;
    await (update(shots)..where((s) => s.lightSetupId.equals(id))).write(
      const ShotsCompanion(lightSetupId: Value(null)),
    );
    await (update(lightingSetups)..where((s) => s.planSetupId.equals(id)))
        .write(const LightingSetupsCompanion(planSetupId: Value(null)));
    await (delete(lightSetups)..where((s) => s.id.equals(id))).go();
    if (projectId != null) await touchProjectContent(projectId);
  }

  // ── Grupos de sets (SG.1) ──────────────
  Stream<List<SetGroup>> watchSetGroupsForProject(int projectId) =>
      (select(setGroups)
            ..where((g) => g.projectId.equals(projectId))
            ..orderBy([
              (g) => OrderingTerm.asc(g.sortOrder),
              (g) => OrderingTerm.asc(g.id),
            ]))
          .watch();

  Future<List<SetGroup>> getSetGroupsForProject(int projectId) =>
      (select(setGroups)
            ..where((g) => g.projectId.equals(projectId))
            ..orderBy([
              (g) => OrderingTerm.asc(g.sortOrder),
              (g) => OrderingTerm.asc(g.id),
            ]))
          .get();

  Future<SetGroup?> getSetGroupById(int id) =>
      (select(setGroups)..where((g) => g.id.equals(id))).getSingleOrNull();

  Future<int> insertSetGroup(SetGroupsCompanion row) async {
    final id = await into(setGroups).insert(row);
    await touchProjectContent(row.projectId.value);
    return id;
  }

  Future<void> updateSetGroup(SetGroup row) async {
    await update(setGroups).replace(row);
    await touchProjectContent(row.projectId);
  }

  /// La luz compartida del grupo.
  Future<void> setSetGroupPlanJson(int groupId, String? planJson) async {
    final group = await getSetGroupById(groupId);
    if (group == null) return;
    await (update(setGroups)..where((g) => g.id.equals(groupId))).write(
      SetGroupsCompanion(planJson: Value(planJson)),
    );
    await touchProjectContent(group.projectId);
  }

  /// Borra el grupo. Sus sets se quedan, sin grupo.
  Future<void> deleteSetGroup(int id) async {
    final projectId = (await getSetGroupById(id))?.projectId;
    await transaction(() async {
      await (update(lightSetups)..where((s) => s.groupId.equals(id))).write(
        const LightSetupsCompanion(groupId: Value(null)),
      );
      await (delete(setGroups)..where((g) => g.id.equals(id))).go();
    });
    if (projectId != null) await touchProjectContent(projectId);
  }

  /// Mete el set en el grupo, o lo saca con [groupId] nulo.
  Future<void> assignLightSetupToGroup(int setupId, int? groupId) async {
    final setup = await getLightSetupById(setupId);
    if (setup == null) return;
    await (update(lightSetups)..where((s) => s.id.equals(setupId))).write(
      LightSetupsCompanion(groupId: Value(groupId)),
    );
    await touchProjectContent(setup.projectId);
  }

  Future<List<LightSetup>> getLightSetupsForGroup(int groupId) =>
      (select(lightSetups)
            ..where((s) => s.groupId.equals(groupId))
            ..orderBy([
              (s) => OrderingTerm.asc(s.sortOrder),
              (s) => OrderingTerm.asc(s.id),
            ]))
          .get();

  /// Cambios de entorno solo de este set (ver `LightSetups.envOverridesJson`).
  Future<void> setLightSetupEnvOverrides(int setupId, String? json) async {
    final setup = await getLightSetupById(setupId);
    if (setup == null) return;
    await (update(lightSetups)..where((s) => s.id.equals(setupId))).write(
      LightSetupsCompanion(envOverridesJson: Value(json)),
    );
    await touchProjectContent(setup.projectId);
  }

  Future<void> setLightSetupShootOrder(int setupId, int? order) async {
    final setup = await getLightSetupById(setupId);
    if (setup == null) return;
    await (update(lightSetups)..where((s) => s.id.equals(setupId))).write(
      LightSetupsCompanion(shootOrder: Value(order)),
    );
    await touchProjectContent(setup.projectId);
  }

  /// Cómo se ordenan los sets de la localización: group | narrative | manual.
  Future<void> setSiteSetOrderMode(int siteId, String? mode) async {
    final site = await getSiteById(siteId);
    if (site == null) return;
    await (update(locationSites)..where((s) => s.id.equals(siteId))).write(
      LocationSitesCompanion(setOrderMode: Value(mode)),
    );
    await touchProjectContent(site.projectId);
  }

  /// Qué imagen representa al plano: 'storyboard', 'reference' o nula (el
  /// storyboard y, sin él, la referencia).
  Future<void> setShotCoverImage(int shotId, String? cover) async {
    await (update(shots)..where((s) => s.id.equals(shotId))).write(
      ShotsCompanion(coverImage: Value(cover)),
    );
    final shot = await getShotById(shotId);
    if (shot != null) await touchProjectContent(shot.projectId);
  }

  Future<void> assignLightSetupToShot(int shotId, int? setupId) async {
    await (update(shots)..where((s) => s.id.equals(shotId))).write(
      ShotsCompanion(lightSetupId: Value(setupId)),
    );
    final shot = await (select(
      shots,
    )..where((s) => s.id.equals(shotId))).getSingleOrNull();
    if (shot != null) await touchProjectContent(shot.projectId);
  }

  /// Lleva un plano a un esquema de luz y al set donde se rueda. `setId`
  /// nulo = el set de su escena.
  Future<void> moveShot(
    int shotId, {
    required int? setId,
    required int? lightSetupId,
  }) async {
    await (update(shots)..where((s) => s.id.equals(shotId))).write(
      ShotsCompanion(
        locationBasePlanId: Value(setId),
        lightSetupId: Value(lightSetupId),
      ),
    );
    final shot = await (select(
      shots,
    )..where((s) => s.id.equals(shotId))).getSingleOrNull();
    if (shot != null) await touchProjectContent(shot.projectId);
  }

  /// Guarda el recorrido de un plano secuencia. `null` = deja de serlo.
  Future<void> saveShotRoute(int shotId, String? routeJson) async {
    await (update(shots)..where((s) => s.id.equals(shotId))).write(
      ShotsCompanion(routeJson: Value(routeJson)),
    );
    final shot = await (select(
      shots,
    )..where((s) => s.id.equals(shotId))).getSingleOrNull();
    if (shot != null) await touchProjectContent(shot.projectId);
  }

  /// Elementos de planta de todos los planos del proyecto.
  Stream<List<CameraPlanElement>> watchCameraPlanElementsForProject(
    int projectId,
  ) {
    final query =
        select(cameraPlanElements).join([
            innerJoin(shots, shots.id.equalsExp(cameraPlanElements.shotId)),
          ])
          ..where(shots.projectId.equals(projectId))
          ..orderBy([OrderingTerm.asc(cameraPlanElements.sortOrder)]);
    return query.watch().map(
      (rows) => rows.map((r) => r.readTable(cameraPlanElements)).toList(),
    );
  }

  Future<bool> shotHasCameraPlan(int shotId) async {
    final rows = await getCameraPlanElementsForShot(shotId);
    return rows.isNotEmpty;
  }

  // ── Catálogo de equipo ────────────────────────
  Stream<List<Camera>> watchAllCameras() =>
      (select(cameras)..orderBy([(c) => OrderingTerm.asc(c.brand)])).watch();

  Stream<List<Lense>> watchAllLenses() =>
      (select(lenses)..orderBy([(l) => OrderingTerm.asc(l.brand)])).watch();

  Stream<List<Light>> watchAllLights() =>
      (select(lights)..orderBy([(l) => OrderingTerm.asc(l.brand)])).watch();

  Stream<List<ProjectEquipmentData>> watchProjectEquipment(int projectId) =>
      (select(projectEquipment)
            ..where((e) => e.projectId.equals(projectId))
            ..orderBy([
              (e) => OrderingTerm.asc(e.sortOrder),
              (e) => OrderingTerm.asc(e.id),
            ]))
          .watch();

  Future<List<ProjectEquipmentData>> getProjectEquipment(int projectId) =>
      (select(projectEquipment)
            ..where((e) => e.projectId.equals(projectId))
            ..orderBy([
              (e) => OrderingTerm.asc(e.sortOrder),
              (e) => OrderingTerm.asc(e.id),
            ]))
          .get();

  Future<bool> isEquipmentAssigned({
    required int projectId,
    required String equipmentType,
    required int equipmentId,
  }) async {
    final row =
        await (select(projectEquipment)..where(
              (e) =>
                  e.projectId.equals(projectId) &
                  e.equipmentType.equals(equipmentType) &
                  e.equipmentId.equals(equipmentId),
            ))
            .getSingleOrNull();
    return row != null;
  }

  Future<int> assignEquipmentToProject({
    required int projectId,
    required String equipmentType,
    required int equipmentId,
    String source = 'rental',
    String status = 'available',
    String? notes,
    int sortOrder = 0,
  }) async {
    if (await isEquipmentAssigned(
      projectId: projectId,
      equipmentType: equipmentType,
      equipmentId: equipmentId,
    )) {
      return 0;
    }
    return into(projectEquipment).insert(
      ProjectEquipmentCompanion.insert(
        projectId: projectId,
        equipmentType: equipmentType,
        equipmentId: equipmentId,
        source: Value(source),
        status: Value(status),
        notes: Value(notes),
        sortOrder: Value(sortOrder),
      ),
    );
  }

  Future<bool> updateProjectEquipmentAssignment({
    required int assignmentId,
    String? source,
    String? status,
    String? notes,
    int? sortOrder,
  }) async {
    final row = await (select(
      projectEquipment,
    )..where((e) => e.id.equals(assignmentId))).getSingleOrNull();
    if (row == null) return false;
    return update(projectEquipment).replace(
      row.copyWith(
        source: source ?? row.source,
        status: status ?? row.status,
        notes: Value(notes ?? row.notes),
        sortOrder: sortOrder ?? row.sortOrder,
      ),
    );
  }

  Future<void> clearProjectEquipment(int projectId) async {
    await (delete(
      projectEquipment,
    )..where((e) => e.projectId.equals(projectId))).go();
  }

  Future<int> unassignProjectEquipment(int assignmentId) =>
      (delete(projectEquipment)..where((e) => e.id.equals(assignmentId))).go();

  Future<Camera?> getCameraById(int id) =>
      (select(cameras)..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<Lense?> getLensById(int id) =>
      (select(lenses)..where((l) => l.id.equals(id))).getSingleOrNull();

  Future<Light?> getLightById(int id) =>
      (select(lights)..where((l) => l.id.equals(id))).getSingleOrNull();

  Future<Camera?> getCameraByExternalId(String externalId) => (select(
    cameras,
  )..where((c) => c.externalId.equals(externalId))).getSingleOrNull();

  Future<Lense?> getLensByExternalId(String externalId) => (select(
    lenses,
  )..where((l) => l.externalId.equals(externalId))).getSingleOrNull();

  Future<Light?> getLightByExternalId(String externalId) => (select(
    lights,
  )..where((l) => l.externalId.equals(externalId))).getSingleOrNull();

  Future<Camera?> getCameraByBrandModel(String brand, String model) =>
      (select(cameras)
            ..where((c) => c.brand.equals(brand) & c.model.equals(model)))
          .getSingleOrNull();

  Future<Lense?> getLensByBrandModel(String brand, String model) =>
      (select(lenses)
            ..where((l) => l.brand.equals(brand) & l.model.equals(model)))
          .getSingleOrNull();

  Future<Light?> getLightByBrandModel(String brand, String model) =>
      (select(lights)
            ..where((l) => l.brand.equals(brand) & l.model.equals(model)))
          .getSingleOrNull();

  Future<List<Camera>> getAllCameras() =>
      (select(cameras)..orderBy([(c) => OrderingTerm.asc(c.brand)])).get();

  Future<List<Lense>> getAllLenses() =>
      (select(lenses)..orderBy([(l) => OrderingTerm.asc(l.brand)])).get();

  Future<List<Light>> getAllLights() =>
      (select(lights)..orderBy([(l) => OrderingTerm.asc(l.brand)])).get();

  Future<List<Camera>> getCustomCameras() =>
      (select(cameras)..where((c) => c.isCustom.equals(true))).get();

  Future<List<Lense>> getCustomLenses() =>
      (select(lenses)..where((l) => l.isCustom.equals(true))).get();

  Future<List<Light>> getCustomLights() =>
      (select(lights)..where((l) => l.isCustom.equals(true))).get();

  Future<int> insertCamera(CamerasCompanion row) => into(cameras).insert(row);

  Future<bool> updateCamera(Camera row) => update(cameras).replace(row);

  Future<int> deleteCamera(int id) =>
      (delete(cameras)..where((c) => c.id.equals(id))).go();

  Future<int> insertLens(LensesCompanion row) => into(lenses).insert(row);

  Future<bool> updateLens(Lense row) => update(lenses).replace(row);

  Future<int> deleteLens(int id) =>
      (delete(lenses)..where((l) => l.id.equals(id))).go();

  Future<int> insertLight(LightsCompanion row) => into(lights).insert(row);

  Future<bool> updateLight(Light row) => update(lights).replace(row);

  Future<int> deleteLight(int id) =>
      (delete(lights)..where((l) => l.id.equals(id))).go();

  Future<CatalogSyncMetaData?> getCatalogSyncMeta() =>
      select(catalogSyncMeta).getSingleOrNull();

  Future<void> upsertCatalogSyncMeta(CatalogSyncMetaCompanion row) async {
    final existing = await getCatalogSyncMeta();
    if (existing == null) {
      await into(catalogSyncMeta).insert(row);
    } else {
      await (update(catalogSyncMeta)..where((m) => m.id.equals(existing.id)))
          .write(row.copyWith(id: Value(existing.id)));
    }
  }

  Future<LukaSyncMetaData?> getLukaSyncMeta() =>
      select(lukaSyncMeta).getSingleOrNull();

  Future<void> upsertLukaSyncMeta(LukaSyncMetaCompanion row) async {
    final existing = await getLukaSyncMeta();
    if (existing == null) {
      await into(lukaSyncMeta).insert(row);
    } else {
      await (update(lukaSyncMeta)..where((m) => m.id.equals(existing.id)))
          .write(row.copyWith(id: Value(existing.id)));
    }
  }

  Stream<List<BibleSectionEvidenceData>> watchEvidenceForBible(
    int bibleId, {
    String? sectionId,
    String? targetType,
    int? targetId,
  }) {
    final query = select(bibleSectionEvidence)
      ..where((e) {
        var expr = e.bibleId.equals(bibleId);
        if (sectionId != null) expr = expr & e.sectionId.equals(sectionId);
        if (targetType != null) expr = expr & e.targetType.equals(targetType);
        if (targetId != null) expr = expr & e.targetId.equals(targetId);
        return expr;
      })
      ..orderBy([(e) => OrderingTerm.asc(e.sortOrder)]);
    return query.watch();
  }

  Future<int> insertBibleEvidence(BibleSectionEvidenceCompanion row) =>
      into(bibleSectionEvidence).insert(row);

  Future<void> deleteBibleEvidence(int id) =>
      (delete(bibleSectionEvidence)..where((e) => e.id.equals(id))).go();

  Future<void> updateBibleEvidenceCaption(int id, String caption) =>
      (update(bibleSectionEvidence)..where((e) => e.id.equals(id))).write(
        BibleSectionEvidenceCompanion(caption: Value(caption)),
      );

  Future<void> _importEmbeddedCatalogIfNeeded() async {
    await importEmbeddedCatalog(this, force: true);
  }

  /// Resuelve cámara principal del proyecto: Biblia > ProjectEquipment > null.
  Future<Camera?> resolveProjectCamera(int projectId) async {
    final bible = await getVisualBibleForProject(projectId);
    if (bible?.primaryCameraId != null) {
      return getCameraById(bible!.primaryCameraId!);
    }
    final firstId = await _firstAssignedEquipmentId(projectId, 'camera');
    if (firstId == null) return null;
    return getCameraById(firstId);
  }

  /// Resuelve lente principal del proyecto: Biblia > ProjectEquipment > null.
  Future<Lense?> resolveProjectLens(int projectId) async {
    final bible = await getVisualBibleForProject(projectId);
    if (bible?.primaryLensId != null) {
      return getLensById(bible!.primaryLensId!);
    }
    final firstId = await _firstAssignedEquipmentId(projectId, 'lens');
    if (firstId == null) return null;
    return getLensById(firstId);
  }

  /// Tras asignar equipo, promueve a principal en Biblia solo si aún no hay uno.
  /// Si ya hay varias asignadas sin principal (legacy), promueve la **primera**
  /// en orden de proyecto — nunca la recién añadida si no es la primera.
  Future<void> maybePromotePrimaryOnEquipmentAssign({
    required int projectId,
    required String equipmentType,
    required int equipmentId,
  }) async {
    final bible = await getVisualBibleForProject(projectId);
    switch (equipmentType) {
      case 'camera':
        if (bible?.primaryCameraId == null) {
          final firstId =
              await _firstAssignedEquipmentId(projectId, 'camera') ??
              equipmentId;
          await syncBiblePrimaryCamera(projectId, firstId);
        }
        break;
      case 'lens':
        if (bible?.primaryLensId == null) {
          final firstId =
              await _firstAssignedEquipmentId(projectId, 'lens') ?? equipmentId;
          await syncBiblePrimaryLens(projectId, firstId);
        }
        break;
    }
  }

  /// Tras desasignar: si era A-CAM/A-LENS, reasigna la siguiente o limpia primary.
  Future<void> maybeReconcilePrimaryOnEquipmentUnassign({
    required int projectId,
    required String equipmentType,
    required int equipmentId,
  }) async {
    final bible = await getVisualBibleForProject(projectId);
    if (bible == null) return;
    switch (equipmentType) {
      case 'camera':
        if (bible.primaryCameraId != equipmentId) return;
        final next = await _firstAssignedEquipmentId(projectId, 'camera');
        if (next != null) {
          await syncBiblePrimaryCamera(projectId, next);
        } else {
          await (update(visualBibles)..where((v) => v.id.equals(bible.id)))
              .write(const VisualBiblesCompanion(primaryCameraId: Value(null)));
        }
      case 'lens':
        if (bible.primaryLensId != equipmentId) return;
        final next = await _firstAssignedEquipmentId(projectId, 'lens');
        if (next != null) {
          await syncBiblePrimaryLens(projectId, next);
        } else {
          await (update(visualBibles)..where((v) => v.id.equals(bible.id)))
              .write(const VisualBiblesCompanion(primaryLensId: Value(null)));
        }
    }
  }

  Future<int?> _firstAssignedEquipmentId(
    int projectId,
    String equipmentType,
  ) async {
    final assigned =
        await (select(projectEquipment)
              ..where(
                (e) =>
                    e.projectId.equals(projectId) &
                    e.equipmentType.equals(equipmentType),
              )
              ..orderBy([
                (e) => OrderingTerm.asc(e.sortOrder),
                (e) => OrderingTerm.asc(e.id),
              ]))
            .get();
    if (assigned.isEmpty) return null;
    return assigned.first.equipmentId;
  }

  Future<void> syncBiblePrimaryCamera(int projectId, int cameraId) async {
    final bible = await ensureVisualBibleForProject(projectId);
    final cam = await getCameraById(cameraId);
    await (update(visualBibles)..where((v) => v.id.equals(bible.id))).write(
      VisualBiblesCompanion(
        primaryCameraId: Value(cameraId),
        nativeIso: Value(cam?.nativeIso),
        colorScienceNotes: Value(cam?.colorScience),
      ),
    );
    if (!await isEquipmentAssigned(
      projectId: projectId,
      equipmentType: 'camera',
      equipmentId: cameraId,
    )) {
      await assignEquipmentToProject(
        projectId: projectId,
        equipmentType: 'camera',
        equipmentId: cameraId,
      );
    }
    if (cam != null) {
      await _reconcileFormatSensorModeForCamera(projectId, cam);
    }
  }

  /// Cascada A-CAM → Format: si `sensorModeName` no está en la cámara, re-resuelve.
  Future<void> _reconcileFormatSensorModeForCamera(
    int projectId,
    Camera cam,
  ) async {
    final bible = await getVisualBibleForProject(projectId);
    if (bible == null) return;
    final def =
        await (select(bibleSectionDefinitions)
              ..where((d) => d.bibleId.equals(bible.id))
              ..where((d) => d.id.equals(BibleSectionId.format)))
            .getSingleOrNull();
    if (def == null) return;

    final values = BibleSectionFieldsConfig.parseValues(def.contentJson);
    var blob = <String, dynamic>{};
    final raw = values['formatData'];
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          blob = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    final patch = SensorModeCascade.reconcileFormatBlob(
      formatBlob: blob,
      sensorModesJson: cam.sensorModesJson,
      fallbackWidthMm: cam.sensorWidthMm,
      fallbackHeightMm: cam.sensorHeightMm,
    );
    if (patch == null) return;

    await patchFormatDataBlob(projectId, patch);
  }

  Future<void> patchFormatDataBlob(
    int projectId,
    Map<String, dynamic> patch,
  ) async {
    final bible = await getVisualBibleForProject(projectId);
    if (bible == null) return;
    final def =
        await (select(bibleSectionDefinitions)
              ..where((d) => d.bibleId.equals(bible.id))
              ..where((d) => d.id.equals(BibleSectionId.format)))
            .getSingleOrNull();
    if (def == null) return;

    final fields = BibleSectionFieldsConfig.parse(
      def.contentJson,
      BibleSectionId.format,
    );
    final values = BibleSectionFieldsConfig.parseValues(def.contentJson);
    var blob = <String, dynamic>{};
    final raw = values['formatData'];
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) blob = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }

    blob.addAll(patch);
    values['formatData'] = jsonEncode(blob);

    await upsertBibleSectionDefinition(
      def.copyWith(
        contentJson: Value(
          BibleSectionFieldsConfig.encode(fields, values: values),
        ),
      ),
    );
  }

  Future<void> syncBiblePrimaryLens(int projectId, int lensId) async {
    final bible = await ensureVisualBibleForProject(projectId);
    await (update(visualBibles)..where((v) => v.id.equals(bible.id))).write(
      VisualBiblesCompanion(primaryLensId: Value(lensId)),
    );
    if (!await isEquipmentAssigned(
      projectId: projectId,
      equipmentType: 'lens',
      equipmentId: lensId,
    )) {
      await assignEquipmentToProject(
        projectId: projectId,
        equipmentType: 'lens',
        equipmentId: lensId,
      );
    }
  }

  Future<void> saveOpticsConfigToBible({
    required int projectId,
    int? cameraId,
    int? lensId,
    String? tStop,
    required String configJson,
  }) async {
    final bible = await ensureVisualBibleForProject(projectId);
    await (update(visualBibles)..where((v) => v.id.equals(bible.id))).write(
      VisualBiblesCompanion(
        primaryCameraId: Value(cameraId),
        primaryLensId: Value(lensId),
        defaultTStop: Value(tStop),
        opticsConfigJson: Value(configJson),
      ),
    );
    if (cameraId != null) {
      await syncBiblePrimaryCamera(projectId, cameraId);
    }
    if (lensId != null) {
      await syncBiblePrimaryLens(projectId, lensId);
    }
  }

  // ── Referencias de plano ──────────────────────
  Stream<List<ShotReference>> watchReferencesForShot(int shotId) =>
      (select(shotReferences)
            ..where((r) => r.shotId.equals(shotId))
            ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]))
          .watch();

  /// Consulta directa: `watch…().first` puede devolver el último resultado
  /// en caché si alguien más escucha, sin lo que se acaba de escribir.
  Future<List<ShotReference>> getReferencesForShot(int shotId) =>
      (select(shotReferences)
            ..where((r) => r.shotId.equals(shotId))
            ..orderBy([(r) => OrderingTerm.asc(r.sortOrder)]))
          .get();

  Future<int> insertShotReference(ShotReferencesCompanion ref) =>
      into(shotReferences).insert(ref);

  /// Deja el plano con exactamente estas referencias (para deshacer).
  Future<void> replaceShotReferences(int shotId, List<ShotReference> rows) =>
      batch((b) {
        b.deleteWhere(shotReferences, (r) => r.shotId.equals(shotId));
        b.insertAll(shotReferences, rows);
      });

  /// Deja las referencias en el orden de [ids].
  Future<void> setShotReferenceOrder(List<int> ids) => batch((b) {
    for (final (i, id) in ids.indexed) {
      b.update(
        shotReferences,
        ShotReferencesCompanion(sortOrder: Value(i)),
        where: (r) => r.id.equals(id),
      );
    }
  });

  Future<int> deleteShotReference(int id) =>
      (delete(shotReferences)..where((r) => r.id.equals(id))).go();

  Future<Shot?> getShotById(int id) =>
      (select(shots)..where((s) => s.id.equals(id))).getSingleOrNull();

  Future<Shot?> getShotBySceneAndNumber(int sceneId, int number) =>
      (select(shots)
            ..where((s) => s.sceneId.equals(sceneId) & s.number.equals(number)))
          .getSingleOrNull();

  Future<Scene?> getSceneById(int id) =>
      (select(scenes)..where((s) => s.id.equals(id))).getSingleOrNull();

  Future<List<Shot>> getShotsWithReferencesForProject(int projectId) =>
      (select(shots)
            ..where(
              (s) =>
                  s.projectId.equals(projectId) &
                  s.referenceImagePath.isNotNull(),
            )
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .get();

  /// Miniaturas para la cabecera del hub: moodboard (localizaciones) + storyboard.
  Future<({List<String> moodboard, List<String> storyboard})>
  getProjectHubVisuals(
    int projectId, {
    int moodLimit = 16,
    int storyLimit = 16,
  }) async {
    final moodPaths = <String>[];
    final storyPaths = <String>[];

    final moodboardRows =
        await (select(moodboardImages)
              ..where((m) => m.projectId.equals(projectId))
              ..orderBy([(m) => OrderingTerm.asc(m.sortOrder)]))
            .get();
    for (final row in moodboardRows) {
      if (_isExistingImage(row.imagePath)) {
        moodPaths.add(row.imagePath);
      }
    }

    final sites =
        await (select(locationSites)
              ..where((s) => s.projectId.equals(projectId))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();

    for (final site in sites) {
      final images =
          await (select(siteImages)
                ..where((i) => i.siteId.equals(site.id))
                ..orderBy([(i) => OrderingTerm.asc(i.sortOrder)]))
              .get();
      for (final image in images) {
        if (_isExistingImage(image.imagePath)) {
          moodPaths.add(image.imagePath);
        }
      }
    }

    final sets =
        await (select(locationBasePlans)
              ..where((l) => l.projectId.equals(projectId))
              ..orderBy([(l) => OrderingTerm.asc(l.sortOrder)]))
            .get();

    for (final set in sets) {
      if (set.imagePath != null && _isExistingImage(set.imagePath!)) {
        moodPaths.add(set.imagePath!);
      }
      final images =
          await (select(locationImages)
                ..where((i) => i.locationId.equals(set.id))
                ..orderBy([(i) => OrderingTerm.asc(i.sortOrder)]))
              .get();
      for (final image in images) {
        if (_isExistingImage(image.imagePath)) {
          moodPaths.add(image.imagePath);
        }
      }
    }

    final projectShots =
        await (select(shots)
              ..where((s) => s.projectId.equals(projectId))
              ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
            .get();

    for (final shot in projectShots) {
      final path = shot.referenceImagePath;
      if (path != null && _isExistingImage(path)) {
        storyPaths.add(path);
      }
    }

    return (
      moodboard: moodPaths.take(moodLimit).toList(),
      storyboard: storyPaths.take(storyLimit).toList(),
    );
  }

  bool _isExistingImage(String path) =>
      path.isNotEmpty && File(path).existsSync();

  /// Conteos ligeros para la tarjeta de proyecto en inicio.
  Future<
    ({
      VisualBible? bible,
      int sceneCount,
      int planCount,
      int moodboardCount,
      int locationCount,
    })
  >
  fetchProjectSummaryCounts(int projectId) async {
    final bible = await getVisualBibleForProject(projectId);
    final sceneCount =
        await (select(scenes)..where((s) => s.projectId.equals(projectId)))
            .get()
            .then((rows) => rows.length);
    final planCount = await countShotsWithCameraPlan(projectId);
    final moodboardCount =
        await (select(moodboardImages)
              ..where((m) => m.projectId.equals(projectId)))
            .get()
            .then((rows) => rows.length);
    final locationCount =
        await (select(locationSites)
              ..where((s) => s.projectId.equals(projectId)))
            .get()
            .then((rows) => rows.length);
    return (
      bible: bible,
      sceneCount: sceneCount,
      planCount: planCount,
      moodboardCount: moodboardCount,
      locationCount: locationCount,
    );
  }

  // ── Look Bible ───────────────────────────────────────────────────────────

  Stream<LookBible?> watchLookBibleForProject(int projectId) => (select(
    lookBibles,
  )..where((l) => l.projectId.equals(projectId))).watchSingleOrNull();

  Future<LookBible?> getLookBibleForProject(int projectId) => (select(
    lookBibles,
  )..where((l) => l.projectId.equals(projectId))).getSingleOrNull();

  Future<int> upsertLookBible(LookBiblesCompanion row) async {
    final existing = await getLookBibleForProject(row.projectId.value);
    if (existing == null) {
      return into(lookBibles).insert(row);
    }
    await (update(lookBibles)..where((l) => l.id.equals(existing.id))).write(
      row.copyWith(id: Value(existing.id), updatedAt: Value(DateTime.now())),
    );
    return existing.id;
  }

  // ── Biblia Visual ─────────────────────────────────────────────────────────

  Stream<VisualBible?> watchVisualBibleForProject(int projectId) => (select(
    visualBibles,
  )..where((v) => v.projectId.equals(projectId))).watchSingleOrNull();

  Future<VisualBible?> getVisualBibleForProject(int projectId) => (select(
    visualBibles,
  )..where((v) => v.projectId.equals(projectId))).getSingleOrNull();

  Future<VisualBible> ensureVisualBibleForProject(int projectId) async {
    final existing = await getVisualBibleForProject(projectId);
    if (existing != null) return existing;
    final id = await into(visualBibles).insert(
      VisualBiblesCompanion.insert(
        projectId: projectId,
        structureInitialized: const Value(false),
        engineVersion: const Value('legacy'),
      ),
    );
    return (await (select(
      visualBibles,
    )..where((v) => v.id.equals(id))).getSingle());
  }

  /// Confirma una Biblia vacía sin sembrar las pantallas IRIS (legacy).
  Future<void> initializeEmptyBible(int bibleId) =>
      (update(visualBibles)..where((v) => v.id.equals(bibleId))).write(
        VisualBiblesCompanion(
          structureInitialized: const Value(true),
          updatedAt: Value(DateTime.now()),
        ),
      );

  /// Borra grupos/pantallas y vuelve al onboarding inicial (contenido técnico intacto).
  Future<void> resetBibleStructureToEmpty(int bibleId) async {
    await transaction(() async {
      await (delete(
        bibleSectionDefinitions,
      )..where((d) => d.bibleId.equals(bibleId))).go();
      await (delete(
        bibleSectionGroups,
      )..where((g) => g.bibleId.equals(bibleId))).go();
      await (update(visualBibles)..where((v) => v.id.equals(bibleId))).write(
        VisualBiblesCompanion(
          structureInitialized: const Value(false),
          updatedAt: Value(DateTime.now()),
        ),
      );
    });
  }

  Future<void> promoteEngineToV2(int bibleId) async {
    await (update(visualBibles)..where((v) => v.id.equals(bibleId))).write(
      VisualBiblesCompanion(
        engineVersion: const Value('v2'),
        structureInitialized: const Value(true),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Vuelve a abrir la biblia con el motor clásico. No borra el documento
  /// V2: queda guardado por si se reactiva.
  Future<void> setEngineToLegacy(int bibleId) async {
    await (update(visualBibles)..where((v) => v.id.equals(bibleId))).write(
      VisualBiblesCompanion(
        engineVersion: const Value('legacy'),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> clearV2Documents(int bibleId) async {
    await (delete(
      visualBibleDocuments,
    )..where((t) => t.bibleId.equals(bibleId))).go();
  }

  Future<void> _markBibleStructureInitialized(int bibleId) =>
      initializeEmptyBible(bibleId);

  /// Aplica una plantilla de estructura sin perder contenido: lo escrito en
  /// las pantallas que coinciden se conserva, y las que la plantilla no tiene
  /// quedan ocultas.
  Future<void> applyBibleLayoutTemplate(
    int bibleId,
    BibleLayoutTemplatePayload layout,
  ) async {
    await transaction(() async {
      final previous = await _takeBibleSections(bibleId);

      for (final group in layout.groups) {
        await into(bibleSectionGroups).insert(
          BibleSectionGroupsCompanion.insert(
            id: group.id,
            bibleId: bibleId,
            label: group.label,
            sortOrder: Value(group.sortOrder),
            isBuiltIn: Value(group.isBuiltIn),
          ),
        );
      }

      for (final section in layout.sections) {
        await into(bibleSectionDefinitions).insert(
          BibleSectionDefinitionsCompanion.insert(
            id: section.id,
            bibleId: bibleId,
            groupId: section.groupId,
            label: section.label,
            iconKey: Value(section.iconKey),
            sortOrder: Value(section.sortOrder),
            isBuiltIn: Value(section.isBuiltIn),
            isHidden: Value(section.isHidden),
            template: Value(section.template),
            contentJson: Value(
              BibleSectionFieldsConfig.applyStructure(
                sectionId: section.id,
                templateJson: section.contentJson,
                currentJson: previous[section.id]?.contentJson,
              ),
            ),
          ),
        );
      }
      await _keepLeftoverBibleSections(bibleId, previous);
      await _markBibleStructureInitialized(bibleId);
    });
  }

  /// Restaura la estructura built-in de la biblia (plantilla IRIS base) sin
  /// perder contenido: lo escrito se conserva y las pantallas personalizadas
  /// quedan ocultas.
  Future<void> resetBibleSectionLayoutToBuiltin(int bibleId) async {
    final previous = await transaction(() => _takeBibleSections(bibleId));
    await _seedBibleSectionLayout(bibleId);
    await transaction(() async {
      final seeded = await (select(
        bibleSectionDefinitions,
      )..where((d) => d.bibleId.equals(bibleId))).get();
      for (final def in seeded) {
        final before = previous[def.id];
        if (before?.contentJson == null) continue;
        await upsertBibleSectionDefinition(
          def.copyWith(
            contentJson: Value(
              BibleSectionFieldsConfig.applyStructure(
                sectionId: def.id,
                templateJson: def.contentJson,
                currentJson: before!.contentJson,
              ),
            ),
          ),
        );
      }
      await _keepLeftoverBibleSections(bibleId, previous);
    });
    await _markBibleStructureInitialized(bibleId);
  }

  /// Vacía la estructura de la biblia y devuelve las pantallas que había.
  Future<Map<String, BibleSectionDefinition>> _takeBibleSections(
    int bibleId,
  ) async {
    final previous = await (select(
      bibleSectionDefinitions,
    )..where((d) => d.bibleId.equals(bibleId))).get();
    await (delete(
      bibleSectionDefinitions,
    )..where((d) => d.bibleId.equals(bibleId))).go();
    await (delete(
      bibleSectionGroups,
    )..where((g) => g.bibleId.equals(bibleId))).go();
    return {for (final def in previous) def.id: def};
  }

  /// Las pantallas de [previous] que ya no están vuelven ocultas, al final
  /// de su grupo (o del último, si su grupo ha desaparecido).
  Future<void> _keepLeftoverBibleSections(
    int bibleId,
    Map<String, BibleSectionDefinition> previous,
  ) async {
    final groups =
        await (select(bibleSectionGroups)
              ..where((g) => g.bibleId.equals(bibleId))
              ..orderBy([(g) => OrderingTerm.asc(g.sortOrder)]))
            .get();
    if (groups.isEmpty) return;
    final groupIds = {for (final g in groups) g.id};
    final present = (await (select(
      bibleSectionDefinitions,
    )..where((d) => d.bibleId.equals(bibleId))).get()).map((d) => d.id).toSet();
    for (final def in previous.values) {
      if (present.contains(def.id)) continue;
      await into(bibleSectionDefinitions).insert(
        def.copyWith(
          groupId: groupIds.contains(def.groupId)
              ? def.groupId
              : groups.last.id,
          isHidden: true,
          sortOrder: def.sortOrder + 1000,
        ),
      );
    }
  }

  Future<void> setBibleSectionHidden({
    required int bibleId,
    required String sectionId,
    required bool hidden,
  }) async {
    final def =
        await (select(
              bibleSectionDefinitions,
            )..where((d) => d.bibleId.equals(bibleId) & d.id.equals(sectionId)))
            .getSingleOrNull();
    if (def == null) return;
    await upsertBibleSectionDefinition(def.copyWith(isHidden: hidden));
  }

  Future<void> deleteCustomBibleSection({
    required int bibleId,
    required String sectionId,
  }) async {
    await (delete(bibleSectionDefinitions)..where(
          (d) =>
              d.bibleId.equals(bibleId) &
              d.id.equals(sectionId) &
              d.isBuiltIn.equals(false),
        ))
        .go();
  }

  Stream<List<UserTemplate>> watchUserTemplates(String type) =>
      (select(userTemplates)
            ..where((t) => t.type.equals(type))
            ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
          .watch();

  Future<UserTemplate?> getUserTemplate(String id) =>
      (select(userTemplates)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<int> upsertVisualBible(VisualBiblesCompanion row) async {
    final existing = await getVisualBibleForProject(row.projectId.value);
    if (existing == null) {
      return into(visualBibles).insert(row);
    }
    await (update(visualBibles)..where((v) => v.id.equals(existing.id))).write(
      row.copyWith(id: Value(existing.id), updatedAt: Value(DateTime.now())),
    );
    return existing.id;
  }

  Stream<List<VisualBibleColorBlock>> watchColorBlocksForBible(int bibleId) =>
      (select(visualBibleColorBlocks)
            ..where((b) => b.bibleId.equals(bibleId))
            ..orderBy([(b) => OrderingTerm.asc(b.sortOrder)]))
          .watch();

  Future<int> insertColorBlock(VisualBibleColorBlocksCompanion row) =>
      into(visualBibleColorBlocks).insert(row);

  Future<void> updateColorBlock(VisualBibleColorBlock row) =>
      update(visualBibleColorBlocks).replace(row);

  Future<void> deleteColorBlock(int id) =>
      (delete(visualBibleColorBlocks)..where((b) => b.id.equals(id))).go();

  Stream<List<VisualBibleNarrativeCard>> watchNarrativeCardsForSection(
    int bibleId,
    String sectionId, {
    String? kind,
  }) {
    final query = select(visualBibleNarrativeCards)
      ..where((c) {
        final base = c.bibleId.equals(bibleId) & c.sectionId.equals(sectionId);
        if (kind != null) return base & c.kind.equals(kind);
        return base;
      })
      ..orderBy([(c) => OrderingTerm.asc(c.sortOrder)]);
    return query.watch();
  }

  Future<VisualBibleNarrativeCard?> getNarrativeCard(int id) => (select(
    visualBibleNarrativeCards,
  )..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<VisualBibleNarrativeCard?> getNarrativeCardForLocationLight(
    int bibleId,
    int locationBasePlanId,
  ) =>
      (select(visualBibleNarrativeCards)
            ..where(
              (c) =>
                  c.bibleId.equals(bibleId) &
                  c.sectionId.equals(BibleSectionId.lighting) &
                  c.kind.equals(NarrativeCardKind.locationLight) &
                  c.locationBasePlanId.equals(locationBasePlanId),
            )
            ..limit(1))
          .getSingleOrNull();

  Future<int> insertNarrativeCard(VisualBibleNarrativeCardsCompanion row) =>
      into(visualBibleNarrativeCards).insert(row);

  Future<void> updateNarrativeCard(VisualBibleNarrativeCard row) =>
      update(visualBibleNarrativeCards).replace(row);

  Future<void> deleteNarrativeCard(int id) async {
    final images = await select(moodboardImages).get();
    for (final img in images) {
      final ids = MoodboardAssociation.decodeCardIds(img.assignedCardIds);
      if (!ids.contains(id)) continue;
      ids.remove(id);
      await (update(moodboardImages)..where((m) => m.id.equals(img.id))).write(
        MoodboardImagesCompanion(
          assignedCardIds: Value(ids.isEmpty ? null : jsonEncode(ids)),
        ),
      );
    }
    await (delete(
      visualBibleNarrativeCards,
    )..where((c) => c.id.equals(id))).go();
  }

  Stream<List<MoodboardImage>> watchMoodboardImagesForCard(
    int projectId,
    int cardId,
  ) {
    return watchMoodboardImages(projectId).map((rows) {
      return rows
          .where(
            (row) => MoodboardAssociation.decodeCardIds(
              row.assignedCardIds,
            ).contains(cardId),
          )
          .toList();
    });
  }

  Future<void> assignMoodboardImageToCard({
    required int imageId,
    required int cardId,
    String? sectionId,
  }) async {
    final row = await (select(
      moodboardImages,
    )..where((m) => m.id.equals(imageId))).getSingleOrNull();
    if (row == null) return;
    final cardIds = MoodboardAssociation.decodeCardIds(row.assignedCardIds);
    if (!cardIds.contains(cardId)) cardIds.add(cardId);
    final sections = MoodboardAssociation.decodeSections(row.assignedSections);
    if (sectionId != null && !sections.contains(sectionId)) {
      sections.add(sectionId);
    }
    await (update(moodboardImages)..where((m) => m.id.equals(imageId))).write(
      MoodboardImagesCompanion(
        assignedCardIds: Value(jsonEncode(cardIds)),
        assignedSections: Value(
          sections.isEmpty ? row.assignedSections : jsonEncode(sections),
        ),
      ),
    );
  }

  Future<void> unassignMoodboardImageFromCard({
    required int imageId,
    required int cardId,
  }) async {
    final row = await (select(
      moodboardImages,
    )..where((m) => m.id.equals(imageId))).getSingleOrNull();
    if (row == null) return;
    final cardIds = MoodboardAssociation.decodeCardIds(row.assignedCardIds);
    cardIds.remove(cardId);
    await (update(moodboardImages)..where((m) => m.id.equals(imageId))).write(
      MoodboardImagesCompanion(
        assignedCardIds: Value(cardIds.isEmpty ? null : jsonEncode(cardIds)),
      ),
    );
  }

  Stream<List<VisualBibleLocationRef>> watchLocationRefsForBible(int bibleId) =>
      (select(visualBibleLocationRefs)
            ..where((r) => r.bibleId.equals(bibleId))
            ..orderBy([(r) => OrderingTerm.asc(r.locationName)]))
          .watch();

  Future<VisualBibleLocationRef?> getLocationRef(
    int bibleId,
    String locationName,
  ) =>
      (select(visualBibleLocationRefs)..where(
            (r) =>
                r.bibleId.equals(bibleId) & r.locationName.equals(locationName),
          ))
          .getSingleOrNull();

  Future<void> upsertLocationRef(VisualBibleLocationRefsCompanion row) async {
    final existing = await getLocationRef(
      row.bibleId.value,
      row.locationName.value,
    );
    if (existing == null) {
      await into(visualBibleLocationRefs).insert(row);
    } else {
      await (update(visualBibleLocationRefs)
            ..where((r) => r.id.equals(existing.id)))
          .write(row.copyWith(id: Value(existing.id)));
    }
  }

  Stream<List<MoodboardImage>> watchMoodboardImages(
    int projectId, {
    String? category,
  }) {
    final query = select(moodboardImages)
      ..where((m) {
        final base = m.projectId.equals(projectId);
        if (category != null) {
          return base & m.category.equals(category);
        }
        return base;
      })
      ..orderBy([(m) => OrderingTerm.asc(m.sortOrder)]);
    return query.watch();
  }

  /// Imágenes del moodboard visibles en una sección (asignación explícita o categoría).
  Stream<List<MoodboardImage>> watchMoodboardImagesForSection(
    int projectId,
    String sectionId,
  ) {
    return watchMoodboardImages(projectId).map((rows) {
      return rows
          .where(
            (row) => MoodboardAssociation.visibleInSection(
              category: row.category,
              assignedSections: MoodboardAssociation.decodeSections(
                row.assignedSections,
              ),
              sectionId: sectionId,
            ),
          )
          .toList();
    });
  }

  /// Imágenes del moodboard vinculadas a un set/localización.
  Stream<List<MoodboardImage>> watchMoodboardImagesForLocation(
    int projectId,
    String locationName, {
    int? locationBasePlanId,
  }) {
    return watchMoodboardImages(projectId).map((rows) {
      return rows
          .where(
            (row) => MoodboardAssociation.visibleInLocation(
              linkedLocationName: row.linkedLocationName,
              linkedLocationBasePlanId: row.linkedLocationBasePlanId,
              locationName: locationName,
              locationBasePlanId: locationBasePlanId,
            ),
          )
          .toList();
    });
  }

  Stream<List<MoodboardGroup>> watchMoodboardGroups(
    int projectId, {
    String? category,
  }) {
    final query = select(moodboardGroups)
      ..where((g) {
        final base = g.projectId.equals(projectId);
        if (category != null) {
          return base & g.category.equals(category);
        }
        return base;
      })
      ..orderBy([(g) => OrderingTerm.asc(g.sortOrder)]);
    return query.watch();
  }

  Future<int> insertMoodboardGroup(MoodboardGroupsCompanion row) async {
    if (!row.sortOrder.present) {
      final max = await _maxMoodboardGroupSortOrder(
        row.projectId.value,
        row.category.value,
      );
      return into(
        moodboardGroups,
      ).insert(row.copyWith(sortOrder: Value(max + 1)));
    }
    return into(moodboardGroups).insert(row);
  }

  Future<int> _maxMoodboardGroupSortOrder(
    int projectId,
    String category,
  ) async {
    final rows =
        await (select(moodboardGroups)..where(
              (g) =>
                  g.projectId.equals(projectId) & g.category.equals(category),
            ))
            .get();
    if (rows.isEmpty) return 0;
    return rows.map((r) => r.sortOrder).reduce((a, b) => a > b ? a : b);
  }

  Future<void> updateMoodboardGroup(MoodboardGroup row) =>
      update(moodboardGroups).replace(row);

  Future<void> deleteMoodboardGroup(int id) async {
    await (update(moodboardImages)..where((m) => m.groupId.equals(id))).write(
      const MoodboardImagesCompanion(groupId: Value(null)),
    );
    await (delete(moodboardGroups)..where((g) => g.id.equals(id))).go();
  }

  Stream<List<BibleSectionGroup>> watchBibleSectionGroups(int bibleId) =>
      (select(bibleSectionGroups)
            ..where((g) => g.bibleId.equals(bibleId))
            ..orderBy([(g) => OrderingTerm.asc(g.sortOrder)]))
          .watch();

  Stream<List<BibleSectionDefinition>> watchBibleSectionDefinitions(
    int bibleId,
  ) =>
      (select(bibleSectionDefinitions)
            ..where((d) => d.bibleId.equals(bibleId))
            ..orderBy([(d) => OrderingTerm.asc(d.sortOrder)]))
          .watch();

  Future<void> ensureBibleSectionLayout(int bibleId) async {
    final existing = await (select(
      bibleSectionGroups,
    )..where((g) => g.bibleId.equals(bibleId))).get();
    if (existing.isNotEmpty) return;
    await _seedBibleSectionLayout(bibleId);
    await _markBibleStructureInitialized(bibleId);
  }

  /// Añade una pantalla built-in sin aplicar la estructura IRIS completa.
  Future<void> addBuiltinBibleSection({
    required int bibleId,
    required String sectionId,
  }) async {
    String? groupId;
    for (final entry in bible_layout.BibleLayoutGroup.sectionsByGroup.entries) {
      if (entry.value.contains(sectionId)) {
        groupId = entry.key;
        break;
      }
    }
    final targetGroupId = groupId;
    if (targetGroupId == null) {
      throw ArgumentError.value(sectionId, 'sectionId', 'Pantalla desconocida');
    }

    await transaction(() async {
      final groups = await (select(
        bibleSectionGroups,
      )..where((g) => g.bibleId.equals(bibleId))).get();
      final existingGroup = groups
          .where((g) => g.id == targetGroupId)
          .firstOrNull;
      if (existingGroup == null) {
        await into(bibleSectionGroups).insert(
          BibleSectionGroupsCompanion.insert(
            id: targetGroupId,
            bibleId: bibleId,
            label: bible_layout.BibleLayoutGroup.label(targetGroupId),
            sortOrder: Value(
              bible_layout.BibleLayoutGroup.orderedGroups.indexOf(
                targetGroupId,
              ),
            ),
            isBuiltIn: const Value(true),
          ),
        );
      }

      final existing =
          await (select(bibleSectionDefinitions)..where(
                (d) => d.bibleId.equals(bibleId) & d.id.equals(sectionId),
              ))
              .getSingleOrNull();
      if (existing == null) {
        final siblings =
            await (select(bibleSectionDefinitions)..where(
                  (d) =>
                      d.bibleId.equals(bibleId) &
                      d.groupId.equals(targetGroupId),
                ))
                .get();
        await into(bibleSectionDefinitions).insert(
          BibleSectionDefinitionsCompanion.insert(
            id: sectionId,
            bibleId: bibleId,
            groupId: targetGroupId,
            label: BibleSectionId.label(sectionId),
            iconKey: Value(_sectionIconKey(sectionId)),
            sortOrder: Value(siblings.length),
            isBuiltIn: const Value(true),
            template: Value(_sectionTemplate(sectionId)),
            contentJson: Value(
              BibleSectionFieldsConfig.encode(
                BibleSectionFieldsConfig.defaultsFor(sectionId),
              ),
            ),
          ),
        );
      } else if (existing.isHidden) {
        await upsertBibleSectionDefinition(existing.copyWith(isHidden: false));
      }
      await _markBibleStructureInitialized(bibleId);
    });
  }

  Future<void> _seedBibleSectionLayout(int bibleId) async {
    var groupOrder = 0;
    for (final groupId in bible_layout.BibleLayoutGroup.orderedGroups) {
      await into(bibleSectionGroups).insert(
        BibleSectionGroupsCompanion.insert(
          id: groupId,
          bibleId: bibleId,
          label: bible_layout.BibleLayoutGroup.label(groupId),
          sortOrder: Value(groupOrder++),
          isBuiltIn: const Value(true),
        ),
      );
      final sectionIds =
          bible_layout.BibleLayoutGroup.sectionsByGroup[groupId] ?? [];
      for (var i = 0; i < sectionIds.length; i++) {
        final sectionId = sectionIds[i];
        await into(bibleSectionDefinitions).insert(
          BibleSectionDefinitionsCompanion.insert(
            id: sectionId,
            bibleId: bibleId,
            groupId: groupId,
            label: BibleSectionId.label(sectionId),
            iconKey: Value(_sectionIconKey(sectionId)),
            sortOrder: Value(i),
            isBuiltIn: const Value(true),
            template: Value(_sectionTemplate(sectionId)),
            contentJson: Value(
              BibleSectionFieldsConfig.encode(
                BibleSectionFieldsConfig.defaultsFor(sectionId),
              ),
            ),
          ),
        );
      }
    }
  }

  static String _sectionIconKey(String sectionId) => switch (sectionId) {
    BibleSectionId.direction => 'theater',
    BibleSectionId.concept => 'auto_stories',
    BibleSectionId.camera => 'videocam',
    BibleSectionId.optics => 'camera',
    BibleSectionId.exposure => 'exposure',
    BibleSectionId.lighting => 'wb_sunny',
    BibleSectionId.colorImage => 'palette',
    BibleSectionId.format => 'aspect_ratio',
    BibleSectionId.texture => 'grain',
    BibleSectionId.location => 'location_on',
    BibleSectionId.cameraTests => 'science',
    BibleSectionId.workflow => 'account_tree',
    BibleSectionId.moodboard => 'photo_library',
    _ => 'article',
  };

  static String _sectionTemplate(String sectionId) => switch (sectionId) {
    BibleSectionId.location => 'locations',
    BibleSectionId.cameraTests => 'tests',
    BibleSectionId.moodboard => 'moodboard',
    BibleSectionId.workflow => 'standard',
    BibleSectionId.colorImage => 'blocks_color',
    BibleSectionId.exposure => 'blocks_exposure',
    BibleSectionId.lighting => 'blocks_lighting',
    _ => 'standard',
  };

  Future<void> upsertBibleSectionGroup(BibleSectionGroup row) =>
      into(bibleSectionGroups).insertOnConflictUpdate(row);

  /// Guarda una pantalla de la biblia. Si lo guardado no se puede leer (JSON
  /// dañado, o un bloque interno como `formatData`), se guarda una copia
  /// aparte antes de escribir encima: quien lo leyó vio un contenido vacío.
  Future<void> upsertBibleSectionDefinition(BibleSectionDefinition row) async {
    final current =
        await (select(bibleSectionDefinitions)..where(
              (d) => d.bibleId.equals(row.bibleId) & d.id.equals(row.id),
            ))
            .getSingleOrNull();
    final old = current?.contentJson;
    if (old != null && old != row.contentJson) {
      final damaged = unreadableContentParts(old);
      final oldValues = BibleSectionFieldsConfig.parseValues(old);
      final newValues = BibleSectionFieldsConfig.parseValues(row.contentJson);
      // Solo si lo ilegible va a cambiar: un bloque dañado que se conserva tal
      // cual no necesita otra copia en cada guardado.
      if (damaged.contains('contentJson') ||
          damaged.any((key) => newValues[key] != oldValues[key])) {
        await ErrorLog.preserveDamaged('biblia-${row.bibleId}-${row.id}', old);
      }
    }
    await into(bibleSectionDefinitions).insertOnConflictUpdate(row);
  }

  Future<String> insertCustomBibleSection({
    required int bibleId,
    required String groupId,
    required String label,
    String template = 'freeform',
    String? contentJson,
  }) async {
    final id = 'custom_${DateTime.now().millisecondsSinceEpoch}';
    final defs =
        await (select(bibleSectionDefinitions)..where(
              (d) => d.bibleId.equals(bibleId) & d.groupId.equals(groupId),
            ))
            .get();
    final maxOrder = defs.isEmpty
        ? 0
        : defs.map((d) => d.sortOrder).reduce((a, b) => a > b ? a : b);
    await into(bibleSectionDefinitions).insert(
      BibleSectionDefinitionsCompanion.insert(
        id: id,
        bibleId: bibleId,
        groupId: groupId,
        label: label,
        sortOrder: Value(maxOrder + 1),
        isBuiltIn: const Value(false),
        template: Value(template),
        contentJson: Value(
          contentJson ??
              BibleSectionFieldsConfig.customScreenStarterJson(label),
        ),
      ),
    );
    await _markBibleStructureInitialized(bibleId);
    return id;
  }

  Future<void> _seedBibleSectionDefinitionsForExistingBibles() async {
    final bibles = await select(visualBibles).get();
    for (final bible in bibles) {
      await ensureBibleSectionLayout(bible.id);
    }
  }

  Future<void> _seedBibleSectionFieldsJson() async {
    final defs = await select(bibleSectionDefinitions).get();
    for (final def in defs) {
      if (def.contentJson != null && def.contentJson!.isNotEmpty) continue;
      if (!def.isBuiltIn) continue;
      await upsertBibleSectionDefinition(
        def.copyWith(
          contentJson: Value(
            BibleSectionFieldsConfig.encode(
              BibleSectionFieldsConfig.defaultsFor(def.id),
            ),
          ),
        ),
      );
    }
  }

  /// Guarda el valor de un punto sin tocar el resto de `values`.
  Future<void> saveBibleSectionFieldValue(
    int bibleId,
    String sectionId,
    String fieldKey,
    String? value,
  ) async {
    final def =
        await (select(
              bibleSectionDefinitions,
            )..where((d) => d.bibleId.equals(bibleId) & d.id.equals(sectionId)))
            .getSingleOrNull();
    if (def == null) return;
    final fields = BibleSectionFieldsConfig.parse(def.contentJson, sectionId);
    final values = BibleSectionFieldsConfig.parseValues(def.contentJson);
    if (value == null || value.trim().isEmpty) {
      values.remove(fieldKey);
    } else {
      values[fieldKey] = value;
    }
    await upsertBibleSectionDefinition(
      def.copyWith(
        contentJson: Value(
          BibleSectionFieldsConfig.encode(fields, values: values),
        ),
      ),
    );
  }

  /// Reinicia una pantalla: vuelven sus puntos de fábrica y se borra todo lo
  /// escrito en ella, también los puntos que añadió el usuario. Solo se
  /// conservan los valores de [keepValueKeys] (p. ej. su cabecera).
  Future<void> resetBibleSectionContent(
    int bibleId,
    String sectionId, {
    Set<String> keepValueKeys = const {},
  }) async {
    final def =
        await (select(
              bibleSectionDefinitions,
            )..where((d) => d.bibleId.equals(bibleId) & d.id.equals(sectionId)))
            .getSingleOrNull();
    if (def == null) return;
    final kept = BibleSectionFieldsConfig.parseValues(def.contentJson)
      ..removeWhere((key, _) => !keepValueKeys.contains(key));
    final fields = def.template == 'freeform'
        ? BibleSectionFieldsConfig.parse(
            BibleSectionFieldsConfig.customScreenStarterJson(def.label),
            sectionId,
          )
        : BibleSectionFieldsConfig.defaultsFor(sectionId);
    await upsertBibleSectionDefinition(
      def.copyWith(
        contentJson: Value(
          BibleSectionFieldsConfig.encode(fields, values: kept),
        ),
      ),
    );
  }

  /// Guarda la lista de puntos de una pantalla. Los valores de
  /// [dropValueKeys] se borran: son puntos que el usuario ha eliminado.
  Future<void> saveBibleSectionFields(
    int bibleId,
    String sectionId,
    List<BibleSectionField> fields, {
    Set<String> dropValueKeys = const {},
  }) async {
    final def =
        await (select(
              bibleSectionDefinitions,
            )..where((d) => d.bibleId.equals(bibleId) & d.id.equals(sectionId)))
            .getSingleOrNull();
    if (def == null) return;
    final values = BibleSectionFieldsConfig.parseValues(def.contentJson)
      ..removeWhere(
        (key, _) =>
            dropValueKeys.contains(key) ||
            dropValueKeys.any(
              (dropped) =>
                  key == '${dropped}__images' || key == '${dropped}__extra',
            ),
      );
    await upsertBibleSectionDefinition(
      def.copyWith(
        contentJson: Value(
          BibleSectionFieldsConfig.encode(fields, values: values),
        ),
      ),
    );
  }

  Future<void> reorderBibleSectionsInGroup(
    int bibleId,
    String groupId,
    List<String> orderedSectionIds,
  ) async {
    for (var i = 0; i < orderedSectionIds.length; i++) {
      final sectionId = orderedSectionIds[i];
      final def =
          await (select(bibleSectionDefinitions)..where(
                (d) =>
                    d.bibleId.equals(bibleId) &
                    d.groupId.equals(groupId) &
                    d.id.equals(sectionId),
              ))
              .getSingleOrNull();
      if (def == null) continue;
      await upsertBibleSectionDefinition(def.copyWith(sortOrder: i));
    }
  }

  Future<void> _migrateEvidenceToMoodboard() async {
    final evidenceRows = await select(bibleSectionEvidence).get();
    for (final ev in evidenceRows) {
      final bible = await (select(
        visualBibles,
      )..where((v) => v.id.equals(ev.bibleId))).getSingleOrNull();
      if (bible == null) continue;
      final sectionsJson = jsonEncode([ev.sectionId]);
      final existing =
          await (select(moodboardImages)..where(
                (m) =>
                    m.projectId.equals(bible.projectId) &
                    m.imagePath.equals(ev.imagePath),
              ))
              .getSingleOrNull();
      if (existing != null) {
        final merged = MoodboardAssociation.decodeSections(
          existing.assignedSections,
        );
        if (!merged.contains(ev.sectionId)) {
          merged.add(ev.sectionId);
        }
        await (update(
          moodboardImages,
        )..where((m) => m.id.equals(existing.id))).write(
          MoodboardImagesCompanion(
            assignedSections: Value(jsonEncode(merged)),
            caption: ev.caption != null && ev.caption!.isNotEmpty
                ? Value(ev.caption)
                : const Value.absent(),
          ),
        );
        continue;
      }
      await insertMoodboardImage(
        MoodboardImagesCompanion.insert(
          projectId: bible.projectId,
          bibleId: Value(bible.id),
          imagePath: ev.imagePath,
          source: const Value('evidence_migration'),
          caption: Value(ev.caption),
          assignedSections: Value(sectionsJson),
        ),
      );
    }
  }

  Future<void> _backfillLocationForeignKeys() async {
    final plans = await select(locationBasePlans).get();
    final planByName = {for (final p in plans) p.locationName: p};
    final refs = await select(visualBibleLocationRefs).get();
    for (final ref in refs) {
      final plan = planByName[ref.locationName];
      if (plan == null) continue;
      await (update(
        visualBibleLocationRefs,
      )..where((r) => r.id.equals(ref.id))).write(
        VisualBibleLocationRefsCompanion(
          locationBasePlanId: Value(plan.id),
          locationSiteId: Value(plan.siteId),
        ),
      );
    }
    final moodRows = await select(moodboardImages).get();
    for (final row in moodRows) {
      if (row.linkedLocationName == null) continue;
      final plan = planByName[row.linkedLocationName!];
      if (plan == null) continue;
      await (update(moodboardImages)..where((m) => m.id.equals(row.id))).write(
        MoodboardImagesCompanion(linkedLocationBasePlanId: Value(plan.id)),
      );
    }
  }

  Future<int> insertMoodboardImage(MoodboardImagesCompanion row) async {
    if (!row.sortOrder.present) {
      final maxOrder = await _maxMoodboardSortOrder(row.projectId.value);
      return into(
        moodboardImages,
      ).insert(row.copyWith(sortOrder: Value(maxOrder + 1)));
    }
    return into(moodboardImages).insert(row);
  }

  Future<int> _maxMoodboardSortOrder(int projectId) async {
    final rows = await (select(
      moodboardImages,
    )..where((m) => m.projectId.equals(projectId))).get();
    if (rows.isEmpty) return 0;
    return rows.map((r) => r.sortOrder).reduce((a, b) => a > b ? a : b);
  }

  Future<void> updateMoodboardImage(MoodboardImage row) =>
      update(moodboardImages).replace(row);

  Future<void> saveMoodboardImageMeta(
    int imageId,
    Map<String, dynamic>? metaJson,
  ) async {
    await (update(moodboardImages)..where((m) => m.id.equals(imageId))).write(
      MoodboardImagesCompanion(
        metaJson: metaJson == null
            ? const Value(null)
            : Value(jsonEncode(metaJson)),
      ),
    );
  }

  Future<Map<String, dynamic>?> getMoodboardImageMeta(int imageId) async {
    final row = await (select(
      moodboardImages,
    )..where((m) => m.id.equals(imageId))).getSingleOrNull();
    final raw = row?.metaJson;
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> deleteMoodboardImage(int id) =>
      (delete(moodboardImages)..where((m) => m.id.equals(id))).go();

  static const opticsLabMaxSamples = 10;

  Stream<List<OpticsLabSample>> watchOpticsLabSamples(int projectId) {
    return (select(opticsLabSamples)
          ..where((s) => s.projectId.equals(projectId))
          ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
        .watch();
  }

  Future<int> countOpticsLabSamples(int projectId) async {
    final rows = await (select(
      opticsLabSamples,
    )..where((s) => s.projectId.equals(projectId))).get();
    return rows.length;
  }

  Future<int> insertOpticsLabSample(OpticsLabSamplesCompanion row) async {
    if (!row.sortOrder.present) {
      final maxOrder = await _maxOpticsLabSampleSortOrder(row.projectId.value);
      return into(
        opticsLabSamples,
      ).insert(row.copyWith(sortOrder: Value(maxOrder + 1)));
    }
    return into(opticsLabSamples).insert(row);
  }

  Future<int> _maxOpticsLabSampleSortOrder(int projectId) async {
    final rows = await (select(
      opticsLabSamples,
    )..where((s) => s.projectId.equals(projectId))).get();
    if (rows.isEmpty) return 0;
    return rows.map((r) => r.sortOrder).reduce((a, b) => a > b ? a : b);
  }

  Future<void> deleteOpticsLabSample(int id) async {
    await (delete(opticsLabSamples)..where((s) => s.id.equals(id))).go();
  }

  Future<OpticsLabSample?> getOpticsLabSampleById(int id) {
    return (select(
      opticsLabSamples,
    )..where((s) => s.id.equals(id))).getSingleOrNull();
  }

  Future<void> reorderMoodboardImage(int id, int newSortOrder) async {
    final row = await (select(
      moodboardImages,
    )..where((m) => m.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    await update(
      moodboardImages,
    ).replace(row.copyWith(sortOrder: newSortOrder));
  }

  // ── Exposure blocks ───────────────────────────────────────────────────────

  Stream<List<ExposureBlock>> watchExposureBlocksForBible(int bibleId) =>
      (select(exposureBlocks)
            ..where((b) => b.bibleId.equals(bibleId))
            ..orderBy([(b) => OrderingTerm.asc(b.sortOrder)]))
          .watch();

  Future<int> insertExposureBlock(ExposureBlocksCompanion row) =>
      into(exposureBlocks).insert(row);

  Future<void> updateExposureBlock(ExposureBlock row) =>
      update(exposureBlocks).replace(row);

  Future<void> deleteExposureBlock(int id) =>
      (delete(exposureBlocks)..where((b) => b.id.equals(id))).go();

  // ── Lighting setups ───────────────────────────────────────────────────────

  Stream<List<LightingSetup>> watchLightingSetupsForBible(int bibleId) =>
      (select(lightingSetups)
            ..where((s) => s.bibleId.equals(bibleId))
            ..orderBy([(s) => OrderingTerm.asc(s.sortOrder)]))
          .watch();

  Future<int> insertLightingSetup(LightingSetupsCompanion row) =>
      into(lightingSetups).insert(row);

  Future<void> updateLightingSetup(LightingSetup row) =>
      update(lightingSetups).replace(row);

  Future<void> deleteLightingSetup(int id) =>
      (delete(lightingSetups)..where((s) => s.id.equals(id))).go();

  // ── Camera tests ──────────────────────────────────────────────────────────

  Stream<List<CameraTest>> watchCameraTestsForBible(int bibleId) =>
      (select(cameraTests)
            ..where((t) => t.bibleId.equals(bibleId))
            ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
          .watch();

  Future<int> insertCameraTest(CameraTestsCompanion row) =>
      into(cameraTests).insert(row);

  Future<void> updateCameraTest(CameraTest row) =>
      update(cameraTests).replace(row);

  Future<void> deleteCameraTest(int id) =>
      (delete(cameraTests)..where((t) => t.id.equals(id))).go();

  // ── Bible versions ────────────────────────────────────────────────────────

  Stream<List<VisualBibleVersion>> watchBibleVersions(int bibleId) =>
      (select(visualBibleVersions)
            ..where((v) => v.bibleId.equals(bibleId))
            ..orderBy([(v) => OrderingTerm.desc(v.createdAt)]))
          .watch();

  Future<int> insertBibleVersion(VisualBibleVersionsCompanion row) =>
      into(visualBibleVersions).insert(row);

  // ── Bible comments ────────────────────────────────────────────────────────

  Stream<List<BibleComment>> watchBibleComments(
    int bibleId, {
    String? targetType,
    int? targetId,
  }) {
    final query = select(bibleComments)
      ..where((c) {
        var expr = c.bibleId.equals(bibleId);
        if (targetType != null) {
          expr = expr & c.targetType.equals(targetType);
        }
        if (targetId != null) {
          expr = expr & c.targetId.equals(targetId);
        }
        return expr;
      })
      ..orderBy([(c) => OrderingTerm.desc(c.createdAt)]);
    return query.watch();
  }

  Future<int> insertBibleComment(BibleCommentsCompanion row) =>
      into(bibleComments).insert(row);

  Future<void> deleteBibleComment(int id) =>
      (delete(bibleComments)..where((c) => c.id.equals(id))).go();

  Future<void> _migrateLookBiblesToVisualBibles() async {
    final legacy = await select(lookBibles).get();
    for (final lb in legacy) {
      final existing = await getVisualBibleForProject(lb.projectId);
      if (existing != null) continue;

      final bibleId = await into(visualBibles).insert(
        VisualBiblesCompanion.insert(
          projectId: lb.projectId,
          visualConcept: Value(lb.visualConcept),
          narrativeReferences: Value(lb.filmReferences),
          lightingPhilosophy: Value(lb.lightingPhilosophy),
          contrastStyle: Value(lb.contrastStyle),
          creativeLutName: Value(lb.lutName),
          updatedAt: Value(lb.updatedAt),
        ),
      );

      if (lb.colorPalette != null && lb.colorPalette!.trim().isNotEmpty) {
        await insertColorBlock(
          VisualBibleColorBlocksCompanion.insert(
            bibleId: bibleId,
            blockName: 'Paleta global',
            dominantColors: lb.colorPalette!,
          ),
        );
      }

      final acts = [
        ('Acto I', lb.actOneNotes),
        ('Acto II', lb.actTwoNotes),
        ('Acto III', lb.actThreeNotes),
      ];
      var order = 0;
      for (final (name, notes) in acts) {
        if (notes == null || notes.trim().isEmpty) continue;
        await insertColorBlock(
          VisualBibleColorBlocksCompanion.insert(
            bibleId: bibleId,
            blockName: name,
            emotionalIntent: Value(notes),
            dominantColors: '[]',
            sortOrder: Value(order++),
          ),
        );
      }

      if (lb.moodboardImages != null && lb.moodboardImages!.trim().isNotEmpty) {
        try {
          final paths = (jsonDecode(lb.moodboardImages!) as List<dynamic>)
              .map((e) => e.toString())
              .toList();
          var mbOrder = 0;
          for (final path in paths) {
            if (!_isExistingImage(path)) continue;
            await insertMoodboardImage(
              MoodboardImagesCompanion.insert(
                projectId: lb.projectId,
                bibleId: Value(bibleId),
                imagePath: path,
                sortOrder: Value(mbOrder++),
              ),
            );
          }
        } catch (e, st) {
          ErrorLog.record(
            e,
            st,
            context: 'Pasar el moodboard antiguo de la biblia',
          );
        }
      }
    }
  }

  // ── PDFs anotados (GoodNotes) ────────────────────────────────────────────

  Stream<List<ProjectAnnotatedPdf>> watchAnnotatedPdfsForProject(
    int projectId, {
    String? moduleType,
  }) {
    final query = select(projectAnnotatedPdfs)
      ..where((p) {
        if (moduleType != null) {
          return p.projectId.equals(projectId) &
              p.moduleType.equals(moduleType);
        }
        return p.projectId.equals(projectId);
      })
      ..orderBy([(p) => OrderingTerm.desc(p.importedAt)]);
    return query.watch();
  }

  Future<int> insertAnnotatedPdf(ProjectAnnotatedPdfsCompanion row) =>
      into(projectAnnotatedPdfs).insert(row);

  Future<int> deleteAnnotatedPdf(int id) =>
      (delete(projectAnnotatedPdfs)..where((p) => p.id.equals(id))).go();

  // ── Capas vectoriales de anotación ───────────────────────────────────────

  Future<ProjectAnnotationDocument?> getProjectAnnotationDocument({
    required int projectId,
    required String targetType,
    required String targetId,
  }) =>
      (select(projectAnnotationDocuments)..where(
            (a) =>
                a.projectId.equals(projectId) &
                a.targetType.equals(targetType) &
                a.targetId.equals(targetId),
          ))
          .getSingleOrNull();

  /// Los dibujos a mano de las plantas del proyecto (uno por planta).
  Stream<List<ProjectAnnotationDocument>> watchPlanAnnotationDocuments(
    int projectId,
  ) =>
      (select(projectAnnotationDocuments)..where(
            (a) =>
                a.projectId.equals(projectId) &
                a.targetType.like('camera_plan_%'),
          ))
          .watch();

  Stream<ProjectAnnotationDocument?> watchProjectAnnotationDocument({
    required int projectId,
    required String targetType,
    required String targetId,
  }) =>
      (select(projectAnnotationDocuments)..where(
            (a) =>
                a.projectId.equals(projectId) &
                a.targetType.equals(targetType) &
                a.targetId.equals(targetId),
          ))
          .watchSingleOrNull();

  Future<void> saveProjectAnnotationDocument({
    required int projectId,
    required String targetType,
    required String targetId,
    required String documentJson,
    required int documentSchemaVersion,
  }) async {
    final existing = await getProjectAnnotationDocument(
      projectId: projectId,
      targetType: targetType,
      targetId: targetId,
    );
    if (existing == null) {
      await into(projectAnnotationDocuments).insert(
        ProjectAnnotationDocumentsCompanion.insert(
          projectId: projectId,
          targetType: targetType,
          targetId: targetId,
          documentJson: documentJson,
          documentSchemaVersion: Value(documentSchemaVersion),
        ),
      );
    } else {
      await update(projectAnnotationDocuments).replace(
        existing.copyWith(
          documentJson: documentJson,
          documentSchemaVersion: documentSchemaVersion,
          updatedAt: DateTime.now(),
        ),
      );
    }
    // Sin esto la sincronización no ve el cambio y puede pisar lo local.
    await touchProjectContent(projectId);
  }

  Future<int> deleteProjectAnnotationDocument({
    required int projectId,
    required String targetType,
    required String targetId,
  }) =>
      (delete(projectAnnotationDocuments)..where(
            (a) =>
                a.projectId.equals(projectId) &
                a.targetType.equals(targetType) &
                a.targetId.equals(targetId),
          ))
          .go();
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final defaults = await AppStorageConfig.defaultPaths();
    final file = File(
      AppStorageConfig.isConfigured
          ? AppStorageConfig.current!.databaseFile
          : defaults.databaseFile,
    );
    // R6: WAL solo en la carpeta propia de la app (ver DatabaseJournal).
    final wal = DatabaseJournal.useWal(
      databasePath: file.path,
      defaultDatabasePath: defaults.databaseFile,
    );
    await Directory(p.dirname(file.path)).create(recursive: true);
    final path = file.path;
    final oldRoot = IosContainerPaths.previousRoot;
    final newRoot = IosContainerPaths.currentRoot;
    final markerPath = IosContainerPaths.markerPath;
    final restored = LocalDatabaseBackup.applyPendingRestore(path);
    return NativeDatabase.createInBackground(
      file,
      setup: (raw) {
        // Si otro proceso la tiene ocupada (la versión anterior aún cerrándose
        // tras una actualización), se espera en vez de fallar al momento: el
        // 2026-11-19 dos actualizaciones seguidas dejaron la migración a 64 a
        // medias por eso.
        raw.execute('PRAGMA busy_timeout = 10000');
        DatabaseJournal.apply(
          wal: wal,
          firstValue: (sql) => raw.select(sql).first.values.first,
          execute: raw.execute,
        );
        if (restored) LocalDatabaseBackup.forgetSyncBases(raw.execute);
        final version =
            raw.select('PRAGMA user_version').first.values.first as int;
        backupBeforeSchemaUpgrade(path, version);
        // iOS ha movido el contenedor: las rutas guardadas apuntan al viejo.
        if (oldRoot != null && newRoot != null && markerPath != null) {
          IosContainerPaths.rewriteDatabase(
            select: (sql) => raw.select(sql).toList(),
            execute: raw.execute,
            oldRoot: oldRoot,
            newRoot: newRoot,
          );
          IosContainerPaths.writeMarker(markerPath, newRoot);
        }
      },
    );
  });
}

/// Número visible de la escena, con su letra si la tiene: «13», «13A».
extension SceneLabel on Scene {
  String get label => '$number${numberSuffix ?? ''}';
}

/// Versión del esquema de la base. Subirla aquí al añadir una migración.
/// Tabla y columnas de cada índice. La última columna de los que llevan
/// `sort_order` evita además ordenar el resultado.
const kQueryIndexes = [
  ('scenes', 'project_id, sort_order'),
  ('shots', 'project_id, sort_order'),
  ('shots', 'scene_id, sort_order'),
  ('camera_plan_elements', 'shot_id, sort_order'),
  ('camera_path_points', 'element_id'),
  ('shot_references', 'shot_id'),
  ('location_sites', 'project_id'),
  ('location_base_plans', 'project_id'),
  ('light_setups', 'project_id'),
  ('set_groups', 'project_id'),
  ('project_annotation_documents', 'project_id'),
];

const kSchemaVersion = 68;

/// Copias `antes-de-esquema-…` que se conservan.
const kSchemaBackupsKept = 3;

/// Guarda una copia de la base junto a ella antes de migrarla de
/// [storedVersion] a [targetVersion], por si la migración falla o hay que
/// volver a una versión anterior de la app. La copia lleva la versión y el
/// día (`antes-de-esquema-46-2026-10-15`): una copia vieja de la misma versión
/// no sirve, porque una app anterior abierta entretanto rebaja el número de
/// versión y la siguiente migración vuelve a pasar por aquí. Se conservan las
/// [kSchemaBackupsKept] más recientes. Devuelve la ruta de la copia, o nulo
/// si no hacía falta.
String? backupBeforeSchemaUpgrade(
  String databasePath,
  int storedVersion, {
  int targetVersion = kSchemaVersion,
  DateTime? now,
}) {
  // 0 = base recién creada: no hay nada que guardar.
  if (storedVersion == 0 || storedVersion >= targetVersion) return null;
  final source = File(databasePath);
  if (!source.existsSync()) return null;
  final day = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
  final copyPath = '$databasePath.antes-de-esquema-$targetVersion-$day';
  // Si una migración falló a medias hoy, la copia buena es la primera.
  if (File(copyPath).existsSync()) return copyPath;
  try {
    source.copySync(copyPath);
    // Lo escrito y aún no volcado al archivo principal vive en estos dos.
    for (final suffix in ['-wal', '-shm']) {
      final extra = File('$databasePath$suffix');
      if (extra.existsSync()) extra.copySync('$copyPath$suffix');
    }
    _pruneSchemaBackups(databasePath);
    return copyPath;
  } catch (e, st) {
    ErrorLog.record(e, st, context: 'Copia antes de actualizar la base');
    return null;
  }
}

/// Deja las [kSchemaBackupsKept] copias más recientes (con sus -wal y
/// -shm), por el día y la versión del nombre; las antiguas sin día, primero.
void _pruneSchemaBackups(String databasePath) {
  final prefix = '${p.basename(databasePath)}.antes-de-esquema-';
  final copies = <String, List<File>>{};
  for (final f in Directory(p.dirname(databasePath)).listSync()) {
    if (f is! File) continue;
    final name = p.basename(f.path);
    if (!name.startsWith(prefix)) continue;
    final key = name
        .substring(prefix.length)
        .replaceAll(RegExp(r'-(wal|shm)$'), '');
    copies.putIfAbsent(key, () => []).add(f);
  }
  String order(String key) {
    final m = RegExp(r'^(\d+)(?:-(\d{4}-\d{2}-\d{2}))?$').firstMatch(key);
    if (m == null) return '';
    return '${m.group(2) ?? '0000-00-00'} ${m.group(1)!.padLeft(6, '0')}';
  }

  final newestFirst = copies.keys.toList()
    ..sort((a, b) => order(b).compareTo(order(a)));
  for (final old in newestFirst.skip(kSchemaBackupsKept)) {
    for (final f in copies[old]!) {
      try {
        f.deleteSync();
      } catch (e, st) {
        ErrorLog.record(e, st, context: 'Borrar una copia antigua de la base');
      }
    }
  }
}

/// Partes de un `contentJson` de la biblia que no se pueden leer: el propio
/// JSON, o valores que parecen JSON (bloques como `formatData`) y no lo son.
List<String> unreadableContentParts(String contentJson) {
  if (contentJson.trim().isEmpty) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(contentJson);
  } catch (_) {
    return const ['contentJson'];
  }
  final values = decoded is Map ? decoded['values'] : null;
  if (values is! Map) return const [];
  return [
    for (final MapEntry(:key, :value) in values.entries)
      if (value is String && _looksLikeJson(value) && !_decodes(value)) '$key',
  ];
}

bool _looksLikeJson(String value) {
  final t = value.trimLeft();
  return t.startsWith('{') || t.startsWith('[');
}

bool _decodes(String value) {
  try {
    jsonDecode(value);
    return true;
  } catch (_) {
    return false;
  }
}
