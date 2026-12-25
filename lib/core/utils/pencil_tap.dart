import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Qué pide el doble toque (o el apretón) del Apple Pencil, según lo que
/// cada uno tenga elegido en los Ajustes del iPad.
enum PencilTapAction { eraser, previous, palette }

/// El doble toque en el cuerpo del Apple Pencil. Fuera del iPad no avisa.
class PencilTap {
  PencilTap._();

  static final PencilTap instance = PencilTap._();

  static const channel = MethodChannel('com.iris_dp/pencil');

  final List<ValueChanged<PencilTapAction>> _listeners = [];
  bool _started = false;

  void addListener(ValueChanged<PencilTapAction> listener) {
    _listeners.add(listener);
    _start();
  }

  void removeListener(ValueChanged<PencilTapAction> listener) =>
      _listeners.remove(listener);

  void _start() {
    if (_started || kIsWeb || !Platform.isIOS) return;
    _started = true;
    channel.setMethodCallHandler((call) async {
      if (call.method != 'tap' || _listeners.isEmpty) return;
      // El folio abierto encima es el que atiende.
      _listeners.last(
        PencilTapAction.values.asNameMap()[call.arguments] ??
            PencilTapAction.eraser,
      );
    });
    unawaited(
      channel.invokeMethod<void>('listen').catchError((Object _) {
        // Sin la parte nativa, el lápiz sigue dibujando igual.
        _started = false;
      }),
    );
  }
}
