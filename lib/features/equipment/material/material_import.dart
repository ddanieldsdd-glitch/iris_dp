import 'material_gear.dart';
import 'material_models.dart';
import 'material_text.dart';

/// Una línea leída de una lista pegada.
class ImportedLine {
  /// Como venía, sin la viñeta.
  final List<String> raw;
  final MaterialBlock block;

  /// Lo que se ha reconocido en el catálogo. `null` = se apunta tal cual.
  final MaterialEntry? entry;

  /// El nombre escrito en la lista.
  final String name;

  /// 0 = la lista no dice cuántos.
  final int quantity;
  final bool undecided;
  final String? notes;

  const ImportedLine({
    required this.raw,
    required this.block,
    required this.entry,
    required this.name,
    required this.quantity,
    required this.undecided,
    required this.notes,
  });

  ImportedLine copyWith({
    MaterialEntry? entry,
    bool clearEntry = false,
    int? quantity,
    bool? undecided,
  }) => ImportedLine(
    raw: raw,
    block: block,
    entry: clearEntry ? null : entry ?? this.entry,
    name: name,
    quantity: quantity ?? this.quantity,
    undecided: undecided ?? this.undecided,
    notes: notes,
  );

  String get title => entry?.name ?? name;

  /// Lo escrito a mano se reconoce por su nombre al volver a pegar la lista.
  String get uid => entry?.uid ?? textUid;
  String get textUid => 'list-${keyWords(name).join('-')}';
}

/// Lee una lista escrita a mano (Notas, correo, WhatsApp): apartados, «x8»,
/// aclaraciones entre paréntesis y lo que está por definir.
class MaterialListReader {
  final List<MaterialEntry> catalog;
  late final List<({MaterialEntry entry, Set<String> words, int weight})>
  _names = [
    for (final e in catalog)
      for (final alias in _aliases(e))
        if (alias.isNotEmpty)
          (
            entry: e,
            words: alias.toSet(),
            weight: alias.toSet().fold(0, (n, w) => n + w.length),
          ),
  ]..sort((a, b) => b.weight.compareTo(a.weight));

  MaterialListReader(this.catalog);

  /// Nombres de calle de algunas luces.
  static const _lightAliases = {
    'astera_titan': ['astera titan', 'titan'],
    'astera_helios': ['astera helios'],
    'astera_hyperion': ['astera hyperion'],
  };

  static Iterable<List<String>> _aliases(MaterialEntry e) {
    final light = e.light;
    if (light == null) return e.gear!.aliases.map(keyWords);
    final model = keyWords(light.light.model);
    // Un modelo muy corto («MC») solo vale con la marca delante.
    final clear =
        model.join().length >= 4 && model.any((w) => w.contains(RegExp(r'\d')));
    return [
      keyWords(light.name),
      if (clear) model,
      ...?_lightAliases[light.ref]?.map(keyWords),
    ];
  }

  MaterialEntry? match(String text) => _match(text)?.entry;

  ({MaterialEntry entry, Set<String> words, int weight})? _match(String text) {
    final words = keyWords(text).toSet();
    for (final n in _names) {
      if (words.containsAll(n.words)) return n;
    }
    return null;
  }

  static const _sections = {
    'led': MaterialBlock.lights,
    'hmi': MaterialBlock.lights,
    'tungsteno': MaterialBlock.lights,
    'fluorescencia': MaterialBlock.lights,
    'foco': MaterialBlock.lights,
    'luz': MaterialBlock.lights,
    'luce': MaterialBlock.lights,
    'fuente luz': MaterialBlock.lights,
    'iluminacion': MaterialBlock.lights,
    'practica': MaterialBlock.lights,
    'hierro': MaterialBlock.rigging,
    'tripode': MaterialBlock.rigging,
    'pinza': MaterialBlock.rigging,
    'garra': MaterialBlock.rigging,
    'grip': MaterialBlock.grip,
    'bandera': MaterialBlock.grip,
    'difusion': MaterialBlock.diffusion,
    'tela': MaterialBlock.diffusion,
    'difusion tela': MaterialBlock.diffusion,
    'tela difusion': MaterialBlock.diffusion,
    'palio': MaterialBlock.diffusion,
    'gelatina': MaterialBlock.gels,
    'filtro': MaterialBlock.gels,
    'otro': MaterialBlock.other,
    'vario': MaterialBlock.other,
    'cable': MaterialBlock.other,
    'electricidad': MaterialBlock.other,
    'consumible': MaterialBlock.other,
  };

  static final _bullet = RegExp(r'^[\s]*([*•◦▪‣·\-–—○●▫]|\[[ x]?\])\s+');
  static final _undecided = RegExp(
    r'\(?\s*(?:por\s+(?:terminar\s+de\s+)?(?:definir|determinar|decidir|confirmar)'
    r'(?:\s+(?:con\s+(?:el\s+)?)?gaffer)?)\s*\)?',
    caseSensitive: false,
  );
  static final _times = RegExp(
    r'(?:^|\s)[x×](\d{1,4})(?![\dx×])|(?<!\d)\s[x×]\s(\d{1,4})$',
    caseSensitive: false,
  );
  static final _leading = RegExp(
    r'^(\d{1,4})\s*(?:x\s+|uds?\.?\s+(?:de\s+)?)?(?=\p{L}{2,})(?!(?:mm|cm|kg|kw|mts?)\b)',
    caseSensitive: false,
    unicode: true,
  );

