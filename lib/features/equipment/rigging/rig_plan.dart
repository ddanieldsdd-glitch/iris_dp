import 'dart:convert';

import '../../../shared/equipment/light_kind.dart';
import '../../camera_plan/plan_gear_list.dart';
import '../material/material_gear.dart';
import '../material/material_models.dart';

/// Lo que hace cada paso de un montaje. El código es el de
/// `assets/viewer3d/rigging.js`, que sabe dibujarlo.
enum RigStepKind {
  lower('lower', 4),
  fixtures('fixtures', 7),
  power('power', 5),
  dmx('dmx', 5),
  test('test', 2),
  hoists('hoists', 5),
  lift('lift', 3),
  skirt('skirt', 5),
  cloth('cloth', 5),
  raise('raise', 6),

  /// Solo texto: un aviso o algo que el dibujo no enseña.
  note('note', 3);

  const RigStepKind(this.code, this.seconds);
  final String code;

  /// Lo que dura su animación.
  final double seconds;

  static RigStepKind parse(Object? code) =>
      values.firstWhere((k) => k.code == code, orElse: () => note);
}

/// Un paso. Sin [title] ni [text] propios, los escribe IRIS con los datos del
/// montaje y cambian con él.
class RigStep {
  final RigStepKind kind;
  final String? title;
  final String? text;

  const RigStep(this.kind, {this.title, this.text});

  Map<String, dynamic> toJson() => {
    'kind': kind.code,
    'title': ?title,
    'text': ?text,
  };

  factory RigStep.fromJson(Map<String, dynamic> json) => RigStep(
    RigStepKind.parse(json['kind']),
    title: json['title'] as String?,
    text: json['text'] as String?,
  );
}

/// El foco que se cuelga, con los datos que tenía al elegirlo.
class RigFixture {
  /// `externalId` del catálogo; nulo si aún no se ha elegido.
  final String? ref;
  final String name;

  /// Cómo se dibuja: `panel`, `tube` o `spot`.
  final String shape;
  final double widthM;
  final double depthM;
  final double? weightKg;
  final double? drawW;

  const RigFixture({
    this.ref,
    required this.name,
    this.shape = 'panel',
    this.widthM = 0.65,
    this.depthM = 0.32,
    this.weightKg,
    this.drawW,
  });

  static const undecided = RigFixture(name: 'Foco por elegir');

  factory RigFixture.of(MaterialLight light) {
    final format = light.lightKind.format;
    final (shape, w, d) = switch (format) {
      LightFormat.tube => ('tube', format.sizeM, 0.05),
      LightFormat.panel || LightFormat.flex => ('panel', format.sizeM, 0.32),
      _ => ('spot', 0.3, 0.3),
    };
    return RigFixture(
      ref: light.ref,
      name: light.name,
      shape: shape,
      widthM: w,
      depthM: d,
      weightKg: light.specs.weightKg,
      drawW: light.drawW,
    );
  }

  Map<String, dynamic> toJson() => {
    'ref': ?ref,
    'name': name,
    'shape': shape,
    'widthM': widthM,
    'depthM': depthM,
    'weightKg': ?weightKg,
    'drawW': ?drawW,
  };

  factory RigFixture.fromJson(Map<String, dynamic> json) => RigFixture(
    ref: json['ref'] as String?,
    name: json['name'] as String? ?? undecided.name,
    shape: json['shape'] as String? ?? 'panel',
    widthM: (json['widthM'] as num?)?.toDouble() ?? 0.65,
    depthM: (json['depthM'] as num?)?.toDouble() ?? 0.32,
    weightKg: (json['weightKg'] as num?)?.toDouble(),
    drawW: (json['drawW'] as num?)?.toDouble(),
  );
}

/// Un top light que se monta abajo y se sube, contado por pasos.
class RigPlan {
  final String name;

  /// Lado del truss y de la tela, en metros.
  final double sizeM;

  /// Alturas del truss: a la que se trabaja con las telas y la final.
  final double liftM;
  final double highM;
  final int count;
  final RigFixture fixture;
  final String cloth;

  /// Dónde se ve: el uid de un esquema de luz, o nulo en un suelo vacío. Con
  /// él, su sitio desde el centro del set y su giro.
  final String? setupUid;
  final double atX;
  final double atY;
  final double rotDeg;
  final List<RigStep> steps;

