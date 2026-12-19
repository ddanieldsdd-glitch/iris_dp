import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../shared/equipment/catalog_data_status.dart';
import '../../../shared/equipment/light_kind.dart';
import '../../../shared/equipment/light_optics.dart';
import '../../../shared/equipment/light_quick_add.dart';
import '../../../shared/equipment/light_specs.dart';
import '../../camera_plan/light/plan_light.dart';
import '../../camera_plan/plan_equipment.dart';
import '../../camera_plan/plan_gear_list.dart';
import 'material_gear.dart';

/// Los bloques en que un gaffer divide el material, con sus apartados.
enum MaterialBlock {
  lights('lights', 'Fuentes de luz', Icons.lightbulb_outline, {
    'led': 'LED',
    'hmi': 'HMI',
    'tungsten': 'Tungsteno',
    'fluorescent': 'Fluorescencia',
    'practical': 'Prácticas',
    'modifiers': 'Modificadores',
  }),
  rigging('rigging', 'Hierros', Icons.change_history, {
    'stands': 'Trípodes',
    'cstands': 'Century',
    'heads': 'Rótulas y adaptadores',
    'clamps': 'Pinzas y garras',
    'bars': 'Barras y boom',
    'frames': 'Palios y bastidores',
    'truss': 'Truss',
  }),
  grip('grip', 'Grip', Icons.back_hand_outlined, {
    'flags': 'Banderas',
    'sandbags': 'Sacos',
    'ladders': 'Escaleras y cajones',
    'rope': 'Cuerda y eslingas',
    'dolly': 'Travelling',
  }),
  diffusion('diffusion', 'Difusión y telas', Icons.blur_on, {
    'frames': 'Marcos',
    'silks': 'Sedas',
    'grid': 'Grid',
    'rolls': 'Rollos',
    'bounce': 'Rebotes',
    'blacks': 'Negros',
  }),
  gels('gels', 'Gelatinas', Icons.filter_b_and_w, {
    'cto': 'CTO',
    'ctb': 'CTB',
    'diffusion': 'Difusión',
    'color': 'Color',
  }),
  other('other', 'Otros', Icons.inventory_2_outlined, {
    'cable': 'Cable',
    'distribution': 'Distribución',
    'generators': 'Grupos',
    'effects': 'Humo y efectos',
    'expendables': 'Consumibles',
  });

  const MaterialBlock(this.code, this.label, this.icon, this.kinds);

  final String code;
  final String label;
  final IconData icon;

  /// Apartados: código guardado → nombre.
  final Map<String, String> kinds;

  /// Un bloque que no se conoce (de una versión posterior) va a Otros.
  static MaterialBlock parse(String code) => values.firstWhere(
    (b) => b.code == code,
    orElse: () => MaterialBlock.other,
  );
}

enum MaterialStatus {
  undecided('undecided', 'Por definir', Icons.help_outline),
  pending('pending', 'Pendiente', Icons.circle_outlined),
  ordered('ordered', 'Pedido', Icons.schedule),
  confirmed('confirmed', 'Confirmado', Icons.check_circle);

  const MaterialStatus(this.code, this.label, this.icon);

  final String code;
  final String label;
  final IconData icon;

  MaterialStatus get next => values[(index + 1) % values.length];

  static MaterialStatus parse(String code) =>
      values.firstWhere((s) => s.code == code, orElse: () => pending);
}

/// De dónde sale un dato de la ficha.
enum DataOrigin {
  manufacturer('Fabricante'),
  secondary('Otra fuente'),
  estimated('Estimado'),
  unverified('Sin contrastar');

  const DataOrigin(this.label);
  final String label;
}

/// Una fila de la ficha: el dato y de dónde sale.
typedef MaterialFact = ({String label, String value, DataOrigin? origin});

/// Una luz con toda su ficha: la fila de la base más lo que el catálogo trae
/// aparte (color, consumo, lúmenes, peso).
class MaterialLight {
  final Light light;
  final LightSpecs specs;

