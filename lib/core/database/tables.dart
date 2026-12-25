import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

/// Identidad permanente de una fila entre dispositivos (escenas, planos e
/// imágenes): no cambia al reordenar, renumerar ni renombrar.
String newEntityUid() => const Uuid().v4();

class ProjectGroups extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class Projects extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get groupId =>
      integer().nullable().references(ProjectGroups, #id)();
  TextColumn get name => text()();
  TextColumn get director => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get clientName => text().nullable()();
  TextColumn get status =>
      text().withDefault(const Constant('preproduction'))();
  // 'preproduction' | 'shooting' | 'post'
  IntColumn get iconCode => integer().withDefault(const Constant(0xe3f4))();
  // Codepoint del icono (Icons.movie_creation = 0xe3f4)
  TextColumn get coverImagePath => text().nullable()();
  TextColumn get shootingStartDate => text().nullable()();
  TextColumn get shootingEndDate => text().nullable()();
  TextColumn get googleEmail => text().nullable()();
  TextColumn get scriptFilePath => text().nullable()();
  // Ruta local del guion literario (copia en almacenamiento de la app)
  TextColumn get scriptFileName => text().nullable()();
  TextColumn get characterColorsJson => text().nullable()();
  // JSON mapa nombre → hex: {"GALA": "#E63946", "KARIM": "#2A9D8F"}
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// UUID en Supabase cuando sync cloud está activo.
  TextColumn get cloudId => text().nullable()();
  DateTimeColumn get syncUpdatedAt => dateTime().nullable()();

  /// Última modificación del contenido del proyecto (escenas, planos, etc.).
  DateTimeColumn get contentSyncUpdatedAt => dateTime().nullable()();

  /// Huellas del contenido en la última sincronización (aquí y en la nube).
  /// Van en la base y no en las preferencias para que, al restaurar una
  /// copia, sigan casando con el contenido restaurado.
  TextColumn get contentSyncBaseLocal => text().nullable()();
  TextColumn get contentSyncBaseCloud => text().nullable()();

  /// Opciones propias del catálogo del moodboard (JSON por clave).
  TextColumn get moodboardCatalogJson => text().nullable()();

  /// Qué datos enseña la tarjeta del proyecto (lista de nombres de
  /// `ProjectCardMetric`). Nula: los de siempre.
  TextColumn get cardMetricsJson => text().nullable()();

  /// Color de la tarjeta del proyecto (ARGB). Nulo: el de acento.
  IntColumn get cardColor => integer().nullable()();

  /// Copia de consulta del proyecto de un invitado (su id en la nube). Solo
  /// la tiene el administrador; no se sube ni se sincroniza nunca.
  TextColumn get mirrorCloudId => text().nullable()();

  /// Tamaño de la tarjeta: s, m, l o xl. Nulo: m.
  TextColumn get cardSize => text().nullable()();

  /// Tu papel en el proyecto (`dp`, `gaffer` o `first_ac`), para ordenar
  /// los proyectos en páginas (LZ.2). Solo de este aparato: no se sube.
  /// Nulo: dirección de fotografía.
  TextColumn get myRole => text().nullable()();

  /// Tu papel en `project_members` si te invitaron (`gaffer`,
  /// `electrician`…). Nulo: el proyecto es tuyo. Lo apunta cada
  /// sincronización; con un papel de solo consulta de eléctricos, el
  /// proyecto se abre en la vista de luz (LZ.3). Solo de este aparato.
  TextColumn get memberRole => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Cola de operaciones pendientes hacia la nube.
class CloudSyncQueue extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get entityType => text()();
  TextColumn get localEntityId => text()();
  TextColumn get operation => text()();
  TextColumn get payloadJson => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  BoolColumn get processed => boolean().withDefault(const Constant(false))();
}

