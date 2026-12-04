import 'dart:convert';

import 'package:flutter/widgets.dart';

/// Dónde cae una pestaña que se suelta sobre un grupo: dentro, o en uno de
/// sus bordes, que parte el grupo en dos.
enum DockEdge { center, left, right, top, bottom }

/// Un trozo del estudio (UI.1): o una división en filas o columnas, o un
/// grupo de pestañas.
sealed class DockNode {
  Map<String, Object> toJson();

  static DockNode? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final tabs = raw['tabs'];
    if (tabs is List) {
      final ids = [
        for (final t in tabs)
          if (t is String) t,
      ];
      if (ids.isEmpty) return null;
      final active = raw['active'];
      return DockTabs(
        ids,
        active: active is int ? active.clamp(0, ids.length - 1) : 0,
      );
    }
    final kids = raw['split'];
    if (kids is! List) return null;
    final children = <DockNode>[];
    final weights = <double>[];
    final rawWeights = raw['w'];
    for (final (i, k) in kids.indexed) {
      final child = fromJson(k);
      if (child == null) continue;
      children.add(child);
      final w = rawWeights is List && i < rawWeights.length
          ? rawWeights[i]
          : null;
      weights.add(w is num && w > 0 ? w.toDouble() : 1);
    }
    if (children.isEmpty) return null;
    if (children.length == 1) return children.single;
    return DockSplit(
      raw['axis'] == 'v' ? Axis.vertical : Axis.horizontal,
      children,
      weights,
    );
  }
}

/// Varias piezas una al lado de otra ([Axis.horizontal]) o una encima de
/// otra, con lo que ocupa cada una.
class DockSplit extends DockNode {
  final Axis axis;
  final List<DockNode> children;

  /// Lo que ocupa cada hija, en proporción (suman lo que sea).
  final List<double> weights;

  DockSplit(this.axis, this.children, [List<double>? weights])
    : weights = weights ?? List.filled(children.length, 1.0, growable: true);

  @override
  Map<String, Object> toJson() => {
    'axis': axis == Axis.vertical ? 'v' : 'h',
    'split': [for (final c in children) c.toJson()],
    'w': [for (final w in weights) double.parse(w.toStringAsFixed(4))],
  };
}

/// Un grupo de pestañas: se ve la activa.
class DockTabs extends DockNode {
  final List<String> tabs;
  int active;

  DockTabs(this.tabs, {this.active = 0});

  String get current => tabs[active.clamp(0, tabs.length - 1)];

  @override
  Map<String, Object> toJson() => {'tabs': List.of(tabs), 'active': active};
}

/// El layout del estudio: un árbol de divisiones con pestañas en las hojas,
/// como el de Unreal. Cada pestaña (un visor o un panel) está una sola vez.
class StageDockLayout {
  DockNode root;

  StageDockLayout(this.root);

  /// Lo mínimo que ocupa una pieza al arrastrar un divisor, en proporción
  /// de su división.
  static const minShare = 0.08;

  factory StageDockLayout.decode(String text, StageDockLayout fallback) {
    try {
      final node = DockNode.fromJson(jsonDecode(text));
      if (node != null) return StageDockLayout(node);
    } on FormatException {
      // Un layout roto: el de partida.
    }
    return fallback;
  }

  /// Con la versión del layout de partida, si se da.
  String encode({int? version}) => jsonEncode({
    ...root.toJson(),
    if (version != null) 'v': version,
  });

  /// Como [StageDockLayout.decode], con la versión con que se guardó (0 si
  /// no la lleva).
  static (StageDockLayout, int) decodeVersioned(
    String text,
    StageDockLayout fallback,
  ) {
    var v = 0;
    try {
      final raw = jsonDecode(text);
      if (raw is Map && raw['v'] is int) v = raw['v'] as int;
    } on FormatException {
      return (fallback, 0);
    }
    return (StageDockLayout.decode(text, fallback), v);
  }

  StageDockLayout copy() => StageDockLayout(DockNode.fromJson(root.toJson())!);

  /// Todas las pestañas, en orden.
  List<String> get tabs => [for (final g in groups) ...g.tabs];

  bool contains(String tab) => groupOf(tab) != null;

  /// Los grupos de pestañas, de izquierda a derecha y de arriba abajo.
  List<DockTabs> get groups {
    final out = <DockTabs>[];
    void walk(DockNode n) {
      switch (n) {
        case DockTabs():
          out.add(n);
        case DockSplit():
          n.children.forEach(walk);
      }
    }

    walk(root);
    return out;
  }

  DockTabs? groupOf(String tab) {
    for (final g in groups) {
      if (g.tabs.contains(tab)) return g;
    }
    return null;
  }

  /// La pone delante en su grupo.
  bool activate(String tab) {
    final g = groupOf(tab);
    if (g == null) return false;
    g.active = g.tabs.indexOf(tab);
    return true;
  }

  /// Quita [tab]; un grupo que se queda vacío desaparece y su sitio pasa a
  /// sus vecinos. La última pestaña no se quita.
  bool close(String tab) {
    final g = groupOf(tab);
    if (g == null || tabs.length <= 1) return false;
    final i = g.tabs.indexOf(tab);
    g.tabs.removeAt(i);
    if (g.active >= g.tabs.length || g.active > i) {
      g.active = (g.active - 1).clamp(0, g.tabs.length);
    }
    if (g.tabs.isEmpty) _removeNode(g);
    return true;
  }

