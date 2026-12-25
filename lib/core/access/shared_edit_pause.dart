import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// El administrador ha puesto esta cuenta en «solo consulta» (026): de los
/// proyectos de otros se ve todo, pero no se cambia ni se marca nada. En los
/// suyos no cambia nada.
///
/// No es lo mismo que un puesto que solo consulta: esto es pasajero, y lo que
/// aún no había subido se guarda para cuando se abra. La pone la puerta de
/// acceso; quien sincroniza la mira sin pasar por Riverpod.
abstract final class SharedEditPause {
  static final active = ValueNotifier<bool>(false);

  /// [memberRole] es el papel guardado en el proyecto; nulo, es propio.
  static bool appliesTo(String? memberRole) =>
      active.value && memberRole != null;
}

final sharedEditPauseProvider = Provider<bool>((ref) {
  void changed() => ref.invalidateSelf();
  SharedEditPause.active.addListener(changed);
  ref.onDispose(() => SharedEditPause.active.removeListener(changed));
  return SharedEditPause.active.value;
});
