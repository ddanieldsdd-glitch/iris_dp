import 'light_quick_add.dart' show LightColorMode;

/// Lo que dice la ficha de una luz y no está en la base: cómo da el color,
/// lo que consume de la red, lúmenes, peso… Sale de `specs` en
/// `assets/catalog/lights.json` y se lee por `externalId`
/// (`LightOpticsCatalog.specsOf`). Un dato que la fuente no publica es `null`.
class LightSpecs {
  final LightColorMode? color;

  /// Consumo máximo de red, en vatios. `powerW` de la base es la potencia
  /// nominal de la lámpara.
  final double? drawW;
  final double? lumens;

  /// Con qué se midieron: «4000 K».
  final String? lumensCondition;

  /// Peso del cabezal, sin balasto ni accesorios.
  final double? weightKg;
  final String? ip;
  final bool battery;

  /// Con qué accesorio y temperatura se midieron los lux.
  final String? photometryCondition;

  /// Lux de una ficha que no publica el haz: se enseñan, pero no entran en
  /// el cálculo de la planta.
  final double? refLux;
  final double? refDistanceM;

  const LightSpecs({
    this.color,
    this.drawW,
    this.lumens,
    this.lumensCondition,
    this.weightKg,
    this.ip,
    this.battery = false,
    this.photometryCondition,
    this.refLux,
    this.refDistanceM,
  });

  static const none = LightSpecs();

  factory LightSpecs.fromJson(Map<String, dynamic> json) {
    double? number(String key) => (json[key] as num?)?.toDouble();
    return LightSpecs(
      color: LightColorMode.values.asNameMap()[json['color']],
      drawW: number('drawW'),
      lumens: number('lumens'),
      lumensCondition: json['lumensCondition'] as String?,
      weightKg: number('weightKg'),
      ip: json['ip'] as String?,
      battery: json['battery'] == true,
      photometryCondition: json['photometryCondition'] as String?,
      refLux: number('refLux'),
      refDistanceM: number('refDistanceM'),
    );
  }
}