class Scenes extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get number => integer()();
  // Letra tras el número, para escenas partidas: 13A, 13B (schemaVersion 53).
  TextColumn get numberSuffix => text().nullable()();
  TextColumn get name => text()();
  // Nombre visible editable: ej. "La huida de Gala"
  TextColumn get locationCanonical => text()();
  // Localización canónica generada: "EXT. CALLE PUEBLO - NOCHE"
  // Formato: "{INT|EXT}. {NOMBRE} - {DÍA|NOCHE|AMANECER|ATARDECER}"
  TextColumn get locationPureName => text()();
  // Nombre del set de rodaje dentro de la localización (ej. "RÍO")
  IntColumn get locationSiteId =>
      integer().nullable().references(LocationSites, #id)();
  // Localización contenedora (ej. "BOSQUE")
  IntColumn get locationId =>
      integer().nullable().references(LocationBasePlans, #id)();
  // Set de rodaje vinculado (galería, planos, color)
  TextColumn get intExt => text().withDefault(const Constant('EXT'))();
  TextColumn get dayNight => text().withDefault(const Constant('DÍA'))();
  TextColumn get locationColor => text().nullable()();
  // Hex del color de la localización, ej. "#FF6B6B"
  TextColumn get charactersJson => text().nullable()();
  // JSON array de personajes: ["GALA", "KARIM"]
  TextColumn get description => text().nullable()();
  TextColumn get actionText => text().nullable()();
  IntColumn get sourceStartIndex => integer().nullable()();
  // Índice en el texto extraído del guion (slugline clickeable)
  IntColumn get durationMinutes => integer().withDefault(const Constant(0))();
  BoolColumn get autoNumbering => boolean().withDefault(const Constant(true))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  // Vínculo con el guion literario (schemaVersion 45). Una escena vinculada
  // toma su número y su orden del guion.
  BoolColumn get scriptLinked => boolean().withDefault(const Constant(false))();
  // Cabecera normalizada con la que se reconoce la escena entre versiones
  // del guion: "ext|calle raval|noche".
  TextColumn get scriptHeadingKey => text().nullable()();
  // Huella del texto de la escena, para saber si cambió la parte narrativa.
  TextColumn get scriptTextHash => text().nullable()();
  // Estaba en el guion y ya no: se conserva con sus planos, fuera del orden.
  BoolColumn get offScript => boolean().withDefault(const Constant(false))();
}

class Shots extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get sceneId => integer().references(Scenes, #id)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get number => integer()();
  TextColumn get framing => text().nullable()(); // PD, PMC, PA, PG...
  TextColumn get lens => text().nullable()(); // 85mm, 50mm...
  TextColumn get angle => text().nullable()(); // normal, picado, contrapicado
  TextColumn get movement => text().nullable()(); // STEADY, DOLLY, MANO...
  TextColumn get fStop => text().nullable()();
  TextColumn get shutterAngle => text().nullable()();
  IntColumn get fps => integer().nullable()();
  TextColumn get action => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get notesHighlight =>
      text().nullable()(); // 'green'|'yellow'|'red'
  TextColumn get description => text().nullable()();
  TextColumn get referenceImagePath => text().nullable()();
  TextColumn get cameraPlanImagePath => text().nullable()();
  TextColumn get charactersJson => text().nullable()();
  IntColumn get durationSeconds => integer().nullable()();
  IntColumn get scriptAnchorIndex => integer().nullable()();
  BoolColumn get autoNumbering => boolean().withDefault(const Constant(true))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  // Ajustes de luz propios del plano sobre su esquema (schemaVersion 43).
  TextColumn get lightOverridesJson => text().nullable()();
  // Esquema de luz que usa el plano (schemaVersion 42).
  IntColumn get lightSetupId =>
      integer().nullable().references(LightSetups, #id)();
  // Set en el que se rueda el plano, si no es el de su escena
  // (schemaVersion 44).
  IntColumn get locationBasePlanId =>
      integer().nullable().references(LocationBasePlans, #id)();
  // Recorrido de un plano secuencia: tramos con su set y su esquema de luz
  // (schemaVersion 44). Nulo = no es secuencia.
  TextColumn get routeJson => text().nullable()();
  // Imagen propia del storyboard; nula = usa la de referencia
  // (schemaVersion 45).
  TextColumn get storyboardImagePath => text().nullable()();
  // Color de celdas sueltas del guion técnico: {"action": "green"}
  // (schemaVersion 45).
  TextColumn get cellStylesJson => text().nullable()();
  // Cómo sale el plano al exportarlo con sus imágenes: encuadres en orden
  // (paneo: antes y después; secuencia: partes) y refuerzos
  // (schemaVersion 58). Nulo = lo decide la app.
  TextColumn get exportLayoutJson => text().nullable()();
  // Imagen que representa al plano en las demás pantallas: 'storyboard' o
  // 'reference' (schemaVersion 60). Nula = el storyboard y, sin él, la
  // referencia.
  TextColumn get coverImage => text().nullable()();
  // Sección de la planta que representa al plano, en coordenadas de la
  // planta: {"x","y","w","h"} (schemaVersion 62). Nula = la zona de su set.
  TextColumn get planViewJson => text().nullable()();
}

/// Documento de rodaje (Plani, jornada, referencia en set).
class ShootDocuments extends Table {
  IntColumn get id => integer().autoIncrement()();
  /// Identidad permanente entre dispositivos (schemaVersion 64). Las que
  /// había se rellenan igual en todos los equipos: ver `shoot_uids.dart`.
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get defaultVisibilityJson => text().nullable()();
  TextColumn get layoutPreset =>
      text().withDefault(const Constant('freeform'))();
  TextColumn get shootDate => text().nullable()();
  BoolColumn get isPrimaryOnSet =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get includeCoverInPdf =>
      boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  // Posición de la jornada en el plan de rodaje (schemaVersion 62). Nula =
  // aún no se ha ordenado: va detrás, por fecha.
  IntColumn get dayOrder => integer().nullable()();
  // Jornada de rodaje (schemaVersion 46). `technical_day` = guion técnico
  // de rodaje: fecha, lugar, orden de planos y meteorología.
  TextColumn get kind => text().withDefault(const Constant('freeform'))();
  IntColumn get locationSiteId =>
      integer().nullable().references(LocationSites, #id)();
  // Franja de rodaje "HH:mm", para saber qué horas de la previsión enseñar.
  TextColumn get shootFromTime => text().nullable()();
  TextColumn get shootToTime => text().nullable()();
  // Qué datos de meteorología salen en la jornada y en su export.
  TextColumn get weatherOptionsJson => text().nullable()();
  // Última previsión descargada, para que el documento salga igual sin red.
  TextColumn get weatherSnapshotJson => text().nullable()();
}

/// Bloque composable dentro de un documento de rodaje.
class ShootDocumentBlocks extends Table {
  IntColumn get id => integer().autoIncrement()();
  /// Identidad permanente entre dispositivos (schemaVersion 64).
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get documentId => integer().references(ShootDocuments, #id)();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get blockType => text()();
  IntColumn get sceneId => integer().nullable().references(Scenes, #id)();
  IntColumn get shotId => integer().nullable().references(Shots, #id)();
  TextColumn get scriptExcerpt => text().nullable()();
  TextColumn get customLabel => text().nullable()();
  TextColumn get noteBody => text().nullable()();
  TextColumn get imagePath => text().nullable()();
  TextColumn get charactersJson => text().nullable()();
  IntColumn get durationSeconds => integer().nullable()();
  TextColumn get visibilityJson => text().nullable()();
  TextColumn get contentOverridesJson => text().nullable()();
}

class ShotReferences extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get shotId => integer().references(Shots, #id)();
  TextColumn get imagePath => text()();
  TextColumn get source => text().withDefault(const Constant('manual'))();
  // 'manual' | 'artemis_capture' | 'unreal_render'
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class CameraPlanElements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get shotId => integer().references(Shots, #id)();
  TextColumn get type => text()();
  // 'camera' | 'actor' | 'light' | 'prop' | 'wall'
  RealColumn get x => real().withDefault(const Constant(0.0))();
  RealColumn get y => real().withDefault(const Constant(0.0))();
  RealColumn get rotation => real().withDefault(const Constant(0.0))();
  TextColumn get label => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get cameraStabilization => text().nullable()();
  TextColumn get cameraLens => text().nullable()();
  TextColumn get cameraLetter => text().withDefault(const Constant('A'))();
  IntColumn get cameraNumber => integer().withDefault(const Constant(1))();
  TextColumn get lightType => text().nullable()();
  BoolColumn get lukaCompatible =>
      boolean().withDefault(const Constant(false))();
  TextColumn get lukaFixtureId => text().nullable()();
  TextColumn get externalMappingJson => text().nullable()();
  // Vínculos LUKA / Unreal / Cine Tracer (catálogo, mesh, tipo CT)
  TextColumn get propsJson => text().nullable()();
  // Propiedades por tipo: haz, intensidad, focal… (schemaVersion 42)
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Esquema de luz de la planta. Pertenece a un set, a una localización o a
/// ninguno (planta libre). Los planos lo comparten con `Shots.lightSetupId`.
/// Añadido en schemaVersion 42.
class LightSetups extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get locationSiteId =>
      integer().nullable().references(LocationSites, #id)();
  IntColumn get locationBasePlanId =>
      integer().nullable().references(LocationBasePlans, #id)();
  TextColumn get name => text()();
  TextColumn get status => text().withDefault(const Constant('boceto'))();
  // boceto | en_desarrollo | definitivo
  TextColumn get origin => text().withDefault(const Constant('planta'))();
  // planta | biblia | blush
  TextColumn get category => text().nullable()();
  TextColumn get planJson => text().nullable()();
  // Luces, grip y ambiente (FloorPlanJson v2)
  TextColumn get sketchJson => text().nullable()();
  TextColumn get sketchImagePath => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  // Qué es (schemaVersion 54): planta (esquema de luz de verdad, con sus
  // planos), boceto_elementos o boceto_mano. Un boceto no lleva planos.
  TextColumn get kind => text().withDefault(const Constant('planta'))();
  // Escena a la que pertenece un boceto; nula = boceto libre.
  IntColumn get sceneId => integer().nullable().references(Scenes, #id)();
  // Grupo de sets (schemaVersion 61): su luz se comparte por referencia.
  IntColumn get groupId => integer().nullable().references(SetGroups, #id)();
  // Cambios de entorno solo de este set, por uid: sustituye, añade o quita
  // (`{"uid": …, "hidden": true}`) sobre el entorno de la localización.
  TextColumn get envOverridesJson => text().nullable()();
  // Orden de rodaje a mano dentro de la localización.
  IntColumn get shootOrder => integer().nullable()();
}

/// Grupo de sets (schemaVersion 61), por ejemplo los del mismo fondo. Su
/// [planJson] es la luz compartida: cambia una vez y cambia en todos.
class SetGroups extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get locationSiteId =>
      integer().nullable().references(LocationSites, #id)();
  TextColumn get name => text()();
  TextColumn get planJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class CameraPathPoints extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get elementId => integer().references(CameraPlanElements, #id)();
  IntColumn get pointNumber => integer()();
  RealColumn get x => real()();
  RealColumn get y => real()();
}

/// Localización de rodaje (contenedor): ej. BOSQUE, HOSPITAL.
class LocationSites extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get floorPlanJson => text().nullable()();
  TextColumn get scanPath => text().nullable()();
  // Gaussian splat / mesh (.ply, .luma, .glb…)
  TextColumn get scanSource => text().nullable()();
  // luma_ai | polycam | cinetracer | manual
  TextColumn get scanMetadataJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  // Dónde está en el mapa (schemaVersion 46): para el sol y la previsión.
  RealColumn get latitude => real().nullable()();
  RealColumn get longitude => real().nullable()();
  // Nombre del lugar elegido en el buscador: "Barcelona, Cataluña, España".
  TextColumn get placeLabel => text().nullable()();
  // Orden de los sets (schemaVersion 61): group | narrative | manual.
  TextColumn get setOrderMode => text().nullable()();
}

/// Imágenes de la localización contenedora (nivel sitio, no set).
class SiteImages extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get siteId => integer().references(LocationSites, #id)();
  TextColumn get imagePath => text()();
  TextColumn get caption => text().nullable()();
  TextColumn get kind => text().withDefault(const Constant('reference'))();
  // 'reference' | 'scouting' | 'mood' | 'access' | 'overview'
  TextColumn get timeOfDay => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Set de rodaje: unidad de scout con galería, color y escenas vinculadas.
class LocationBasePlans extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get siteId => integer().nullable().references(LocationSites, #id)();
  TextColumn get locationName => text()();
  TextColumn get description => text().nullable()();
  TextColumn get imagePath => text().nullable()();
  // Portada / plano principal (legacy; preferir LocationImages)
  TextColumn get color => text().withDefault(const Constant('#94A3B8'))();
  TextColumn get notes => text().nullable()();
  TextColumn get model3dPath => text().nullable()();
  TextColumn get floorPlanJson => text().nullable()();
  TextColumn get sitePlacementJson => text().nullable()();
  // Zona del plano de la localización que ocupa el set (schemaVersion 42)
  TextColumn get scanPath => text().nullable()();
  TextColumn get scanSource => text().nullable()();
  TextColumn get scanMetadataJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class LocationImages extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get locationId => integer().references(LocationBasePlans, #id)();
  TextColumn get imagePath => text()();
  TextColumn get caption => text().nullable()();
  TextColumn get kind => text().withDefault(const Constant('reference'))();
  // 'reference' | 'scouting' | 'mood' | 'sun_study'
  TextColumn get timeOfDay => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Procedencia de una ficha de catálogo (estado, confianza y fuente), según
/// el master de material técnico. Añadido en schemaVersion 41.
mixin CatalogProvenanceColumns on Table {
  /// Etiqueta de `CatalogDataStatus` (CONFIRMADO, PENDIENTE…).
  TextColumn get dataStatus => text().nullable()();
  TextColumn get confidence => text().nullable()();

  /// Array JSON de campos cubiertos por [dataStatus]; null = toda la ficha.
  TextColumn get verifiedFieldsJson => text().nullable()();
  TextColumn get sourceLabel => text().nullable()();
  TextColumn get sourceUrl => text().nullable()();

  /// Fecha ISO 8601 de la verificación.
  TextColumn get verifiedAt => text().nullable()();
}

/// Catálogo global de cámaras.
class Cameras extends Table with CatalogProvenanceColumns {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get brand => text()();
  TextColumn get model => text()();
  RealColumn get sensorWidthMm => real()();
  RealColumn get sensorHeightMm => real()();
  TextColumn get recordingFormats => text().nullable()();
  RealColumn get dynamicRangeStops => real().nullable()();
  TextColumn get colorScience => text().nullable()();
  IntColumn get nativeIso => integer().nullable()();
  TextColumn get logFormats => text().nullable()();
  TextColumn get mountType => text().nullable()();
  TextColumn get sensorModesJson => text().nullable()();
  TextColumn get recordingResolutionsJson => text().nullable()();
  RealColumn get weightKg => real().nullable()();
  RealColumn get powerDrawW => real().nullable()();
  TextColumn get heroImagePath => text().nullable()();
  TextColumn get manufacturerUrl => text().nullable()();
  TextColumn get externalId => text().nullable()();
  IntColumn get catalogVersion => integer().nullable()();
  BoolColumn get isCustom => boolean().withDefault(const Constant(false))();
  TextColumn get series => text().nullable()();
  BoolColumn get vintage => boolean().withDefault(const Constant(false))();
  TextColumn get rentalTagsJson => text().nullable()();
  BoolColumn get lukaCompatible =>
      boolean().withDefault(const Constant(false))();
  TextColumn get lukaProfileJson => text().nullable()();
  TextColumn get notes => text().nullable()();
}

/// Catálogo global de ópticas.
class Lenses extends Table with CatalogProvenanceColumns {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get brand => text()();
  TextColumn get model => text()();
  RealColumn get focalLength => real()();
  RealColumn get focalMin => real().nullable()();
  RealColumn get focalMax => real().nullable()();
  RealColumn get minTStop => real()();
  TextColumn get formatCoverage => text()();
  TextColumn get mountType => text().nullable()();
  RealColumn get imageCircleMm => real().nullable()();
  BoolColumn get isAnamorphic => boolean().withDefault(const Constant(false))();
  RealColumn get squeezeRatio => real().nullable()();
  RealColumn get closeFocusM => real().nullable()();
  RealColumn get frontDiameterMm => real().nullable()();
  TextColumn get lensType => text().nullable()();
  TextColumn get heroImagePath => text().nullable()();
  TextColumn get externalId => text().nullable()();
  IntColumn get catalogVersion => integer().nullable()();
  BoolColumn get isCustom => boolean().withDefault(const Constant(false))();
  TextColumn get series => text().nullable()();
  BoolColumn get vintage => boolean().withDefault(const Constant(false))();
  TextColumn get rentalTagsJson => text().nullable()();
  BoolColumn get lukaCompatible =>
      boolean().withDefault(const Constant(false))();
  TextColumn get lukaProfileJson => text().nullable()();
  TextColumn get notes => text().nullable()();

  // Modelo óptico del master (schemaVersion 41). Conceptos que no se mezclan:
  // círculo de imagen, área de imagen y área de iluminación.
  /// ESFÉRICA o ANAMÓRFICA.
  TextColumn get projectionType => text().nullable()();
  RealColumn get imageAreaWidthMm => real().nullable()();
  RealColumn get imageAreaHeightMm => real().nullable()();
  TextColumn get illuminationArea => text().nullable()();
  TextColumn get vignettingStatus => text().nullable()();
  TextColumn get shadingStatus => text().nullable()();
  TextColumn get portholingStatus => text().nullable()();

  /// Ficha por focal publicada por el fabricante (ángulos de visión, pupila
  /// de entrada, magnificación, distancias mínimas), como mapa JSON.
  TextColumn get specsJson => text().nullable()();
}

/// Catálogo global de luces.
class Lights extends Table with CatalogProvenanceColumns {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get brand => text()();
  TextColumn get model => text()();
  TextColumn get lightType => text()();
  IntColumn get powerW => integer()();
  IntColumn get colorTempMin => integer()();
  IntColumn get colorTempMax => integer()();
  BoolColumn get isLukaCompatible =>
      boolean().withDefault(const Constant(false))();
  TextColumn get lukaFixtureId => text().nullable()();
  RealColumn get beamAngleDeg => real().nullable()();
  // Fotometría del fabricante: lux en el eje a una distancia, a plena
  // potencia y sin modificadores (schemaVersion 43).
  RealColumn get photometryLux => real().nullable()();
  RealColumn get photometryDistanceM => real().nullable()();
  IntColumn get cri => integer().nullable()();
  IntColumn get tlci => integer().nullable()();
  TextColumn get dimmingType => text().nullable()();
  TextColumn get modifierCompatibilityJson => text().nullable()();
  TextColumn get heroImagePath => text().nullable()();
  TextColumn get externalId => text().nullable()();
  IntColumn get catalogVersion => integer().nullable()();
  BoolColumn get isCustom => boolean().withDefault(const Constant(false))();
  TextColumn get series => text().nullable()();
  BoolColumn get vintage => boolean().withDefault(const Constant(false))();
  TextColumn get rentalTagsJson => text().nullable()();
  TextColumn get lukaProfileJson => text().nullable()();
  TextColumn get notes => text().nullable()();
}

class LukaSyncMeta extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get remoteVersion => text().nullable()();
  TextColumn get sourceUrl => text().nullable()();
  DateTimeColumn get lastSyncAt => dateTime().nullable()();
}

class CatalogSyncMeta extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get remoteVersion => text().nullable()();
  TextColumn get sourceUrl => text().nullable()();
  DateTimeColumn get lastSyncAt => dateTime().nullable()();
}

/// Equipo asignado a un proyecto.
class ProjectEquipment extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get equipmentType => text()();
  IntColumn get equipmentId => integer()();
  TextColumn get source => text().withDefault(const Constant('rental'))();
  TextColumn get status => text().withDefault(const Constant('available'))();
  TextColumn get notes => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Look Bible: identidad visual del proyecto (moodboard, LUT, luz…).
class LookBibles extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();

  TextColumn get visualConcept => text().nullable()();
  TextColumn get colorPalette => text().nullable()();
  // JSON array de hex colors
  TextColumn get lutName => text().nullable()();
  TextColumn get filmReferences => text().nullable()();
  // JSON array de strings

  TextColumn get lightingPhilosophy => text().nullable()();
  TextColumn get contrastStyle => text().nullable()();

  TextColumn get actOneNotes => text().nullable()();
  TextColumn get actTwoNotes => text().nullable()();
  TextColumn get actThreeNotes => text().nullable()();

  TextColumn get moodboardImages => text().nullable()();
  // JSON array de paths locales

  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// PDFs reimportados desde GoodNotes u otras apps de anotación.
class ProjectAnnotatedPdfs extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get moduleType => text()();
  // guion_tecnico | planta_camara | orden_rodaje | look_bible | visual_bible | storyboard
  TextColumn get pdfPath => text()();
  DateTimeColumn get importedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Capas vectoriales de anotación reutilizables por cualquier módulo.
///
/// [targetType] + [targetId] identifican el lienzo: por ejemplo
/// `camera_plan_shot/42`, `location_set/8` o `pdf_page/documento:pagina`.
class ProjectAnnotationDocuments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get targetType => text()();
  TextColumn get targetId => text()();
  TextColumn get documentJson => text()();
  IntColumn get documentSchemaVersion =>
      integer().withDefault(const Constant(1))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {projectId, targetType, targetId},
  ];
}

/// Biblia visual de producción (manual operativo del look).
class VisualBibles extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();

  TextColumn get visualConcept => text().nullable()();
  TextColumn get narrativeReferences => text().nullable()();
  // JSON: [{title, director, dp, year, note}]

  TextColumn get tone => text().nullable()();
  TextColumn get creativeIntention => text().nullable()();
  TextColumn get stagingApproach => text().nullable()();
  TextColumn get pointOfView => text().nullable()();
  TextColumn get directionNarrativeIntent => text().nullable()();
  TextColumn get depthOfFieldNotes => text().nullable()();

  TextColumn get lightingPhilosophy => text().nullable()();
  TextColumn get lightQuality => text().nullable()();
  TextColumn get contrastStyle => text().nullable()();
  TextColumn get keyFillRatioDay => text().nullable()();
  TextColumn get keyFillRatioNight => text().nullable()();
  TextColumn get lightSource => text().nullable()();

  TextColumn get cameraPhilosophy => text().nullable()();
  TextColumn get movementStyle => text().nullable()();
  TextColumn get preferredMovements => text().nullable()();
  // JSON array de strings

  TextColumn get lensPhilosophy => text().nullable()();
  TextColumn get opticType => text().nullable()();
  TextColumn get primaryFocalLengths => text().nullable()();
  // JSON array de números
  IntColumn get primaryLensId => integer().nullable().references(Lenses, #id)();

  TextColumn get aspectRatio => text().nullable()();
  TextColumn get aspectRatioJustification => text().nullable()();

  TextColumn get imageTexture => text().nullable()();
  TextColumn get grainLevel => text().nullable()();
  TextColumn get highlightBehavior => text().nullable()();
  TextColumn get shadowBehavior => text().nullable()();

  TextColumn get workingLutName => text().nullable()();
  TextColumn get creativeLutName => text().nullable()();
  TextColumn get creativeLutDescription => text().nullable()();

  IntColumn get primaryCameraId =>
      integer().nullable().references(Cameras, #id)();
  TextColumn get recordingFormat => text().nullable()();
  TextColumn get codec => text().nullable()();
  TextColumn get resolutionNotes => text().nullable()();
  TextColumn get frameRateNotes => text().nullable()();
  IntColumn get nativeIso => integer().nullable()();
  TextColumn get defaultTStop => text().nullable()();
  TextColumn get ndNotes => text().nullable()();
  TextColumn get deliveryColorSpace => text().nullable()();
  TextColumn get captureResolution => text().nullable()();
  TextColumn get deliveryResolution => text().nullable()();
  TextColumn get workflowPipeline => text().nullable()();
  // JSON
  TextColumn get diffusionNotes => text().nullable()();
  TextColumn get sensorShadowBehavior => text().nullable()();
  TextColumn get colorScienceNotes => text().nullable()();
  TextColumn get lowLightNotes => text().nullable()();
  TextColumn get opticCharacterNotes => text().nullable()();
  TextColumn get filtrationNotes => text().nullable()();
  TextColumn get cameraMovementsJson => text().nullable()();
  // JSON: [{movement, narrative, reference}]
  TextColumn get actVisualNotes => text().nullable()();
  // JSON: [{act, intent}]

  TextColumn get cameraNarrativeIntent => text().nullable()();
  TextColumn get opticsNarrativeIntent => text().nullable()();
  TextColumn get exposureNarrativeIntent => text().nullable()();
  TextColumn get lightingNarrativeIntent => text().nullable()();
  TextColumn get colorNarrativeIntent => text().nullable()();
  TextColumn get formatNarrativeIntent => text().nullable()();
  TextColumn get textureNarrativeIntent => text().nullable()();
  TextColumn get conceptNarrativeIntent => text().nullable()();
  TextColumn get opticsConfigJson => text().nullable()();

  /// `false` solo en Biblias nuevas que aún no han elegido cómo comenzar.
  /// Las filas existentes migran como inicializadas para conservar su layout.
  BoolColumn get structureInitialized =>
      boolean().withDefault(const Constant(true))();

  /// `legacy` = motor Group→Section; `v2` = BibleDocument modular.
  TextColumn get engineVersion =>
      text().withDefault(const Constant('legacy'))();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class BibleSectionEvidence extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get sectionId => text()();
  TextColumn get targetType => text().withDefault(const Constant('section'))();
  IntColumn get targetId => integer().nullable()();
  TextColumn get imagePath => text()();
  TextColumn get caption => text().nullable()();
  TextColumn get equipmentRefJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class ExposureBlocks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get blockName => text()();
  TextColumn get highlightStrategy => text().nullable()();
  TextColumn get shadowStrategy => text().nullable()();
  TextColumn get keyFillRatio => text().nullable()();
  TextColumn get narrativeIntent => text().nullable()();
  TextColumn get referenceImages => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class LightingSetups extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get setupName => text()();
  TextColumn get narrativeNote => text().nullable()();
  TextColumn get diagramJson => text()();
  TextColumn get gelNotes => text().nullable()();
  TextColumn get practicalMotivation => text().nullable()();
  TextColumn get referenceImagePath => text().nullable()();
  IntColumn get locationBasePlanId =>
      integer().nullable().references(LocationBasePlans, #id)();
  IntColumn get locationSiteId =>
      integer().nullable().references(LocationSites, #id)();
  IntColumn get planSetupId =>
      integer().nullable().references(LightSetups, #id)();
  // Esquema de la planta que desarrolla este boceto (schemaVersion 42)
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class CameraTests extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get testName => text()();
  IntColumn get cameraId => integer().nullable().references(Cameras, #id)();
  IntColumn get lensId => integer().nullable().references(Lenses, #id)();
  TextColumn get lutName => text().nullable()();
  TextColumn get lightCondition => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get imagePaths => text()();
  // JSON array
  DateTimeColumn get testedAt => dateTime().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class VisualBibleVersions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get label => text()();
  TextColumn get snapshotJson => text()();
  TextColumn get changeNote => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class BibleComments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get authorRole => text()();
  // dp | gaffer | colorist | ac
  TextColumn get targetType => text()();
  // moodboard | camera_test | lighting_setup | section
  IntColumn get targetId => integer().nullable()();
  TextColumn get comment => text()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class VisualBibleColorBlocks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get blockName => text()();
  TextColumn get emotionalIntent => text().nullable()();
  TextColumn get dominantColors => text()();
  // JSON array hex
  TextColumn get accentColors => text().nullable()();
  TextColumn get prohibitedColors => text().nullable()();
  IntColumn get colorTempKelvin => integer().nullable()();
  TextColumn get referenceImages => text().nullable()();
  // JSON array paths
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class VisualBibleLocationRefs extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get locationName => text()();
  IntColumn get locationSiteId =>
      integer().nullable().references(LocationSites, #id)();
  IntColumn get locationBasePlanId =>
      integer().nullable().references(LocationBasePlans, #id)();
  TextColumn get lightingNote => text().nullable()();
  TextColumn get colorNote => text().nullable()();
  TextColumn get stagingNote => text().nullable()();
  TextColumn get referenceImages => text().nullable()();
  TextColumn get linkedShotIds => text().nullable()();
  // JSON array de IDs de plano
  TextColumn get solarOrientation => text().nullable()();
  TextColumn get availableLightHours => text().nullable()();
  TextColumn get existingPracticals => text().nullable()();
  IntColumn get estimatedColorTempKelvin => integer().nullable()();
}

/// Grupos del sidebar de la biblia (Narrativa, Técnica de imagen, etc.).
class BibleSectionGroups extends Table {
  TextColumn get id => text()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get label => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isBuiltIn => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id, bibleId};
}

/// Definición de secciones de la biblia (renombrables / custom).
class BibleSectionDefinitions extends Table {
  TextColumn get id => text()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  TextColumn get groupId => text()();
  TextColumn get label => text()();
  TextColumn get iconKey => text().withDefault(const Constant('article'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isBuiltIn => boolean().withDefault(const Constant(true))();
  BoolColumn get isHidden => boolean().withDefault(const Constant(false))();
  TextColumn get template => text().withDefault(const Constant('standard'))();
  TextColumn get contentJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id, bibleId};
}

/// Plantillas de usuario (biblia visual, documentos de rodaje).
class UserTemplates extends Table {
  TextColumn get id => text()();

  /// `bible_layout` | `shoot_document`
  TextColumn get type => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get payloadJson => text()();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class MoodboardGroups extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get category => text()();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

class MoodboardImages extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get bibleId => integer().nullable().references(VisualBibles, #id)();
  TextColumn get imagePath => text()();
  TextColumn get source => text().withDefault(const Constant('manual'))();
  // manual | scouting | artemis_capture | unreal_render | script_reference
  TextColumn get category => text().nullable()();
  // lighting | color | framing | texture | location | character | reference
  IntColumn get groupId =>
      integer().nullable().references(MoodboardGroups, #id)();
  TextColumn get caption => text().nullable()();
  TextColumn get filmReference => text().nullable()();
  IntColumn get linkedSceneId => integer().nullable()();
  TextColumn get linkedLocationName => text().nullable()();
  IntColumn get linkedLocationBasePlanId =>
      integer().nullable().references(LocationBasePlans, #id)();

  /// JSON: secciones de la biblia donde debe aparecer (ej. ["lighting","concept"]).
  TextColumn get assignedSections => text().nullable()();

  /// JSON: ids de narrative cards donde refuerza el detalle (ej. [12, 34]).
  TextColumn get assignedCardIds => text().nullable()();

  /// JSON: MoodboardReferenceMeta (tags, luz, composición, etc.)
  /// Migrado desde SharedPreferences en schemaVersion 39.
  TextColumn get metaJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Cartas narrativas del deck por sección (estilos, refs fílmicas, loc. luz…).
class VisualBibleNarrativeCards extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();

  /// BibleSectionId (p. ej. lighting); reutilizable en color/texture.
  TextColumn get sectionId => text()();

  /// style | film_ref | location_light | overview
  TextColumn get kind => text()();
  TextColumn get title => text()();
  TextColumn get body => text().nullable()();
  IntColumn get coverMoodboardImageId =>
      integer().nullable().references(MoodboardImages, #id)();
  IntColumn get locationBasePlanId =>
      integer().nullable().references(LocationBasePlans, #id)();

  /// JSON libre (summary, filmTitle, year, dp…).
  TextColumn get metaJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Imágenes de muestra del laboratorio óptico (FLT), por proyecto (máx. 10).
class OpticsLabSamples extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get imagePath => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Cola local de subidas pendientes a Cloudinary.
class PendingMediaUploads extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get projectCloudId => text().nullable()();
  TextColumn get entityType => text()();
  TextColumn get entityKey => text()();
  TextColumn get localPath => text()();
  TextColumn get publicId => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get priority => integer().withDefault(const Constant(0))();
  IntColumn get retries => integer().withDefault(const Constant(0))();
  TextColumn get source => text().nullable()();
  TextColumn get lastError => text().nullable()();

  /// «tamaño:modificado» del archivo cuando se subió o se bajó: si cambia
  /// (un boceto redibujado encima), hay que volver a subirlo.
  TextColumn get fileStamp => text().nullable()();

  /// Huella del contenido en la nube la última vez que coincidió con este
  /// archivo: si la nube trae otra, hay una versión nueva que bajar.
  TextColumn get remoteHash => text().nullable()();
  TextColumn get status => text().withDefault(
    const Constant('pending'),
  )(); // pending|processing|done|failed
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Documento modular Biblia v2 (Page → Block). No reemplaza VisualBibles.
/// Nombre de tabla distinto a la clase de dominio [BibleDocument].
class VisualBibleDocuments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bibleId => integer().references(VisualBibles, #id)();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get documentJson => text()();
  IntColumn get documentSchemaVersion =>
      integer().withDefault(const Constant(1))();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Papelera de la planta de luz y cámara (schemaVersion 53). Cada entrada es
/// una foto de lo borrado o vaciado (localización con sus sets, set con sus
/// esquemas y las cámaras de sus planos, contenido de una planta), para
/// devolverlo tal cual. Es de este equipo: no viaja en la sincronización.
@DataClassName('PlanTrashEntry')
class PlanTrash extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get kind => text()();
  // site | set | light_setup | plan_contents
  TextColumn get label => text()();
  // «Localización «Bosque»», para la lista de la papelera
  TextColumn get detail => text().nullable()();
  // «2 sets · 3 planos sin planta»
  TextColumn get payloadJson => text()();
  DateTimeColumn get deletedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Imágenes puestas sobre una planta, como en Miro (schemaVersion 55): una
/// cenital de Google Maps, un fotograma del storyboard, una referencia del
/// moodboard o algo pegado del navegador. Cada una va debajo o encima de
/// los elementos de la planta, y se puede comentar.
class PlanImages extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get targetType => text()();
  // site | set | lightSetup | shot (la capa de la planta a la que va)
  IntColumn get targetId => integer()();
  TextColumn get path => text().nullable()();
  TextColumn get source => text().withDefault(const Constant('archivo'))();
  // pegada | moodboard | storyboard | archivo
  TextColumn get caption => text().nullable()();
  // Rectángulo en coordenadas de la planta.
  RealColumn get x => real()();
  RealColumn get y => real()();
  RealColumn get w => real()();
  RealColumn get h => real()();
  RealColumn get rotation => real().withDefault(const Constant(0.0))();
  RealColumn get opacity => real().withDefault(const Constant(1.0))();
  // Encima de cámaras, personajes y luces; si no, debajo.
  BoolColumn get above => boolean().withDefault(const Constant(false))();
  BoolColumn get locked => boolean().withDefault(const Constant(false))();
  // Terreno: una cenital puesta a escala con dos puntos de medida conocida.
  BoolColumn get terrain => boolean().withDefault(const Constant(false))();
  // Plano cuya cámara enseña esta imagen (una línea las une).
  IntColumn get linkedShotId => integer().nullable()();
  // Comentarios: [{"author": "dp", "text": "…", "at": "ISO"}]
  TextColumn get commentsJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
}

/// Captura guiada del iPhone (fotos + posiciones de ARKit) para hacer un
/// escaneo en el PC con RealityScan. La fila viaja con el proyecto para que
/// todos vean su estado; el zip no: vive en `Documents/IRIS Capturas/
/// <uid>.iriscapture.zip` del iPhone y, al recibirla, del PC.
class LocationCaptures extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identidad permanente entre dispositivos: ver [newEntityUid].
  TextColumn get uid => text().nullable().clientDefault(newEntityUid)();
  IntColumn get projectId => integer().references(Projects, #id)();
  IntColumn get siteId => integer().nullable()();
  IntColumn get setId => integer().nullable()();
  TextColumn get name => text()();
  IntColumn get photoCount => integer().withDefault(const Constant(0))();
  IntColumn get bytes => integer().withDefault(const Constant(0))();
  // en_iphone | enviando | en_pc | construyendo | listo | error
  TextColumn get status => text().withDefault(const Constant('en_iphone'))();
  // 0–1 del paso en curso (envío o construcción).
  RealColumn get progress => real().withDefault(const Constant(0.0))();
  // Instalación que la hizo y la que la construye (ver `InstallId`).
  TextColumn get originInstallId => text().nullable()();
  TextColumn get builderInstallId => text().nullable()();
  TextColumn get error => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Casa de alquiler o punto de recogida de un proyecto.
@DataClassName('RentalHouse')
class RentalHouses extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get name => text()();
  TextColumn get address => text().nullable()();
  TextColumn get contact => text().nullable()();
  TextColumn get notes => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// Borrado lógico: al mezclar, una lista vacía nunca significa «borrado».
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Una reserva o lista de material: lo que se recoge de una vez en una casa.
/// [pickupAt] y [returnAt] son hora de pared, `yyyy-MM-ddTHH:mm`.
@DataClassName('RentalReservation')
class RentalReservations extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get houseUid => text().nullable()();
  TextColumn get number => text().nullable()();
  TextColumn get externalId => text().nullable()();
  TextColumn get sourceStatus => text().nullable()();
  TextColumn get title => text()();
  TextColumn get responsible => text().nullable()();
  TextColumn get pickupAt => text().nullable()();
  TextColumn get returnAt => text().nullable()();
  TextColumn get pickedUpAt => text().nullable()();
  TextColumn get pickedUpDevice => text().nullable()();
  TextColumn get returnedAt => text().nullable()();
  TextColumn get returnedDevice => text().nullable()();
  TextColumn get notes => text().nullable()();
  TextColumn get sourceFileName => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Un montaje explicado por pasos (un top light…), para enseñarlo en 3D al
/// equipo. Se borra con [deletedAt], como [MaterialItems].
@DataClassName('RigPlanRow')
class RigPlans extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get name => text()();

  /// Medidas, focos y pasos (`RigPlan.toJson`).
  TextColumn get dataJson => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Un cuaderno del proyecto (docs/PLAN_BLOC.md). Los de cada zona de la app
/// nacen con su primera página y llevan un uid fijo (`nb-general`,
/// `nb-site-<uid>`…): dos equipos que empiecen el mismo crean uno solo.
/// Cuadernos, apartados, páginas e imágenes se borran con `deletedAt`.
@DataClassName('NotebookRow')
class Notebooks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();

  /// inbox | general | site | plan | gear | custom.
  TextColumn get area => text()();

  /// Localización de un cuaderno de localización.
  TextColumn get siteUid => text().nullable()();
  TextColumn get name => text()();
  IntColumn get colorArgb => integer().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Un apartado de un cuaderno: un set, una escena o el que se quiera.
@DataClassName('NotebookSectionRow')
class NotebookSections extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get notebookUid => text()();
  TextColumn get name => text()();

  /// De qué es el apartado (`set` o `scene`) y su uid; nulo = libre.
  TextColumn get linkType => text().nullable()();
  TextColumn get linkUid => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Una página: su imagen en [imagePath] y, junto a ella, el dibujo editable
/// (`<imagen>.trazos.json`), que no viaja en el bundle sino como archivo.
@DataClassName('NotebookPageRow')
class NotebookPages extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get notebookUid => text()();
  TextColumn get sectionUid => text().nullable()();
  TextColumn get title => text().withDefault(const Constant(''))();

  /// Ancho / alto del papel.
  RealColumn get aspectRatio => real().withDefault(const Constant(0.7072))();
  TextColumn get imagePath => text().nullable()();

  /// Lo escrito con el teclado en la página, para buscarlo.
  TextColumn get bodyText => text().withDefault(const Constant(''))();

  /// Con qué está vinculada: `NotebookLink` en JSON.
  TextColumn get linksJson => text().withDefault(const Constant('[]'))();

  /// Por pasar a limpio.
  BoolColumn get toClean => boolean().withDefault(const Constant(false))();

  /// Tiene una duda por resolver.
  BoolColumn get question => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get createdAt => text()();

  /// Cambia con cada guardado: dice a los demás equipos que hay dibujo nuevo.
  TextColumn get updatedAt => text()();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Una imagen colocada en una página (o en un boceto a mano). El dibujo la
/// nombra por su [uid]; aquí está su archivo.
@DataClassName('NotebookImageRow')
class NotebookImages extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();

  /// uid de la página, o `sketch:<uid>` de un boceto a mano.
  TextColumn get ownerUid => text()();
  TextColumn get path => text()();
  TextColumn get source => text().nullable()();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Una línea de la lista de material del proyecto: lo que hace falta, no lo
/// que ya hay reservado (eso es [RentalItems]). Se borra con [deletedAt].
@DataClassName('MaterialItem')
class MaterialItems extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Lo del catálogo lleva `light-<externalId>`: dos aparatos que añaden la
  /// misma luz hablan de la misma línea. Lo escrito a mano, un uuid.
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();

  /// Bloque: `lights`, `rigging`, `grip`, `diffusion`, `gels`, `other`.
  TextColumn get block => text()();

  /// Apartado dentro del bloque: `led`, `hmi`, `stands`…
  TextColumn get kind => text().nullable()();

  /// `externalId` del catálogo. No el id local, que cambia en cada aparato.
  TextColumn get catalogRef => text().nullable()();
  TextColumn get name => text()();
  IntColumn get quantity => integer().withDefault(const Constant(1))();
  TextColumn get house => text().nullable()();

  /// `pending`, `ordered` o `confirmed`.
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get notes => text().nullable()();

  /// Ficha en el momento de añadirla, por si este aparato no la tiene.
  TextColumn get specsJson => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Cuántas unidades de una línea del material están ya cargadas, montadas,
/// probadas o recogidas en una jornada. Va aparte del contenido del proyecto:
/// el best boy marca aunque solo lo consulte (docs/PLAN_MEJORA_2027.md, B.5).
@DataClassName('MaterialMark')
class MaterialMarks extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get projectId => integer().references(Projects, #id)();

  /// uid de la jornada; vacío si el proyecto aún no tiene jornadas.
  TextColumn get dayUid => text()();
  TextColumn get itemKey => text()();
  TextColumn get itemName => text()();

  /// `loaded`, `rigged`, `tested` o `returned`.
  TextColumn get step => text()();
  IntColumn get count => integer()();

  /// ISO en UTC, con la hora de la nube.
  TextColumn get markedAt => text()();

  /// Quién marcó; nulo, esta cuenta.
  TextColumn get byName => text().nullable()();

  /// Aún no ha subido.
  BoolColumn get pending => boolean().withDefault(const Constant(true))();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, dayUid, itemKey, step},
  ];
}

/// Un problema con una línea del material, con nota y foto.
@DataClassName('MaterialIssue')
class MaterialIssues extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get dayUid => text()();
  TextColumn get itemKey => text()();
  TextColumn get itemName => text()();
  TextColumn get note => text()();

  /// La foto en este aparato, si se hizo aquí.
  TextColumn get photoPath => text().nullable()();
  TextColumn get photoUrl => text().nullable()();
  TextColumn get createdAt => text()();
  TextColumn get byName => text().nullable()();
  TextColumn get resolvedAt => text().nullable()();
  TextColumn get resolvedBy => text().nullable()();
  TextColumn get changedAt => text()();
  BoolColumn get pending => boolean().withDefault(const Constant(true))();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}

/// Un ítem de una reserva. Un kit es un ítem y su contenido apunta a él con
/// [parentUid].
@DataClassName('RentalItem')
class RentalItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text()();
  IntColumn get projectId => integer().references(Projects, #id)();
  TextColumn get reservationUid => text()();
  TextColumn get parentUid => text().nullable()();

  /// `item` o `note` (lo apuntado sin cantidad: «Retales de gelatinas»).
  TextColumn get kind => text().withDefault(const Constant('item'))();
  TextColumn get section => text().nullable()();

  /// Subgrupo dentro de un kit: «Maleta 1».
  TextColumn get groupLabel => text().nullable()();
  TextColumn get name => text()();
  RealColumn get quantity => real().nullable()();

  /// Falso si el importador no la tuvo clara: se revisa antes de guardar.
  BoolColumn get quantityCertain =>
      boolean().withDefault(const Constant(true))();
  TextColumn get lot => text().nullable()();
  TextColumn get serial => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get rawText => text().nullable()();
  TextColumn get catalogRef => text().nullable()();
  TextColumn get pickupCheckedAt => text().nullable()();
  TextColumn get returnCheckedAt => text().nullable()();

  /// Ya no viene en la lista reimportada, pero se había comprobado.
  TextColumn get removedFromSourceAt => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get deletedAt => text().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {projectId, uid},
  ];
}
