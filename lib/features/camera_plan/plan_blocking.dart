import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'camera_plan_constants.dart';
import 'camera_plan_element_model.dart';
import 'light_overrides.dart';
import 'plan_marks.dart';

/// El movimiento de un plano (UI.14): cámara y actores van de marca en
/// marca a la vez (la marca 2 de todos es el mismo momento), en lugar de
/// grabar la toma. Cada tramo dura lo que tarda quien más anda, a paso de
/// persona, y en cada marca se para un momento. Sin esquema nuevo: sale de
/// `pathPoints` y [PlanMarks].
class PlanBlocking {
  /// Lo que dura cada tramo (de la marca i a la i+1), en segundos.
  final List<double> segments;

  /// La pausa en cada marca, en segundos.
  final double hold;

  const PlanBlocking(this.segments, {this.hold = defaultHold});

  /// A paso de persona; la cámara, un poco más despacio.
  static const actorSpeed = 1.2;
  static const cameraSpeed = 1.0;
  static const defaultHold = 0.5;

  /// Lo mínimo de un tramo, aunque solo se gire.
  static const minSegment = 0.8;

  /// Se mueve en el plano: tiene más de una posición.
  static bool moves(PlanElement el) =>
      PlanMarks.canMark(el) && el.pathPoints.isNotEmpty;

  static PlanBlocking of(List<PlanElement> elements, double metersPerUnit) {
    var marks = 1;
    for (final el in elements) {
      if (moves(el)) marks = math.max(marks, PlanMarks.positionsOf(el));
    }
    final segments = <double>[];
    for (var i = 0; i + 1 < marks; i++) {
      var longest = minSegment;
      for (final el in elements) {
        if (!moves(el) || PlanMarks.positionsOf(el) <= i + 1) continue;
        if (el.type == ElementType.light) continue;
        final a = PlanMarks.atPosition(el, i).position;
        final b = PlanMarks.atPosition(el, i + 1).position;
        final metres = (b - a).distance * metersPerUnit;
        final speed = el.type == ElementType.camera ? cameraSpeed : actorSpeed;
        longest = math.max(longest, metres / speed);
      }
      segments.add(longest);
    }
    return PlanBlocking(segments);
  }

  /// Hay algo que animar.
  bool get isEmpty => segments.isEmpty;

  /// Cuántas marcas tiene el plano.
  int get marks => segments.length + 1;

  /// Lo que dura todo: tramos y pausas (también en la primera marca).
  double get total =>
      segments.fold<double>(0, (a, b) => a + b) + hold * segments.length;

  /// El instante en que se llega a la marca [mark] (tras su pausa, se sale).
  double arrival(int mark) {
    var t = 0.0;
    for (var i = 0; i < mark && i < segments.length; i++) {
      t += hold + segments[i];
    }
    return t;
  }

  /// En qué punto del recorrido se está a los [t] segundos: 1,5 es a medio
  /// camino de la marca 2 a la 3 (contando desde 0).
  double positionAt(double t) {
    var at = 0.0;
    for (var i = 0; i < segments.length; i++) {
      at += hold;
      if (t < at) return i.toDouble();
      final end = at + segments[i];
      if (t < end) return i + (t - at) / segments[i];
      at = end;
    }
    return segments.length.toDouble();
  }

  /// Cómo está [el] en el punto [position] del recorrido: entre dos marcas,
  /// a medio camino (arranca y frena suave) y girando por el lado corto. Un
  /// foco cambia al llegar a la marca. Quien tiene menos marcas se queda
  /// en su última.
  static PlanElement poseAt(PlanElement el, double position) {
    if (!moves(el)) return el;
    final i = position.floor();
    final f = position - i;
    final a = PlanMarks.atPosition(el, i);
    if (f <= 0 || el.type == ElementType.light) {
      return identical(a, el) ? _still(el) : a;
    }
    final b = PlanMarks.atPosition(el, i + 1);
    final e = f * f * (3 - 2 * f);
    var turn = (b.rotation - a.rotation) % 360;
    if (turn > 180) turn -= 360;
    if (turn < -180) turn += 360;
    final copy = identical(a, el) ? _still(el) : a;
    return copy
      ..position = Offset.lerp(a.position, b.position, e)!
      ..rotation = a.rotation + turn * e;
  }

