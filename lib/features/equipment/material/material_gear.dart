import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'material_models.dart';
import 'material_text.dart';

/// Un utensilio del catálogo: un combo, una cardellini, una tela…
///
/// Los datos son de un modelo concreto ([reference]), que sirve de guía: lo
/// que traiga la casa de alquiler puede ser otro. Lo que el fabricante no
/// publica no está.
class MaterialGear {
  final String id;
  final MaterialBlock block;
  final String kind;
  final String name;

  /// Cómo se llama en el set, para reconocerlo en una lista.
  final List<String> aliases;
  final String use;
  final String? size;

  /// Pitochos (macho) y barriles (hembra), en milímetros.
  final List<int> male;
  final List<int> female;
  final double? minM;
  final double? maxM;
  final double? payloadKg;
  final double? weightKg;
  final String? grips;
  final double? stops;
  final List<({String label, String value})> extra;

  final String? reference;
  final DataOrigin? origin;
  final String? sourceLabel;
  final String? sourceUrl;
  final String? verifiedAt;

  MaterialGear.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      block = MaterialBlock.parse(json['block'] as String),
      kind = json['kind'] as String,
      name = json['name'] as String,
      aliases = (json['aliases'] as List).cast<String>(),
      use = json['use'] as String,
      size = json['size'] as String?,
      male = (json['male'] as List? ?? const []).cast<int>(),
      female = (json['female'] as List? ?? const []).cast<int>(),
      minM = (json['minM'] as num?)?.toDouble(),
      maxM = (json['maxM'] as num?)?.toDouble(),
      payloadKg = (json['payloadKg'] as num?)?.toDouble(),
      weightKg = (json['weightKg'] as num?)?.toDouble(),
      grips = json['grips'] as String?,
      stops = (json['stops'] as num?)?.toDouble(),
      extra = [
        for (final e in (json['extra'] as List? ?? const []).cast<List>())
          (label: e[0] as String, value: e[1] as String),
      ],
      reference = (json['reference'] as Map?)?['model'] as String?,
      origin = switch ((json['reference'] as Map?)?['status']) {
        'CONFIRMADO' => DataOrigin.manufacturer,
        'SECUNDARIO' => DataOrigin.secondary,
        _ => null,
      },
      sourceLabel = (json['reference'] as Map?)?['sourceLabel'] as String?,
      sourceUrl = (json['reference'] as Map?)?['sourceUrl'] as String?,
      verifiedAt = (json['reference'] as Map?)?['verifiedAt'] as String?;

  /// Como se guarda en la línea. El prefijo lo separa de las luces.
  String get ref => 'gear-$id';

  static String _mm(List<int> v) => [for (final x in v) '$x mm'].join(' y ');

  /// «Pitocho 16 · barril 28 · hasta 3,5 m · 40 kg».
  String get summary {
    final parts = [
      if (male.isNotEmpty) 'pitocho ${male.join('/')}',
      if (female.isNotEmpty) 'barril ${female.join('/')}',
      if (maxM != null) 'hasta ${formatNumber(maxM!)} m',
      if (payloadKg != null) 'aguanta ${formatNumber(payloadKg!)} kg',
      if (grips != null) _lower(grips!),
      if (stops != null) 'quita ${formatNumber(stops!)} stops',
    ];
    final text = parts.isEmpty ? (size ?? '') : parts.join(' · ');
    return text.isEmpty ? '' : '${text[0].toUpperCase()}${text.substring(1)}';
  }

  static String _lower(String v) => '${v[0].toLowerCase()}${v.substring(1)}';

  List<MaterialFact> get facts => [
    (label: 'Para qué', value: use, origin: null),
    if (male.isNotEmpty) (label: 'Pitocho', value: _mm(male), origin: origin),
    if (female.isNotEmpty)
      (label: 'Barril', value: _mm(female), origin: origin),
    if (minM != null && maxM != null)
      (
        label: block == MaterialBlock.rigging && kind == 'bars'
            ? 'Largo'
            : 'Altura',
        value: 'De ${formatNumber(minM!)} a ${formatNumber(maxM!)} m',
        origin: origin,
      ),
    if (payloadKg != null)
      (
        label: 'Carga máxima',
        value: '${formatNumber(payloadKg!)} kg',
        origin: origin,
      ),
    if (grips != null) (label: 'Coge', value: grips!, origin: origin),
    if (size != null) (label: 'Medida', value: size!, origin: origin),
    if (stops != null)
      (
        label: 'Luz que quita',
        value: '${formatNumber(stops!)} stops',
        origin: origin,
      ),
    if (weightKg != null)
      (label: 'Peso', value: '${formatNumber(weightKg!)} kg', origin: origin),
    for (final e in extra) (label: e.label, value: e.value, origin: origin),
  ];

  bool matches(String query) {
    final text = plainText('$name ${aliases.join(' ')} ${reference ?? ''}');
    return plainText(
      query,
    ).split(' ').where((w) => w.isNotEmpty).every(text.contains);
  }
}

/// `assets/catalog/gear.json`. Se edita a mano; no sale del Excel.
class GearCatalog {
  static Map<String, MaterialGear> _byRef = const {};

  static Iterable<MaterialGear> get all => _byRef.values;
  static MaterialGear? of(String? ref) => ref == null ? null : _byRef[ref];

  static Future<void> ensureLoaded([AssetBundle? bundle]) async {
    if (_byRef.isNotEmpty) return;
    final data = await (bundle ?? rootBundle).load('assets/catalog/gear.json');
    load(utf8.decode(data.buffer.asUint8List()));
  }

  static void load(String json) {
    _byRef = {
      for (final e in (jsonDecode(json) as List).cast<Map<String, dynamic>>())
        'gear-${e['id']}': MaterialGear.fromJson(e),
    };
  }
}

/// Algo del catálogo que se puede poner en la lista: una luz o un utensilio.
class MaterialEntry {
  final MaterialLight? light;
  final MaterialGear? gear;

  const MaterialEntry.light(MaterialLight this.light) : gear = null;
  const MaterialEntry.gear(MaterialGear this.gear) : light = null;

  String get ref => light?.ref ?? gear!.ref;

  /// El mismo en todos los aparatos, para que hablen de la misma línea.
  String get uid => light == null ? ref : 'light-$ref';
  MaterialBlock get block => light == null ? gear!.block : MaterialBlock.lights;
  String get kind => light?.kind ?? gear!.kind;
  String get name => light?.name ?? gear!.name;
  String get summary => light?.summary ?? gear!.summary;
  String? get snapshot => light?.snapshot;

  bool matches(String query) => light == null
      ? gear!.matches(query)
      : MaterialFilter(query: query).matches(light!);
}