  /// [skipped] = lo que no se ha tomado como material (el título).
  ({List<ImportedLine> lines, List<String> skipped}) read(String text) {
    final rows = [
      for (final l in text.split(RegExp(r'\r\n?|\n')))
        if (l.trim().isNotEmpty) l.replaceAll('\u00a0', ' '),
    ];
    final bulleted = rows.any(_bullet.hasMatch);
    final lines = <ImportedLine>[];
    final skipped = <String>[];
    MaterialBlock? block;
    var sectionUndecided = false;

    for (final row in rows) {
      final content = row.replaceFirst(_bullet, '').trim();
      if (content.isEmpty) continue;
      final header =
          _sections[keyWords(
            _withoutParens(content.replaceAll(_undecided, ' ')),
          ).join(' ')];
      if (header != null) {
        block = header;
        sectionUndecided = _undecided.hasMatch(content);
        continue;
      }
      if (block == null && (!bulleted || !_bullet.hasMatch(row))) {
        // Sin viñeta y antes del primer apartado: el título, salvo que
        // traiga cantidad o esté en el catálogo.
        if (_quantity(content).quantity == null && match(content) == null) {
          skipped.add(content);
          continue;
        }
      }
      // «Maleta de Titan + Astera Box» son dos cosas, si se reconocen las dos.
      final parts = content.split(RegExp(r'\s\+\s'));
      final split = parts.length > 1 && parts.every((p) => match(p) != null);
      for (final part in split ? parts : [content]) {
        lines.add(_line(part, block ?? MaterialBlock.other, sectionUndecided));
      }
    }
    return (lines: _merge(lines), skipped: skipped);
  }

  static String _withoutParens(String v) =>
      v.replaceAll(RegExp(r'\([^)]*\)?'), ' ').replaceAll(':', ' ');

  static ({int? quantity, String rest}) _quantity(String v) {
    // Se mira fuera de los paréntesis, pero se quita del texto entero.
    if (_times.allMatches(v).lastOrNull case final m?) {
      return (
        quantity: int.parse(m[1] ?? m[2]!),
        rest: v.replaceRange(m.start, m.end, ' ').trim(),
      );
    }
    if (_leading.firstMatch(v) case final m?) {
      return (quantity: int.parse(m[1]!), rest: v.substring(m.end).trim());
    }
    return (quantity: null, rest: v);
  }

  /// Palabras que no dicen nada que la ficha no diga ya.
  static const _noise = {
    'led', 'panel', 'foco', 'luz', 'maleta', 'kit', 'rollo', 'juego', //
  };

  static final _kit = RegExp(r'\b(maletas?|kits?)\b', caseSensitive: false);

  ImportedLine _line(String raw, MaterialBlock block, bool sectionUndecided) {
    var undecided = sectionUndecided || _undecided.hasMatch(raw);
    final (:quantity, :rest) = _quantity(
      raw.replaceAll(_undecided, ' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
    );
    final open = rest.indexOf('(');
    final name = (open <= 0 ? rest : rest.substring(0, open)).trim();
    final asides = open <= 0
        ? <String>[]
        : [
            for (final p in rest.substring(open).split(RegExp(r'[()]')))
              if (p.trim().isNotEmpty) p.trim(),
          ];
    // Una pregunta o dos opciones: falta decidir.
    if (rest.contains('?') || RegExp(r'\s[oó]\s').hasMatch(name)) {
      undecided = true;
    }

    // El nombre manda; lo de los paréntesis («pitocho 28») desempata.
    final byName = _match(name);
    final byAll = asides.isEmpty ? byName : _match(rest);
    final found =
        byAll != null &&
            (byName == null || byName.words.every(byAll.words.contains))
        ? byAll
        : byName;
    var units = quantity ?? 0;
    final notes = [...asides];
    if (found != null) {
      // Lo que la ficha no recoge no se pierde; lo que ya dice, sobra.
      final known = {
        ...found.words,
        ...keyWords(found.entry.name),
        ...keyWords(found.entry.summary),
        ..._noise,
      };
      notes.removeWhere((n) => keyWords(n).every(known.contains));
      if (!keyWords(name).every(known.contains)) {
        notes.insert(0, 'En la lista: $name');
      }
      if (found.entry.ref == 'astera_titan' && _kit.hasMatch(name)) {
        final cases = quantity ?? 1;
        units = cases * 8;
        notes.add(
          '${cases == 1 ? '1 maleta' : '$cases maletas'}: 8 tubos cada una',
        );
      }
    }
    // Sin cantidad, o un foco sin modelo: así no se puede pedir.
    if (units == 0 || (found == null && block == MaterialBlock.lights)) {
      undecided = true;
    }
    return ImportedLine(
      raw: [raw],
      block: found?.entry.block ?? block,
      entry: found?.entry,
      name: name,
      quantity: units,
      undecided: undecided,
      notes: notes.isEmpty ? null : notes.join(' · '),
    );
  }

  /// Lo que sale dos veces se suma en una línea, y se dice.
  static List<ImportedLine> _merge(List<ImportedLine> lines) {
    final byUid = <String, ImportedLine>{};
    for (final l in lines) {
      final first = byUid[l.uid];
      if (first == null) {
        byUid[l.uid] = l;
        continue;
      }
      String n(int q) => q == 0 ? 'sin cantidad' : '$q';
      byUid[l.uid] = ImportedLine(
        raw: [...first.raw, ...l.raw],
        block: first.block,
        entry: first.entry,
        name: first.name,
        quantity: first.quantity + l.quantity,
        undecided: true,
        notes: {
          ?first.notes,
          ?l.notes,
          'Repetido en la lista: ${n(first.quantity)} + ${n(l.quantity)}',
        }.join(' · '),
      );
    }
    return byUid.values.toList();
  }
}
