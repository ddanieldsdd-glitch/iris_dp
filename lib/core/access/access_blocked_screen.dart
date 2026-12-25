import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_screen.dart';
import '../../features/onboarding/invite_entry_form.dart';
import '../cloud/cloud_usage_service.dart' show formatBytes;
import '../cloud/profile_providers.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../update/app_update_providers.dart';
import '../update/update_actions_row.dart';
import '../widgets/app_button.dart';
import 'access_words.dart';
import 'app_access.dart';
import 'guest_welcome_store.dart';

Future<void> openAuthFromGate(BuildContext context) => openAuthScreen(context);

Future<void> signOutFromGate(WidgetRef ref) => signOutCloud(ref);

/// Lo que se ve cuando la app no se puede abrir. Nada del equipo se borra.
class AccessBlockedScreen extends ConsumerStatefulWidget {
  const AccessBlockedScreen({
    super.key,
    required this.verdict,
    required this.check,
    required this.checking,
    required this.onRetry,
    required this.onSignIn,
    required this.onSignOut,
    this.onRedeem,
    this.onUseIrisCloud,
    @visibleForTesting this.account,
  });

  final AccessVerdict verdict;
  final AccessCheck? check;
  final bool checking;
  final Future<void> Function() onRetry;
  final Future<void> Function() onSignIn;
  final Future<void> Function() onSignOut;

  /// Usa un código de invitación. Devuelve el error en palabras, o nulo si
  /// ha ido bien.
  final Future<String?> Function(String code)? onRedeem;

  /// Prepara la nube de IRIS antes de crear una cuenta o entrar.
  final Future<void> Function()? onUseIrisCloud;

  /// La cuenta en la nube (otra en las pruebas).
  final InviteAccount? account;

  @override
  ConsumerState<AccessBlockedScreen> createState() =>
      _AccessBlockedScreenState();
}

class _AccessBlockedScreenState extends ConsumerState<AccessBlockedScreen> {
  bool _busy = false;
  final _codeCtrl = TextEditingController();
  String? _codeError;

  /// Entra con una invitación: código y cuenta juntos. Sigue ahí aunque la
  /// cuenta pase de «sin sesión» a «pendiente» a mitad del camino.
  bool _inviting = false;

  /// El código que se escribió antes de ir a confirmar el correo.
  String? _savedCode;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  bool get _acceptsCode =>
      widget.onRedeem != null &&
      (widget.verdict == AccessVerdict.pending ||
          widget.verdict == AccessVerdict.expired);

