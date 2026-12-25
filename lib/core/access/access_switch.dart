import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../cloud/project_role.dart';
import '../sync/realtime_hub.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../widgets/app_snackbar.dart';
import 'access_words.dart';
import 'admin_service.dart';
import 'app_access.dart';
import 'app_access_service.dart';

/// Cómo entra una persona en IRIS (026).
enum AccessMode {
  open('Abierto'),
  view('Consulta'),
  closed('Cerrado');

  const AccessMode(this.label);

  final String label;

  String get hint => switch (this) {
    open => 'Ve y hace lo que le toca por su puesto.',
    view =>
      'Ve los proyectos del equipo, pero no puede marcar ni cambiar nada. '
          'En los suyos no cambia nada.',
    closed =>
      'Se cierra en segundos si tiene conexión; si no, cuando la recupere. '
          'Lo que tenga sin enviar se guarda en su equipo.',
  };
}

/// En qué estado está ahora. Nulo: aún sin aprobar.
AccessMode? accessModeOf(AdminAccount a) => switch (a.status) {
  AccessStatus.pending => null,
  AccessStatus.suspended => AccessMode.closed,
  _ => a.viewOnly ? AccessMode.view : AccessMode.open,
};

/// Sus puestos, última conexión, equipo y versión.
String accountSummary(AdminAccount a, {required DateTime now}) {
  final roles = [
    for (final code in a.projectRoles) ProjectRole.shortLabel(code),
  ];
  final seen = a.lastSeenAt;
  final ago = seen == null ? null : now.difference(seen);
  return [
    if (roles.isNotEmpty) roles.join(', '),
    // La nube lo apunta como mucho cada cinco minutos.
    if (ago != null)
      switch (ago) {
        _ when ago.inMinutes < 10 => 'conexión reciente',
        _ when ago.inHours < 1 => 'conectado hace ${ago.inMinutes} min',
        _ when ago.inHours < 24 => 'conectado hace ${ago.inHours} h',
        _ when ago.inDays == 1 => 'conectado hace 1 día',
        _ => 'conectado hace ${ago.inDays} días',
      },
    if (a.appVersion case final v?) '${_platform(a.appPlatform)} · versión $v',
  ].join(' · ');
}

String _platform(String? code) => switch (code) {
  'macos' => 'Mac',
  'windows' => 'Windows',
  'ios' => 'iPad o iPhone',
  'android' => 'Android',
  _ => 'IRIS',
};

/// Las horas de vuelta que se ofrecen de un toque.
List<DateTime> reopenChoices(DateTime now) {
  final evening = DateTime(now.year, now.month, now.day, 18);
  return [
    if (evening.isAfter(now)) evening,
    DateTime(now.year, now.month, now.day + 1, 7),
  ];
}

/// Abierto, solo consulta o cerrado, con mensaje y hora de vuelta. No cambia
/// nada hasta «Aplicar».
class AccessSwitch extends ConsumerStatefulWidget {
  const AccessSwitch({super.key, required this.account});

  final AdminAccount account;

  @override
  ConsumerState<AccessSwitch> createState() => _AccessSwitchState();
}

