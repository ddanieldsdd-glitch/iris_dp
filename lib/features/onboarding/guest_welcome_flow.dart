import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cloud/cloud_providers.dart';
import '../../core/cloud/project_role.dart';
import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/storage/app_storage_config.dart';
import '../../core/sync/cloud_account_setup.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/error_log.dart';
import '../../core/widgets/app_button.dart';
import '../light_crew/material_how_to.dart';
import 'guest_step_page.dart';

/// A qué le han invitado, antes de tenerlo descargado.
typedef GuestInvitation = ({String project, String? role, String? inviter});

/// Lo que hace falta de la nube y del aparato para el primer día.
abstract interface class GuestWelcomeSource {
  /// Carpetas y espacio de trabajo, sin preguntar nada.
  Future<void> prepare();

  /// Nulo si no se puede saber todavía.
  Future<GuestInvitation?> invitation(List<String> projectCloudIds);

  /// Una pasada de sincronización entera, imágenes incluidas.
  Future<void> download();

  /// El primero de esos proyectos que ya está en el aparato.
  Future<Project?> localProject(List<String> projectCloudIds);
}

class CloudGuestWelcomeSource implements GuestWelcomeSource {
  CloudGuestWelcomeSource(this._ref);

  final WidgetRef _ref;

  @override
  Future<void> prepare() async {
    await AppStorageConfig.ensureLoaded();
    if (!AppStorageConfig.isConfigured) {
      await AppStorageConfig.save(await AppStorageConfig.defaultPaths());
    }
    final client = _ref.read(supabaseClientProvider);
    if (client?.auth.currentUser == null) return;
    await setUpCloudAccount(client!);
  }

  @override
  Future<GuestInvitation?> invitation(List<String> projectCloudIds) async {
    final client = _ref.read(supabaseClientProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return null;
    final row = await client
        .from('cloud_projects')
        .select('id, name, workspace_id')
        .inFilter('id', projectCloudIds)
        .limit(1)
        .maybeSingle();
    if (row == null) return null;
    final member = await client
        .from('project_members')
        .select('role, can_edit')
        .eq('project_id', row['id'] as String)
        .eq('user_id', user.id)
        .maybeSingle();
    String? inviter;
    try {
      final people = await client.rpc(
        'workspace_member_profiles',
        params: {'ws': row['workspace_id']},
      );
      for (final p in people as List) {
        if (p is Map && p['role'] == 'owner') {
          inviter = p['display_name'] as String?;
        }
      }
    } catch (_) {
      // Sin el nombre se dice igual a qué le han invitado.
    }
    return (
      project: row['name'] as String? ?? 'Proyecto',
      role: ProjectRole.localCode(
        member?['role'] as String?,
        canEdit: member?['can_edit'] as bool?,
      ),
      inviter: inviter,
    );
  }

  @override
  Future<void> download() => _ref.read(syncEngineProvider).syncOnStartup();

  @override
  Future<Project?> localProject(List<String> projectCloudIds) async {
    final db = _ref.read(databaseProvider);
    final rows = await (db.select(
      db.projects,
    )..where((p) => p.cloudId.isIn(projectCloudIds))).get();
    return rows.firstOrNull;
  }
}

/// Primer día, 2 y 3 de 3: a qué te han invitado, qué puedes hacer y, a los
/// eléctricos, cómo se marca el material. El proyecto se baja mientras tanto.
class GuestWelcomeFlow extends ConsumerStatefulWidget {
  const GuestWelcomeFlow({
    super.key,
    required this.projectCloudIds,
    required this.source,
    required this.onDone,
  });

  final List<String> projectCloudIds;
  final GuestWelcomeSource source;

  /// Nulo: entra sin que el proyecto haya llegado.
  final Future<void> Function(Project? project) onDone;

  @override
  ConsumerState<GuestWelcomeFlow> createState() => _GuestWelcomeFlowState();
}

class _GuestWelcomeFlowState extends ConsumerState<GuestWelcomeFlow> {
  GuestInvitation? _invitation;