  Future<void> _redeem() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) return;
    String? error;
    await _run(() async => error = await widget.onRedeem!(code));
    if (mounted) setState(() => _codeError = error);
  }

  @override
  void initState() {
    super.initState();
    unawaited(
      GuestWelcomeStore.pendingCode().then((code) {
        if (code == null || !mounted) return;
        setState(() {
          _savedCode = code;
          _inviting = true;
        });
      }),
    );
    if (widget.verdict == AccessVerdict.outdated) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => ref.read(appUpdateProvider.notifier).check(force: true),
      );
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ({IconData icon, String title, String body}) get _copy {
    final check = widget.check;
    return switch (widget.verdict) {
      AccessVerdict.needsSignIn => (
        icon: Icons.login,
        title: 'Inicia sesión para usar IRIS',
        body:
            'Entra con tu cuenta. Si te han invitado a un proyecto, ten a '
            'mano el código o el enlace.',
      ),
      AccessVerdict.pending => (
        icon: Icons.hourglass_top,
        title: 'Tu cuenta está pendiente',
        body:
            check?.message ??
            'Si te han invitado, escribe aquí el código de la invitación. '
                'Si no, el administrador tiene que aprobar tu cuenta; cuando '
                'lo haga, pulsa Reintentar.',
      ),
      AccessVerdict.expired => (
        icon: Icons.event_busy,
        title: 'Tu periodo de IRIS ha terminado',
        body:
            check?.message ??
            'Tus proyectos siguen guardados en este equipo. Si tienes un '
                'código nuevo, escríbelo aquí.',
      ),
      AccessVerdict.suspended => (
        icon: Icons.lock_outline,
        title: 'Acceso cerrado',
        body: [
          if (check?.message case final m?)
            '«$m»'
          else
            'El administrador ha cerrado el acceso de esta cuenta.',
          if (check?.reopenAt case final at?)
            'Vuelve a abrir ${reopenText(at, now: DateTime.now())}, con '
                'conexión.',
          'Tus datos siguen guardados en este equipo.',
        ].join('\n\n'),
      ),
      AccessVerdict.maintenance => (
        icon: Icons.construction,
        title: 'IRIS se está actualizando',
        body: [
          if (check?.maintenanceMessage case final m?) '«$m»',
          'Lo que no se había enviado sigue guardado en este equipo. Se '
              'abrirá solo al terminar.',
        ].join('\n\n'),
      ),
      AccessVerdict.outdated => (
        icon: Icons.system_update_alt,
        title: 'Hace falta actualizar IRIS',
        body:
            'Esta versión ya no se puede usar. Instala la nueva para '
            'seguir.',
      ),
      AccessVerdict.offlineExpired => (
        icon: Icons.wifi_off,
        title: 'Conéctate a internet',
        body:
            'IRIS necesita comprobar tu acceso. Sin conexión funciona '
            '${offlineGraceText(check?.offlineGrace ?? kAccessOfflineGrace)} '
            'desde la última comprobación.',
      ),
      AccessVerdict.open => (icon: Icons.check, title: '', body: ''),
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onRedeem = widget.onRedeem;
    if (_inviting &&
        onRedeem != null &&
        (widget.verdict == AccessVerdict.needsSignIn || _acceptsCode)) {
      return InviteEntryForm(
        initialCode: _savedCode,
        signedIn: widget.verdict != AccessVerdict.needsSignIn,
        account: widget.account ?? SupabaseInviteAccount(ref),
        onUseIrisCloud: widget.onUseIrisCloud,
        onRedeem: onRedeem,
        onSignOut: widget.onSignOut,
        onBack: () => setState(() => _inviting = false),
      );
    }
    final copy = _copy;
    final update = widget.verdict == AccessVerdict.outdated
        ? ref.watch(appUpdateProvider).availableRelease
        : null;
    final busy = _busy || widget.checking;

    return Scaffold(
      backgroundColor: palette.background,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(copy.icon, size: 40, color: palette.accent),
                const SizedBox(height: AppSpacing.md),
                Text(copy.title, style: AppTypography.titleLarge(palette)),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  copy.body,
                  style: AppTypography.bodyMedium(
                    palette,
                  ).copyWith(color: palette.textSecondary),
                ),
                const SizedBox(height: AppSpacing.lg),
                if (_acceptsCode) ...[
                  TextField(
                    controller: _codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Código de invitación',
                      hintText: 'K7M2-QX9P-4C (o pega el enlace)',
                      errorText: _codeError,
                      errorMaxLines: 3,
                    ),
                    onSubmitted: (_) => _redeem(),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AppButton(
                    label: 'Usar el código',
                    icon: Icons.key,
                    loading: busy,
                    onTap: _redeem,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
                if (update != null) ...[
                  UpdateActionsRow(release: update, showDismissLater: false),
                  const SizedBox(height: AppSpacing.md),
                ],
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    if (widget.verdict == AccessVerdict.needsSignIn) ...[
                      AppButton(
                        label: 'Iniciar sesión',
                        icon: Icons.login,
                        loading: busy,
                        onTap: () => _run(widget.onSignIn),
                      ),
                      if (onRedeem != null)
                        AppButton(
                          label: 'Tengo una invitación',
                          icon: Icons.key,
                          variant: AppButtonVariant.secondary,
                          onTap: () => setState(() => _inviting = true),
                        ),
                    ] else
                      AppButton(
                        label: 'Reintentar',
                        icon: Icons.refresh,
                        loading: busy,
                        onTap: () => _run(widget.onRetry),
                      ),
                    if (widget.verdict == AccessVerdict.pending ||
                        widget.verdict == AccessVerdict.suspended ||
                        widget.verdict == AccessVerdict.expired)
                      AppButton(
                        label: 'Cerrar sesión',
                        icon: Icons.logout,
                        variant: AppButtonVariant.ghost,
                        onTap: () => _run(widget.onSignOut),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Aviso fijo cuando la cuenta ha llegado a su tope de espacio.
class QuotaExceededBanner extends StatelessWidget {
  const QuotaExceededBanner({super.key, required this.check});

  final AccessCheck check;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final used = check.usedBytes ?? 0;
    final limit = check.storageLimitBytes ?? 0;
    return Material(
      color: palette.warning.withValues(alpha: 0.15),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.cloud_off_outlined, color: palette.warning, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Has llegado al límite de espacio en la nube '
                '(${formatBytes(used)} de ${formatBytes(limit)}). Los '
                'cambios se guardan en este equipo, pero no se suben hasta '
                'que el administrador amplíe el límite.',
                style: AppTypography.caption(palette),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
