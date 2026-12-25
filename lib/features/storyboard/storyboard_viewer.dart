import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/sync/editing_guard.dart';
import '../../core/cloud/read_only_project.dart';
import '../../core/sync/live_editing_scope.dart';
import '../../core/sync/realtime_hub.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_layout.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/stable_stream_builder.dart';
import '../../core/utils/clipboard_image_reader.dart';
import '../../core/utils/platform_keys.dart';
import '../../core/utils/scene_format.dart';
import '../../core/utils/shot_reference_import.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../shared/history/edit_history.dart';
import '../../shared/history/shot_edits.dart';
import '../../shared/rich_text/script_markup.dart';
import '../../shared/shot_images/shot_image_menu.dart';
import '../camera_plan/camera_plan_grouping.dart';
import '../shots/shot_params_editor.dart';
import 'shot_frames_export_sheet.dart';
import '../camera_plan/shot_create.dart';

/// Abre el visor del storyboard en [shot]: los planos del proyecto uno a
/// uno, en orden de guion.
Future<void> showStoryboardViewer(
  BuildContext context, {
  required int projectId,
  required Shot shot,
  void Function(Shot shot)? onMore,
}) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => StoryboardViewer(
        projectId: projectId,
        initialShotId: shot.id,
        onMore: onMore,
      ),
    ),
  );
}

/// Los planos en orden de guion: por escena y, dentro, por su orden.
List<({Scene scene, Shot shot})> storyboardSequence(
  List<Scene> scenes,
  List<Shot> shots,
) {
  final byScene = <int, List<Shot>>{};
  for (final shot in shots) {
    byScene.putIfAbsent(shot.sceneId, () => []).add(shot);
  }
  return [
    for (final scene in scenesInScriptOrder(scenes))
      for (final shot
          in (byScene[scene.id] ?? const <Shot>[]).toList()..sort((a, b) {
            final byOrder = a.sortOrder.compareTo(b.sortOrder);
            return byOrder != 0 ? byOrder : a.number.compareTo(b.number);
          }))
        (scene: scene, shot: shot),
  ];
}

/// Añade un plano al final de [scene]; [shots] son los que ya tiene.
Future<int> createStoryboardShot(
  AppDatabase db,
  Scene scene,
  List<Shot> shots, {
  String? title,
}) => createShotInScene(db, scene, shots, title: title);

/// Visor del storyboard. La barra de arriba es fija (título del plano y
/// «Cerrar»), y las flechas pasan de un plano al siguiente.
class StoryboardViewer extends ConsumerStatefulWidget {
  final int projectId;
  final int initialShotId;

  /// Más acciones del plano (exportar, documento de rodaje…).
  final void Function(Shot shot)? onMore;

  const StoryboardViewer({
    super.key,
    required this.projectId,
    required this.initialShotId,
    this.onMore,
  });

  @override
  ConsumerState<StoryboardViewer> createState() => _StoryboardViewerState();
}

class _StoryboardViewerState extends ConsumerState<StoryboardViewer> {
  late int _shotId = widget.initialShotId;

  /// Imagen elegida en la tira del plano; nula = la principal.
  String? _picked;

  void _go(List<({Scene scene, Shot shot})> sequence, int delta) {
    final index = sequence.indexWhere((e) => e.shot.id == _shotId);
    final next = index + delta;
    if (index < 0 || next < 0 || next >= sequence.length) return;
    setState(() {
      _shotId = sequence[next].shot.id;
      _picked = null;
    });
  }

