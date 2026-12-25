/// Cuándo se vuelve a abrir, en palabras: «hoy a las 18:00».
String reopenText(DateTime at, {required DateTime now}) {
  final t = at.toLocal();
  final n = now.toLocal();
  final hour = '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
  final article = t.hour == 1 ? 'a la' : 'a las';
  // A mediodía: un cambio de hora no convierte mañana en hoy.
  final days = DateTime(
    t.year,
    t.month,
    t.day,
    12,
  ).difference(DateTime(n.year, n.month, n.day, 12)).inHours;
  final day = switch ((days / 24).round()) {
    0 => 'hoy',
    1 => 'mañana',
    _ => 'el ${t.day} de ${_months[t.month - 1]}',
  };
  return '$day $article $hour';
}

const _months = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Cuánto se puede seguir sin conexión: «24 horas», «7 días».
String offlineGraceText(Duration grace) =>
    grace.inHours <= 48 ? '${grace.inHours} horas' : '${grace.inDays} días';