  /// [el] en su sitio, como copia sin recorrido (para no tocar el de la
  /// planta).
  static PlanElement _still(PlanElement el) {
    final copy = LightOverrides.clone(el)
      ..pathPoints = []
      ..shotOverride = el.shotOverride
      ..layer = el.layer;
    copy.props.remove(PlanMarks.rotKey);
    copy.props.remove(PlanMarks.lightKey);
    return copy;
  }
}

/// El reloj de la animación del plano, el mismo para la planta, el 3D de
/// IRIS Stage y el VF (UI.14). [position] es el punto del recorrido (ver
/// [PlanBlocking.positionAt]); nulo, sin animar (todo en su marca 1).
class PlanPlayback extends ChangeNotifier {
  PlanPlayback._();
  static final instance = PlanPlayback._();

  PlanBlocking _blocking = const PlanBlocking([]);
  double _t = 0;
  bool _playing = false;
  bool _active = false;
  Timer? _timer;
  DateTime? _last;

  /// ½×, 1× o 2×.
  double speed = 1;

  /// Pararse al llegar a cada marca (para ensayar paso a paso).
  bool stopAtMarks = false;

  void setSpeed(double v) {
    speed = v;
    notifyListeners();
  }

  void setStopAtMarks(bool v) {
    stopAtMarks = v;
    notifyListeners();
  }

  PlanBlocking get blocking => _blocking;
  bool get playing => _playing;

  /// Se está viendo el movimiento (reproduciendo o parado a medias).
  bool get active => _active;
  double get time => _t;
  double? get position => _active ? _blocking.positionAt(_t) : null;

  /// La animación de estos [elements]: si cambian las marcas, se rehace.
  void load(List<PlanElement> elements, double metersPerUnit) {
    final next = PlanBlocking.of(elements, metersPerUnit);
    if (listEquals(next.segments, _blocking.segments)) return;
    _blocking = next;
    if (_t > next.total) _t = next.total;
    if (next.isEmpty) stop();
    notifyListeners();
  }

  void play() {
    if (_blocking.isEmpty) return;
    if (_t >= _blocking.total) _t = 0;
    _active = true;
    _playing = true;
    _last = DateTime.now();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
    notifyListeners();
  }

  void pause() {
    _playing = false;
    _timer?.cancel();
    notifyListeners();
  }

  void toggle() => _playing ? pause() : play();

  /// Fuera de la animación: todo vuelve a su marca 1.
  void stop() {
    _timer?.cancel();
    final was = _active;
    _playing = false;
    _active = false;
    _t = 0;
    if (was) notifyListeners();
  }

  /// Ir al segundo [t] (la barra de tiempo).
  void seek(double t) {
    if (_blocking.isEmpty) return;
    _t = t.clamp(0, _blocking.total).toDouble();
    _active = true;
    notifyListeners();
  }

  void _tick() {
    final now = DateTime.now();
    final dt = now.difference(_last ?? now).inMicroseconds / 1e6;
    _last = now;
    final before = _blocking.positionAt(_t);
    _t += dt * speed;
    final after = _blocking.positionAt(_t);
    if (stopAtMarks && after.floor() > before.floor() && after < before + 1) {
      // Llega a una marca: se para en ella.
      _t = _blocking.arrival(after.floor());
      pause();
      return;
    }
    if (_t >= _blocking.total) {
      _t = _blocking.total;
      pause();
      return;
    }
    notifyListeners();
  }

  @visibleForTesting
  void debugReset() {
    stop();
    _blocking = const PlanBlocking([]);
    speed = 1;
    stopAtMarks = false;
  }
}