class _AccessSwitchState extends ConsumerState<AccessSwitch> {
  final _message = TextEditingController();
  AccessMode? _mode;
  DateTime? _reopenAt;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _message.addListener(() => setState(() {}));
    _reset();
  }

  @override
  void didUpdateWidget(AccessSwitch old) {
    super.didUpdateWidget(old);
    final a = widget.account, b = old.account;
    // Solo si ha cambiado en la nube: volver a mirar no borra lo escrito.
    if (a.status != b.status ||
        a.viewOnly != b.viewOnly ||
        a.message != b.message ||
        a.reopenAt != b.reopenAt) {
      _reset();
    }
  }

  void _reset() {
    _mode = accessModeOf(widget.account);
    _reopenAt = widget.account.reopenAt?.toLocal();
    _message.text = widget.account.message ?? '';
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  bool get _changed {
    final a = widget.account;
    if (_mode == null) return false;
    if (_mode != accessModeOf(a)) return true;
    if (_mode == AccessMode.open) return false;
    final at = a.reopenAt;
    return _message.text.trim() != (a.message ?? '') ||
        (at == null) != (_reopenAt == null) ||
        (at != null && !at.isAtSameMomentAs(_reopenAt!));
  }

  Future<void> _apply() async {
    final service = ref.read(adminServiceProvider);
    final mode = _mode;
    if (service == null || mode == null) return;
    final at = _reopenAt;
    if (mode != AccessMode.open && at != null && !at.isAfter(DateTime.now())) {
      AppSnackBar.showError(context, 'Esa hora ya ha pasado. Elige otra.');
      return;
    }
    setState(() => _busy = true);
    try {
      await service.setGate(
        widget.account.userId,
        mode,
        message: _message.text,
        reopenAt: at,
      );
      unawaited(ref.read(realtimeHubProvider)?.announceAccess());
      ref.invalidate(adminAccountsProvider);
      if (mounted) {
        AppSnackBar.show(context, switch (mode) {
          AccessMode.open => 'Acceso abierto.',
          AccessMode.view => 'Ahora solo puede consultar.',
          AccessMode.closed => 'Acceso cerrado.',
        });
      }
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, _errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _errorText(Object e) {
    if (e is PostgrestException) {
      if (AppAccessService.isMissingFunction(e)) {
        return 'Falta ejecutar la migración 026 en la nube.';
      }
      if (e.message.contains('IRIS_ACCESS_PAST')) {
        return 'Esa hora ya ha pasado. Elige otra.';
      }
    }
    return 'No se pudo cambiar el acceso: $e';
  }

  Future<void> _pickReopen() async {
    final now = DateTime.now();
    final from = _reopenAt ?? now.add(const Duration(hours: 1));
    final date = await showDatePicker(
      context: context,
      initialDate: from.isBefore(now) ? now : from,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    if (time == null || !mounted) return;
    setState(
      () => _reopenAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  Widget _reopenMenu() {
    final now = DateTime.now();
    final choices = reopenChoices(now);
    final at = _reopenAt;
    if (at != null && !choices.contains(at)) choices.insert(0, at);
    String label(DateTime d) {
      final text = reopenText(d, now: now);
      return text[0].toUpperCase() + text.substring(1);
    }

    // El valor 0 es «cuando yo lo abra» y -1, elegir otra.
    return DropdownButtonFormField<int>(
      key: ValueKey(at),
      initialValue: at?.millisecondsSinceEpoch ?? 0,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Volver a abrir'),
      items: [
        const DropdownMenuItem(value: 0, child: Text('Cuando yo lo abra')),
        for (final d in choices)
          DropdownMenuItem(
            value: d.millisecondsSinceEpoch,
            child: Text(label(d)),
          ),
        const DropdownMenuItem(value: -1, child: Text('Elegir fecha y hora…')),
      ],
      onChanged: _busy
          ? null
          : (v) {
              if (v == -1) {
                unawaited(_pickReopen());
                return;
              }
              setState(
                () => _reopenAt = v == null || v == 0
                    ? null
                    : DateTime.fromMillisecondsSinceEpoch(v),
              );
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final mode = _mode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<AccessMode>(
          segments: [
            for (final m in AccessMode.values)
              ButtonSegment(value: m, label: Text(m.label)),
          ],
          selected: {?mode},
          emptySelectionAllowed: true,
          showSelectedIcon: false,
          onSelectionChanged: _busy
              ? null
              // Tocar el que ya está no lo quita.
              : (s) => setState(() => _mode = s.firstOrNull ?? _mode),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          mode?.hint ??
              'Cuenta nueva sin aprobar: elige cómo entra y pulsa Aplicar.',
          style: AppTypography.caption(palette),
        ),
        if (mode == AccessMode.view || mode == AccessMode.closed) ...[
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _message,
            enabled: !_busy,
            maxLength: 500,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Mensaje que verá (opcional)',
              counterText: '',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _reopenMenu(),
        ],
        if (_changed) ...[
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            onPressed: _busy ? null : _apply,
            child: Text(_busy ? 'Aplicando…' : 'Aplicar'),
          ),
        ],
      ],
    );
  }
}

/// El mismo interruptor desde el equipo de un proyecto.
class AccessSwitchDialog extends ConsumerWidget {
  const AccessSwitchDialog({super.key, required this.userId});

  final String userId;

  static Future<void> show(BuildContext context, String userId) =>
      showDialog<void>(
        context: context,
        builder: (_) => AccessSwitchDialog(userId: userId),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final accounts = ref.watch(adminAccountsProvider);
    final account = accounts.valueOrNull
        ?.where((a) => a.userId == userId)
        .firstOrNull;
    return AlertDialog(
      title: Text(account?.label ?? 'Acceso a IRIS'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: account == null
              ? Text(
                  accounts.isLoading
                      ? 'Cargando…'
                      : 'No se pudo leer esta cuenta. Comprueba la conexión.',
                  style: AppTypography.bodyMedium(palette),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      accountSummary(account, now: DateTime.now()),
                      style: AppTypography.caption(palette),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Vale para todo IRIS, no solo para este proyecto.',
                      style: AppTypography.caption(palette),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    AccessSwitch(account: account),
                  ],
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
