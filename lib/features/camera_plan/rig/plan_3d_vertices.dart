import 'dart:ui';

import '../arch/arch_solid.dart';
import '../camera_plan_element_model.dart';
import '../plan_segment.dart';
import 'plan_rig.dart';

/// Modelar en el 3D (ST.2): las puntas de una pared y los vértices de un
/// forjado o un volumen se arrastran en el visor. Aquí, qué asas lleva cada
/// pieza y cómo queda al soltar una, con imán a las demás puntas y a la
/// rejilla.
abstract final class Plan3dVertices {
  /// A cuánto se pega una punta a otra, en metros.
  static const reachM = 0.2;

  /// Paso de la rejilla, en metros.
  static const gridM = 0.05;

  /// Dos puntas de pared a menos de esto (en el lienzo) están unidas.
  static const _joined = 0.5;

  /// Las asas de [el] para el visor: `{id, z, closed, pts: [[x, y]…]}` en
  /// metros de la planta (y hacia arriba), o nula si no tiene.
  static Map<String, Object>? of(PlanElement el, String id, double mpu) {
    final List<Offset> pts;
    final bool closed;
    double z = PlanLevel.of(el);
    if (PlanSegment.isSegment(el) && PlanSegment.kind(el) == PlanSegment.kindWall) {
      pts = [PlanSegment.start(el), PlanSegment.end(el)];
      closed = false;
    } else if (ArchSolid.isSolid(el) && ArchSolid.outlineM(el).length >= 3) {
      pts = ArchSolid.outline(el, mpu);
      closed = true;
      z += ArchSolid.isSlab(el) ? ArchSolid.slabTopM(el) : ArchSolid.bottomM(el);
    } else {
      return null;
    }
    return {
      'id': id,
      'z': _r(z),
      'closed': closed,
      'pts': [for (final p in pts) _xy(p, mpu)],
    };
  }

  /// Suelta el asa [i] de [el] en ([x], [y]) metros de la planta. Con
  /// [insert], es la del centro del lado [i]: se añade un vértice ahí.
  /// Devuelve las piezas cambiadas (una pared arrastra las que se unen a
  /// esa punta), o vacía si nada cambia.
  static List<PlanElement> move(
    PlanElement el,
    int i,
    double x,
    double y,
    List<PlanElement> all,
    double mpu, {
    bool insert = false,
    bool snap = true,
  }) {
    final wanted = Offset(x / mpu, -y / mpu);
    if (PlanSegment.isSegment(el)) {
      if (i < 0 || i > 1) return const [];
      final old = i == 0 ? PlanSegment.start(el) : PlanSegment.end(el);
      final joined = <(PlanElement, bool)>[
        (el, i == 0),
        for (final o in all)
          if (!identical(o, el) && _isWall(o)) ...[
            if ((PlanSegment.start(o) - old).distance < _joined) (o, true),
            if ((PlanSegment.end(o) - old).distance < _joined) (o, false),
          ],
      ];
      final at = snap
          ? snapTo(wanted, _targets(all, mpu, skip: {for (final (o, _) in joined) o}), mpu)
          : wanted;
      if ((at - old).distance < 1e-6) return const [];
      for (final (o, isStart) in joined) {
        isStart ? PlanSegment.setStart(o, at) : PlanSegment.setEnd(o, at);
      }
      return {for (final (o, _) in joined) o}.toList();
    }
    if (!ArchSolid.isSolid(el)) return const [];
    final outline = ArchSolid.outline(el, mpu);
    if (i < 0 || i >= outline.length) return const [];
    final others = [
      for (final (k, p) in outline.indexed)
        if (insert || k != i) p,
    ];
    final at = snap
        ? snapTo(wanted, [...others, ..._targets(all, mpu, skip: {el})], mpu)
        : wanted;
    final local = ArchSolid.toLocalM(el, at, mpu);
    final pts = ArchSolid.outlineM(el).toList();
    if (insert) {
      pts.insert(i + 1, local);
    } else {
      if ((pts[i] - local).distance < 1e-6) return const [];
      pts[i] = local;
    }
    el.props[ArchSolid.outlineKey] = [
      for (final p in pts) [_r(p.dx), _r(p.dy)],
    ];
    return [el];
  }

  /// Quita el vértice [i] de un forjado o volumen (deja al menos tres).
  static bool remove(PlanElement el, int i) {
    if (!ArchSolid.isSolid(el)) return false;
    final pts = ArchSolid.outlineM(el).toList();
    if (pts.length <= 3 || i < 0 || i >= pts.length) return false;
    pts.removeAt(i);
    el.props[ArchSolid.outlineKey] = [
      for (final p in pts) [_r(p.dx), _r(p.dy)],
    ];
    return true;
  }

  /// [p] (lienzo) pegado a la punta más cercana de [targets] si está a
  /// menos de [reachM]; si no, a la rejilla.
  static Offset snapTo(Offset p, Iterable<Offset> targets, double mpu) {
    Offset? best;
    var bestD = reachM / mpu;
    for (final t in targets) {
      final d = (t - p).distance;
      if (d < bestD) {
        bestD = d;
        best = t;
      }
    }
    if (best != null) return best;
    final g = gridM / mpu;
    return Offset((p.dx / g).round() * g, (p.dy / g).round() * g);
  }

