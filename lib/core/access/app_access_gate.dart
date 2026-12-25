import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../cloud/cloud_providers.dart';
import '../cloud/cloud_runtime_config.dart';
import '../cloud/supabase_config.dart';
import '../sync/realtime_hub.dart';
import '../utils/error_log.dart';
import 'access_blocked_screen.dart';
import 'access_cover.dart';
import 'app_access.dart';
import 'app_access_service.dart';
import 'app_invite.dart';
import 'app_invite_service.dart';
import 'guest_welcome_store.dart';
import 'shared_edit_pause.dart';
import 'view_only_banner.dart';

/// Las compilaciones que traen la nube de IRIS (las que se reparten) piden
/// sesión y permiso del administrador. Las de desarrollo, sin claves, no.
bool get accessControlEnforced => SupabaseConfig.isConfigured;

/// Deja pasar a la app solo con el acceso abierto. Comprueba al abrir, al
/// volver a primer plano, cada minuto, al cambiar la sesión y cuando el
/// administrador avisa de un cambio. Nunca borra nada
/// del equipo: con el acceso cerrado, la app simplemente no se abre.
class AppAccessGate extends ConsumerStatefulWidget {
  const AppAccessGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppAccessGate> createState() => _AppAccessGateState();
}

class _AppAccessGateState extends ConsumerState<AppAccessGate>
    with WidgetsBindingObserver {
  AccessVerdict? _verdict;
  AccessCheck? _check;
  bool _checking = false;
  bool _again = false;
  Timer? _ticker;
  Timer? _noticed;
  StreamSubscription<void>? _notices;
  StreamSubscription<AuthState>? _authSub;
  int? _localBuild;
  String _localVersion = '';
  DateTime? _reportedAt;

  /// Se está usando un código: hasta apuntar a qué proyecto da paso no se
  /// abre la app, que si no empezaría por el recorrido de siempre.
  Future<void>? _redeeming;

  @override
  void initState() {
    super.initState();
    if (!accessControlEnforced) return;
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) => _evaluate());
    ref.listenManual(realtimeHubProvider, fireImmediately: true, (_, hub) {
      _notices?.cancel();
      _notices = hub?.accessNotices.listen((_) {
        // Varios avisos seguidos son una sola comprobación.
        _noticed?.cancel();
        _noticed = Timer(const Duration(milliseconds: 500), _evaluate);
      });
    });
    _listenAuth();
    _evaluate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _noticed?.cancel();
    _notices?.cancel();
    _authSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _evaluate();
  }

  void _listenAuth() {
    _authSub?.cancel();
    final client = ref.read(supabaseClientProvider);
    _authSub = client?.auth.onAuthStateChange.listen((event) {
      if (event.event == AuthChangeEvent.signedIn ||
          event.event == AuthChangeEvent.signedOut ||
          event.event == AuthChangeEvent.userUpdated) {
        _evaluate();
      }
    });
  }

  /// Usa la nube de esta compilación (no una puesta a mano).
  bool get _onIrisCloud =>
      CloudRuntimeConfig.isActive &&
      CloudRuntimeConfig.url == SupabaseConfig.url;

  Future<void> _evaluate() async {
    if (_checking) {
      _again = true;
      return;
    }
    _checking = true;
    try {
      do {
        _again = false;
        await _evaluateOnce();
      } while (_again && mounted);
    } finally {
      _checking = false;
    }
  }

  Future<void> _evaluateOnce() async {
    if (_localBuild == null) {
      final info = await PackageInfo.fromPlatform();
      _localBuild = int.tryParse(info.buildNumber) ?? 0;
      _localVersion = info.version;
    }
    final client = _onIrisCloud ? ref.read(supabaseClientProvider) : null;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _set(AccessVerdict.needsSignIn, null);
      return;
    }

    // Mientras llega la respuesta, la última guardada: sin conexión se entra
    // enseguida si aún vale.
    final cached = await AccessCheckCache.load(user.id);
    if (_verdict == null && cached != null) {
      _set(_decide(cached, fresh: false), cached);
    }

    try {
      var check = await AppAccessService(client).fetch();
      if (check.status == AccessStatus.pending &&
          await _redeemForEmail(client)) {
        check = await AppAccessService(client).fetch();
      }
      await AccessCheckCache.save(check);
      _reportSeen(client);
      await _redeeming;
      _set(_decide(check, fresh: true), check);
    } on AccessCheckUnavailable {
      // La nube aún no tiene la migración 016: se entra como hasta ahora.
      _set(AccessVerdict.open, null);
    } catch (e, st) {
      await ErrorLog.recordUnlessOffline(e, st, context: 'Comprobar el acceso');
      _set(_decide(cached, fresh: false), cached);
    }
  }

  /// Cada 5 minutos como mucho: la comprobación va cada minuto.
  void _reportSeen(SupabaseClient client) {
    final now = DateTime.now();
    final last = _reportedAt;
    if (last != null && now.difference(last).inMinutes < 5) return;
    _reportedAt = now;
    unawaited(
      AppAccessService(
        client,
      ).reportSeen(_localVersion, Platform.operatingSystem),
    );
  }

  /// Una cuenta nueva a la que invitaron por correo entra sin código.
  Future<bool> _redeemForEmail(SupabaseClient client) async {
    try {
      final result = await AppInviteService(client).redeem();
      await _rememberWelcome(client, result);
      return result.access;
    } on InviteLinksUnavailable {
      return false;
    } catch (e, st) {
      await ErrorLog.recordUnlessOffline(
        e,
        st,
        context: 'Invitación por correo',
      );
      return false;
    }
  }

  /// Al abrirse, la app empezará por el proyecto al que le han invitado.
  Future<void> _rememberWelcome(
    SupabaseClient client,
    InviteRedemption result,
  ) async {
    final user = client.auth.currentUser;
    if (user == null) return;
    await GuestWelcomeStore.add(user.id, result.projects);
  }

  Future<String?> _redeemCode(String input) async {
    final code = normalizeInviteCode(input);
    if (code == null) {
      return 'El código tiene 10 letras y números, como K7M2-QX9P-4C.';
    }
    final client = ref.read(supabaseClientProvider);
    if (client == null) return inviteErrorText('IRIS_INVITE_SIGNIN');
    final saved = Completer<void>();
    _redeeming = saved.future;
    try {
      final result = await AppInviteService(client).redeem(code);
      await _rememberWelcome(client, result);
      await GuestWelcomeStore.setPendingCode(null);
      saved.complete();
      await _evaluate();
      if (!result.access && _verdict != AccessVerdict.open) {
        return 'El código es bueno, pero no da acceso a IRIS: el '
            'administrador tiene que aprobar tu cuenta.';
      }
      return null;
    } on InviteLinksUnavailable catch (e) {
      return e.toString();
    } catch (e) {
      return inviteErrorText(e);
    } finally {
      if (!saved.isCompleted) saved.complete();
      _redeeming = null;
    }
  }

  AccessVerdict _decide(AccessCheck? check, {required bool fresh}) =>
      decideAccess(
        last: check,
        fresh: fresh,
        localBuild: _localBuild ?? 0,
        now: DateTime.now(),
        updatesItself: !Platform.isIOS,
      );

  void _set(AccessVerdict verdict, AccessCheck? check) {
    if (!mounted) return;
    ref.read(accessCheckProvider.notifier).state = check;
    SharedEditPause.active.value = check?.viewOnly ?? false;
    if (verdict != AccessVerdict.open && _verdict == AccessVerdict.open) {
      // Lo que se estaba escribiendo se guarda al salir del campo.
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (verdict == _verdict && identical(check, _check)) return;
    setState(() {
      _verdict = verdict;
      _check = check;
    });
  }

  /// Vuelve a la nube de IRIS si se había elegido solo local u otra.
  Future<void> _useIrisCloud() async {
    if (_onIrisCloud) return;
    await CloudRuntimeConfig.enable();
    ref.invalidate(supabaseClientProvider);
    ref.invalidate(authStateProvider);
    ref.invalidate(isCloudModeProvider);
    _listenAuth();
  }

  Future<void> _signIn() async {
    await _useIrisCloud();
    if (!mounted) return;
    await openAuthFromGate(context);
    ref.invalidate(currentUserProvider);
    await _evaluate();
  }

  Future<void> _signOut() async {
    await signOutFromGate(ref);
    await _evaluate();
  }

  @override
  Widget build(BuildContext context) {
    if (!accessControlEnforced) return widget.child;
    final verdict = _verdict;
    if (verdict == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final check = _check;
    return AccessCover(
      blocked: verdict != AccessVerdict.open,
      // Quien cierra su sesión lo hace desde Ajustes, que se cierra solo.
      overOpenScreens: verdict != AccessVerdict.needsSignIn,
      cover: (_) => AccessBlockedScreen(
        verdict: verdict,
        check: _check,
        checking: _checking,
        onRetry: _evaluate,
        onSignIn: _signIn,
        onSignOut: _signOut,
        onRedeem: _redeemCode,
        onUseIrisCloud: _useIrisCloud,
      ),
      // Siempre la misma forma: poner o quitar un aviso no reinicia la app.
      child: Column(
        children: [
          if (check != null && check.overQuota)
            QuotaExceededBanner(check: check),
          const ViewOnlyBanner(),
          Expanded(key: const ValueKey('app'), child: widget.child),
        ],
      ),
    );
  }
}
