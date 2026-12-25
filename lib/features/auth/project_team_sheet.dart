import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/access/access_switch.dart';
import '../../core/access/app_access_service.dart';
import '../../core/access/app_invite.dart';
import '../../core/access/app_invite_service.dart';
import '../../core/access/invite_share_sheet.dart';
import '../../core/cloud/cloud_providers.dart';
import '../../core/cloud/cloud_runtime_config.dart';
import '../../core/cloud/project_role.dart';
import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/sync/project_sync_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_snackbar.dart';
import 'project_role_picker.dart';
import 'project_team_rows.dart';

/// Se puede invitar a este proyecto desde este equipo: hay nube y el
/// proyecto es propio: ni una copia de consulta del de otra cuenta ni uno al
/// que te invitaron (en la nube solo invita el dueño).
bool canManageProjectTeam(Project project) =>
    CloudRuntimeConfig.isActive &&
    project.mirrorCloudId == null &&
    project.memberRole == null;

/// Abre «Equipo del proyecto». Mira el proyecto en la base por si se acaba
/// de subir; si aún no está en la nube, lo explica.
Future<void> openProjectTeam(BuildContext context, Project project) async {
  final db = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(databaseProvider);
  final fresh = await (db.select(
    db.projects,
  )..where((p) => p.id.equals(project.id))).getSingleOrNull();
  final cloudId = (fresh ?? project).cloudId;
  if (!context.mounted) return;
  if (cloudId == null) {
    AppSnackBar.show(
      context,
      'Este proyecto aún no está en la nube. Se sube solo en la próxima '
      'sincronización; después podrás invitar.',
    );
    return;
  }
  await ProjectTeamSheet.show(
    context,
    projectCloudId: cloudId,
    projectName: (fresh ?? project).name,
  );
}

/// Equipo de un proyecto compartido: quién está, con qué papel, a quién se
/// ha invitado, e invitar a alguien nuevo (solo el dueño del proyecto).
class ProjectTeamSheet extends ConsumerStatefulWidget {
  const ProjectTeamSheet({
    super.key,
    required this.projectCloudId,
    required this.projectName,
  });

  final String projectCloudId;
  final String projectName;

  static Future<void> show(
    BuildContext context, {
    required String projectCloudId,
    required String projectName,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surfaceElevated,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: ProjectTeamSheet(
          projectCloudId: projectCloudId,
          projectName: projectName,
        ),
      ),
    );
  }

  @override
  ConsumerState<ProjectTeamSheet> createState() => _ProjectTeamSheetState();
}

class _ProjectTeamSheetState extends ConsumerState<ProjectTeamSheet> {
  final _emailCtrl = TextEditingController();

  /// Sin puesto de partida: se elige siempre a propósito.
  ProjectRole? _role;

  /// Permiso distinto del habitual del puesto.
  MemberAccess? _access;
  var _busy = false;
  List<ProjectTeamEntry>? _team;
  List<AppInvite> _links = const [];
  String? _loadError;

