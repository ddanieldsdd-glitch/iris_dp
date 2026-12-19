const _from = 'áàäâãéèëêíìïîóòöôõúùüûñç×';
const _to = 'aaaaaeeeeiiiiooooouuuuncx';

/// Minúsculas, sin acentos ni signos: «½» pasa a «1/2» y «S60-C» a «s60c».
String plainText(String raw) {
  // Al pegar desde Notas las tildes pueden venir sueltas detrás de la letra.
  var v = raw
      .toLowerCase()
      .replaceAll(RegExp('[\u0300-\u036f]'), '')
      .replaceAll('½', ' 1/2 ')
      .replaceAll('¼', ' 1/4 ')
      .replaceAll('¾', ' 3/4 ');
  for (var i = 0; i < _from.length; i++) {
    v = v.replaceAll(_from[i], _to[i]);
  }
  return v
      .replaceAllMapped(RegExp(r'([a-z0-9])-(?=[a-z0-9])'), (m) => m[1]!)
      .replaceAllMapped(RegExp(r'(\d)\s*(?:mm|cm|w)\b'), (m) => '${m[1]}')
      .replaceAllMapped(RegExp(r'(\d)\s+x\s+(?=\d)'), (m) => '${m[1]}x')
      .replaceAll(RegExp(r'[^a-z0-9/]+'), ' ')
      .trim();
}

const _stop = {'de', 'del', 'con', 'para', 'y', 'o', 'la', 'el', 'los', 'las'};

/// Las palabras que cuentan, en singular.
List<String> keyWords(String raw) => [
  for (final w in plainText(raw).split(' '))
    if (w.isNotEmpty && w != '/' && !_stop.contains(w)) _singular(w),
];

String _singular(String w) {
  if (w.length > 4 && RegExp(r'[nrld]es$').hasMatch(w)) {
    return w.substring(0, w.length - 2);
  }
  return w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w;
}
