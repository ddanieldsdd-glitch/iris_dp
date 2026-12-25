import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/cloud_runtime_config.dart';
import '../cloud/cloud_session.dart';
import '../cloud/connectivity_status_provider.dart';
import '../cloud/project_role.dart';
import '../database/app_database.dart';
import '../database/database_health.dart';
import '../database/database_provider.dart';
import '../database/local_database_backup.dart';
import '../settings/settings_backups_section.dart';
import '../utils/error_log.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/sync/sync_conflict_history_sheet.dart';
import 'content_sync_base_store.dart';
import 'editing_guard.dart';
import 'material_marks_sync.dart';
import 'media_upload_queue.dart';
import 'plan_library_store.dart';
import 'project_content_sync_service.dart';
import 'realtime_hub.dart';
import 'sync_engine.dart';
import 'sync_plan_applier.dart';

export 'member_roles.dart' show fillMyRolesFromMembers;

/// Sincroniza solo, sin que nadie pulse nada:
/// - al volver a la app, una pasada completa;
/// - cada minuto mientras está abierta, una ligera;
/// - unos segundos después de dejar de editar, sube lo editado.
class AutoSyncScheduler extends ConsumerStatefulWidget {
  final Widget child;

  const AutoSyncScheduler({super.key, required this.child});

  static const tick = Duration(seconds: 60);
  static const afterEdit = Duration(seconds: 5);

  /// Tras un aviso en vivo de otro equipo.
  static const liveDelay = Duration(seconds: 1);

  /// Al volver muchas veces seguidas (en el Mac, cada vez que la ventana
  /// recupera el foco) no se repite la pasada completa.
  static const fullPassGap = Duration(seconds: 30);

  @override
  ConsumerState<AutoSyncScheduler> createState() => _AutoSyncSchedulerState();
}