  ProjectInviteService? get _service {
    final client = ref.read(supabaseClientProvider);
    return client == null ? null : ProjectInviteService(client);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final service = _service;
    if (service == null) return;
    try {
      final team = await service.team(widget.projectCloudId);
      final links = await _openLinks();
      if (mounted) {
        setState(() {
          _team = team;
          _links = links;
          _loadError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadError = 'No se pudo cargar el equipo');
    }
  }

  AppInviteService? get _invites {
    final client = ref.read(supabaseClientProvider);
    return client == null ? null : AppInviteService(client);
  }

  /// Enlaces abiertos de este proyecto (sin la 020, ninguno).
  Future<List<AppInvite>> _openLinks() async {
    try {
      final now = DateTime.now();
      final all = await _invites?.list(projectCloudId: widget.projectCloudId);
      return [
        for (final i in all ?? const <AppInvite>[])
          if (i.isOpen(now)) i,
      ];
    } on InviteLinksUnavailable {
      return const [];
    }
  }

  Future<void> _run(
    Future<void> Function(ProjectInviteService s) op, {
    String? done,
  }) async {
    final service = _service;
    if (service == null) return;
    setState(() => _busy = true);
    try {
      await op(service);
      if (mounted && done != null) AppSnackBar.show(context, done);
      await _load();
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Los correos escritos, sin repetir: separados por comas, espacios o
  /// líneas.
  List<String> get _emails => {
    for (final e in _emailCtrl.text.split(RegExp(r'[\s,;]+')))
      if (e.isNotEmpty) e.toLowerCase(),
  }.toList();

  /// Crea una invitación por correo (cada una solo para esa persona) o, sin
  /// correos, un enlace. Sin la 020 en la nube, solo por correo y como antes.
  Future<void> _invite() async {
    final role = _role;
    if (role == null) {
      AppSnackBar.showError(context, 'Elige el puesto de esa persona');
      return;
    }
    final emails = _emails;
    final wrong = emails.where(
      (e) => !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e),
    );
    if (wrong.isNotEmpty) {
      AppSnackBar.showError(
        context,
        'Este correo no es válido: ${wrong.first}',
      );
      return;
    }
    if (_invites == null) return;
    setState(() => _busy = true);
    final created = <AppInvite>[];
    // Los que fallen se quedan escritos, para volver a intentarlo.
    final failed = <String>[];
    Object? error;
    for (final email in emails.isEmpty ? const <String?>[null] : emails) {
      try {
        final invite = await _createOne(role, email);
        if (invite != null) created.add(invite);
      } catch (e) {
        error = e;
        if (email != null) failed.add(email);
      }
    }
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    _emailCtrl.text = failed.join(', ');
    if (error != null) {
      AppSnackBar.showError(
        context,
        error is InviteLinksUnavailable || error is MemberAccessUnavailable
            ? error.toString()
            : inviteErrorText(error),
      );
      return;
    }
    if (created.length == 1) {
      await _share(created.single);
    } else {
      AppSnackBar.show(
        context,
        emails.length == 1
            ? 'Invitación guardada: entrará al abrir IRIS con ese correo'
            : '${emails.length} invitaciones creadas. Compártelas desde la '
                  'lista del equipo.',
      );
    }
  }

  Future<AppInvite?> _createOne(ProjectRole role, String? email) async {
    try {
      return await _invites!.create(
        projectCloudId: widget.projectCloudId,
        role: role,
        access: _access,
        email: email,
      );
    } on InviteLinksUnavailable {
      if (email == null) rethrow;
      await _service?.invite(
        projectCloudId: widget.projectCloudId,
        email: email,
        role: role,
      );
      return null;
    }
  }

  Future<void> _share(AppInvite invite) => InviteShareSheet.show(
    context,
    invite: invite,
    projectName: widget.projectName,
  );

  /// El enlace abierto de alguien invitado por correo.
  AppInvite? _linkOf(ProjectTeamEntry entry) => entry.pending
      ? _links
            .where(
              (l) => l.email != null && l.email == entry.email?.toLowerCase(),
            )
            .firstOrNull
      : null;

  Future<void> _edit(ProjectTeamEntry entry) async {
    final userId = entry.userId;
    final change = await TeamEntryDialog.show(
      context,
      entry,
      onAccess: userId != null && ref.read(isAppAdminProvider)
          ? () => AccessSwitchDialog.show(context, userId)
          : null,
    );
    if (!mounted) return;
    switch (change) {
      case null:
        return;
      case RemoveEntry():
        await _remove(entry);
      case UpdateEntry(:final role, :final access):
        await _run((s) async {
          final newRole = role != entry.role;
          if (newRole) await s.setRole(widget.projectCloudId, entry, role);
          // Al cambiar de puesto la nube ya vuelve a lo habitual.
          final before = newRole ? null : entry.access;
          if (access != before) {
            await s.setAccess(widget.projectCloudId, entry, access);
          }
        });
    }
  }

  Future<void> _revokeLink(AppInvite link) =>
      _run((_) async => _invites?.revoke(link.id));

  /// Retirar a alguien invitado por correo retira también su enlace.
  Future<void> _revokeLinksOf(String email) async {
    final now = DateTime.now();
    for (final link in _links) {
      if (link.isOpen(now) && link.email == email.toLowerCase()) {
        await _invites?.revoke(link.id);
      }
    }
  }

  Future<void> _remove(ProjectTeamEntry entry) async {
    final who = entry.name ?? entry.email ?? 'esta persona';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          entry.pending ? 'Retirar invitación' : 'Quitar del proyecto',
        ),
        content: Text(
          entry.pending
              ? '$who ya no podrá entrar con esta invitación.'
              : '$who deja de recibir y subir cambios de este proyecto. '
                    'Lo que ya tiene en su equipo no se borra.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(entry.pending ? 'Retirar' : 'Quitar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run((s) async {
      await s.remove(widget.projectCloudId, entry);
      if (entry.pending && entry.email != null) {
        await _revokeLinksOf(entry.email!);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final team = _team;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            Text(
              'Equipo del proyecto',
              style: AppTypography.titleMedium(palette),
            ),
            Text(widget.projectName, style: AppTypography.caption(palette)),
            const SizedBox(height: AppSpacing.md),
            if (_loadError != null)
              Text(_loadError!, style: AppTypography.caption(palette))
            else if (team == null)
              const Padding(
                padding: EdgeInsets.all(AppSpacing.md),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (team.isEmpty)
              Text(
                'Aún no hay nadie más en este proyecto.',
                style: AppTypography.caption(palette),
              )
            else
              for (final entry in team)
                ProjectTeamRow(
                  key: ValueKey(entry.userId ?? entry.invitationId),
                  entry: entry,
                  status: teamEntryStatus(
                    entry,
                    invite: _linkOf(entry),
                    now: DateTime.now(),
                  ),
                  onTap: _busy ? null : () => _edit(entry),
                  onShare: switch (_linkOf(entry)) {
                    final link? when !_busy => () => _share(link),
                    _ => null,
                  },
                ),
            for (final link in _links.where((l) => l.email == null))
              ProjectLinkRow(
                key: ValueKey(link.id),
                link: link,
                onShare: _busy ? null : () => _share(link),
                onRevoke: _busy ? null : () => _revokeLink(link),
              ),
            const Divider(height: AppSpacing.xl),
            Text('Invitar', style: AppTypography.label(palette)),
            const SizedBox(height: AppSpacing.sm),
            ProjectRolePicker(
              role: _role,
              access: _access,
              enabled: !_busy,
              onRole: (r) => setState(() {
                if (r == _role) return;
                _role = r;
                _access = null;
              }),
              onAccess: (a) => setState(() => _access = a),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Correos, uno o varios (opcional)',
                hintText: 'ana@estudio.com, leo@estudio.com',
                helperText:
                    'Con correo, solo esa persona puede usar la invitación. '
                    'Sin correo, sirve para quien reciba el enlace.',
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              onPressed: _busy ? null : _invite,
              icon: const Icon(Icons.person_add_outlined),
              label: Text(
                _busy
                    ? 'Creando…'
                    : switch (_emails.length) {
                        0 => 'Crear enlace',
                        1 => 'Invitar',
                        final n => 'Invitar a $n personas',
                      },
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Después podrás mandarla por Correo, WhatsApp o Mensajes: el '
              'enlace lleva a la descarga de IRIS para su ordenador.',
              style: AppTypography.caption(palette),
            ),
          ],
        ),
      ),
    );
  }
}