  MaterialLight(this.light)
    : specs = LightOpticsCatalog.specsOf(light.externalId) ?? LightSpecs.none;

  /// Flashes de foto que el catálogo tiene como luz continua.
  static const notContinuous = {'elinchrom_elc_500', 'elinchrom_elb_500'};

  String get ref => light.externalId ?? '';
  String get name => '${light.brand} ${light.model}';
  LightKind get lightKind => LightKind.parse(light.lightType);

  /// Apartado de [MaterialBlock.lights].
  String get kind => lightKind.format == LightFormat.practical
      ? 'practical'
      : lightKind.technology.code;

  LightColorMode get color =>
      specs.color ??
      (PlanEquipment.isRgb(light)
          ? LightColorMode.rgb
          : light.colorTempMin == light.colorTempMax
          ? LightColorMode.fixed
          : LightColorMode.bicolor);

  /// Lo que consume de la red. Sin dato, la potencia nominal.
  double get drawW => specs.drawW ?? light.powerW.toDouble();
  bool get drawKnown => specs.drawW != null;

  /// Tiene modelo propio en ARRI LUKA.
  bool get inLuka => light.isLukaCompatible && light.lukaFixtureId != null;

  late final CatalogProvenance provenance = CatalogProvenance.fromColumns(
    dataStatus: light.dataStatus,
    confidence: light.confidence,
    verifiedFieldsJson: light.verifiedFieldsJson,
    sourceLabel: light.sourceLabel,
    sourceUrl: light.sourceUrl,
    verifiedAt: light.verifiedAt,
  );

  DataOrigin originOf(String field) =>
      switch (provenance.statusForField(field)) {
        CatalogDataStatus.confirmado ||
        CatalogDataStatus.contrastado => DataOrigin.manufacturer,
        CatalogDataStatus.secundario => DataOrigin.secondary,
        CatalogDataStatus.calculado => DataOrigin.estimated,
        _ => DataOrigin.unverified,
      };

  /// Los datos de `specs` vienen todos de la misma fuente que la ficha.
  DataOrigin get _specsOrigin => switch (provenance.status) {
    CatalogDataStatus.confirmado ||
    CatalogDataStatus.contrastado => DataOrigin.manufacturer,
    CatalogDataStatus.secundario => DataOrigin.secondary,
    _ => DataOrigin.unverified,
  };

  /// Lúmenes publicados; si no hay, los que calcula la planta con los lux y
  /// el haz o, sin ellos, con los vatios.
  late final ({double value, bool published}) lumens = () {
    if (specs.lumens case final published?) {
      return (value: published, published: true);
    }
    final el = PlanEquipment.lightFromCatalog(light);
    return (value: PlanLight.of(el)?.lumens ?? 0, published: false);
  }();

  String get cctLabel => light.colorTempMin == light.colorTempMax
      ? '${light.colorTempMin} K'
      : '${light.colorTempMin}–${light.colorTempMax} K';

  String get colorShort => switch (color) {
    LightColorMode.fixed => 'Fija',
    LightColorMode.bicolor => 'Bicolor',
    LightColorMode.rgb => 'RGB',
  };

  /// La potencia de la ficha no tiene fuente: puede estar mal.
  bool get unverified => originOf('potencia_w') == DataOrigin.unverified;

  /// «1200 W · Bicolor · 2500–10000 K».
  String get summary =>
      '${formatWatts(light.powerW.toDouble())} · $colorShort · $cctLabel'
      '${unverified ? ' · sin contrastar' : ''}';