  const RigPlan({
    required this.name,
    this.sizeM = 6,
    this.liftM = 1.9,
    this.highM = 5,
    this.count = 8,
    this.fixture = RigFixture.undecided,
    this.cloth = 'Full Grid Cloth',
    this.setupUid,
    this.atX = 0,
    this.atY = 0,
    this.rotDeg = 0,
    this.steps = topLightSteps,
  });

  static const topLightSteps = [
    RigStep(RigStepKind.lower),
    RigStep(RigStepKind.fixtures),
    RigStep(RigStepKind.power),
    RigStep(RigStepKind.dmx),
    RigStep(RigStepKind.test),
    RigStep(RigStepKind.hoists),
    RigStep(RigStepKind.lift),
    RigStep(RigStepKind.skirt),
    RigStep(RigStepKind.cloth),
    RigStep(RigStepKind.raise),
  ];

  /// Truss «a nivel del suelo»: lo justo para que los focos colgados no
  /// toquen.
  static const double lowM = 0.7;

  /// Lo que baja la tela desde el truss, para que los focos se mezclen.
  static const double clothDropM = 0.9;
  static const double minLiftM = 1.6;
  static const double maxLiftM = 2.5;
  static const double maxHighM = 15;

  RigPlan copyWith({
    String? name,
    double? sizeM,
    double? liftM,
    double? highM,
    int? count,
    RigFixture? fixture,
    String? cloth,
    String? Function()? setupUid,
    double? atX,
    double? atY,
    double? rotDeg,
    List<RigStep>? steps,
  }) => RigPlan(
    name: name ?? this.name,
    sizeM: sizeM ?? this.sizeM,
    liftM: liftM ?? this.liftM,
    highM: highM ?? this.highM,
    count: count ?? this.count,
    fixture: fixture ?? this.fixture,
    cloth: cloth ?? this.cloth,
    setupUid: setupUid == null ? this.setupUid : setupUid(),
    atX: atX ?? this.atX,
    atY: atY ?? this.atY,
    rotDeg: rotDeg ?? this.rotDeg,
    steps: steps ?? this.steps,
  );

  String get size => '${formatNumber(sizeM)}×${formatNumber(sizeM)}';
  String _m(double v) => '${formatNumber(v)} m';

  /// Vatios de todos los focos; nulo si no se sabe el consumo del elegido.
  double? get watts => fixture.drawW == null ? null : fixture.drawW! * count;

  /// Kilos de lo que IRIS conoce: focos, sus big ben y el palio. Nulo si no
  /// se sabe el peso del foco. No es la carga: faltan truss, telas, cable.
  double? get knownKg {
    final lamp = fixture.weightKg;
    if (lamp == null) return null;
    final clamp = GearCatalog.of('gear-ben_male_28')?.weightKg ?? 0;
    final frame = sizeM == 6
        ? GearCatalog.of('gear-butterfly_6')?.weightKg ?? 0
        : 0;
    return (lamp + clamp) * count + frame;
  }

  String titleOf(RigStep step) =>
      step.title ??
      switch (step.kind) {
        RigStepKind.lower => 'Bajar el truss',
        RigStepKind.fixtures => 'Colgar los focos',
        RigStepKind.power => 'Cablear la corriente',
        RigStepKind.dmx => 'Cablear el DMX',
        RigStepKind.test => 'Probar abajo',
        RigStepKind.hoists => 'Poner los 4 hoist',
        RigStepKind.lift => 'Subir un poco',
        RigStepKind.skirt => 'Faldón negro',
        RigStepKind.cloth => 'Poner la tela',
        RigStepKind.raise => 'Subir la estructura',
        RigStepKind.note => 'Nota',
      };

  String textOf(RigStep step) =>
      step.text ??
      switch (step.kind) {
        RigStepKind.lower =>
          'Bajamos el truss a nivel del suelo y lo dejamos apoyado en las '
              'cuatro esquinas, a la altura justa para que los focos cuelguen '
              'sin tocar.',
        RigStepKind.fixtures =>
          '$count × ${fixture.name}. Primero el big ben con pitocho de 28 en '
              'el tubo de abajo del truss y después el foco, mirando al suelo.',
        RigStepKind.power =>
          'Tiramos la corriente por arriba del truss y bajamos a cada foco. '
              'La manguera sale por una sola esquina, con cable de sobra para '
              'llegar a ${_m(highM)}.',
        RigStepKind.dmx =>
          'De la mesa al truss por la misma esquina, y de foco a foco en '
              'cadena.',
        RigStepKind.test =>
          'Encendemos todo con el truss abajo: cada foco responde a su '
              'dirección y ninguno parpadea. Lo que falle se cambia ahora.',
        RigStepKind.hoists => 'Un motor en cada esquina del palio de $size m.',
        RigStepKind.lift =>
          'Subimos el truss hasta ${_m(liftM)}, para trabajar las telas de '
              'pie.',
        RigStepKind.skirt =>
          'Faldoneamos el truss con telas negras por los cuatro lados, hasta '
              'por debajo de la tela, para que no se filtre luz.',
        RigStepKind.cloth =>
          'Montamos la $cloth $size en su bastidor y la atamos por debajo de '
              'los focos, tensa y sin arrugas.',
        RigStepKind.raise =>
          'Subimos la estructura completa hasta ${_m(highM)}.',
        RigStepKind.note => '',
      };

