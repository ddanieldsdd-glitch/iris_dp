import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_layout.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/character_colors.dart';
import '../../core/utils/color_edit_scope.dart';
import '../../core/utils/media_storage.dart';
import '../../core/utils/project_scene_colors.dart';
import '../../core/utils/scene_color.dart';
import '../../core/utils/scene_characters.dart';
import '../../core/utils/scene_format.dart';
import '../../core/utils/user_error.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/scene_character_chips.dart';
import '../../core/widgets/scene_meta_display.dart';
import '../shoot_documents/shoot_document_composer.dart';
import '../shoot_documents/shoot_document_import_actions.dart';
import '../shoot_documents/shoot_document_service.dart';
import '../technical_script/split_scene_sheet.dart';
import '../technical_script/technical_script_screen.dart';
import 'import_scene_sheet.dart';
import 'normalized_scene.dart';
import 'script_character_extractor.dart';
import 'character_color_sheet.dart';
import 'script_file_reader.dart';
import 'script_parser.dart';
import 'script_preview_panel.dart';
import 'script_scene_mapper.dart';
import 'script_context_menu.dart';
import 'script_screenplay_layout.dart';
import 'script_preview_controller.dart';
import 'script_fullscreen_reader.dart';
import 'script_scene_index_panel.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../core/widgets/safe_reorderable_column.dart';
import '../../core/script/script_scene_matcher.dart';
import 'script_update_review.dart';
import '../notebooks/notebook_entry.dart';

class _SceneListItem {
  final String id;
  NormalizedScene data;
  final int? sourceStartIndex;

  _SceneListItem({required this.id, required this.data, this.sourceStartIndex});

  factory _SceneListItem.from(NormalizedScene scene, {int? sourceStartIndex}) =>
      _SceneListItem(
        id: const Uuid().v4(),
        data: scene,
        sourceStartIndex: sourceStartIndex,
      );
}

class ScriptImportScreen extends ConsumerStatefulWidget {
  final int projectId;
  const ScriptImportScreen({super.key, required this.projectId});

  @override
  ConsumerState<ScriptImportScreen> createState() => _ScriptImportScreenState();
}

class _ScriptImportScreenState extends ConsumerState<ScriptImportScreen> {
  final List<_SceneListItem> _scenes = [];
  bool _loading = false;
  bool _initializing = true;
  bool _projectHasSyncedScenes = false;
  String _status = '';
  LoadedScript? _loadedScript;
  final Map<String, String> _pendingSetColors = {};
  final Map<String, String> _characterColors = {};
  final Set<String> _manualCharacterLines = {};
  final Map<String, String> _lineTextOverrides = {};
  late final ScriptPreviewController _previewController;
  int? _activeSceneIndex;

  /// Filtro de la lista de escenas.
  final _sceneSearch = TextEditingController();

