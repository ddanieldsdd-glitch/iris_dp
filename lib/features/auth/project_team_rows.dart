import 'package:flutter/material.dart';

import '../../core/access/app_invite.dart';
import '../../core/cloud/project_role.dart';
import '../../core/sync/project_sync_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'project_role_picker.dart';

/// Dónde está cada persona, en palabras.
String teamEntryStatus(
  ProjectTeamEntry entry, {
  AppInvite? invite,
  required DateTime now,
}) {
  if (entry.pending) {
    if (invite == null) return 'Invitación enviada, aún no ha entrado';
    final days = invite.expiresAt.difference(now).inDays + 1;
    return 'Invitación enviada · caduca en ${days == 1 ? '1 día' : '$days días'}';
  }
  final seen = entry.lastSeenAt;
  if (seen == null) {
    return entry.tracksSeen
        ? 'En el equipo, aún sin conectarse'
        : 'En el equipo';
  }
  final ago = now.difference(seen);
  // La nube lo apunta como mucho cada cinco minutos.
  if (ago.inMinutes < 10) return 'Conexión reciente';
  if (ago.inHours < 1) return 'Última conexión hace ${ago.inMinutes} min';
  if (ago.inHours < 24) return 'Última conexión hace ${ago.inHours} h';
  return 'Última conexión hace ${ago.inDays == 1 ? '1 día' : '${ago.inDays} días'}';
}

/// Una persona del equipo o una invitación por correo. Tocarla abre su
/// puesto y su permiso.
class ProjectTeamRow extends StatelessWidget {
  const ProjectTeamRow({
    super.key,
    required this.entry,
    required this.status,
    required this.onTap,
    this.onShare,
  });

  final ProjectTeamEntry entry;
  final String status;
  final VoidCallback? onTap;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final role = entry.role;
    final changed = role != null && entry.canEdit != role.canEdit;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        entry.pending ? Icons.mail_outline : Icons.person_outline,
        color: palette.textSecondary,
      ),
      title: Text(
        entry.name ?? entry.email ?? 'Sin nombre',
        style: AppTypography.bodyMedium(palette),
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '${role?.label ?? 'Sin puesto'} · '),
            TextSpan(
              text: entry.canEdit ? 'puede editar' : 'solo ve',
              style: changed ? TextStyle(color: palette.warning) : null,
            ),
            TextSpan(text: '\n$status'),
          ],
        ),
        style: AppTypography.caption(palette),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onShare != null)
            IconButton(
              tooltip: 'Compartir la invitación',
              icon: const Icon(Icons.ios_share),
              onPressed: onShare,
            ),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Lo que se decide en la ficha de una persona.
sealed class TeamEntryChange {
  const TeamEntryChange();
}

class RemoveEntry extends TeamEntryChange {
  const RemoveEntry();
}

class UpdateEntry extends TeamEntryChange {
  const UpdateEntry(this.role, this.access);

  final ProjectRole role;
  final MemberAccess? access;
}

/// Puesto y permiso de una persona. No cambia nada hasta «Guardar».
class TeamEntryDialog extends StatefulWidget {
  const TeamEntryDialog({super.key, required this.entry, this.onAccess});

  final ProjectTeamEntry entry;

  /// Abre el interruptor de acceso de esa persona (solo el administrador).
  final VoidCallback? onAccess;

  static Future<TeamEntryChange?> show(
    BuildContext context,
    ProjectTeamEntry entry, {
    VoidCallback? onAccess,
  }) => showDialog<TeamEntryChange>(
    context: context,
    builder: (_) => TeamEntryDialog(entry: entry, onAccess: onAccess),
  );

  @override
  State<TeamEntryDialog> createState() => _TeamEntryDialogState();
}

class _TeamEntryDialogState extends State<TeamEntryDialog> {
  late ProjectRole? _role = widget.entry.role;
  late MemberAccess? _access = widget.entry.access;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final role = _role;
    return AlertDialog(
      title: Text(entry.name ?? entry.email ?? 'Sin nombre'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ProjectRolePicker(
                role: role,
                access: _access,
                onRole: (r) => setState(() {
                  if (r == _role) return;
                  _role = r;
                  _access = null;
                }),
                onAccess: (a) => setState(() => _access = a),
              ),
              if (widget.onAccess case final open?) ...[
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(
                  onPressed: open,
                  icon: const Icon(Icons.lock_outline),
                  label: const Text('Abrir o cerrar su acceso'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, const RemoveEntry()),
          child: Text(
            entry.pending ? 'Retirar invitación' : 'Quitar del proyecto',
            style: TextStyle(color: context.palette.error),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: role == null
              ? null
              : () => Navigator.pop(context, UpdateEntry(role, _access)),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Un enlace abierto, sin correo.
class ProjectLinkRow extends StatelessWidget {
  const ProjectLinkRow({
    super.key,
    required this.link,
    required this.onShare,
    required this.onRevoke,
  });

  final AppInvite link;
  final VoidCallback? onShare;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final role = link.role;
    final canEdit = link.access == null
        ? role?.canEdit ?? true
        : link.access == MemberAccess.edit;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          Icon(Icons.link, color: palette.textSecondary),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enlace · ${role?.label ?? ''}',
                  style: AppTypography.bodyMedium(palette),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${canEdit ? 'Puede editar' : 'Solo ve'} · '
                  '${formatInviteCode(link.code)} · '
                  '${link.uses}/${link.maxUses} usos',
                  style: AppTypography.caption(palette),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Compartir otra vez',
            icon: const Icon(Icons.ios_share),
            onPressed: onShare,
          ),
          IconButton(
            tooltip: 'Retirar enlace',
            icon: const Icon(Icons.close),
            onPressed: onRevoke,
          ),
        ],
      ),
    );
  }
}