  /// Lo que hay que mirar antes de pasar al siguiente.
  String? checkOf(RigStep step) => switch (step.kind) {
    RigStepKind.lower =>
      'Nadie debajo. Las esquinas bajan a la vez, con el truss a nivel.',
    RigStepKind.fixtures =>
      'Cable de seguridad en cada foco antes de pasar al siguiente.',
    RigStepKind.power =>
      watts == null
          ? 'Sin tensión mientras se conecta. Reparte los focos por circuitos.'
          : 'Sin tensión mientras se conecta. ${formatWatts(watts!)} en total '
                '(${formatAmps(watts!)} a 230 V): repártelos por circuitos.',
    RigStepKind.dmx => 'Apunta la dirección de cada foco.',
    RigStepKind.test => null,
    RigStepKind.hoists =>
      'El peso total, con truss, telas y cable, por debajo de lo que admiten '
          'motores y puntos de cuelgue. Lo confirma quien lleve el rigging.',
    RigStepKind.lift =>
      'Los cuatro motores a la vez. Para y comprueba el nivel y los cables.',
    RigStepKind.skirt =>
      'Tela ignífuga, sin tocar los focos y con salida para el calor.',
    RigStepKind.cloth => 'Bastidor bien atado en todo el perímetro.',
    RigStepKind.raise =>
      'Nadie debajo. Sube a nivel y con los cables acompañando. Arriba, '
          'cables de seguridad a la estructura.',
    RigStepKind.note => null,
  };

  Map<String, dynamic> toJson() => {
    'sizeM': sizeM,
    'liftM': liftM,
    'highM': highM,
    'count': count,
    'fixture': fixture.toJson(),
    'cloth': cloth,
    'setupUid': ?setupUid,
    'atX': atX,
    'atY': atY,
    'rotDeg': rotDeg,
    'steps': [for (final s in steps) s.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// Lee un montaje guardado. Lo que falte o no se entienda, como de fábrica.
  factory RigPlan.parse(String name, String json) {
    Object? raw;
    try {
      raw = jsonDecode(json);
    } on FormatException {
      raw = null;
    }
    final m = raw is Map<String, dynamic> ? raw : const <String, dynamic>{};
    final base = RigPlan(name: name);
    double number(String key, double or) => (m[key] as num?)?.toDouble() ?? or;
    return RigPlan(
      name: name,
      sizeM: number('sizeM', base.sizeM),
      liftM: number('liftM', base.liftM),
      highM: number('highM', base.highM),
      count: (m['count'] as num?)?.toInt() ?? base.count,
      fixture: m['fixture'] is Map<String, dynamic>
          ? RigFixture.fromJson(m['fixture'] as Map<String, dynamic>)
          : base.fixture,
      cloth: m['cloth'] as String? ?? base.cloth,
      setupUid: m['setupUid'] as String?,
      atX: number('atX', 0),
      atY: number('atY', 0),
      rotDeg: number('rotDeg', 0),
      steps: m['steps'] is List
          ? [
              for (final s in m['steps'] as List)
                if (s is Map<String, dynamic>) RigStep.fromJson(s),
            ]
          : base.steps,
    );
  }

  /// Lo que dibuja `irisRig.load`.
  Map<String, dynamic> toViewer() => {
    'size': sizeM,
    'low': lowM,
    'lift': liftM,
    'high': highM,
    'clothDrop': clothDropM,
    'at': [atX, atY],
    'rotDeg': rotDeg,
    'fixtures': [
      for (var i = 0; i < count; i++)
        {'w': fixture.widthM, 'd': fixture.depthM, 'kind': fixture.shape},
    ],
    'steps': [
      for (final s in steps) {'kind': s.kind.code, 'seconds': s.kind.seconds},
    ],
  };
}