  static bool _isWall(PlanElement el) =>
      PlanSegment.isSegment(el) && PlanSegment.kind(el) == PlanSegment.kindWall;

  /// Las puntas a las que se pega: las de las paredes y los vértices de
  /// forjados y volúmenes, salvo los de [skip].
  static Iterable<Offset> _targets(
    List<PlanElement> all,
    double mpu, {
    required Set<PlanElement> skip,
  }) sync* {
    for (final o in all) {
      if (skip.contains(o)) continue;
      if (_isWall(o)) {
        yield PlanSegment.start(o);
        yield PlanSegment.end(o);
      } else if (ArchSolid.isSolid(o)) {
        yield* ArchSolid.outline(o, mpu);
      }
    }
  }

  static List<double> _xy(Offset p, double mpu) => [
    _r(p.dx * mpu),
    _r(-p.dy * mpu),
  ];

  static double _r(double v) => (v * 1000).round() / 1000;
}

/// Qué se dibuja a mano en el 3D (ST.2).
enum Plan3dDrawKind {
  walls('Paredes', 'Toca cada esquina; termina tocando la primera para '
      'cerrar, con Intro o con «Terminar».'),
  slab('Forjado', 'Toca cada esquina del forjado; termina tocando la primera o '
      'con «Terminar».'),
  volume('Volumen', 'Toca cada esquina de su planta; termina tocando la '
      'primera o con «Terminar».'),
  hole('Hueco en forjado', 'Dibuja el hueco dentro de un forjado o un volumen (una '
      'escalera, un patio); termina tocando la primera esquina.');

  final String label;
  final String hint;

  const Plan3dDrawKind(this.label, this.hint);

  bool get closed => this != walls;

  static Plan3dDrawKind? fromName(Object? name) =>
      values.where((k) => k.name == name).firstOrNull;
}

/// Lo dibujado punto a punto en el 3D pasa a piezas de la planta.
abstract final class Plan3dDraw {
  /// El suelo o volumen de [all] con un hueco nuevo de esquinas [ptsM]
  /// (metros de la planta): el que contiene su centro. Nulo si no cae en
  /// ninguno o no da para un hueco.
  static PlanElement? hole(
    List<Offset> ptsM,
    List<PlanElement> all,
    double mpu,
  ) {
    final pts = <Offset>[];
    for (final m in ptsM) {
      final p = Plan3dVertices.snapTo(Offset(m.dx / mpu, -m.dy / mpu), pts, mpu);
      if (pts.isNotEmpty && (pts.last - p).distance < 1e-6) continue;
      pts.add(p);
    }
    if (pts.length > 2 && (pts.last - pts.first).distance < 1e-6) {
      pts.removeLast();
    }
    if (pts.length < 3) return null;
    final centre = pts.reduce((a, b) => a + b) / pts.length.toDouble();
    // El más alto de los que lo contienen (un forjado sobre un volumen).
    PlanElement? host;
    for (final el in all) {
      if (!ArchSolid.isSolid(el) || !ArchSolid.contains(el, centre, mpu)) {
        continue;
      }
      if (host == null || ArchSolid.topM(el) > ArchSolid.topM(host)) host = el;
    }
    if (host == null) return null;
    ArchSolid.setHoles(host, [
      ...ArchSolid.holesM(host),
      [for (final p in pts) ArchSolid.toLocalM(host, p, mpu)],
    ]);
    return host;
  }

  /// Las piezas nuevas para los puntos [ptsM] (metros de la planta, y
  /// hacia arriba), pegados a las puntas de [all] y a la rejilla. Vacío si
  /// no dan para una pieza.
  static List<PlanElement> build(
    Plan3dDrawKind kind,
    List<Offset> ptsM,
    List<PlanElement> all,
    double mpu,
  ) {
    final pts = <Offset>[];
    for (final m in ptsM) {
      final p = Plan3dVertices.snapTo(
        Offset(m.dx / mpu, -m.dy / mpu),
        [...Plan3dVertices._targets(all, mpu, skip: const {}), ...pts],
        mpu,
      );
      if (pts.isNotEmpty && (pts.last - p).distance < 1e-6) continue;
      pts.add(p);
    }
    // Volver a la primera cierra el contorno.
    var closed = kind.closed;
    if (pts.length > 2 && (pts.last - pts.first).distance < 1e-6) {
      pts.removeLast();
      closed = true;
    }
    if (kind == Plan3dDrawKind.walls) {
      if (pts.length < 2) return const [];
      return [
        for (var i = 0; i < pts.length - (closed ? 0 : 1); i++)
          PlanSegment.create(start: pts[i], end: pts[(i + 1) % pts.length]),
      ];
    }
    if (pts.length < 3) return const [];
    final origin =
        pts.reduce((a, b) => a + b) / pts.length.toDouble();
    return [
      ArchSolid.create(
        kind == Plan3dDrawKind.slab ? RigType.slab : RigType.volume,
        origin,
        [for (final p in pts) (p - origin) * mpu],
      ),
    ];
  }
}
