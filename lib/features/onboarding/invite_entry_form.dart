import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/access/app_invite.dart';
import '../../core/access/guest_welcome_store.dart';
import '../../core/cloud/cloud_providers.dart';
import '../../core/sync/cloud_account_setup.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_button.dart';
import 'guest_step_page.dart';

/// Crear la cuenta de quien viene invitado, o entrar con la que ya tiene.
abstract interface class InviteAccount {
  /// Falso: falta confirmar el correo.
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  });

  Future<void> signIn({required String email, required String password});
}

/// Ya hay una cuenta con ese correo.
class InviteAccountExists implements Exception {
  const InviteAccountExists();
}

class SupabaseInviteAccount implements InviteAccount {
  SupabaseInviteAccount(this._ref);

  final WidgetRef _ref;

  SupabaseClient get _client =>
      _ref.read(supabaseClientProvider) ??
      (throw StateError('La nube no está configurada'));

  @override
  Future<bool> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    final client = _client;
    final response = await client.auth.signUp(
      email: email,
      password: password,
      data: {'display_name': name, 'role': 'dp'},
    );
    // Con la confirmación puesta, la nube no dice que el correo ya existe:
    // devuelve una cuenta sin identidades.
    if (response.session == null &&
        (response.user?.identities?.isEmpty ?? false)) {
      throw const InviteAccountExists();
    }
    if (client.auth.currentUser == null) return false;
    await setUpCloudAccount(client);
    return true;
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    final client = _client;
    await client.auth.signInWithPassword(email: email, password: password);
    await setUpCloudAccount(client);
  }
}

/// Por qué no se ha podido entrar, para quien no sabe qué hay detrás.
String inviteAccountErrorText(Object e) {
  final text = e.toString().toLowerCase();
  if (e is InviteAccountExists || text.contains('already registered')) {
    return 'Ya hay una cuenta con ese correo. Entra con ella.';
  }
  if (text.contains('invalid login') || text.contains('invalid credentials')) {
    return 'El correo o la contraseña no son correctos.';
  }
  if (text.contains('email not confirmed')) {
    return 'Falta confirmar el correo: abre el mensaje que te ha llegado y '
        'pulsa el enlace.';
  }
  if (text.contains('rate limit') || text.contains('429')) {
    return 'Demasiados intentos seguidos. Espera unos minutos.';
  }
  if (text.contains('password')) {
    return 'Esa contraseña no vale: usa una más larga.';
  }
  if (text.contains('email')) return 'Ese correo no es válido.';
  return 'No se ha podido entrar. Revisa la conexión y vuelve a intentarlo.';
}

/// Primer día, 1 de 3: el código de la invitación y la cuenta, juntos.
class InviteEntryForm extends StatefulWidget {
  const InviteEntryForm({
    super.key,
    required this.account,
    required this.signedIn,
    required this.onRedeem,
    required this.onSignOut,
    required this.onBack,
    this.onUseIrisCloud,
    this.initialCode,
  });

  final InviteAccount account;

  /// Ya hay sesión: solo falta el código.
  final bool signedIn;

  /// Usa el código. Devuelve el error en palabras, o nulo si ha ido bien.
  final Future<String?> Function(String code) onRedeem;
  final Future<void> Function() onSignOut;
  final VoidCallback onBack;
  final Future<void> Function()? onUseIrisCloud;
  final String? initialCode;

  @override
  State<InviteEntryForm> createState() => _InviteEntryFormState();
}

class _InviteEntryFormState extends State<InviteEntryForm> {
  late final _code = TextEditingController(
    text: widget.initialCode == null
        ? ''
        : formatInviteCode(widget.initialCode!),
  );
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  /// Quien vuelve de confirmar el correo ya tiene la cuenta creada.
  late bool _hasAccount = widget.initialCode != null;
  bool _confirming = false;
  bool _showPassword = false;
  bool _busy = false;
  String? _codeError;
  String? _nameError;
  String? _emailError;
  String? _passwordError;
  String? _error;

