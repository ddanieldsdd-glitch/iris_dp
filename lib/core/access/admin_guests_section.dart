import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_usage_service.dart' show formatBytes;
import '../sync/realtime_hub.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app_snackbar.dart';
import 'access_switch.dart';
import 'admin_invites_section.dart';
import 'admin_service.dart';
import 'app_access.dart';
import 'guest_projects_screen.dart';
import 'update_mode_card.dart';

/// Ajustes → Invitados (solo administrador): quién entra, cuánto ocupa cada
/// cuenta, su tope y el mantenimiento de toda la app.
class AdminGuestsSection extends ConsumerWidget {
  const AdminGuestsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final accounts = ref.watch(adminAccountsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Cuentas', style: AppTypography.titleMedium(palette)),
            ),
            TextButton.icon(
              onPressed: () => GuestProjectsScreen.open(context),
              icon: const Icon(Icons.folder_shared_outlined, size: 18),
              label: const Text('Ver sus proyectos'),
            ),
            IconButton(
              tooltip: 'Volver a mirar',
              icon: const Icon(Icons.refresh, size: 18),
              onPressed: () => ref.invalidate(adminAccountsProvider),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        accounts.when(
          loading: () =>
              Text('Cargando…', style: AppTypography.caption(palette)),
          error: (e, _) => Text(
            'No se pudieron leer las cuentas (¿hay conexión y está aplicada '
            'la migración 016?).',
            style: AppTypography.caption(palette),
          ),
          data: (list) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final a in list) _AccountCard(account: a)],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        const AdminInvitesSection(),
        const SizedBox(height: AppSpacing.xl),
        const UpdateModeCard(),
      ],
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.account});

  final AdminAccount account;

  Future<void> _act(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function(AdminService s) action,
    String done,
  ) async {
    final service = ref.read(adminServiceProvider);
    if (service == null) return;
    try {
      await action(service);
      unawaited(ref.read(realtimeHubProvider)?.announceAccess());
      ref.invalidate(adminAccountsProvider);
      if (context.mounted) AppSnackBar.show(context, done);
    } catch (e) {
      if (context.mounted) AppSnackBar.showError(context, 'No se pudo: $e');
    }
  }

  Future<void> _editLimit(BuildContext context, WidgetRef ref) async {
    final current = account.storageLimitBytes;
    final text = await _askText(
      context,
      title: 'Tope de espacio de ${account.label}',
      hint: 'En MB. Vacío: sin tope.',
      initial: current == null ? '' : '${current ~/ (1024 * 1024)}',
      numeric: true,
    );
    if (text == null || !context.mounted) return;
    final mb = int.tryParse(text.trim());
    await _act(
      context,
      ref,
      (s) => s.setLimit(account.userId, mb == null ? null : mb * 1024 * 1024),
      mb == null ? 'Tope quitado.' : 'Tope: $mb MB.',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final a = account;
    final summary = accountSummary(a, now: DateTime.now());
    final (statusLabel, statusColor) = switch (a.status) {
      AccessStatus.active when a.viewOnly => ('Consulta', palette.warning),
      AccessStatus.active => ('Abierta', palette.success),
      AccessStatus.pending => ('Pendiente', palette.warning),
      AccessStatus.suspended => ('Cerrada', palette.error),
      AccessStatus.expired => ('Caducada', palette.warning),
    };
    final limit = a.storageLimitBytes;
    final usage =
        '${a.projectCount} proyectos · ${formatBytes(a.totalBytes)}'
        '${limit == null ? '' : ' de ${formatBytes(limit)}'}'
        ' (contenido ${formatBytes(a.contentBytes)}, historial '
        '${formatBytes(a.historyBytes)}, imágenes ${formatBytes(a.mediaBytes)})';

    return Card(
      color: palette.surface,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    a.isAdmin ? '${a.label} · administrador' : a.label,
                    style: AppTypography.bodyLarge(palette),
                  ),
                ),
                Text(
                  statusLabel,
                  style: AppTypography.label(
                    palette,
                  ).copyWith(color: statusColor),
                ),
              ],
            ),
            if (a.displayName.isNotEmpty)
              Text(a.email, style: AppTypography.caption(palette)),
            if (summary.isNotEmpty)
              Text(summary, style: AppTypography.caption(palette)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              usage,
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textSecondary),
            ),
            if (!a.isAdmin) ...[
              const SizedBox(height: AppSpacing.md),
              AccessSwitch(account: a),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => _editLimit(context, ref),
                  child: const Text('Tope de espacio'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String hint,
  required String initial,
  bool numeric = false,
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: numeric ? TextInputType.number : TextInputType.multiline,
        maxLines: numeric ? 1 : 3,
        decoration: InputDecoration(helperText: hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('Guardar'),
        ),
      ],
    ),
  ).whenComplete(controller.dispose);
}
