import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../shared/annotations/annotation_document.dart';

/// De qué es un cuaderno. Los de zona son uno por proyecto (o uno por
/// localización) y nacen con su primera página.
enum NotebookArea {
  inbox('Sin ordenar', Icons.inbox_outlined, Color(0xFF8E8E93)),
  general('General del proyecto', Icons.menu_book_outlined, Color(0xFFBF5AF2)),
  plan('Planta de cámara y luz', Icons.lightbulb_outline, Color(0xFFFFB300)),
  gear('Equipo y material', Icons.inventory_2_outlined, Color(0xFFFF453A)),
  site('Localización', Icons.place_outlined, Color(0xFF64D2FF)),
  custom('Cuaderno', Icons.book_outlined, Color(0xFF30D158));

  const NotebookArea(this.label, this.icon, this.color);

  final String label;
  final IconData icon;
  final Color color;

  static NotebookArea parse(String? raw) =>
      values.where((a) => a.name == raw).firstOrNull ?? custom;

  /// uid fijo de los cuadernos de zona; nulo en los que se crean a mano.
  String? uid({String? siteUid}) => switch (this) {
    custom => null,
    site => siteUid == null ? null : 'nb-site-$siteUid',
    _ => 'nb-$name',
  };
}

/// Con qué se puede vincular una página.
enum NotebookLinkType {
  scene('Escena', Icons.movie_outlined),
  shot('Plano', Icons.videocam_outlined),
  script('Guion literario', Icons.format_quote),
  plan('Planta', Icons.architecture_outlined),
  set('Set', Icons.crop_square),
  site('Localización', Icons.place_outlined),
  day('Jornada', Icons.event_note_outlined);

  const NotebookLinkType(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Vínculo de una página con algo del proyecto, por su uid.
class NotebookLink {
  final NotebookLinkType type;
  final String uid;

  /// Nombre al vincularlo: se ve si lo vinculado se borra o no ha llegado.
  final String label;

  /// Fragmento del guion literario.
  final String? text;

  const NotebookLink({
    required this.type,
    required this.uid,
    required this.label,
    this.text,
  });

  /// Dos fragmentos distintos de la misma escena son dos vínculos.
  bool sameAs(NotebookLink other) =>
      type == other.type && uid == other.uid && text == other.text;

  Map<String, dynamic> toJson() => {
    'type': type.name,
    'uid': uid,
    'label': label,
    if (text != null) 'text': text,
  };

  static NotebookLink? fromJson(Object? json) {
    if (json is! Map) return null;
    final type = NotebookLinkType.values
        .where((t) => t.name == json['type'])
        .firstOrNull;
    if (type == null) return null;
    return NotebookLink(
      type: type,
      uid: '${json['uid'] ?? ''}',
      label: '${json['label'] ?? ''}',
      text: json['text'] as String?,
    );
  }

  static List<NotebookLink> decode(String? raw) {
    try {
      final list = jsonDecode(raw ?? '[]');
      return [
        if (list is List)
          for (final e in list) ?fromJson(e),
      ];
    } catch (_) {
      return const [];
    }
  }

  static String encode(List<NotebookLink> links) =>
      jsonEncode([for (final l in links) l.toJson()]);
}

extension NotebookPageRowX on NotebookPageRow {
  List<NotebookLink> get links => NotebookLink.decode(linksJson);

  /// Lo primero que sirva para reconocerla.
  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    final line = bodyText.trim().split('\n').first.trim();
    if (line.isNotEmpty) {
      return line.length > 48 ? '${line.substring(0, 48)}…' : line;
    }
    final date = DateTime.tryParse(createdAt)?.toLocal();
    return date == null ? 'Página' : 'Página del ${date.day}/${date.month}';
  }
}

extension NotebookRowX on NotebookRow {
  NotebookArea get kind => NotebookArea.parse(area);
  Color get color => colorArgb == null ? kind.color : Color(colorArgb!);
}

/// Dónde nace una página: su cuaderno, su apartado y con qué se vincula.
class NotebookPlace {
  final NotebookArea area;

  /// Cuaderno ya existente; manda sobre [area].
  final String? notebookUid;
  final String? siteUid;

  /// Nombre del cuaderno si hay que crearlo.
  final String? notebookName;

  /// Apartado: uno ya creado…
  final String? sectionUid;

  /// …o el de un set o una escena, que se crea si no está.
  final NotebookLink? sectionFor;
  final List<NotebookLink> links;

  const NotebookPlace({
    required this.area,
    this.notebookUid,
    this.siteUid,
    this.notebookName,
    this.sectionUid,
    this.sectionFor,
    this.links = const [],
  });

  static const inbox = NotebookPlace(area: NotebookArea.inbox);
}

/// Sin acentos ni mayúsculas, para buscar.
String notebookFold(String text) {
  const from = 'áàäâéèëêíìïîóòöôúùüûñç';
  const to = 'aaaaeeeeiiiioooouuuunc';
  final out = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    final at = from.indexOf(char);
    out.write(at < 0 ? char : to[at]);
  }
  return out.toString();
}

/// Páginas que contienen todas las palabras de [query], en su título, su
/// texto, sus vínculos, su cuaderno o su apartado. Primero las del título.
List<NotebookPageRow> searchNotebookPages(
  List<NotebookPageRow> pages,
  String query, {
  List<NotebookRow> notebooks = const [],
  List<NotebookSectionRow> sections = const [],
}) {
  final words = notebookFold(query).split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return pages;
  final bookNames = {for (final n in notebooks) n.uid: n.name};
  final sectionNames = {for (final s in sections) s.uid: s.name};
  final inTitle = <NotebookPageRow>[];
  final rest = <NotebookPageRow>[];
  for (final page in pages) {
    final title = notebookFold(page.displayTitle);
    if (words.every(title.contains)) {
      inTitle.add(page);
      continue;
    }
    final all = notebookFold(
      [
        page.title,
        page.bodyText,
        bookNames[page.notebookUid] ?? '',
        sectionNames[page.sectionUid] ?? '',
        for (final l in page.links)
          '${l.type.label} ${l.label} ${l.text ?? ''}',
        if (page.toClean) 'por pasar a limpio',
        if (page.question) 'duda',
      ].join(' '),
    );
    if (words.every(all.contains)) rest.add(page);
  }
  return [...inTitle, ...rest];
}

/// Lo escrito con el teclado en una página: textos y nombres de sellos.
String notebookBodyText(AnnotationDocument document) => [
  for (final box in document.boxes)
    if (box.isText) box.text.trim(),
  for (final stamp in document.stamps)
    if ((stamp.label ?? '').trim().isNotEmpty) stamp.label!.trim(),
].join('\n');