  @override
  void dispose() {
    for (final c in [_code, _name, _email, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _check() {
    final needsAccount = !widget.signedIn;
    setState(() {
      _error = null;
      _codeError = normalizeInviteCode(_code.text) == null
          ? 'El código tiene 10 letras y números, como K7M2-QX9P-4C.'
          : null;
      _nameError = needsAccount && !_hasAccount && _name.text.trim().isEmpty
          ? 'Escribe tu nombre: es el que verá el equipo.'
          : null;
      _emailError =
          needsAccount &&
              !RegExp(
                r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
              ).hasMatch(_email.text.trim())
          ? 'Escribe tu correo.'
          : null;
      _passwordError = needsAccount && _password.text.length < 6
          ? 'Al menos 6 caracteres.'
          : null;
    });
    return [
      _codeError,
      _nameError,
      _emailError,
      _passwordError,
    ].every((e) => e == null);
  }

  Future<void> _enter() async {
    if (_busy || !_check()) return;
    // Al dar paso, la app se abre y esta pantalla desaparece a medias.
    final InviteEntryForm(:account, :onRedeem, :onUseIrisCloud, :signedIn) =
        widget;
    final code = normalizeInviteCode(_code.text)!;
    final email = _email.text.trim();
    final password = _password.text;
    setState(() => _busy = true);
    try {
      if (!signedIn) {
        await onUseIrisCloud?.call();
        if (_hasAccount || _confirming) {
          await account.signIn(email: email, password: password);
        } else {
          final entered = await account.signUp(
            name: _name.text.trim(),
            email: email,
            password: password,
          );
          if (!entered) {
            await GuestWelcomeStore.setPendingCode(code);
            if (mounted) setState(() => _confirming = true);
            return;
          }
        }
      }
      final error = await onRedeem(code);
      if (mounted) setState(() => _codeError = error);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = inviteAccountErrorText(e);
        if (e is InviteAccountExists) _hasAccount = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final error = _error;
    if (_confirming && !widget.signedIn) {
      return GuestStepPage(
        step: 1,
        title: 'Confirma tu correo',
        children: [
          Text(
            'Te hemos enviado un mensaje a ${_email.text.trim()}. Pulsa el '
            'enlace que trae y vuelve aquí.',
            style: AppTypography.bodyMedium(palette),
          ),
          if (error != null) GuestStepError(error),
          AppButton(
            label: 'Ya lo he confirmado',
            icon: Icons.check,
            loading: _busy,
            onTap: _enter,
          ),
          TextButton(
            onPressed: _busy ? null : () => setState(() => _confirming = false),
            child: const Text('Cambiar los datos'),
          ),
        ],
      );
    }
    return GuestStepPage(
      step: 1,
      title: 'Entra con tu invitación',
      children: [
        TextField(
          controller: _code,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          textInputAction: widget.signedIn
              ? TextInputAction.done
              : TextInputAction.next,
          onSubmitted: widget.signedIn ? (_) => _enter() : null,
          decoration: InputDecoration(
            labelText: 'Código o enlace',
            hintText: 'K7M2-QX9P-4C',
            errorText: _codeError,
            errorMaxLines: 3,
          ),
        ),
        if (!widget.signedIn)
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.md,
              children: [
                if (!_hasAccount)
                  TextField(
                    controller: _name,
                    textInputAction: TextInputAction.next,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    decoration: InputDecoration(
                      labelText: 'Tu nombre',
                      errorText: _nameError,
                    ),
                  ),
                TextField(
                  controller: _email,
                  autocorrect: false,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(
                    labelText: 'Correo',
                    errorText: _emailError,
                  ),
                ),
                TextField(
                  controller: _password,
                  obscureText: !_showPassword,
                  textInputAction: TextInputAction.done,
                  autofillHints: [
                    _hasAccount
                        ? AutofillHints.password
                        : AutofillHints.newPassword,
                  ],
                  onSubmitted: (_) => _enter(),
                  decoration: InputDecoration(
                    labelText: 'Contraseña',
                    helperText: _hasAccount ? null : 'Al menos 6 caracteres',
                    errorText: _passwordError,
                    suffixIcon: IconButton(
                      tooltip: _showPassword
                          ? 'Ocultar contraseña'
                          : 'Mostrar contraseña',
                      icon: Icon(
                        _showPassword
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _showPassword = !_showPassword),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (error != null) GuestStepError(error),
        AppButton(
          label: 'Entrar en el equipo',
          icon: Icons.login,
          loading: _busy,
          onTap: _enter,
        ),
        if (widget.signedIn)
          TextButton(
            onPressed: _busy ? null : widget.onSignOut,
            child: const Text('Usar otra cuenta'),
          )
        else
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _hasAccount = !_hasAccount;
                    _error = null;
                  }),
            child: Text(
              _hasAccount
                  ? 'No tengo cuenta: crear una'
                  : '¿Ya tienes cuenta? Inicia sesión',
            ),
          ),
        TextButton(
          onPressed: _busy ? null : _leave,
          child: const Text('Volver'),
        ),
      ],
    );
  }

  Future<void> _leave() async {
    final back = widget.onBack;
    await GuestWelcomeStore.setPendingCode(null);
    back();
  }
}