  @override
  void initState() {
    super.initState();
    _previewController = ScriptPreviewController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadWorkspace());
  }

  /// El PDF del guion aún no está en este equipo (lo baja la sincronización
  /// después del contenido): se mira cada pocos segundos y se carga al llegar.
  Timer? _waitScript;

  void _waitForScriptFile() {
    _waitScript?.cancel();
    _waitScript = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted || _loadedScript != null) {
        _waitScript?.cancel();
        return;
      }
      final project =
          await ref.read(databaseProvider).getProject(widget.projectId);
      final path = project?.scriptFilePath;
      if (path == null || !File(path).existsSync()) return;
      _waitScript?.cancel();
      if (mounted) await _loadWorkspace();
    });
  }

  @override
  void dispose() {
    _waitScript?.cancel();
    _previewController.dispose();
    _sceneSearch.dispose();
    super.dispose();
  }

  Future<void> _loadWorkspace() async {
    setState(() {
      _loading = true;
      _initializing = true;
    });

    try {
      final db = ref.read(databaseProvider);
      final project = await db.getProject(widget.projectId);
      final dbScenes = await db.watchScenesForProject(widget.projectId).first;
      final sites = await db.watchSitesForProject(widget.projectId).first;
      final siteNameById = {for (final s in sites) s.id: s.name};
      _projectHasSyncedScenes = dbScenes.isNotEmpty;

      if (project?.scriptFilePath != null &&
          File(project!.scriptFilePath!).existsSync()) {
        final loaded = await ScriptFileReader.load(project.scriptFilePath!);
        setState(() {
          _loadedScript = loaded;
          _characterColors
            ..clear()
            ..addAll(decodeCharacterColors(project.characterColorsJson));
          _manualCharacterLines
            ..clear()
            ..addAll(decodeManualCharacterLines(project.characterColorsJson));
          _lineTextOverrides
            ..clear()
            ..addAll(decodeLineTextOverrides(project.characterColorsJson));
          _syncCharacterColorsFromScript(loaded.parseText);
          _scenes.clear();
          for (final scene in dbScenes.where((s) => !s.offScript)) {
            final siteName = scene.locationSiteId != null
                ? siteNameById[scene.locationSiteId] ?? scene.locationPureName
                : scene.locationPureName;
            _scenes.add(
              _SceneListItem.from(
                normalizedSceneFromDb(scene, locationSiteName: siteName),
                sourceStartIndex: scene.sourceStartIndex,
              ),
            );
          }
          _status = dbScenes.isEmpty
              ? 'Guion cargado. Consulta el PDF o el texto escaneado y añade escenas.'
              : '${dbScenes.length} escenas sincronizadas con el guion técnico.';
          _syncPendingColorsFromScenes();
        });
      } else if (_projectHasSyncedScenes) {
        _waitForScriptFile();
        setState(() {
          _status = project?.cloudId != null
              ? 'Descargando el guion de la nube… Aparecerá aquí en cuanto llegue. '
                  'Si no llega, selecciona el PDF o Word de referencia.'
              : 'Hay escenas en el guion técnico pero falta el archivo del guion. '
                  'Selecciona el PDF o Word de referencia.';
        });
      } else if (project?.cloudId != null) {
        _waitForScriptFile();
      }
    } catch (e) {
      setState(() => _status = userFriendlyError(e));
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _initializing = false;
        });
      }
    }
  }

  Future<void> _persistScriptReference(
    String sourcePath,
    LoadedScript loaded,
  ) async {
    final storedPath = await MediaStorage.copyProjectScript(
      projectId: widget.projectId,
      sourcePath: sourcePath,
    );
    final db = ref.read(databaseProvider);
    final project = await db.getProject(widget.projectId);
    if (project != null) {
      await db.updateProject(
        project.copyWith(
          scriptFilePath: Value(storedPath),
          scriptFileName: Value(loaded.fileName),
          updatedAt: DateTime.now(),
        ),
      );
    }

    setState(() {
      _loadedScript = LoadedScript(
        path: storedPath,
        fileName: loaded.fileName,
        kind: loaded.kind,
        displayText: loaded.displayText,
      );
    });
  }

  void _setScenesFromNormalized(
    List<NormalizedScene> scenes, {
    List<RawSlugline>? sluglines,
  }) {
    _scenes.clear();
    for (var i = 0; i < scenes.length; i++) {
      final startIndex = sluglines != null && i < sluglines.length
          ? sluglines[i].startIndex
          : null;
      _scenes.add(_SceneListItem.from(scenes[i], sourceStartIndex: startIndex));
    }
    _renumberScenes();
    _syncPendingColorsFromScenes();
  }

  void _syncPendingColorsFromScenes() {
    _pendingSetColors
      ..clear()
      ..addAll(
        buildPendingSetColorsFromScenes(
          _scenes.map(
            (item) => (
              locationSite: item.data.locationSite,
              shootSet: item.data.shootSet,
            ),
          ),
        ),
      );
  }

  void _syncCharacterColorsFromScript(String scriptText) {
    final fromScript = ScriptCharacterExtractor.extractAllCharacterNames(
      scriptText,
    );
    final fromScenes = _scenes
        .expand((item) => item.data.characters)
        .map(characterColorKey);
    final allNames = {...fromScript, ...fromScenes};
    _characterColors.addAll(
      buildDefaultCharacterColors(allNames, preserve: _characterColors),
    );
  }

  Map<String, Color> get _characterColorMap => {
    for (final entry in _characterColors.entries)
      entry.key: characterDisplayColor(entry.value),
  };

  /// Divide la escena del proyecto que corresponde a la del guion.
  Future<void> _splitWorkspaceScene(int index) async {
    final start = _scenes[index].sourceStartIndex;
    final scenes = await ref
        .read(databaseProvider)
        .watchScenesForProject(widget.projectId)
        .first;
    final parts = start == null
        ? const <Scene>[]
        : [
            for (final s in scenes)
              if (s.sourceStartIndex == start) s,
          ];
    if (!mounted) return;
    if (parts.isEmpty) {
      AppSnackBar.show(context, 'Guarda antes las escenas en el proyecto.');
      return;
    }
    // Ya dividida: se sigue partiendo la última.
    await showSplitSceneSheet(context, parts.last);
  }

  Future<void> _persistCharacterColors() async {
    final db = ref.read(databaseProvider);
    final project = await db.getProject(widget.projectId);
    if (project == null) return;
    await db.updateProject(
      project.copyWith(
        characterColorsJson: Value(
          encodeCharacterColors(
            _characterColors,
            manualCharacterLines: _manualCharacterLines,
            lineTextOverrides: _lineTextOverrides,
            keepCastFrom: project.characterColorsJson,
          ),
        ),
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _onLineContextAction(
    ScriptLineContext line,
    ScriptContextAction action,
    ProjectSceneColors colorCtx,
  ) async {
    switch (action) {
      case ScriptContextAction.copy:
        await handleScriptContextCopy(line.lineText);
        if (mounted) {
          AppSnackBar.show(context, 'Texto copiado');
        }
      case ScriptContextAction.toNotebook:
        await _toNotebook(line);
      case ScriptContextAction.markAsCharacter:
        if (line.characterName != null &&
            line.characterName!.trim().isNotEmpty) {
          await _assignExistingCharacterToLine(
            line.lineText,
            line.characterName!,
          );
        } else {
          await _markLineAsCharacter(line.lineText);
        }
      case ScriptContextAction.editCharacterColor:
        if (line.characterName != null) {
          await _onCharacterTap(line.characterName!);
        }
      case ScriptContextAction.removeCharacterMark:
        setState(() {
          _manualCharacterLines.remove(line.lineText.trim());
        });
        await _persistCharacterColors();
      case ScriptContextAction.addOrEditScene:
        if (line.slugline != null) {
          await _onSluglineTap(line.slugline!, colorCtx);
        }
      case ScriptContextAction.addCharacterToScene:
        await _addCharacterToNearestScene(line);
      case ScriptContextAction.markAsSlugline:
        await _createSceneFromLine(line, colorCtx);
      case ScriptContextAction.editLineText:
        await _editScriptLine(line.lineText);
    }
  }

  /// El fragmento va a una página de la escena en la que está.
  Future<void> _toNotebook(ScriptLineContext line) async {
    final text = line.lineText.trim();
    if (text.isEmpty) return;
    final db = ref.read(databaseProvider);
    final at = line.charStartIndex ?? line.slugline?.startIndex;
    Scene? scene;
    if (at != null) {
      for (final s in await db.watchScenesForProject(widget.projectId).first) {
        final start = s.sourceStartIndex;
        if (start == null || start > at) continue;
        if (scene == null || start > scene.sourceStartIndex!) scene = s;
      }
    }
    if (!mounted) return;
    await startNotebookFromScript(
      context,
      db,
      widget.projectId,
      text: text,
      scene: scene,
    );
  }

  Future<void> _markLineAsCharacter(String lineText) async {
    final trimmed = lineText.trim();
    if (trimmed.isEmpty) return;

    final suggested =
        ScreenplayLineClassifier.parseCharacterName(trimmed) ??
        trimmed.toUpperCase();
    final name = await _promptCharacterName(suggested);
    if (name == null || name.trim().isEmpty) return;

    await _assignExistingCharacterToLine(trimmed, name);
  }

  Future<void> _assignExistingCharacterToLine(
    String lineText,
    String name,
  ) async {
    final trimmed = lineText.trim();
    if (trimmed.isEmpty) return;

    final key = characterColorKey(name);
    setState(() {
      _manualCharacterLines.add(trimmed);
      _characterColors.putIfAbsent(
        key,
        () => defaultSceneColorForIndex(_characterColors.length),
      );
    });
    await _persistCharacterColors();
  }

  Future<String?> _promptCharacterName(String initial) async {
    final palette = context.palette;
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text(
          'Nombre del personaje',
          style: AppTypography.titleLarge(palette),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(hintText: 'Ej. MARÍA'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(
              'Guardar',
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: palette.accent),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editScriptLine(String originalLine) async {
    final palette = context.palette;
    final trimmed = originalLine.trim();
    final controller = TextEditingController(
      text: _lineTextOverrides[trimmed] ?? trimmed,
    );
    final edited = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text('Editar línea', style: AppTypography.titleLarge(palette)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          minLines: 1,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(
              'Guardar',
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: palette.accent),
            ),
          ),
        ],
      ),
    );
    if (edited == null) return;

    setState(() {
      if (edited == trimmed) {
        _lineTextOverrides.remove(trimmed);
      } else {
        _lineTextOverrides[trimmed] = edited;
      }
    });
    await _persistCharacterColors();
  }

  int? _sceneIndexForCharIndex(int? charIndex) {
    if (charIndex == null || _scenes.isEmpty) return null;
    int? bestIndex;
    int? bestDistance;
    for (var i = 0; i < _scenes.length; i++) {
      final start = _scenes[i].sourceStartIndex;
      if (start == null || start > charIndex) continue;
      final distance = charIndex - start;
      if (bestDistance == null || distance < bestDistance) {
        bestDistance = distance;
        bestIndex = i;
      }
    }
    return bestIndex ?? (_scenes.isNotEmpty ? _scenes.length - 1 : null);
  }

  void _handleActiveCharIndex(int? charIndex) {
    final sceneIndex = _sceneIndexForCharIndex(charIndex);
    if (_activeSceneIndex != sceneIndex && mounted) {
      setState(() => _activeSceneIndex = sceneIndex);
    }
  }

  List<ScriptSceneIndexEntry> _buildSceneIndexEntries(
    ProjectSceneColors colorCtx,
  ) {
    return [
      for (var i = 0; i < _scenes.length; i++)
        ScriptSceneIndexEntry(
          sceneIndex: i,
          sourceStartIndex: _scenes[i].sourceStartIndex,
          scene: _scenes[i].data,
          accentColor: colorCtx.effective(
            shootSet: _scenes[i].data.shootSet,
            sceneColorOverride: _scenes[i].data.locationColor,
            locationSite: _scenes[i].data.locationSite,
          ),
        ),
    ];
  }

  Future<void> _openFullscreenReader(
    ProjectSceneColors colorCtx,
    Map<int, Color> slugColors,
  ) async {
    if (_loadedScript == null) return;
    await showScriptFullscreenReader(
      context: context,
      controller: _previewController,
      script: _loadedScript!,
      includedSceneStartIndices: _includedStartIndices,
      sceneColorsByStartIndex: slugColors,
      characterColorsByName: _characterColorMap,
      manualCharacterLines: _manualCharacterLines,
      lineTextOverrides: _lineTextOverrides,
      sceneIndexEntries: _buildSceneIndexEntries(colorCtx),
      onSplitScene: _splitWorkspaceScene,
      onSluglineTap: (slug) => _onSluglineTap(slug, colorCtx),
      onCharacterTap: _onCharacterTap,
      onLineContextAction: (line, action) =>
          _onLineContextAction(line, action, colorCtx),
      onActiveSceneIndexChanged: (index) {
        if (mounted) setState(() => _activeSceneIndex = index);
      },
      onEditScene: (index) => _editScene(index, colorCtx),
    );
  }

  Future<void> _scrollToScene(int index) async {
    final start = _scenes[index].sourceStartIndex;
    if (start == null) return;
    setState(() {
      _activeSceneIndex = index;
      _previewController.mode = ScriptPreviewMode.scanned;
    });
    await _previewController.scrollToSluglineStartIndex(start);
  }

  Widget _buildPreviewPanel(
    ProjectSceneColors colorCtx,
    Map<int, Color> slugColors,
  ) {
    return ScriptPreviewPanel(
      controller: _previewController,
      script: _loadedScript,
      includedSceneStartIndices: _includedStartIndices,
      sceneColorsByStartIndex: slugColors,
      characterColorsByName: _characterColorMap,
      manualCharacterLines: _manualCharacterLines,
      lineTextOverrides: _lineTextOverrides,
      existingCharacterNames: _characterColors.keys.toList(growable: false),
      onSluglineTap: (slug) => _onSluglineTap(slug, colorCtx),
      onCharacterTap: _onCharacterTap,
      onLineContextAction: (line, action) =>
          _onLineContextAction(line, action, colorCtx),
      onActiveCharIndexChanged: _handleActiveCharIndex,
      onFullscreenRequest: () => _openFullscreenReader(colorCtx, slugColors),
    );
  }

  Future<void> _addCharacterToNearestScene(ScriptLineContext line) async {
    final name =
        line.characterName ??
        ScreenplayLineClassifier.parseCharacterName(line.lineText) ??
        line.lineText.trim().toUpperCase();
    if (name.isEmpty) return;

    final sceneIndex = _sceneIndexForCharIndex(line.charStartIndex);
    if (sceneIndex == null) {
      if (mounted) {
        AppSnackBar.show(
          context,
          'Añade una escena antes de asignar personajes.',
        );
      }
      return;
    }

    final scene = _scenes[sceneIndex].data;
    if (scene.characters.any((c) => c.toUpperCase() == name.toUpperCase())) {
      if (mounted)
        AppSnackBar.show(context, '$name ya está en escena ${scene.number}.');
      return;
    }

    setState(() {
      _scenes[sceneIndex].data = scene.copyWith(
        characters: [...scene.characters, name.toUpperCase()],
      );
      final trimmed = line.lineText.trim();
      final key = characterColorKey(name);
      _manualCharacterLines.add(trimmed);
      _characterColors.putIfAbsent(
        key,
        () => defaultSceneColorForIndex(_characterColors.length),
      );
    });
    await _persistCharacterColors();
    if (mounted) {
      AppSnackBar.show(context, '$name añadido a escena ${scene.number}.');
    }
  }

  Future<void> _createSceneFromLine(
    ScriptLineContext line,
    ProjectSceneColors colorCtx,
  ) async {
    final slug = ScriptParser.tryParseSlugline(line.lineText, startIndex: 0);
    if (slug != null) {
      await _onSluglineTap(slug, colorCtx);
      return;
    }

    final palette = context.palette;
    final controller = TextEditingController(text: line.lineText.trim());
    final slugText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text(
          'Marcar como escena',
          style: AppTypography.titleLarge(palette),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'INT. LUGAR - DÍA'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(
              'Continuar',
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: palette.accent),
            ),
          ),
        ],
      ),
    );
    if (slugText == null || slugText.isEmpty) return;

    final parsed = ScriptParser.tryParseSlugline(slugText, startIndex: 0);
    if (parsed == null) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          'No se reconoce como slugline. Usa formato INT./EXT. LUGAR - DÍA/NOCHE.',
        );
      }
      return;
    }
    await _onSluglineTap(parsed, colorCtx);
  }

  Future<void> _onCharacterTap(String characterName) async {
    final key = characterColorKey(characterName);
    final currentHex = _characterColors[key];
    final result = await showCharacterColorSheet(
      context,
      characterName: characterName,
      currentHex: currentHex,
    );
    if (result == null) return;

    setState(() {
      _characterColors[key] = result;
    });
    await _persistCharacterColors();
  }

  Set<int> get _includedStartIndices => {
    for (final item in _scenes)
      if (item.sourceStartIndex != null) item.sourceStartIndex!,
  };

  ProjectSceneColors _colorContext(
    List<LocationBasePlan> locations,
    List<LocationSite> sites,
  ) {
    return ProjectSceneColors(
      locations: locations,
      sites: sites,
      pendingSetColors: _pendingSetColors,
    );
  }

  Map<int, Color> _sluglineColors(ProjectSceneColors ctx) {
    return ctx.colorsBySourceStartIndex(
      scenes: _scenes.map(
        (item) => (
          sourceStartIndex: item.sourceStartIndex,
          shootSet: item.data.shootSet,
          sceneColorOverride: item.data.locationColor,
          locationSite: item.data.locationSite,
        ),
      ),
    );
  }

  int _siteIndexForName(String locationSite) {
    final siteKey = locationSite.trim().toLowerCase();
    final order = <String>[];
    for (final item in _scenes) {
      final key = item.data.locationSite.trim().toLowerCase();
      if (!order.contains(key)) order.add(key);
    }
    final idx = order.indexOf(siteKey);
    return idx >= 0 ? idx : order.length;
  }

  void _applySetColor(String locationSite, String shootSet, String hex) {
    final key = setColorKey(locationSite, shootSet);
    _pendingSetColors[key] = hex;
    final setKey = shootSet.trim().toLowerCase();
    for (var i = 0; i < _scenes.length; i++) {
      final scene = _scenes[i].data;
      if (scene.shootSet.trim().toLowerCase() == setKey &&
          scene.locationSite.trim().toLowerCase() ==
              locationSite.trim().toLowerCase()) {
        _scenes[i].data = scene.copyWith(locationColor: null);
      }
    }
  }

  void _applyLocationColor(String locationSite, String baseHex) {
    final siteKey = locationSite.trim().toLowerCase();
    final setNames = <String>{};
    for (final item in _scenes) {
      if (item.data.locationSite.trim().toLowerCase() == siteKey) {
        setNames.add(item.data.shootSet);
      }
    }
    _pendingSetColors.addAll(
      pendingSetColorsForSite(
        locationSite: locationSite,
        setNames: setNames,
        siteIndex: _siteIndexForName(locationSite),
        baseHex: baseHex,
      ),
    );
    for (var i = 0; i < _scenes.length; i++) {
      if (_scenes[i].data.locationSite.trim().toLowerCase() == siteKey) {
        _scenes[i].data = _scenes[i].data.copyWith(locationColor: null);
      }
    }
  }

  void _handleSceneEditResult(
    ImportSceneEditResult result, {
    int? replaceIndex,
    int? sourceStartIndex,
  }) {
    NormalizedScene sceneData = result.scene;
    switch (result.colorScope) {
      case ColorEditScope.scene:
        sceneData = result.scene.copyWith(
          locationColor: persistSceneColor(result.setColor),
        );
      case ColorEditScope.set:
        _applySetColor(
          result.scene.locationSite,
          result.scene.shootSet,
          result.setColor,
        );
        sceneData = result.scene.copyWith(locationColor: null);
      case ColorEditScope.location:
        _applyLocationColor(result.scene.locationSite, result.setColor);
        sceneData = result.scene.copyWith(locationColor: null);
    }

    if (replaceIndex != null) {
      _scenes[replaceIndex].data = sceneData.copyWith(number: replaceIndex + 1);
      _renumberScenes();
    } else {
      _insertScene(sceneData, sourceStartIndex: sourceStartIndex);
    }
  }

  Future<void> _pickAndProcess({bool detectScenes = true}) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'docx', 'txt', 'fountain', 'fdx'],
    );
    if (result == null || result.files.single.path == null) return;

    await _processScriptAtPath(
      result.files.single.path!,
      detectScenes: detectScenes,
    );
  }

  Future<void> _pickAndReplaceScript() async {
    await _pickAndProcess(detectScenes: false);
  }

  Future<void> _rescanScript() async {
    if (_loadedScript == null) return;

    if (_scenes.isNotEmpty && mounted) {
      final palette = context.palette;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: palette.surfaceElevated,
          title: Text(
            'Detectar escenas de nuevo',
            style: AppTypography.titleLarge(palette),
          ),
          content: Text(
            'La detección automática sustituirá la lista actual de escenas. '
            'El guion de referencia no cambia; puedes seguir editando escenas '
            'manualmente después.',
            style: AppTypography.bodyLarge(palette),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                'Detectar',
                style: AppTypography.bodyMedium(
                  palette,
                ).copyWith(color: palette.accent),
              ),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    await _processScriptAtPath(_loadedScript!.path, detectScenes: true);
  }

  Future<void> _processScriptAtPath(
    String path, {
    required bool detectScenes,
  }) async {
    setState(() {
      _loading = true;
      _status = 'Leyendo guion...';
    });

    try {
      final loaded = await ScriptFileReader.load(path);
      await _persistScriptReference(path, loaded);

      if (!detectScenes) {
        setState(() {
          _syncCharacterColorsFromScript(loaded.parseText);
          _status =
              'Guion de referencia actualizado. Las escenas del proyecto se mantienen.';
          _loading = false;
        });
        await _persistCharacterColors();
        return;
      }

      final sluglines = ScriptParser.parse(loaded.parseText);

      if (sluglines.isEmpty) {
        setState(() {
          if (detectScenes) _scenes.clear();
          _loading = false;
          _status =
              'No se encontraron escenas. Revisa el guion o añádelas manualmente.';
        });
        return;
      }

      setState(() => _status = 'Detectando escenas (${sluglines.length})...');

      final charactersByStart =
          ScriptCharacterExtractor.extractBySlugStartIndex(
            loaded.parseText,
            sluglines,
          );

      final scenes = sluglines.map(NormalizedScene.fromRaw).toList();
      final scenesWithCharacters = ScriptCharacterExtractor.attachToScenes(
        scenes,
        sluglines,
        charactersByStart,
      );

      setState(() {
        _setScenesFromNormalized(scenesWithCharacters, sluglines: sluglines);
        _syncCharacterColorsFromScript(loaded.parseText);
        _status = 'Detectadas ${scenesWithCharacters.length} escenas.';
        _loading = false;
      });
      await _persistCharacterColors();
    } catch (e) {
      setState(() {
        _loading = false;
        _status = userFriendlyError(e);
      });
    }
  }

  void _renumberScenes() {
    for (var i = 0; i < _scenes.length; i++) {
      _scenes[i].data = _scenes[i].data.copyWith(number: i + 1);
    }
  }

  void _onReorderItem(int oldIndex, int newIndex) {
    setState(() {
      final item = _scenes.removeAt(oldIndex);
      _scenes.insert(newIndex, item);
      _renumberScenes();
    });
  }

  int _scenesInSetCount(String shootSet) {
    final key = shootSet.trim().toLowerCase();
    return _scenes
        .where((s) => s.data.shootSet.trim().toLowerCase() == key)
        .length;
  }

  int _setsInSiteCount(String locationSite) {
    final key = locationSite.trim().toLowerCase();
    final sets = <String>{};
    for (final item in _scenes) {
      if (item.data.locationSite.trim().toLowerCase() == key) {
        sets.add(item.data.shootSet.trim().toLowerCase());
      }
    }
    return sets.length;
  }

  Future<void> _onSluglineTap(
    RawSlugline slug,
    ProjectSceneColors colorCtx,
  ) async {
    final existingIndex = _scenes.indexWhere(
      (s) => s.sourceStartIndex == slug.startIndex,
    );
    if (existingIndex >= 0) {
      await _editScene(existingIndex, colorCtx);
      return;
    }

    final nextNumber = slug.scriptNumber ?? _scenes.length + 1;
    var prefilled = NormalizedScene.fromRaw(slug.copyWith(number: nextNumber));
    if (_loadedScript != null) {
      final charactersByStart =
          ScriptCharacterExtractor.extractBySlugStartIndex(
            _loadedScript!.parseText,
            [slug],
          );
      prefilled = prefilled.copyWith(
        characters: charactersByStart[slug.startIndex] ?? const [],
      );
    }

    final result = await showImportSceneSheet(
      context,
      projectId: widget.projectId,
      scene: prefilled,
      nextNumber: nextNumber,
      colorContext: colorCtx,
      scenesInSet: _scenesInSetCount(prefilled.shootSet),
      setsInSite: _setsInSiteCount(prefilled.locationSite),
    );
    if (result == null) return;

    setState(
      () => _handleSceneEditResult(result, sourceStartIndex: slug.startIndex),
    );
  }

  void _insertScene(NormalizedScene scene, {int? sourceStartIndex}) {
    final item = _SceneListItem.from(scene, sourceStartIndex: sourceStartIndex);
    var insertAt = _scenes.length;
    for (var i = 0; i < _scenes.length; i++) {
      if (scene.number < _scenes[i].data.number) {
        insertAt = i;
        break;
      }
    }
    _scenes.insert(insertAt, item);
    _renumberScenes();
  }

  Future<void> _addScene(ProjectSceneColors colorCtx) async {
    final result = await showImportSceneSheet(
      context,
      projectId: widget.projectId,
      nextNumber: _scenes.length + 1,
      colorContext: colorCtx,
    );
    if (result == null) return;
    setState(() => _handleSceneEditResult(result));
  }

  Future<void> _editScene(int index, ProjectSceneColors colorCtx) async {
    final data = _scenes[index].data;
    final result = await showImportSceneSheet(
      context,
      projectId: widget.projectId,
      scene: data,
      nextNumber: data.number,
      colorContext: colorCtx,
      scenesInSet: _scenesInSetCount(data.shootSet),
      setsInSite: _setsInSiteCount(data.locationSite),
    );
    if (result == null) return;
    setState(() => _handleSceneEditResult(result, replaceIndex: index));
  }

  Future<void> _deleteScene(int index) async {
    final palette = context.palette;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text(
          'Eliminar escena',
          style: AppTypography.titleLarge(palette),
        ),
        content: Text(
          '¿Quitar esta escena de la lista de importación?',
          style: AppTypography.bodyLarge(palette),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Eliminar',
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: palette.error),
            ),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() {
      _scenes.removeAt(index);
      _renumberScenes();
    });
  }

  Future<void> _syncScenes() async {
    if (_scenes.isEmpty) return;

    final db = ref.read(databaseProvider);
    final texts = sceneTextsFromScript(_loadedScript?.parseText ?? '', [
      for (final item in _scenes) item.sourceStartIndex,
    ]);
    final items = <WorkspaceScene>[
      for (var i = 0; i < _scenes.length; i++)
        (
          intExt: _scenes[i].data.intExt,
          dayNight: _scenes[i].data.dayNight,
          location: _scenes[i].data.location,
          shootSet: _scenes[i].data.shootSet,
          locationSite: _scenes[i].data.locationSite,
          name: _scenes[i].data.name,
          description: _scenes[i].data.description,
          locationColor: _scenes[i].data.locationColor,
          charactersJson: encodeSceneCharacters(_scenes[i].data.characters),
          sourceStartIndex: _scenes[i].sourceStartIndex,
          sceneText: texts[i],
        ),
    ];

    // Con escenas ya en el proyecto, se enseña qué va a cambiar antes de
    // tocar nada; un guion sin cambios de escenas pasa directo.
    List<int?>? links;
    if (_projectHasSyncedScenes) {
      final match = await db.planScriptUpdate(widget.projectId, items);
      if (!mounted) return;
      if (!match.isTrivial) {
        final existing = await db.watchScenesForProject(widget.projectId).first;
        final shots = await db.getShotsForProject(widget.projectId);
        if (!mounted) return;
        final shotCounts = <int, int>{};
        for (final shot in shots) {
          shotCounts[shot.sceneId] = (shotCounts[shot.sceneId] ?? 0) + 1;
        }
        links = await showScriptUpdateReview(
          context,
          match: match,
          incoming: items,
          existing: existing,
          shotCounts: shotCounts,
        );
        if (links == null) return;
      }
    }

    setState(() => _loading = true);

    try {
      await db.syncScenesFromWorkspace(widget.projectId, items, links: links);
      _syncPendingColorsFromScenes();
      final siteBySetKey = {
        for (final item in _scenes)
          setColorKey(item.data.locationSite, item.data.shootSet): item
              .data
              .locationSite
              .trim(),
      };
      await db.syncSetColorsFromWorkspace(
        widget.projectId,
        Map.from(_pendingSetColors),
        siteBySetKey,
      );
      await db.syncLocationsFromScenes(widget.projectId);

      if (!mounted) return;
      setState(() {
        _loading = false;
        _projectHasSyncedScenes = true;
        _status =
            '${_scenes.length} escenas sincronizadas con el guion técnico.';
      });

      AppSnackBar.show(context, 'Guion técnico actualizado.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      AppSnackBar.show(context, userFriendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasScript = _loadedScript != null;
    final db = ref.watch(databaseProvider);

    if (_initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return StreamBuilder<List<LocationSite>>(
      stream: db.watchSitesForProject(widget.projectId),
      builder: (context, siteSnap) {
        return StreamBuilder<List<LocationBasePlan>>(
          stream: db.watchLocationsForProject(widget.projectId),
          builder: (context, locSnap) {
            final colorCtx = _colorContext(
              locSnap.data ?? [],
              siteSnap.data ?? [],
            );
            final slugColors = _sluglineColors(colorCtx);

            return Scaffold(
              appBar: AppBar(
                backgroundColor: palette.surface,
                title: Text(
                  'Guion literario',
                  style: AppTypography.titleLarge(palette),
                ),
                actions: [
                  if (_projectHasSyncedScenes)
                    TextButton.icon(
                      onPressed: () async {
                        final db = ref.read(databaseProvider);
                        final doc =
                            await ShootDocumentImportActions.pickDocument(
                              context,
                              db,
                              widget.projectId,
                              title: 'Añadir escenas al documento',
                            );
                        if (doc == null || !context.mounted) return;
                        final companions = await ShootDocumentComposer.compose(
                          db: db,
                          projectId: widget.projectId,
                          template: ShootDocumentTemplate.narrativeScenes,
                        );
                        var order = await ShootDocumentService.nextSortOrder(
                          db,
                          doc.id,
                        );
                        for (final c in companions) {
                          await db.insertShootDocumentBlock(
                            c.copyWith(
                              documentId: Value(doc.id),
                              sortOrder: Value(order++),
                            ),
                          );
                        }
                        if (!context.mounted) return;
                        AppSnackBar.show(
                          context,
                          'Escenas añadidas a «${doc.name}»',
                        );
                      },
                      icon: Icon(
                        Icons.description_outlined,
                        color: palette.accent,
                        size: 18,
                      ),
                      label: Text(
                        'Al documento',
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.accent),
                      ),
                    ),
                  if (_projectHasSyncedScenes)
                    TextButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TechnicalScriptScreen(
                            projectId: widget.projectId,
                          ),
                        ),
                      ),
                      icon: Icon(
                        Icons.table_rows,
                        color: palette.accent,
                        size: 18,
                      ),
                      label: Text(
                        'Guion técnico',
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.accent),
                      ),
                    ),
                ],
              ),
              body: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= AppLayout.wideBreakpoint;

                  if (!hasScript) {
                    return _buildPickerState(palette, colorCtx, slugColors);
                  }

                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: 11,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border(
                                right: BorderSide(color: palette.divider),
                              ),
                            ),
                            child: _buildPreviewPanel(colorCtx, slugColors),
                          ),
                        ),
                        Expanded(
                          flex: 9,
                          child: _buildScenesPanel(palette, colorCtx),
                        ),
                      ],
                    );
                  }

                  return DefaultTabController(
                    length: 2,
                    child: Column(
                      children: [
                        TabBar(
                          labelColor: palette.accent,
                          unselectedLabelColor: palette.textSecondary,
                          indicatorColor: palette.accent,
                          tabs: const [
                            Tab(text: 'Guion de referencia'),
                            Tab(text: 'Escenas del proyecto'),
                          ],
                        ),
                        Expanded(
                          child: TabBarView(
                            children: [
                              _buildPreviewPanel(colorCtx, slugColors),
                              _buildScenesPanel(palette, colorCtx),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPickerState(
    AppPalette palette,
    ProjectSceneColors colorCtx,
    Map<int, Color> slugColors,
  ) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _buildPreviewPanel(colorCtx, slugColors)),
          const SizedBox(height: AppSpacing.lg),
          AppButton(
            label: 'Seleccionar guion (PDF, Word, TXT, Fountain)',
            icon: Icons.upload_file,
            onTap: _loading ? null : _pickAndProcess,
            loading: _loading,
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Text(_status, style: AppTypography.bodyMedium(palette)),
          ],
        ],
      ),
    );
  }

  Widget _buildScenesPanel(AppPalette palette, ProjectSceneColors colorCtx) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppButton(
            label: 'Cambiar guion',
            icon: Icons.upload_file,
            variant: AppButtonVariant.secondary,
            onTap: _loading ? null : _pickAndReplaceScript,
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  _loadedScript?.fileName ?? '',
                  style: AppTypography.bodyMedium(palette),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              AppButton(
                label: 'Detectar escenas',
                icon: Icons.refresh,
                variant: AppButtonVariant.secondary,
                onTap: _loading ? null : _rescanScript,
                loading: _loading,
              ),
            ],
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(_status, style: AppTypography.bodyMedium(palette)),
          ],
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Expanded(
                child: Text(
                  _scenes.isEmpty ? 'Sin escenas' : '${_scenes.length} escenas',
                  style: AppTypography.titleMedium(palette),
                ),
              ),
              TextButton.icon(
                onPressed: _loading ? null : () => _addScene(colorCtx),
                icon: Icon(Icons.add, color: palette.accent, size: 18),
                label: Text(
                  'Añadir escena',
                  style: AppTypography.label(
                    palette,
                  ).copyWith(color: palette.accent),
                ),
              ),
            ],
          ),
          if (_scenes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Este orden es el del guion técnico. La escena que se está '
              'leyendo en el guion va resaltada; toca una para ir a ella.',
              style: AppTypography.caption(palette),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _sceneSearch,
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: palette.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: 'Buscar por número, lugar o personaje',
                suffixIcon: _sceneSearch.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Borrar',
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () => setState(_sceneSearch.clear),
                      ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Expanded(
            child: _scenes.isEmpty
                ? Center(
                    child: Text(
                      'Consulta el guion (Original o Escaneado) y pulsa escenas '
                      'o personajes para marcarlos. «Detectar escenas» es solo una ayuda.',
                      style: AppTypography.bodyMedium(palette),
                      textAlign: TextAlign.center,
                    ),
                  )
                : _sceneSearch.text.trim().isNotEmpty
                ? Builder(
                    builder: (context) {
                      final found = _matchingSceneIndexes();
                      if (found.isEmpty) {
                        return Center(
                          child: Text(
                            'Ninguna escena coincide.',
                            style: AppTypography.bodyMedium(palette),
                          ),
                        );
                      }
                      // Con el filtro puesto no se reordena.
                      return ListView(
                        children: [
                          for (final i in found)
                            _sceneCard(
                              palette,
                              colorCtx,
                              i,
                              key: ValueKey(_scenes[i].id),
                              draggable: false,
                            ),
                        ],
                      );
                    },
                  )
                : SafeReorderableColumn(
                    overlayHandle: false,
                    itemCount: _scenes.length,
                    keyOf: (i) => ValueKey(_scenes[i].id),
                    onReorder: _onReorderItem,
                    itemBuilder: (context, i) => _sceneCard(
                      palette,
                      colorCtx,
                      i,
                      key: ValueKey(_scenes[i].id),
                    ),
                  ),
          ),
          if (_scenes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            AppButton(
              label: _projectHasSyncedScenes
                  ? 'Sincronizar ${_scenes.length} escenas'
                  : 'Importar ${_scenes.length} escenas',
              icon: Icons.sync,
              onTap: _syncScenes,
              loading: _loading,
            ),
          ],
        ],
      ),
    );
  }

  /// Escenas que coinciden con el buscador, por número, lugar o personaje.
  List<int> _matchingSceneIndexes() {
    final q = _sceneSearch.text.trim().toLowerCase();
    return [
      for (var i = 0; i < _scenes.length; i++)
        if ([
          '${_scenes[i].data.number}',
          _scenes[i].data.location,
          _scenes[i].data.shootSet,
          _scenes[i].data.locationSite,
          _scenes[i].data.name ?? '',
          ..._scenes[i].data.characters,
        ].any((text) => text.toLowerCase().contains(q)))
          i,
    ];
  }

  Widget _sceneCard(
    AppPalette palette,
    ProjectSceneColors colorCtx,
    int i, {
    required Key key,
    bool draggable = true,
  }) {
    final s = _scenes[i].data;
    final color = colorCtx.effective(
      shootSet: s.shootSet,
      sceneColorOverride: s.locationColor,
      locationSite: s.locationSite,
    );

    final active = i == _activeSceneIndex;
    return Container(
      key: key,
      foregroundDecoration: active
          ? BoxDecoration(
              border: Border.all(color: palette.accent, width: 1.5),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: AppCard(
        child: InkWell(
          onTap: _scenes[i].sourceStartIndex != null
              ? () => _scrollToScene(i)
              : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (draggable)
                Builder(
                  builder: (context) =>
                      SafeReorderableColumn.handle(context, i),
                ),
              Container(
                width: 4,
                height: 44,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Text(
                '${s.number}.',
                style: AppTypography.mono(
                  palette,
                ).copyWith(color: palette.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (s.name != null &&
                        s.name!.trim().isNotEmpty &&
                        !isAutoGeneratedSceneName(
                          name: s.name,
                          intExt: s.intExt,
                          dayNight: s.dayNight,
                          location: s.location,
                        )) ...[
                      Text(s.name!, style: AppTypography.label(palette)),
                      const SizedBox(height: 2),
                    ],
                    SceneMetaDisplay(
                      intExt: s.intExt,
                      dayNight: s.dayNight,
                      location: s.location,
                      style: AppTypography.bodyLarge(palette),
                    ),
                    if (s.shootSet != s.location ||
                        s.locationSite != s.shootSet)
                      Text(
                        '${s.locationSite} › ${s.shootSet}',
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.accent),
                      ),
                    if (s.characters.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      SceneCharacterChips(
                        characters: s.characters,
                        palette: palette,
                        compact: true,
                        characterColors: _characterColorMap,
                      ),
                    ],
                    if (s.description != null && s.description!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        s.description!,
                        style: AppTypography.caption(palette),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (_scenes[i].sourceStartIndex != null)
                IconButton(
                  tooltip: 'Ir al guion',
                  icon: Icon(
                    Icons.my_location_outlined,
                    color: palette.accent,
                    size: 18,
                  ),
                  onPressed: () => _scrollToScene(i),
                ),
              IconButton(
                tooltip: 'Editar',
                icon: Icon(
                  Icons.edit_outlined,
                  color: palette.textSecondary,
                  size: 18,
                ),
                onPressed: () => _editScene(i, colorCtx),
              ),
              IconButton(
                tooltip: 'Eliminar',
                icon: Icon(
                  Icons.delete_outline,
                  color: palette.error,
                  size: 18,
                ),
                onPressed: () => _deleteScene(i),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