  /// El proyecto, cuando ya se puede abrir.
  Project? _project;
  bool _finished = false;
  bool _failed = false;
  bool _howTo = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (mounted) setState(() => _failed = false);
    try {
      await widget.source.prepare();
      if (!mounted) return;
      unawaited(_loadInvitation());
      // La primera pasada puede haber empezado antes de tener espacio de
      // trabajo o de estar en el equipo: entonces no lo trae.
      for (var i = 0; i < 3 && mounted && _project == null; i++) {
        await widget.source.download();
        await _findProject();
      }
      if (!mounted) return;
      setState(() {
        _finished = _project != null;
        _failed = _project == null;
      });
    } catch (e, st) {
      await ErrorLog.recordUnlessOffline(e, st, context: 'Primer día');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _loadInvitation() async {
    try {
      final found = await widget.source.invitation(widget.projectCloudIds);
      if (found != null && mounted) setState(() => _invitation = found);
    } catch (e, st) {
      await ErrorLog.recordUnlessOffline(e, st, context: 'Primer día');
    }
  }

  Future<void> _findProject() async {
    if (_project != null || !mounted) return;
    final found = await widget.source.localProject(widget.projectCloudIds);
    if (found != null && mounted) setState(() => _project = found);
  }

  Future<void> _leave(Project? project) async {
    if (_leaving) return;
    setState(() => _leaving = true);
    // El papel se apunta al acabar la pasada: se lee otra vez al salir.
    final fresh = project == null
        ? null
        : await widget.source.localProject(widget.projectCloudIds);
    await widget.onDone(fresh ?? project);
  }

  @override
  Widget build(BuildContext context) {
    // Las imágenes van después del contenido: si ya bajan, se puede entrar.
    ref.listen(mediaDownloadProgressProvider, (_, media) {
      if (media != null) unawaited(_findProject());
    });
    final palette = context.palette;
    final code = _invitation?.role ?? _project?.memberRole;
    final role = ProjectRole.fromCode(code);
    final crew = role?.isLightCrew ?? false;
    final name = _invitation?.project ?? _project?.name;
    final open = AppButton(
      label: crew ? 'Ver el material de hoy' : 'Abrir el proyecto',
      icon: Icons.arrow_forward,
      loading: _leaving || _project == null,
      onTap: () => _leave(_project),
    );

    if (_howTo) {
      return GuestStepPage(
        step: 3,
        totalSteps: 3,
        title: 'Así se marca',
        children: [
          const MaterialHowTo(),
          if (_project == null) _status(palette),
          if (_failed) ..._afterFailure() else open,
          TextButton(
            onPressed: () => setState(() => _howTo = false),
            child: const Text('Atrás'),
          ),
        ],
      );
    }
    return GuestStepPage(
      step: 2,
      totalSteps: crew ? 3 : 2,
      title: name ?? 'Preparando tu proyecto',
      children: [
        if (role != null)
          Text(
            [
              switch (_invitation?.inviter?.trim()) {
                final who? when who.isNotEmpty => 'Te ha invitado $who como',
                _ => 'Te han invitado como',
              },
              ProjectRole.shortLabel(code),
            ].join(' '),
            style: AppTypography.bodyMedium(
              palette,
            ).copyWith(color: palette.textSecondary),
          ),
        if (role != null) ...guestPermissions(code!),
        _status(palette),
        if (_failed)
          ..._afterFailure()
        else if (crew)
          AppButton(
            label: 'Continuar',
            icon: Icons.arrow_forward,
            onTap: () => setState(() => _howTo = true),
          )
        else
          open,
      ],
    );
  }

  List<Widget> _afterFailure() => [
    AppButton(label: 'Reintentar', icon: Icons.refresh, onTap: _start),
    TextButton(
      onPressed: _leaving ? null : () => _leave(_project),
      child: Text(
        _project == null ? 'Entrar en IRIS sin él' : 'Entrar igualmente',
      ),
    ),
  ];

  Widget _status(AppPalette palette) {
    if (_failed) {
      return GuestStepError(
        _project == null
            ? 'El proyecto no ha llegado. Revisa la conexión y vuelve a '
                  'intentarlo.'
            : 'El proyecto ha llegado, pero no se ha podido terminar la '
                  'descarga.',
      );
    }
    final media = ref.watch(mediaDownloadProgressProvider);
    final images = _project != null && media != null && media.total > 0;
    final (String text, double? value) = _finished
        ? ('Proyecto descargado', 1)
        : images
        ? (
            'Proyecto listo. Bajando imágenes, ${media.checked} de '
                '${media.total}.',
            media.checked / media.total,
          )
        : _project != null
        ? ('Proyecto listo. Bajando imágenes…', null)
        : ('Descargando el proyecto…', null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.xs,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: value,
            minHeight: 6,
            backgroundColor: palette.divider,
          ),
        ),
        Text(text, style: AppTypography.caption(palette)),
      ],
    );
  }
}

/// Qué puede hacer con este papel, en dos o tres líneas.
List<Widget> guestPermissions(String code) {
  final role = ProjectRole.fromCode(code);
  final crew = role?.isLightCrew ?? false;
  final readOnly = ProjectRole.isReadOnly(code);
  return [
    GuestStepPoint(
      Icons.check,
      crew && readOnly
          ? 'Ver plantas, hojas de luz y material'
          : 'Ver el proyecto entero',
      good: true,
    ),
    if (!readOnly)
      const GuestStepPoint(
        Icons.check,
        'Cambiarlo: lo que hagas le llega al equipo',
        good: true,
      ),
    if (ProjectRole.canMarkMaterial(code))
      const GuestStepPoint(
        Icons.check,
        'Marcar material y avisar de problemas',
        good: true,
      ),
    if (readOnly)
      const GuestStepPoint(
        Icons.visibility_outlined,
        'Lo demás es solo para consultar',
      ),
  ];
}