  List<MaterialFact> get facts {
    final (:value, :published) = lumens;
    final lux = light.photometryLux ?? specs.refLux;
    final meters = light.photometryDistanceM ?? specs.refDistanceM;
    return [
      (
        label: 'Tipo',
        value: '${lightKind.technology.label} · ${lightKind.format.label}',
        origin: null,
      ),
      (
        label: 'Potencia',
        value: '${light.powerW} W',
        origin: originOf('potencia_w'),
      ),
      (
        label: 'Consumo máximo',
        value: drawKnown
            ? '${formatNumber(drawW)} W · ${formatAmps(drawW)}'
            : 'No publicado: se cuenta la potencia',
        origin: drawKnown ? _specsOrigin : null,
      ),
      (
        label: 'Color',
        value: color.label,
        origin: specs.color == null ? DataOrigin.estimated : _specsOrigin,
      ),
      (label: 'Temperatura', value: cctLabel, origin: originOf('temp_min')),
      if (value > 0)
        (
          label: 'Lúmenes',
          value: [
            '${published ? '' : '≈ '}${formatNumber(published ? value : _round(value))} lm',
            if (published) ?specs.lumensCondition,
          ].join(' · '),
          origin: published ? _specsOrigin : DataOrigin.estimated,
        ),
      if (lux != null && meters != null)
        (
          label: 'Iluminancia',
          value: [
            '${formatNumber(lux)} lux a ${formatNumber(meters)} m',
            ?specs.photometryCondition,
          ].join(' · '),
          origin: light.photometryLux == null
              ? _specsOrigin
              : originOf('fotometria_lux'),
        ),
      if (light.beamAngleDeg case final beam?)
        (
          label: 'Haz',
          value: beam >= 359
              ? 'En todas direcciones'
              : '${formatNumber(beam)}°',
          origin: originOf('haz_grados'),
        ),
      if (light.cri != null || light.tlci != null)
        (
          label: 'CRI / TLCI',
          value: '${light.cri ?? '—'} / ${light.tlci ?? '—'}',
          origin: originOf(light.cri != null ? 'cri' : 'tlci'),
        ),
      if (specs.weightKg case final kg?)
        (
          label: 'Peso del cabezal',
          value: '${formatNumber(kg)} kg',
          origin: _specsOrigin,
        ),
      if (specs.ip case final ip?)
        (label: 'Protección', value: ip, origin: _specsOrigin),
      if (specs.battery) (label: 'Batería', value: 'Sí', origin: _specsOrigin),
      (
        label: 'ARRI LUKA',
        value: inLuka ? 'Tiene modelo propio' : 'Sin modelo propio',
        origin: null,
      ),
    ];
  }

  /// Lo justo para contarla en un aparato que no tenga su ficha.
  String get snapshot => jsonEncode({
    'powerW': light.powerW,
    'drawW': drawW,
    'color': color.name,
    'cctMin': light.colorTempMin,
    'cctMax': light.colorTempMax,
  });

  /// Dos cifras significativas: una estimación no da para más.
  static double _round(double v) {
    var step = 1.0;
    while (v / step >= 100) {
      step *= 10;
    }
    return (v / step).round() * step;
  }
}

/// Una línea de la lista con su ficha, si este aparato la tiene.
class MaterialLine {
  final MaterialItem item;
  final MaterialLight? light;
  final MaterialGear? gear;

  const MaterialLine(this.item, {this.light, this.gear});

  bool get inCatalog => light != null || gear != null;

  /// Le falta el modelo o la cantidad.
  bool get undecided =>
      status == MaterialStatus.undecided || item.quantity == 0;

  MaterialBlock get block => MaterialBlock.parse(item.block);
  MaterialStatus get status => MaterialStatus.parse(item.status);
  String get name => light?.name ?? gear?.name ?? item.name;

  Map<String, dynamic> get _snapshot {
    try {
      final raw = jsonDecode(item.specsJson ?? '{}');
      return raw is Map<String, dynamic> ? raw : const {};
    } on FormatException {
      return const {};
    }
  }

  /// Consumo de una unidad; `null` si no se sabe (algo escrito a mano).
  double? get unitDrawW =>
      light?.drawW ?? (_snapshot['drawW'] as num?)?.toDouble();

  String? get summary {
    if (light != null) return light!.summary;
    if (gear != null) return gear!.summary.isEmpty ? null : gear!.summary;
    final watts = _snapshot['powerW'] as num?;
    return watts == null ? null : formatWatts(watts.toDouble());
  }

