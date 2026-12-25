import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sync/realtime_hub.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app_snackbar.dart';
import 'admin_service.dart';

/// Qué se puede exigir al terminar una actualización.
class UpdateModeStatus {
  const UpdateModeStatus(this.state, this.releases);

  final AppStateRow state;

  /// La última publicada de cada sistema.
  final List<PublishedRelease> releases;

  static const platforms = {'macos': 'Mac', 'windows': 'Windows'};

  PublishedRelease? of(String platform) =>
      releases.where((r) => r.platform == platform).firstOrNull;

  /// La más nueva de las dos.
  PublishedRelease? get newest => releases.isEmpty
      ? null
      : releases.reduce((a, b) => b.build > a.build ? b : a);

  /// Está en Mac y en Windows: exigirla no deja a nadie fuera.
  bool get everywhere => platforms.keys.every((p) => isReady(p));

  bool isReady(String platform) {
    final top = newest;
    return top != null && of(platform)?.build == top.build;
  }

  /// Se ha publicado con la actualización ya empezada.
  bool get isNew {
    final since = state.updatedAt;
    final at = newest?.publishedAt;
    return state.maintenance &&
        since != null &&
        at != null &&
        at.isAfter(since);
  }

  /// Los sistemas a los que aún no ha llegado la más nueva.
  List<String> get missing => [
    for (final MapEntry(:key, :value) in platforms.entries)
      if (!isReady(key)) value,
  ];
}

/// Cierra IRIS a todos menos al administrador mientras se publica, y al
/// terminar abre y, si se quiere, exige la versión nueva (B.3).
class UpdateModeCard extends ConsumerStatefulWidget {
  const UpdateModeCard({super.key});

  @override
  ConsumerState<UpdateModeCard> createState() => _UpdateModeCardState();
}

class _UpdateModeCardState extends ConsumerState<UpdateModeCard> {
  /// Mientras se publica se mira sola si la versión ya está.
  static const _poll = Duration(seconds: 30);

  final _message = TextEditingController();
  late final Timer _ticker;
  bool _busy = false;

  /// Lo que se ha tocado a mano; si no, se exige cuando la hay nueva.
  bool? _require;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(_poll, (_) {
      final on =
          ref.read(updateModeProvider).valueOrNull?.state.maintenance ?? false;
      if (on && !_busy) ref.invalidate(updateModeProvider);
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    _message.dispose();
    super.dispose();
  }

  Future<void> _set({
    required bool maintenance,
    String? message,
    int? minBuild,
    required String done,
  }) async {
    final service = ref.read(adminServiceProvider);
    if (service == null) return;
    setState(() => _busy = true);
    try {
      await service.setAppState(
        maintenance: maintenance,
        message: message,
        minBuild: minBuild,
      );
      unawaited(ref.read(realtimeHubProvider)?.announceAccess());
      _require = null;
      ref.invalidate(updateModeProvider);
      if (mounted) AppSnackBar.show(context, done);
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, 'No se pudo: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cerrar IRIS al equipo?'),
        content: const Text(
          'Se cierra a todos menos a ti hasta que pulses «Terminar y abrir». '
          'Lo que tengan sin enviar se guarda en su equipo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Empezar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _set(
      maintenance: true,
      message: _message.text,
      done: 'IRIS está cerrado al equipo.',
    );
  }

  bool _requires(UpdateModeStatus s) => s.everywhere && (_require ?? s.isNew);

  Future<void> _finish(UpdateModeStatus s) {
    final target = _requires(s) ? s.newest : null;
    return _set(
      maintenance: false,
      // La mínima nunca baja.
      minBuild: target != null && target.build > s.state.minBuild
          ? target.build
          : null,
      done: target == null
          ? 'IRIS está abierto.'
          : 'IRIS está abierto. Hace falta la ${target.version}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final caption = AppTypography.caption(
      palette,
    ).copyWith(color: palette.textSecondary);
    final value = ref.watch(updateModeProvider);
    final status = value.valueOrNull;
    final on = status?.state.maintenance ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          on ? 'Actualizando' : 'Actualizar IRIS',
          style: AppTypography.titleMedium(palette),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (status == null)
          Text(
            value.isLoading
                ? 'Cargando…'
                : 'No se pudo leer el estado. Comprueba la conexión.',
            style: caption,
          )
        else if (on)
          ..._updating(status, caption)
        else ...[
          Text(
            'Cierra IRIS a todos menos a ti mientras publicas una versión.',
            style: caption,
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _message,
            enabled: !_busy,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Mensaje para el equipo (opcional)',
              hintText: 'Volvemos en media hora con la versión nueva.',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: _busy ? null : _start,
            child: const Text('Empezar actualización'),
          ),
        ],
      ],
    );
  }

  List<Widget> _updating(UpdateModeStatus s, TextStyle caption) {
    final palette = context.palette;
    final newest = s.newest;
    return [
      Text('IRIS está cerrado a todos menos a ti.', style: caption),
      if (s.state.message case final m?) Text('«$m»', style: caption),
      const SizedBox(height: AppSpacing.md),
      for (final MapEntry(:key, :value) in UpdateModeStatus.platforms.entries)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: Row(
            children: [
              Expanded(
                child: Text(value, style: AppTypography.bodyMedium(palette)),
              ),
              Text(
                switch (s.of(key)) {
                  null => 'sin publicar',
                  final r when s.isNew && s.isReady(key) =>
                    '${r.version} lista',
                  final r when !s.isReady(key) => 'aún en ${r.version}',
                  final r => r.version,
                },
                style: AppTypography.bodyMedium(palette).copyWith(
                  color: s.isNew && s.isReady(key)
                      ? palette.success
                      : palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      if (newest != null)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(
            'Exigir la versión ${newest.version}',
            style: AppTypography.bodyMedium(palette),
          ),
          subtitle: Text(
            !s.everywhere
                ? 'Falta la de ${s.missing.join(' y ')}: si la exigieras, '
                      'quien la usa no podría entrar.'
                : 'Quien tenga una anterior tendrá que actualizar para '
                      'entrar. En iPad y iPhone solo se avisa.',
            style: caption,
          ),
          value: _requires(s),
          onChanged: _busy || !s.everywhere
              ? null
              : (v) => setState(() => _require = v),
        ),
      const SizedBox(height: AppSpacing.sm),
      FilledButton(
        onPressed: _busy ? null : () => _finish(s),
        child: const Text('Terminar y abrir'),
      ),
    ];
  }
}
