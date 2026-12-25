import 'package:flutter/material.dart';

import '../../core/cloud/project_role.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';

/// Los puestos, por departamento, y qué podrá hacer quien lo tenga. El
/// permiso empieza en lo habitual del puesto y se puede cambiar (I.4a).
class ProjectRolePicker extends StatelessWidget {
  const ProjectRolePicker({
    super.key,
    required this.role,
    required this.access,
    required this.onRole,
    required this.onAccess,
    this.enabled = true,
  });

  final ProjectRole? role;

  /// Nulo: lo habitual del puesto.
  final MemberAccess? access;
  final ValueChanged<ProjectRole> onRole;
  final ValueChanged<MemberAccess?> onAccess;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final role = this.role;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final d in ProjectDepartment.values) ...[
          Text(d.label, style: AppTypography.caption(palette)),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              for (final r in ProjectRole.values)
                if (r.department == d)
                  ChoiceChip(
                    key: ValueKey('role-${r.code}'),
                    label: Text(r.label),
                    selected: r == role,
                    onSelected: enabled ? (_) => onRole(r) : null,
                  ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (role != null)
          MemberAccessChoice(
            role: role,
            access: access,
            onChanged: enabled ? onAccess : null,
          ),
      ],
    );
  }
}

/// «Puede editar» o «Solo ve», con lo que significa para ese puesto.
class MemberAccessChoice extends StatelessWidget {
  const MemberAccessChoice({
    super.key,
    required this.role,
    required this.access,
    required this.onChanged,
  });

  final ProjectRole role;
  final MemberAccess? access;
  final ValueChanged<MemberAccess?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final canEdit = switch (access) {
      MemberAccess.edit => true,
      MemberAccess.view => false,
      null => role.canEdit,
    };
    final onChanged = this.onChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // «Solo consulta» que edita no sería solo consulta.
        if (role != ProjectRole.viewer) ...[
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: true,
                icon: Icon(Icons.edit_outlined),
                label: Text('Puede editar'),
              ),
              ButtonSegment(
                value: false,
                icon: Icon(Icons.visibility_outlined),
                label: Text('Solo ve'),
              ),
            ],
            selected: {canEdit},
            showSelectedIcon: false,
            onSelectionChanged: onChanged == null
                ? null
                : (s) =>
                      onChanged(MemberAccess.forRole(role, canEdit: s.single)),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
        Text(
          role.summary(canEdit: canEdit),
          style: AppTypography.bodyMedium(palette),
        ),
        if (canEdit != role.canEdit)
          Text(
            'Cambiado a mano: lo habitual en ${role.label.toLowerCase()} es '
            '${role.canEdit ? 'poder editar' : 'solo ver'}.',
            style: AppTypography.caption(
              palette,
            ).copyWith(color: palette.warning),
          ),
      ],
    );
  }
}