  static List<MaterialLine> resolve(
    List<MaterialItem> items,
    List<MaterialLight> catalog,
  ) {
    final byRef = {for (final l in catalog) l.ref: l};
    return [
      for (final i in items)
        MaterialLine(
          i,
          light: byRef[i.catalogRef],
          gear: GearCatalog.of(i.catalogRef),
        ),
    ];
  }
}

/// Los totales de arriba.
class MaterialTotals {
  final int units;
  final double watts;

  /// Unidades de luz contadas con su potencia por no publicar el consumo.
  final int nominal;
  final int confirmed;

  /// Líneas a las que les falta el modelo o la cantidad.
  final int undecided;

  /// Luces sin modelo: no suman consumo.
  final int unknownDraw;

  const MaterialTotals({
    this.units = 0,
    this.watts = 0,
    this.nominal = 0,
    this.confirmed = 0,
    this.undecided = 0,
    this.unknownDraw = 0,
  });

  factory MaterialTotals.of(Iterable<MaterialLine> lines) {
    var units = 0, nominal = 0, confirmed = 0, undecided = 0, unknown = 0;
    var watts = 0.0;
    for (final l in lines) {
      final n = l.item.quantity;
      units += n;
      watts += (l.unitDrawW ?? 0) * n;
      if (l.light != null && !l.light!.drawKnown) nominal += n;
      if (l.status == MaterialStatus.confirmed) confirmed += n;
      if (l.undecided) undecided++;
      if (l.block == MaterialBlock.lights &&
          l.item.kind != 'modifiers' &&
          l.unitDrawW == null) {
        unknown++;
      }
    }
    return MaterialTotals(
      units: units,
      watts: watts,
      nominal: nominal,
      confirmed: confirmed,
      undecided: undecided,
      unknownDraw: unknown,
    );
  }
}

/// Tramos de potencia del buscador.
enum PowerRange {
  small('Hasta 100 W', 0, 100),
  medium('100–500 W', 101, 500),
  large('500–1200 W', 501, 1200),
  huge('Más de 1200 W', 1201, 1 << 30);

  const PowerRange(this.label, this.min, this.max);
  final String label;
  final int min;
  final int max;
}

/// Lo que se busca en el catálogo de luces.
class MaterialFilter {
  final String query;
  final String? kind;
  final String? brand;
  final LightColorMode? color;
  final PowerRange? power;
  final bool lukaOnly;

  const MaterialFilter({
    this.query = '',
    this.kind,
    this.brand,
    this.color,
    this.power,
    this.lukaOnly = false,
  });

  bool matches(MaterialLight l) {
    if (kind != null && l.kind != kind) return false;
    if (brand != null && l.light.brand != brand) return false;
    if (color != null && l.color != color) return false;
    if (power case final p?) {
      if (l.light.powerW < p.min || l.light.powerW > p.max) return false;
    }
    if (lukaOnly && !l.inLuka) return false;
    // «s60 arri», «skypanel s60» y «s60-c» encuentran lo mismo.
    final text = _plain('${l.name} ${l.light.series ?? ''}');
    final joined = text.replaceAll(' ', '');
    return _plain(query)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .every((w) => text.contains(w) || joined.contains(w));
  }

  static String _plain(String v) =>
      LightQuickAdd.externalIdFor('', v).replaceAll('_', ' ');
}

/// «30 500», «1,96»: miles separados y coma decimal.
String formatNumber(double v) {
  final rounded = v == v.roundToDouble();
  final text = rounded
      ? v.toStringAsFixed(0)
      : v.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '');
  final parts = text.split('.');
  final whole = parts.first.length < 5
      ? parts.first
      : parts.first.replaceAllMapped(
          RegExp(r'(\d)(?=(\d{3})+$)'),
          (m) => '${m[1]}\u202f',
        );
  return parts.length == 1 ? whole : '$whole,${parts[1]}';
}

/// Amperios a 230 V, sin contar el factor de potencia.
String formatAmps(double watts) =>
    '${(watts / GearList.mainsVolts).toStringAsFixed(1).replaceAll('.', ',')} A';
