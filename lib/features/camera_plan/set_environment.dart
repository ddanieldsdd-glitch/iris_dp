import 'light/ambient.dart';

/// Qué es el entorno de un set (F6.21.1): un plató, donde solo alumbran los
/// focos; un interior, donde el sol y el cielo entran por los huecos; o un
/// exterior, con cielo, sol y terreno. Va en la planta del set y lo usan el
/// fotómetro, el 3D y Unreal.
enum SetEnvironmentKind {
  studio('Plató', 'Solo los focos: sin sol ni cielo'),
  interior('Interior', 'El sol y el cielo entran por puertas y ventanas'),
  exterior('Exterior', 'Cielo, sol y terreno');

  final String label;
  final String hint;
  const SetEnvironmentKind(this.label, this.hint);
}

/// El suelo de un exterior.
enum SetGround {
  grass('Hierba', 0x4f6b35, 'grass'),
  dirt('Tierra', 0x7a6248, 'earth'),
  asphalt('Asfalto', 0x3a3a3c, 'asphalt'),
  concrete('Hormigón', 0x9a968e, 'concrete-floor');

  final String label;

  /// Color del suelo (0xRRGGBB), en el 3D y en Unreal.
  final int rgb;

  /// Su material de la biblioteca, con textura.
  final String mat;
  const SetGround(this.label, this.rgb, this.mat);
}

/// Cómo está el suelo: solo cambia la imagen, no los lux que llegan. En las
/// salas cerradas sigue seco.
enum SetWet {
  dry('Seco'),
  wet('Mojado'),
  puddles('Charcos');

  final String label;
  const SetWet(this.label);
}

/// Lo gastado que está el sitio: suciedad al pie de las paredes, chorretones y
/// manchas. Como el agua, solo cambia la imagen del 3D.
enum SetWear {
  clean('Nuevo'),
  used('Usado'),
  old('Viejo');

  final String label;
  const SetWear(this.label);
}

class SetEnvironment {
  final SetEnvironmentKind kind;
  final SetGround ground;
  final SetWet wet;
  final SetWear wear;

  const SetEnvironment({
    this.kind = SetEnvironmentKind.interior,
    this.ground = SetGround.grass,
    this.wet = SetWet.dry,
    this.wear = SetWear.clean,
  });

  bool get isStudio => kind == SetEnvironmentKind.studio;
  bool get isExterior => kind == SetEnvironmentKind.exterior;

  /// El ambiente con el que se mide en este entorno: en un plató no hay sol
  /// ni cielo, aunque el esquema de luz sea de día.
  PlanAmbient effective(PlanAmbient ambient) =>
      isStudio ? ambient.copyWith(sunOn: false, skyOn: false) : ambient;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'ground': ground.name,
    if (wet != SetWet.dry) 'wet': wet.name,
    if (wear != SetWear.clean) 'wear': wear.name,
  };

  /// Para la escena del 3D y Unreal.
  Map<String, dynamic> toScene() => {
    'kind': kind.name,
    'ground': ground.name,
    'groundRgb': ground.rgb,
    if (isExterior) 'groundMat': ground.mat,
    if (wet != SetWet.dry) 'wet': wet.name,
    if (wear != SetWear.clean) 'wear': wear.name,
  };

  static SetEnvironment fromJson(Object? raw) {
    if (raw is! Map) return const SetEnvironment();
    T pick<T extends Enum>(List<T> values, Object? name, T or) =>
        values.where((v) => v.name == name).firstOrNull ?? or;
    return SetEnvironment(
      kind: pick(
        SetEnvironmentKind.values,
        raw['kind'],
        SetEnvironmentKind.interior,
      ),
      ground: pick(SetGround.values, raw['ground'], SetGround.grass),
      wet: pick(SetWet.values, raw['wet'], SetWet.dry),
      wear: pick(SetWear.values, raw['wear'], SetWear.clean),
    );
  }

  SetEnvironment copyWith({
    SetEnvironmentKind? kind,
    SetGround? ground,
    SetWet? wet,
    SetWear? wear,
  }) => SetEnvironment(
    kind: kind ?? this.kind,
    ground: ground ?? this.ground,
    wet: wet ?? this.wet,
    wear: wear ?? this.wear,
  );

  @override
  bool operator ==(Object other) =>
      other is SetEnvironment &&
      other.kind == kind &&
      other.ground == ground &&
      other.wet == wet &&
      other.wear == wear;

  @override
  int get hashCode => Object.hash(kind, ground, wet, wear);
}