  /// Abre [tab] si no está: junto a [near] si se da y está, si no en el
  /// borde [edge] de todo. La deja delante.
  void open(String tab, {String? near, DockEdge edge = DockEdge.right}) {
    if (contains(tab)) {
      activate(tab);
      return;
    }
    final target = near == null ? null : groupOf(near);
    if (target != null) {
      target.tabs.add(tab);
      target.active = target.tabs.length - 1;
      return;
    }
    _insertAtEdge(root, DockTabs([tab]), edge, share: 0.25);
  }

  /// Abre [tab] en un grupo nuevo al borde [edge] del grupo de [near]
  /// (o de todo, si no está).
  void openBeside(String tab, String near, DockEdge edge) {
    if (contains(tab)) {
      activate(tab);
      return;
    }
    _insertAtEdge(groupOf(near) ?? root, DockTabs([tab]), edge, share: 0.26);
  }

  /// Lleva [tab] al grupo de [to] (dentro o a un borde, que lo parte).
  bool move(String tab, String to, DockEdge edge) {
    final from = groupOf(tab);
    final target = groupOf(to);
    if (from == null || target == null) return false;
    if (identical(from, target) &&
        (edge == DockEdge.center || from.tabs.length == 1)) {
      return false;
    }
    // Se quita de donde está sin que su grupo, si queda vacío, se lleve
    // por delante el de destino.
    from.tabs.remove(tab);
    from.active = from.active.clamp(
      0,
      from.tabs.isEmpty ? 0 : from.tabs.length - 1,
    );
    if (edge == DockEdge.center) {
      target.tabs.add(tab);
      target.active = target.tabs.length - 1;
    } else {
      _insertAtEdge(target, DockTabs([tab]), edge, share: 0.5);
    }
    if (from.tabs.isEmpty) _removeNode(from);
    return true;
  }

  /// Arrastra el divisor [index] de [split] (entre la hija index y la
  /// siguiente) [delta] en proporción del total.
  static void resize(DockSplit split, int index, double delta) {
    if (index < 0 || index + 1 >= split.children.length) return;
    final total = split.weights.fold<double>(0, (a, b) => a + b);
    final a = split.weights[index] / total;
    final b = split.weights[index + 1] / total;
    final d = delta.clamp(minShare - a, b - minShare);
    split.weights[index] = (a + d) * total;
    split.weights[index + 1] = (b - d) * total;
  }

  // Pone [node] en el borde [edge] de [at]: si su padre ya parte en ese
  // sentido, como hermana; si no, una división nueva en su lugar.
  void _insertAtEdge(
    DockNode at,
    DockNode node,
    DockEdge edge, {
    required double share,
  }) {
    final axis = edge == DockEdge.left || edge == DockEdge.right
        ? Axis.horizontal
        : Axis.vertical;
    final before = edge == DockEdge.left || edge == DockEdge.top;
    final parent = _parentOf(at);
    if (parent != null && parent.axis == axis) {
      final i = parent.children.indexOf(at);
      final w = parent.weights[i];
      parent.weights[i] = w * (1 - share);
      final at2 = before ? i : i + 1;
      parent.children.insert(at2, node);
      parent.weights.insert(at2, w * share);
      return;
    }
    final split = DockSplit(
      axis,
      before ? [node, at] : [at, node],
      before ? [share, 1 - share] : [1 - share, share],
    );
    _replace(at, split);
  }

  void _removeNode(DockNode n) {
    final parent = _parentOf(n);
    if (parent == null) return; // la raíz no se quita
    final i = parent.children.indexOf(n);
    final w = parent.weights.removeAt(i);
    parent.children.removeAt(i);
    // Su sitio pasa a la vecina.
    if (parent.weights.isNotEmpty) {
      parent.weights[i.clamp(0, parent.weights.length - 1)] += w;
    }
    if (parent.children.length == 1) {
      final only = parent.children.single;
      final grand = _parentOf(parent);
      if (only is DockSplit && grand != null && grand.axis == only.axis) {
        // Se aplana: sus hijas pasan al abuelo, en proporción.
        final j = grand.children.indexOf(parent);
        final share = grand.weights[j];
        final sum = only.weights.fold<double>(0, (a, b) => a + b);
        grand.children
          ..removeAt(j)
          ..insertAll(j, only.children);
        grand.weights
          ..removeAt(j)
          ..insertAll(j, [for (final w in only.weights) share * w / sum]);
      } else {
        _replace(parent, only);
      }
    }
  }

  void _replace(DockNode old, DockNode now) {
    if (identical(root, old)) {
      root = now;
      return;
    }
    final parent = _parentOf(old)!;
    parent.children[parent.children.indexOf(old)] = now;
  }

  DockSplit? _parentOf(DockNode n) {
    DockSplit? found;
    void walk(DockNode at) {
      if (found != null || at is! DockSplit) return;
      for (final c in at.children) {
        if (identical(c, n)) {
          found = at;
          return;
        }
        walk(c);
      }
    }

    walk(root);
    return found;
  }
}