  /// Crea un plano al final de la escena que se está viendo y salta a él:
  /// queda listo para ponerle título e imagen, y ya está en el guion técnico.
  Future<void> _newShot(
    Scene scene,
    List<({Scene scene, Shot shot})> sequence,
  ) async {
    final id = await createStoryboardShot(ref.read(databaseProvider), scene, [
      for (final e in sequence)
        if (e.scene.id == scene.id) e.shot,
    ]);
    if (!mounted) return;
    setState(() {
      _shotId = id;
      _picked = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    return StableStreamBuilder<List<Scene>>(
      streamKey: (db, widget.projectId),
      stream: () => db.watchScenesForProject(widget.projectId),
      builder: (context, scenes) => StableStreamBuilder<List<Shot>>(
        streamKey: (db, widget.projectId),
        stream: () => db.watchShotsForProject(widget.projectId),
        builder: (context, shots) {
          if (!scenes.hasData || !shots.hasData) {
            return const Scaffold(
              backgroundColor: Colors.black,
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return _page(storyboardSequence(scenes.data!, shots.data!));
        },
      ),
    );
  }

  Widget _page(List<({Scene scene, Shot shot})> sequence) {
    final palette = context.palette;
    var index = sequence.indexWhere((e) => e.shot.id == _shotId);
    if (index < 0) {
      // El plano ya no existe: se cierra.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return const Scaffold(backgroundColor: Colors.black);
    }
    final (:scene, :shot) = sequence[index];
    final db = ref.read(databaseProvider);
    // Otro equipo edita este plano: aquí no se toca hasta que termine.
    final peer = ref.watch(
      liveEditingProvider.select((l) => l.holderOf(shot.uid)?.label),
    );
    final readOnly = ref.watchReadOnly(shot.projectId);
    // Por qué no se toca, o nulo si se puede.
    final locked = readOnly
        ? readOnlyLabel
        : (peer == null ? null : 'Editando en $peer');

    if (AppLayout.isCompact(context)) {
      return LiveEditingScope(
        child: _compactPage(
          sequence,
          index,
          scene,
          shot,
          locked,
          readOnly: readOnly,
        ),
      );
    }

    return LiveEditingScope(
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _go(sequence, -1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _go(sequence, 1),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: SafeArea(
              child: Column(
                children: [
                  // Barra fija: nada de lo de abajo se le pone encima.
                  Container(
                    color: palette.surfaceElevated,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Esc ${scene.label} · Plano ${shot.number}',
                                  style: AppTypography.titleMedium(palette),
                                ),
                                Text(
                                  '${locationFromCanonical(scene.locationCanonical)}'
                                  ' · ${index + 1} de ${sequence.length}',
                                  style: AppTypography.caption(palette),
                                ),
                              ],
                            ),
                            const SizedBox(width: AppSpacing.lg),
                            if (locked != null) ...[
                              const Icon(
                                Icons.lock_outline,
                                size: 16,
                                color: Color(0xFF7F77DD),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                locked,
                                style: AppTypography.caption(
                                  palette,
                                ).copyWith(color: const Color(0xFF7F77DD)),
                              ),
                              const SizedBox(width: AppSpacing.sm),
                            ],
                            // A la derecha; si no caben (iPad en vertical),
                            // se deslizan en vez de desbordar.
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  reverse: true,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(width: AppSpacing.md),
                                      TextButton.icon(
                                        onPressed: locked != null
                                            ? null
                                            : () async {
                                                // Dibujando o cambiando la imagen, el plano
                                                // sale bloqueado en los demás equipos.
                                                final live = ref.read(
                                                  liveEditingProvider,
                                                );
                                                live.focusShot(shot.uid);
                                                await _openImageMenu(shot);
                                                live.blurShot(shot.uid);
                                              },
                                        icon: const Icon(
                                          Icons.image_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('Imagen'),
                                      ),
                                      if (_shownPath(shot)
                                          case final path?) ...[
                                        TextButton.icon(
                                          onPressed: () => _copyImage(path),
                                          icon: const Icon(
                                            Icons.content_copy,
                                            size: 18,
                                          ),
                                          label: const Text('Copiar'),
                                        ),
                                        TextButton.icon(
                                          onPressed: locked != null
                                              ? null
                                              : () => _removeImage(shot, path),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                          ),
                                          label: const Text('Quitar'),
                                        ),
                                      ],
                                      TextButton.icon(
                                        onPressed: locked != null
                                            ? null
                                            : () => showShotParamsSheet(
                                                context,
                                                shot,
                                              ),
                                        icon: const Icon(Icons.tune, size: 18),
                                        label: const Text('Datos'),
                                      ),
                                      TextButton.icon(
                                        onPressed: () =>
                                            showShotFramesExportSheet(
                                              context,
                                              scene: scene,
                                              shot: shot,
                                            ),
                                        icon: const Icon(
                                          Icons.ios_share,
                                          size: 18,
                                        ),
                                        label: const Text('Exportar'),
                                      ),
                                      TextButton.icon(
                                        onPressed: readOnly
                                            ? null
                                            : () => _newShot(scene, sequence),
                                        icon: const Icon(Icons.add, size: 18),
                                        label: const Text('Plano nuevo'),
                                      ),
                                      if (widget.onMore != null && !readOnly)
                                        IconButton(
                                          tooltip: 'Más opciones del plano',
                                          icon: const Icon(Icons.more_horiz),
                                          onPressed: () => widget.onMore!(shot),
                                        ),
                                      const SizedBox(width: AppSpacing.sm),
                                      FilledButton.tonalIcon(
                                        onPressed: () =>
                                            Navigator.of(context).maybePop(),
                                        icon: const Icon(Icons.close, size: 18),
                                        label: const Text('Cerrar'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        // El nombre del plano, en su línea y a todo lo ancho:
                        // entre los botones no se leía en el iPad.
                        IgnorePointer(
                          ignoring: locked != null,
                          child: _TitleField(
                            key: ValueKey('titulo_${shot.id}'),
                            large: true,
                            initial: scriptMarkupToPlain(shot.framing),
                            // Escribiendo el título, el plano sale bloqueado en
                            // los demás equipos.
                            onFocusChanged: (focused) {
                              final live = ref.read(liveEditingProvider);
                              focused
                                  ? live.focusShot(shot.uid)
                                  : live.blurShot(shot.uid);
                            },
                            onChanged: (text) => db.updateShotFields(
                              shot.id,
                              ShotsCompanion(
                                framing: Value(text.isEmpty ? null : text),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        _arrow(
                          'Plano anterior (←)',
                          Icons.chevron_left,
                          index > 0 ? () => _go(sequence, -1) : null,
                        ),
                        Expanded(child: _image(shot)),
                        _arrow(
                          'Plano siguiente (→)',
                          Icons.chevron_right,
                          index < sequence.length - 1
                              ? () => _go(sequence, 1)
                              : null,
                        ),
                      ],
                    ),
                  ),
                  _strip(shot),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  final _zoom = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  /// El visor en el iPhone (IP.2.2): barra corta con menú, la imagen a lo
  /// ancho (deslizar para pasar de plano, pellizcar para ampliar) y debajo
  /// la ficha del plano.
  Widget _compactPage(
    List<({Scene scene, Shot shot})> sequence,
    int index,
    Scene scene,
    Shot shot,
    String? locked, {
    required bool readOnly,
  }) {
    final palette = context.palette;
    final db = ref.read(databaseProvider);
    final body = AppTypography.bodyMedium(
      palette,
    ).copyWith(color: palette.textPrimary);
    final optics = [
      shot.lens,
      shot.angle,
      shot.movement,
      shot.fStop,
    ].where((v) => v != null && v.trim().isNotEmpty).join(' · ');
    void go(int delta) {
      _zoom.value = Matrix4.identity();
      _zoomed = false;
      _go(sequence, delta);
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: palette.surfaceElevated,
        titleSpacing: AppSpacing.md,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Esc ${scene.label} · Plano ${shot.number}',
              style: AppTypography.titleMedium(palette),
            ),
            Text(
              '${index + 1} de ${sequence.length}',
              style: AppTypography.caption(palette),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Más',
            onSelected: (v) async {
              switch (v) {
                case 'image':
                  await _openImageMenu(shot);
                case 'params':
                  await showShotParamsSheet(context, shot);
                case 'export':
                  await showShotFramesExportSheet(
                    context,
                    scene: scene,
                    shot: shot,
                  );
                case 'new':
                  await _newShot(scene, sequence);
                case 'more':
                  widget.onMore?.call(shot);
              }
            },
            itemBuilder: (_) => [
              if (locked == null)
                const PopupMenuItem(value: 'params', child: Text('Datos')),
              if (locked == null)
                const PopupMenuItem(value: 'image', child: Text('Imagen')),
              const PopupMenuItem(value: 'export', child: Text('Exportar')),
              if (!readOnly)
                const PopupMenuItem(value: 'new', child: Text('Plano nuevo')),
              if (widget.onMore != null && !readOnly)
                const PopupMenuItem(value: 'more', child: Text('Más opciones')),
            ],
          ),
          IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          children: [
            GestureDetector(
              // Sin ampliar, deslizar pasa de plano; ampliada, se mueve.
              onHorizontalDragEnd: _zoomed
                  ? null
                  : (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v < -200) go(1);
                      if (v > 200) go(-1);
                    },
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _compactImage(shot),
              ),
            ),
            _strip(shot),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppLayout.gutter(context),
                vertical: AppSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    locationFromCanonical(scene.locationCanonical),
                    style: AppTypography.caption(palette),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  IgnorePointer(
                    ignoring: locked != null,
                    child: _TitleField(
                      key: ValueKey('titulo_${shot.id}'),
                      initial: scriptMarkupToPlain(shot.framing),
                      onFocusChanged: (focused) {
                        final live = ref.read(liveEditingProvider);
                        focused
                            ? live.focusShot(shot.uid)
                            : live.blurShot(shot.uid);
                      },
                      onChanged: (text) => db.updateShotFields(
                        shot.id,
                        ShotsCompanion(
                          framing: Value(text.isEmpty ? null : text),
                        ),
                      ),
                    ),
                  ),
                  if (locked != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        locked,
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: const Color(0xFF7F77DD)),
                      ),
                    ),
                  if (optics.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(optics, style: AppTypography.mono(palette)),
                  ],
                  if ((shot.action ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(scriptMarkupToPlain(shot.action), style: body),
                  ],
                  if ((shot.notes ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      scriptMarkupToPlain(shot.notes),
                      style: AppTypography.caption(palette),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: index > 0 ? () => go(-1) : null,
                          icon: const Icon(Icons.chevron_left),
                          label: const Text('Anterior'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: index < sequence.length - 1
                              ? () => go(1)
                              : null,
                          icon: const Icon(Icons.chevron_right),
                          label: const Text('Siguiente'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// La imagen que se ve ahora del plano, si la hay.
  String? _shownPath(Shot shot) {
    final path = _picked ?? storyboardImageOf(shot);
    return path != null && File(path).existsSync() ? path : null;
  }

  /// Tras el menú, la miniatura elegida puede ya no existir en el plano: se
  /// vuelve a la imagen que le corresponde.
  Future<void> _openImageMenu(Shot shot) async {
    await showShotImageMenu(context, shot, target: ShotImageTarget.storyboard);
    if (mounted) setState(() => _picked = null);
  }

  Future<void> _copyImage(String path) async {
    final done = await ClipboardImageReader.copyImageFile(path);
    if (!mounted) return;
    AppSnackBar.show(
      context,
      done
          ? 'Imagen copiada. Pégala con ${modKey}V sobre otra casilla.'
          : 'No se ha podido copiar la imagen.',
    );
  }

  Future<void> _removeImage(Shot shot, String path) async {
    final db = ref.read(databaseProvider);
    await recordShotImages(
      db,
      ref.read(editHistoryProvider),
      shot.id,
      () async {
        final current = await db.getShotById(shot.id) ?? shot;
        await removeVisibleShotImage(db: db, shot: current, path: path);
      },
      label: 'quitar imagen del plano',
    );
    if (mounted) setState(() => _picked = null);
  }

  Widget _compactImage(Shot shot) {
    final path = _shownPath(shot);
    if (path == null) return _image(shot);
    return InteractiveViewer(
      transformationController: _zoom,
      minScale: 1,
      maxScale: 4,
      panEnabled: _zoomed,
      onInteractionEnd: (_) {
        final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
        if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
      },
      child: Center(
        child: Image.file(File(path), fit: BoxFit.contain, cacheWidth: 1600),
      ),
    );
  }

  Widget _arrow(String tooltip, IconData icon, VoidCallback? onPressed) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: IconButton.filledTonal(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 28),
      ),
    );
  }

  Widget _image(Shot shot) {
    final palette = context.palette;
    final path = _shownPath(shot);
    if (path == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.add_photo_alternate_outlined,
              size: 48,
              color: palette.textTertiary,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Este plano aún no tiene imagen',
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: Colors.white70),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              onPressed: () => _openImageMenu(shot),
              icon: const Icon(Icons.image_outlined, size: 18),
              label: const Text('Elegir o dibujar una imagen'),
            ),
          ],
        ),
      );
    }
    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(child: Image.file(File(path), fit: BoxFit.contain)),
    );
  }

  /// Las imágenes del plano (la del storyboard y sus referencias): tocar
  /// una la enseña grande.
  Widget _strip(Shot shot) {
    final palette = context.palette;
    final db = ref.read(databaseProvider);
    return StableStreamBuilder<List<ShotReference>>(
      streamKey: (db, shot.id),
      stream: () => db.watchReferencesForShot(shot.id),
      builder: (context, snap) {
        final paths = <String>{
          if (shot.storyboardImagePath case final own?)
            if (File(own).existsSync()) own,
          ...referenceImagesOf(shot, snap.data ?? const []),
        }.toList();
        if (paths.length < 2) return const SizedBox(height: AppSpacing.md);
        final current = _picked ?? storyboardImageOf(shot);
        return Container(
          height: 76,
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            itemCount: paths.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
            itemBuilder: (context, i) => InkWell(
              onTap: () => setState(() => _picked = paths[i]),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: paths[i] == current
                        ? palette.accent
                        : Colors.transparent,
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.file(
                  File(paths[i]),
                  width: 96,
                  fit: BoxFit.cover,
                  cacheWidth: 300,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// El título del plano: su encuadre, el mismo del guion técnico. Se guarda
/// al salir del campo o con Intro.
class _TitleField extends StatefulWidget {
  final String initial;
  final ValueChanged<String> onChanged;
  final ValueChanged<bool>? onFocusChanged;

  /// En la barra del iPad y el Mac: letra grande y caja visible.
  final bool large;

  const _TitleField({
    super.key,
    required this.initial,
    required this.onChanged,
    this.onFocusChanged,
    this.large = false,
  });

  @override
  State<_TitleField> createState() => _TitleFieldState();
}

class _TitleFieldState extends State<_TitleField> {
  late final _ctrl = TextEditingController(text: widget.initial);
  late String _saved = widget.initial;

  void _commit() {
    final text = _ctrl.text.trim();
    if (text == _saved) return;
    _saved = text;
    widget.onChanged(text);
  }

  /// Mientras se escribe no se baja nada de la nube.
  VoidCallback? _releaseGuard;

  @override
  void dispose() {
    _commit();
    _releaseGuard?.call();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Focus(
      onFocusChange: (focused) {
        widget.onFocusChanged?.call(focused);
        if (focused) {
          _releaseGuard ??= EditingGuard.hold();
          return;
        }
        _commit();
        _releaseGuard?.call();
        _releaseGuard = null;
      },
      child: TextField(
        controller: _ctrl,
        style: widget.large
            ? AppTypography.titleLarge(
                palette,
              ).copyWith(color: palette.textPrimary)
            : AppTypography.titleMedium(palette),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _commit(),
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.large
              ? 'Nombre del plano (encuadre): «PP de ALI»'
              : 'Título del plano (encuadre): «PP de ALI»',
          hintStyle: AppTypography.bodyMedium(
            palette,
          ).copyWith(color: palette.textTertiary),
          border: widget.large
              ? OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: palette.border),
                )
              : InputBorder.none,
          enabledBorder: widget.large
              ? OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: palette.border),
                )
              : null,
          focusedBorder: widget.large
              ? OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: palette.accent, width: 1.5),
                )
              : null,
          filled: widget.large,
          fillColor: widget.large ? palette.surface : null,
          contentPadding: widget.large
              ? const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                )
              : null,
        ),
      ),
    );
  }
}
