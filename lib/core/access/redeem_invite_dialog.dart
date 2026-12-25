import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/cloud_providers.dart';
import 'app_invite.dart';
import 'app_invite_service.dart';

typedef InviteRedeemer = Future<InviteRedemption> Function(String code);

/// Escribir el código de una invitación con la cuenta ya dentro de IRIS: la
/// pantalla de acceso solo lo pide a las cuentas pendientes, así que a un
/// segundo proyecto no había forma de entrar por enlace.
class RedeemInviteDialog extends StatefulWidget {
  const RedeemInviteDialog({super.key, required this.redeem});

  final InviteRedeemer redeem;

  /// Nulo si se cancela.
  static Future<InviteRedemption?> show(BuildContext context, WidgetRef ref) {
    final client = ref.read(supabaseClientProvider);
    if (client == null) return Future.value();
    return showDialog<InviteRedemption>(
      context: context,
      builder: (_) => RedeemInviteDialog(
        redeem: (code) => AppInviteService(client).redeem(code),
      ),
    );
  }

  @override
  State<RedeemInviteDialog> createState() => _RedeemInviteDialogState();
}

class _RedeemInviteDialogState extends State<RedeemInviteDialog> {
  final _code = TextEditingController();
  String? _error;
  var _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    if (_busy) return;
    final code = normalizeInviteCode(_code.text);
    if (code == null) {
      setState(
        () =>
            _error = 'El código tiene 10 letras y números, como K7M2-QX9P-4C.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.redeem(code);
      if (mounted) Navigator.pop(context, result);
    } on InviteLinksUnavailable catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } catch (e) {
      if (mounted) setState(() => _error = inviteErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Usar un código de invitación'),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _code,
        autofocus: true,
        autocorrect: false,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: 'Código de invitación',
          hintText: 'K7M2-QX9P-4C (o pega el enlace)',
          errorText: _error,
          errorMaxLines: 3,
        ),
        onSubmitted: (_) => _use(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: _busy ? null : _use,
        child: Text(_busy ? 'Comprobando…' : 'Entrar'),
      ),
    ],
  );
}

/// Qué ha pasado al usar el código, en palabras.
String redemptionText(InviteRedemption r) {
  if (r.projects.isNotEmpty) {
    return 'Ya estás en el equipo. El proyecto se está descargando.';
  }
  if (r.redeemed > 0) return 'Invitación usada.';
  return 'Ya habías usado este código.';
}
