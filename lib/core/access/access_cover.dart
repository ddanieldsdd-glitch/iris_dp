import 'package:flutter/material.dart';

/// Tapa la app con [cover] mientras está [blocked].
///
/// La puerta de acceso está en la raíz, por debajo de las pantallas que se
/// abren encima: con un proyecto abierto, cambiar solo la raíz no se vería.
/// Por eso, si hay algo abierto, [cover] va además como pantalla de arriba,
/// sin vuelta atrás. Lo de debajo no se cierra: al volver a abrir el acceso
/// se sigue donde se estaba.
class AccessCover extends StatefulWidget {
  const AccessCover({
    super.key,
    required this.blocked,
    required this.cover,
    required this.child,
    this.overOpenScreens = true,
  });

  final bool blocked;
  final bool overOpenScreens;
  final WidgetBuilder cover;
  final Widget child;

  @override
  State<AccessCover> createState() => _AccessCoverState();
}

class _AccessCoverState extends State<AccessCover> {
  Route<void>? _route;
  NavigatorState? _navigator;
  final _changes = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _syncLater();
  }

  @override
  void didUpdateWidget(AccessCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncLater();
  }

  // Tocar el navegador durante la construcción no está permitido.
  void _syncLater() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());

  void _sync() {
    if (!mounted) return;
    final navigator = _navigator = Navigator.of(context);
    final wanted = widget.blocked && widget.overOpenScreens;
    final route = _route;
    if (route != null) {
      if (wanted) {
        _changes.value++;
      } else {
        _route = null;
        if (route.isActive) navigator.removeRoute(route);
      }
      return;
    }
    if (!wanted || !navigator.canPop()) return;
    final cover = _route = PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => PopScope(
        canPop: false,
        child: ValueListenableBuilder(
          valueListenable: _changes,
          builder: (context, _, _) => widget.cover(context),
        ),
      ),
    );
    navigator.push(cover).then((_) {
      // Algo de debajo la quitó (una pantalla que se cerraba sola): otra vez.
      if (_route != cover) return;
      _route = null;
      _syncLater();
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  @override
  void dispose() {
    final route = _route;
    final navigator = _navigator;
    _route = null;
    if (route != null && navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted && route.isActive) navigator.removeRoute(route);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.blocked ? widget.cover(context) : widget.child;
}