class _AutoSyncSchedulerState extends ConsumerState<AutoSyncScheduler>
    with WidgetsBindingObserver {
  Timer? _ticker;
  Timer? _backupFirst;
  Timer? _backupTicker;
  Timer? _healthCheck;
  Timer? _librarySync;
  Timer? _editDebounce;
  StreamSubscription<int>? _queueWatch;
  StreamSubscription<Project>? _readOnlyWatch;
  DateTime? _readOnlyNoticeAt;
  int _lastQueueCount = 0;
  DateTime? _lastFullPass;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    EditingGuard.active.addListener(_onEditingChanged);
    _startTicker();
    // Sin estorbar el arranque; y otra vez de vez en cuando por si la app
    // pasa días abierta.
    _backupFirst = Timer(const Duration(seconds: 30), _dailyBackup);
    _backupTicker = Timer.periodic(
      const Duration(minutes: 30),
      (_) => _dailyBackup(),
    );
    _healthCheck = Timer(const Duration(seconds: 90), _checkDatabase);
    _librarySync = Timer(const Duration(seconds: 45), _syncLibrary);
    unawaited(_connectLive());
    // Al abrir, la sesión aún se está cargando: el canal en vivo se abre en
    // cuanto hay usuario o vuelve la red (antes solo al volver a la app, y
    // el iPad se quedaba fuera mientras seguía abierto).
    ref.listenManual(currentUserProvider, (_, _) => _connectLive());
    ref.listenManual(connectivityStatusProvider, (_, _) => _connectLive());
    final db = ref.read(databaseProvider);
    // Cada edición deja una entrada en la cola de contenido: cuando crece,
    // hay algo nuevo que subir.
    _queueWatch =
        (db.select(db.cloudSyncQueue)..where((q) => q.processed.equals(false)))
            .watch()
            .map((rows) => rows.length)
            .listen(_onQueueCount);
    _readOnlyWatch = db.readOnlyEdits.listen(_onReadOnlyEdit);
    _materialAlerts = ref
        .read(materialMarksSyncProvider)
        .alerts
        .listen(_onMaterialAlert);
  }

  StreamSubscription<MaterialAlert>? _materialAlerts;
  StreamSubscription<String>? _materialNotices;

  /// Otra persona ha avisado de un problema con el material.
  void _onMaterialAlert(MaterialAlert a) {
    if (!mounted) return;
    AppSnackBar.show(
      context,
      '${a.by}: problema con ${a.itemName}. ${a.note}',
      duration: const Duration(seconds: 8),
      isError: true,
    );
  }

  /// Ha cambiado algo de un proyecto que solo consulta, desde la pantalla que
  /// sea: se le dice al momento, no cuando ya se ha deshecho.
  void _onReadOnlyEdit(Project project) {
    final last = _readOnlyNoticeAt;
    final now = DateTime.now();
    if (!mounted || (last != null && now.difference(last).inSeconds < 20)) {
      return;
    }
    _readOnlyNoticeAt = now;
    AppSnackBar.show(
      context,
      ProjectRole.isReadOnly(project.memberRole)
          ? 'Solo puedes ver «${project.name}»: este cambio no llega al '
                'equipo y se deshará al sincronizar.'
          : 'Ahora solo puedes consultar «${project.name}»: este cambio se '
                'guarda aquí y llegará al equipo cuando se abra.',
      duration: const Duration(seconds: 6),
      isError: true,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    EditingGuard.active.removeListener(_onEditingChanged);
    _liveNotices?.cancel();
    _mediaNotices?.cancel();
    _liveDebounce?.cancel();
    ProjectContentSyncService.onUploaded = null;
    MediaUploadQueue.onProjectUploaded = null;
    _ticker?.cancel();
    _backupFirst?.cancel();
    _backupTicker?.cancel();
    _healthCheck?.cancel();
    _librarySync?.cancel();
    _editDebounce?.cancel();
    _queueWatch?.cancel();
    _readOnlyWatch?.cancel();
    _materialAlerts?.cancel();
    _materialNotices?.cancel();
    super.dispose();
  }

  void _dailyBackup() => unawaited(
    LocalDatabaseBackup.createDailyIfDue(
      ref.read(databaseProvider),
      secondFolder: BackupPrefs.secondFolder(),
    ),
  );

  /// Trae lo guardado en la biblioteca desde los otros equipos.
  Future<void> _syncLibrary() async => (await PlanLibraryStore.open())?.sync();

  /// Una vez por arranque, cuando la app ya está tranquila. Solo informa.
  Future<void> _checkDatabase() async {
    final report = await DatabaseHealth.check(ref.read(databaseProvider));
    if (report.healthy) return;
    await ErrorLog.record(report.detail, null, context: 'Revisión de la base');
    // Los datos sueltos no son una urgencia: se ven en Ajustes.
    if (!report.damaged || !mounted) return;
    AppSnackBar.showError(context, report.summary);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        final wasAway = !_foreground;
        _foreground = true;
        _startTicker();
        unawaited(_connectLive());
        final last = _lastFullPass;
        final full =
            wasAway ||
            last == null ||
            DateTime.now().difference(last) > AutoSyncScheduler.fullPassGap;
        _run(full: full);
      case AppLifecycleState.paused ||
          AppLifecycleState.hidden ||
          AppLifecycleState.detached:
        _foreground = false;
        // Lo que se editaba queda libre para los demás equipos.
        ref.read(liveEditingProvider).releaseAll();
        // En el ordenador, minimizar no para nada: lo que suben los demás
        // tiene que estar al volver, y lo de aquí no puede quedarse sin
        // subir. Solo el iPad y el móvil se paran (batería y datos).
        if (_isMobile) {
          debugPrint(
            '[sync ${_now()}] app en segundo plano ($state): '
            'se para la sincronización automática',
          );
          _ticker?.cancel();
          _ticker = null;
        }
        // Lo editado no espera a la próxima vez que se abra la app.
        _editDebounce?.cancel();
        _pushEdits();
      case AppLifecycleState.inactive:
        // En el Mac es solo perder el foco: la ventana sigue a la vista.
        break;
    }
  }

  StreamSubscription<SnapshotNotice>? _liveNotices;
  RealtimeHub? _liveHub;
  Timer? _liveDebounce;

  /// Canal en vivo: lo que sube otro equipo se baja en segundos.
  Future<void> _connectLive() async {
    if (!_canSync) return;
    final hub = ref.read(realtimeHubProvider);
    final workspaceId = await CloudSessionStore.workspaceId();
    if (hub == null || workspaceId == null || !mounted) return;
    try {
      await hub.connect(workspaceId);
    } catch (e) {
      debugPrint('Canal en vivo: $e');
      return;
    }
    await _joinProjectChannels(hub);
    ProjectContentSyncService.onUploaded = (projectCloudId, hash) {
      debugPrint('[medios ${_now()}] contenido subido, aviso: $projectCloudId');
      return hub.announceSnapshot(projectCloudId, hash);
    };
    MediaUploadQueue.onProjectUploaded = (projectCloudId) {
      unawaited(hub.announceMedia(projectCloudId));
      // Una imagen nueva (p. ej. pegada en el moodboard) no pasa por la cola
      // de contenido: su fila sube ya, sin esperar a la pasada de cada
      // minuto, para que los demás sepan dónde va.
      _liveDebounce?.cancel();
      _liveDebounce = Timer(
        AutoSyncScheduler.liveDelay,
        () => _run(full: false),
      );
    };
    if (!identical(hub, _liveHub)) {
      await _liveNotices?.cancel();
      await _mediaNotices?.cancel();
      await _materialNotices?.cancel();
      _liveHub = hub;
      _liveNotices = hub.snapshotNotices.listen(_onLiveNotice);
      _mediaNotices = hub.mediaNotices.listen(_onMediaNotice);
      _materialNotices = hub.materialNotices.listen(
        (id) => ref.read(materialMarksSyncProvider).syncCloudId(id),
      );
    }
  }

  StreamSubscription<String>? _mediaNotices;

  /// Fase 0 de colaboración: un canal por proyecto en la nube, donde
  /// coinciden las personas invitadas a él, con el papel de esta cuenta en
  /// cada uno y su nombre.
  Future<void> _joinProjectChannels(RealtimeHub hub) async {
    final client = ref.read(supabaseClientProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final db = ref.read(databaseProvider);
    final cloudIds = [
      for (final p in await db.select(db.projects).get())
        if (p.cloudId case final id?) id,
    ];
    final roles = <String, String>{};
    try {
      final rows = await client
          .from('project_members')
          .select('project_id, role')
          .eq('user_id', user.id);
      for (final row in rows) {
        if (row['project_id'] case final String id) {
          roles[id] = memberRoleLabel(row['role'] as String?);
        }
      }
    } catch (e, st) {
      // Sin la lista, se entra igual: solo falta el papel en el aviso.
      unawaited(
        ErrorLog.recordUnlessOffline(e, st, context: 'Papeles en proyectos'),
      );
    }
    final meta = user.userMetadata?['display_name'] as String?;
    hub.person = meta?.trim().isNotEmpty == true
        ? meta!.trim()
        : user.email?.split('@').first;
    try {
      // Lo que no es de un invitado es de esta cuenta.
      await hub.joinProjects({
        for (final id in cloudIds) id: roles[id] ?? memberRoleLabel(null),
      });
    } catch (e) {
      debugPrint('Canales de proyecto: $e');
    }
  }

  /// Otro equipo subió imágenes: se bajan ya, sin esperar a la pasada de
  /// cada minuto.
  void _onMediaNotice(String projectCloudId) {
    debugPrint(
      '[medios ${_now()}] aviso recibido: imágenes de $projectCloudId',
    );
    ref.read(syncEngineProvider).followMedia(projectCloudId);
    _liveDebounce?.cancel();
    _liveDebounce = Timer(AutoSyncScheduler.liveDelay, () => _run(full: false));
  }

  static String _now() => DateTime.now().toIso8601String().substring(11, 23);

  static bool get _isMobile =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  Future<void> _onLiveNotice(SnapshotNotice notice) async {
    debugPrint(
      '[medios ${_now()}] aviso recibido: contenido de '
      '${notice.projectCloudId} (${notice.device})',
    );
    if (!await liveNoticeIsNew(ref.read(databaseProvider), notice)) return;
    // Un segundo de margen: si llegan varios seguidos, una sola pasada.
    _liveDebounce?.cancel();
    _liveDebounce = Timer(AutoSyncScheduler.liveDelay, () => _run(full: false));
  }

  /// Al salir del campo se aplica lo que se retuvo mientras se escribía.
  void _onEditingChanged() {
    if (EditingGuard.isEditing) return;
    if (!ref.read(syncEngineProvider).hasHeldDownloads) return;
    _run(full: false);
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(AutoSyncScheduler.tick, (_) => _run(full: false));
  }

  void _onQueueCount(int count) {
    final grew = count > _lastQueueCount;
    _lastQueueCount = count;
    if (!grew) return;
    _editDebounce?.cancel();
    _editDebounce = Timer(AutoSyncScheduler.afterEdit, _pushEdits);
  }

  bool get _canSync {
    if (!CloudRuntimeConfig.isActive) return false;
    if (ref.read(currentUserProvider) == null) return false;
    final network = ref.read(connectivityStatusProvider).value;
    return network != NetworkStatus.offline;
  }

  Future<void> _run({required bool full}) async {
    debugPrint(
      '[sync ${_now()}] pasada ${full ? 'completa' : 'ligera'}'
      '${_canSync ? '' : ' · NO SE PUEDE: sin sesión, sin red o nube apagada'}'
      '${_foreground ? '' : ' · app en segundo plano'}',
    );
    if (!_canSync) return;
    // Cada pasada comprueba también que se sigue en el canal en vivo.
    final hub = ref.read(realtimeHubProvider);
    if (!(hub?.isLive ?? true)) {
      unawaited(_connectLive());
    } else if (full && hub != null) {
      // Proyectos nuevos o compartidos desde la última vez, y canales de
      // proyecto que se cerraron.
      unawaited(_joinProjectChannels(hub));
    }
    if (full) _lastFullPass = DateTime.now();
    try {
      await ref.read(syncEngineProvider).syncSilently(allMedia: full);
    } catch (e, st) {
      _report(e, st);
    }
    if (mounted) {
      await ref.read(materialMarksSyncProvider).syncAll(all: full);
    }
  }

  Future<void> _pushEdits() async {
    if (!_canSync) return;
    try {
      await ref.read(syncEngineProvider).pushPendingEdits();
    } catch (e, st) {
      _report(e, st);
    }
  }

  /// Un fallo al aplicar un proyecto va al log; los de red (sin conexión a
  /// medias) no: se repetirían cada minuto y la siguiente pasada lo reintenta.
  void _report(Object e, StackTrace st) {
    if (e is SyncApplyException) {
      unawaited(ErrorLog.record(e, st, context: 'Sincronización automática'));
    } else {
      debugPrint('Sincronización automática: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // La mezcla descartó algo: se avisa una vez y «Ver» abre el historial.
    ref.listen<MergeNotice?>(mergeNoticeProvider, (_, notice) {
      if (notice == null) return;
      ref.read(mergeNoticeProvider.notifier).state = null;
      AppSnackBar.show(
        context,
        notice.message,
        duration: const Duration(seconds: 8),
        actionLabel: 'Ver',
        onAction: () => SyncConflictHistorySheet.show(context),
      );
    });
    return widget.child;
  }
}

/// Si el aviso trae algo que aquí no está: si la última versión que este
/// equipo conoce de ese proyecto ya es esa (la mezcló o subió él), no hace
/// falta bajar nada.
Future<bool> liveNoticeIsNew(AppDatabase db, SnapshotNotice notice) async {
  final project = await (db.select(
    db.projects,
  )..where((p) => p.cloudId.equals(notice.projectCloudId))).getSingleOrNull();
  if (project == null) return true;
  final base = await ContentSyncBaseStore.load(db, project.id);
  return base?.cloudHash != notice.hash;
}

/// Cómo se dice en los avisos el papel de una cuenta en un proyecto
/// (`project_members.role`; sin fila, es suyo).
String memberRoleLabel(String? role) => ProjectRole.shortLabel(role);
