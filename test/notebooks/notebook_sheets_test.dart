import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/notebooks/notebook_store.dart';
import 'package:iris_dp/shared/annotations/annotation_brush_catalog.dart';
import 'package:iris_dp/shared/annotations/annotation_document.dart';
import 'package:iris_dp/shared/annotations/brushes/custom_brush_store.dart';
import 'package:iris_dp/shared/annotations/notebook_sheet.dart';
import 'package:iris_dp/shared/annotations/sketch_sheet_screen.dart';

/// PNG de 1 × 2 px.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFwAAAADklEQVR4nGP4zwAE'
  '/xkACP8B/0AhLC4AAAAASUVORK5CYII=',
);

/// Un cuaderno en memoria: qué se guarda y cuándo.
class _Book extends ChangeNotifier implements NotebookPages {
  _Book(int count) {
    for (var i = 1; i <= count; i++) {
      order.add('p$i');
      docs['p$i'] = NotebookStore.blankDocument();
    }
  }

  final List<String> order = [];
  final Map<String, AnnotationDocument?> docs = {};
  final Map<String, int> revisions = {};
  final List<String> saves = [];
  final List<String> autosaves = [];
  bool broken = false;
  bool thumbs = false;
  int _added = 0;

  void changed() => notifyListeners();

  @override
  Future<bool> Function()? flush;
  @override
  String get name => 'Cuaderno';
  @override
  List<NotebookSheetPage> get pages => [
    for (final uid in order)
      NotebookSheetPage(
        uid: uid,
        title: 'Hoja $uid',
        aspectRatio: NotebookStore.portrait,
        revision: '${revisions[uid] ?? 0}',
      ),
  ];
  @override
  AnnotationDocument? read(String uid) => docs[uid];
  @override
  ImageProvider? thumbnail(String uid) =>
      thumbs ? ResizeImage(MemoryImage(_png), width: 900) : null;
  @override
  Future<void> autosave(String uid, AnnotationDocument document) async {
    autosaves.add(uid);
    docs[uid] = document;
  }

  @override
  Future<String> save(String uid, AnnotationDocument document) async {
    if (broken) throw StateError('sin espacio');
    saves.add(uid);
    docs[uid] = document;
    revisions[uid] = (revisions[uid] ?? 0) + 1;
    return '${revisions[uid]}';
  }

  String _insert(String uid, AnnotationDocument document) {
    final fresh = 'n${++_added}';
    docs[fresh] = document;
    order.insert(order.indexOf(uid) + 1, fresh);
    notifyListeners();
    return fresh;
  }

  @override
  Future<String> addAfter(String uid) async =>
      _insert(uid, NotebookStore.blankDocument(docs[uid]!.ruling));
  @override
  Future<String> duplicate(String uid) async => _insert(uid, docs[uid]!);
  @override
  Future<void> delete(String uid) async {
    order.remove(uid);
    notifyListeners();
  }

  @override
  Future<void> restore(String uid) async {
    order.add(uid);
    notifyListeners();
  }

  @override
  Future<void> move(String uid, {String? before}) async {
    order.remove(uid);
    order.insert(before == null ? order.length : order.indexOf(before), uid);
    notifyListeners();
  }

  @override
  Widget header(BuildContext context, String uid) => Text('cabecera $uid');
  @override
  SheetImagePicker picker(String uid) =>
      (_, _) async => AnnotationBox(id: 'b$uid', text: 'foto', width: 0.3);
  @override
  Future<void> export(BuildContext context) async {}
  @override
  Future<String?> organize(BuildContext context) async => null;
}

void main() {
  Future<void> open(
    WidgetTester tester,
    _Book book, {
    String? page,
    Size size = const Size(1000, 1300),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => SketchSheetScreen.openNotebook(
                context,
                pages: book,
                page: page,
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  Finder sheet(String uid) => find.byKey(ValueKey('hoja-$uid'));

  Future<void> draw(WidgetTester tester, Offset from) async {
    final g = await tester.startGesture(from, kind: PointerDeviceKind.stylus);
    for (var i = 1; i <= 8; i++) {
      await g.moveTo(from + Offset(i * 12, (i % 3) * 3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump();
  }

  Future<void> swipe(WidgetTester tester, double dy) async {
    // Recién levantado el lápiz, un toque es la mano que escribe.
    await tester.pump(const Duration(seconds: 1));
    final g = await tester.startGesture(const Offset(500, 700));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(Offset(0, dy / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Parado antes de soltar: sin inercia.
    await tester.pump(const Duration(milliseconds: 200));
    await g.moveBy(Offset.zero, timeStamp: const Duration(seconds: 5));
    await g.up(timeStamp: const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Guardar y volver'));
    await tester.pumpAndSettle();
    expect(find.text('abrir'), findsOneWidget);
  }

  int strokes(_Book book, String uid) => book.docs[uid]!.strokes.length;

  testWidgets('el lápiz dibuja en la hoja que toca, el dedo baja, y al salir '
      'se guarda solo lo tocado', (tester) async {
    final book = _Book(4);
    await open(tester, book);
    expect(find.text('1 de 4'), findsOneWidget);
    await draw(tester, tester.getTopLeft(sheet('p1')) + const Offset(200, 200));

    final before = tester.getTopLeft(sheet('p1')).dy;
    await swipe(tester, -600);
    expect(tester.getTopLeft(sheet('p1')).dy, closeTo(before - 600, 40));
    // El dedo no ha pintado ni ha cambiado de hoja.
    expect(find.text('1 de 4'), findsOneWidget);

    await draw(tester, tester.getTopLeft(sheet('p2')) + const Offset(200, 200));
    expect(find.text('2 de 4'), findsOneWidget);
    expect(find.text('cabecera p2'), findsOneWidget);

    await close(tester);
    expect(book.saves.toSet(), {'p1', 'p2'});
    expect(strokes(book, 'p1'), 1);
    expect(strokes(book, 'p2'), 1);
  });

  testWidgets('deshacer y rehacer siguen el orden aunque cambie la hoja', (
    tester,
  ) async {
    final book = _Book(3);
    await open(tester, book, size: const Size(1000, 2600));
    final p1 = tester.getTopLeft(sheet('p1')) + const Offset(200, 200);
    final p2 = tester.getTopLeft(sheet('p2')) + const Offset(200, 200);
    await draw(tester, p1);
    await draw(tester, p2);
    await draw(tester, p1 + const Offset(0, 100));
    final undo = find.byTooltip(RegExp('^Deshacer')).first;
    final redo = find.byTooltip(RegExp('^Rehacer')).first;
    await tester.tap(undo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    await tester.tap(redo);
    await tester.pumpAndSettle();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    await close(tester);
    expect(strokes(book, 'p1'), 1);
    expect(strokes(book, 'p2'), 0);
  });

  testWidgets('añadir: desde la barra, entre dos hojas, al final y tirando', (
    tester,
  ) async {
    final book = _Book(2);
    book.docs['p1'] = NotebookStore.blankDocument(AnnotationRuling.grid);
    await open(tester, book);
    await tester.tap(find.byTooltip('Añadir una hoja detrás de esta'));
    await tester.pumpAndSettle();
    expect(book.order, ['p1', 'n1', 'p2']);
    expect(book.docs['n1']!.ruling, AnnotationRuling.grid);
    expect(find.text('2 de 3'), findsOneWidget);
    // Se ve la nueva, arriba.
    expect(tester.getTopLeft(sheet('n1')).dy, inInclusiveRange(40, 200));

    await swipe(tester, -600);
    await tester.tap(find.byTooltip('Añadir una hoja aquí').last);
    await tester.pumpAndSettle();
    expect(book.order, ['p1', 'n1', 'n2', 'p2']);

    // Baja hasta que se ve el final, sin pasarse.
    final end = find.text('Añadir hoja');
    for (var i = 0; i < 20; i++) {
      if (end.evaluate().isNotEmpty && tester.getCenter(end).dy < 1280) break;
      await swipe(tester, -300);
    }
    expect(book.order.length, 4);
    await tester.tap(end);
    await tester.pumpAndSettle();
    expect(book.order.length, 5);

    for (var i = 0; i < 20; i++) {
      if (end.evaluate().isNotEmpty && tester.getCenter(end).dy < 1280) break;
      await swipe(tester, -300);
    }
    // Un tirón corto no añade; uno largo, sí.
    await swipe(tester, -100);
    await swipe(tester, -100);
    expect(book.order.length, 5);
    await swipe(tester, -600);
    expect(book.order.length, 6);
  });

  testWidgets('llegar al final bajando deprisa no añade hojas', (tester) async {
    final book = _Book(3);
    await open(tester, book);
    for (var i = 0; i < 3; i++) {
      await swipe(tester, -1200);
      expect(book.order.length, 3);
      if (find.text('Añadir hoja').evaluate().isNotEmpty) break;
    }
  });

  testWidgets('la mano no dibuja', (tester) async {
    final book = _Book(2);
    await open(tester, book);
    await tester.tap(find.byTooltip('Mano: moverse sin dibujar'));
    await tester.pump();
    await draw(tester, tester.getTopLeft(sheet('p1')) + const Offset(200, 200));
    await tester.pumpAndSettle();
    await close(tester);
    expect(book.saves, isEmpty);
  });

  testWidgets('la tira salta, duplica y elimina con deshacer', (tester) async {
    final book = _Book(3);
    await open(tester, book);
    await tester.tap(find.byTooltip('Hojas del cuaderno'));
    await tester.pumpAndSettle();
    expect(find.text('3 hojas'), findsOneWidget);
    await tester.tap(find.byTooltip('Opciones de la hoja 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicar'));
    await tester.pumpAndSettle();
    expect(book.order, ['p1', 'n1', 'p2', 'p3']);
    expect(find.text('2 de 4'), findsOneWidget);

    await tester.tap(find.byTooltip('Opciones de la hoja 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eliminar'));
    await tester.pumpAndSettle();
    expect(book.order, ['p1', 'p2', 'p3']);
    await tester.tap(find.text('Deshacer'));
    await tester.pumpAndSettle();
    expect(book.order, contains('n1'));
  });

  testWidgets('se guarda sola: los trazos a los 5 s y la hoja a los 20', (
    tester,
  ) async {
    final book = _Book(1);
    await open(tester, book);
    await draw(tester, tester.getTopLeft(sheet('p1')) + const Offset(200, 200));
    await tester.pump(const Duration(seconds: 6));
    expect(book.autosaves, ['p1']);
    expect(book.saves, isEmpty);
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(book.saves, ['p1']);
    await close(tester);
    expect(book.saves, ['p1']);
  });

  testWidgets('si no se puede guardar, avisa antes de salir', (tester) async {
    final book = _Book(1)..broken = true;
    await open(tester, book);
    await draw(tester, tester.getTopLeft(sheet('p1')) + const Offset(200, 200));
    await tester.tap(find.byTooltip('Guardar y volver'));
    await tester.pumpAndSettle();
    expect(find.text('No se pudo guardar una hoja'), findsOneWidget);
    await tester.tap(find.text('Seguir aquí'));
    await tester.pumpAndSettle();
    book.broken = false;
    await close(tester);
    expect(strokes(book, 'p1'), 1);
  });

  testWidgets('lo que llega de otro equipo entra si la hoja no se ha tocado; '
      'lo de aquí no se pisa', (tester) async {
    final book = _Book(2);
    await open(tester, book, size: const Size(1000, 2600));
    const remote = AnnotationStroke(
      id: 'r',
      tool: AnnotationToolType.pen,
      colorArgb: 0xFF000000,
      width: 3,
      points: [
        AnnotationPoint(x: 0.4, y: 0.4),
        AnnotationPoint(x: 0.5, y: 0.5),
      ],
    );
    await draw(tester, tester.getTopLeft(sheet('p1')) + const Offset(200, 200));
    for (final uid in ['p1', 'p2']) {
      book.docs[uid] = NotebookStore.blankDocument().copyWith(
        strokes: [remote],
      );
      book.revisions[uid] = 7;
    }
    book.changed();
    await tester.pump();
    await draw(tester, tester.getTopLeft(sheet('p2')) + const Offset(200, 200));
    await close(tester);
    expect(book.docs['p2']!.strokes.map((s) => s.id), contains('r'));
    expect(strokes(book, 'p2'), 2);
    expect(book.docs['p1']!.strokes.map((s) => s.id), isNot(contains('r')));
  });

  testWidgets('una hoja sin bajar se ve pero no se puede pisar', (
    tester,
  ) async {
    final book = _Book(2);
    book.docs['p1'] = null;
    await open(tester, book);
    expect(find.textContaining('aún se está bajando'), findsOneWidget);
    await draw(tester, tester.getTopLeft(sheet('p1')) + const Offset(200, 200));
    await tester.pumpAndSettle();
    await close(tester);
    expect(book.saves, isEmpty);
  });

  group('con la mano apoyada', () {
    testWidgets('la palma no mueve, no deshace ni corta el trazo', (
      tester,
    ) async {
      final book = _Book(3);
      await open(tester, book);
      final at = tester.getTopLeft(sheet('p1')) + const Offset(200, 200);
      await draw(tester, at);
      final top = tester.getTopLeft(sheet('p1'));

      // Con el lápiz escribiendo, dos apoyos de la mano que resbalan.
      final pen = await tester.startGesture(
        at + const Offset(0, 120),
        kind: PointerDeviceKind.stylus,
      );
      await pen.moveBy(const Offset(20, 0));
      final a = await tester.startGesture(at + const Offset(150, 260));
      final b = await tester.startGesture(at + const Offset(220, 300));
      for (var i = 0; i < 6; i++) {
        await a.moveBy(const Offset(0, -20));
        await b.moveBy(const Offset(0, -25));
        await pen.moveBy(const Offset(15, 1));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await pen.up();
      await a.up();
      await b.up();
      // Entre palabra y palabra la mano se vuelve a apoyar.
      final c = await tester.startGesture(at + const Offset(150, 260));
      await c.moveBy(const Offset(0, -120));
      await c.up();
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(sheet('p1')), top);
      await close(tester);
      expect(strokes(book, 'p1'), 2);
    });

    testWidgets('si la palma llega antes que la punta, la hoja vuelve', (
      tester,
    ) async {
      final book = _Book(3);
      await open(tester, book);
      final at = tester.getTopLeft(sheet('p1')) + const Offset(200, 300);
      await draw(tester, at);
      await tester.pump(const Duration(seconds: 2));
      final top = tester.getTopLeft(sheet('p1'));
      final palm = await tester.startGesture(at + const Offset(150, 200));
      for (var i = 0; i < 5; i++) {
        await palm.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getTopLeft(sheet('p1')).dy, lessThan(top.dy - 20));
      final pen = await tester.startGesture(
        at + const Offset(0, 100),
        kind: PointerDeviceKind.stylus,
      );
      await tester.pump();
      expect(tester.getTopLeft(sheet('p1')), top);
      await pen.moveBy(const Offset(40, 0));
      await palm.moveBy(const Offset(0, -60));
      await tester.pump();
      expect(tester.getTopLeft(sheet('p1')), top);
      await pen.up();
      await palm.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(sheet('p1')), top);
      await close(tester);
      expect(strokes(book, 'p1'), 2);
    });

    testWidgets('se puede pedir que solo muevan dos dedos', (tester) async {
      CustomBrushStore.instance.twoFingers = true;
      addTearDown(() => CustomBrushStore.instance.twoFingers = false);
      final book = _Book(3);
      await open(tester, book);
      await draw(
        tester,
        tester.getTopLeft(sheet('p1')) + const Offset(200, 200),
      );
      final top = tester.getTopLeft(sheet('p1')).dy;
      await swipe(tester, -300);
      expect(tester.getTopLeft(sheet('p1')).dy, top);
      final a = await tester.startGesture(const Offset(400, 800));
      final b = await tester.startGesture(const Offset(600, 800));
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(0, -30));
        await b.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(sheet('p1')).dy, lessThan(top - 150));
    });
  });

  testWidgets('borrar trazos enteros: de una pasada y se deshace de una vez', (
    tester,
  ) async {
    final book = _Book(1);
    await open(tester, book);
    final at = tester.getTopLeft(sheet('p1')) + const Offset(200, 200);
    for (var i = 0; i < 3; i++) {
      await draw(tester, at + Offset(0, i * 60));
    }
    await tester.tap(find.byTooltip('Borrar trazos enteros'));
    await tester.pump();
    final pen = await tester.startGesture(
      at + const Offset(50, -40),
      kind: PointerDeviceKind.stylus,
    );
    // Un solo salto: no se salta ninguno de los dos que cruza.
    await pen.moveBy(const Offset(0, 130));
    await pen.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(strokes(book, 'p1'), 1);
    await tester.tap(find.byTooltip(RegExp('^Deshacer')).first);
    await tester.pumpAndSettle();
    await close(tester);
    expect(strokes(book, 'p1'), 3);
  });

  group('pegar', () {
    void copied(WidgetTester tester, String? text) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        return switch (call.method) {
          'Clipboard.hasStrings' => {'value': text != null},
          'Clipboard.getData' => text == null ? null : {'text': text},
          _ => null,
        };
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
    }

    testWidgets('texto con el dedo, se mueve con el dedo y se sigue '
        'escribiendo', (tester) async {
      copied(tester, 'Llamar a la casa de alquiler');
      final book = _Book(2);
      await open(tester, book);
      final at = tester.getTopLeft(sheet('p1')) + const Offset(300, 300);
      await draw(tester, at);
      await tester.pump(const Duration(seconds: 2));
      await tester.longPressAt(at + const Offset(0, 200));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pegar aquí'));
      await tester.pumpAndSettle();
      // Guardado a medias a los cinco segundos.
      await tester.pump(const Duration(seconds: 6));
      final placed = book.docs['p1']!.boxes.single;
      expect(placed.text, 'Llamar a la casa de alquiler');

      final top = tester.getTopLeft(sheet('p1'));
      final size = tester.getSize(sheet('p1'));
      final center =
          top + Offset(placed.x * size.width, placed.y * size.height);
      await tester.dragFrom(center, const Offset(0, 150));
      await tester.pump(const Duration(seconds: 6));
      final moved = book.docs['p1']!.boxes.single;
      expect(moved.y * size.height, closeTo(placed.y * size.height + 150, 25));
      expect(tester.getTopLeft(sheet('p1')), top);

      // Un toque fuera lo suelta y vuelve el boli.
      await tester.tapAt(top + const Offset(60, 60));
      await tester.pumpAndSettle();
      await draw(tester, at + const Offset(0, 60));
      await close(tester);
      expect(strokes(book, 'p1'), 2);
    });

    testWidgets('imagen con el botón derecho, donde se pulsa', (tester) async {
      copied(tester, null);
      final book = _Book(2);
      await open(tester, book);
      final at = tester.getTopLeft(sheet('p1')) + const Offset(480, 300);
      await tester.tapAt(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pegar aquí'));
      await tester.pumpAndSettle();
      await close(tester);
      final box = book.docs['p1']!.boxes.single;
      expect(box.text, 'foto');
      expect(box.x, closeTo(480 / tester.view.physicalSize.width / 0.86, 0.01));
      // El botón derecho no pinta.
      expect(strokes(book, 'p1'), 0);
    });
  });

  group('el texto se escribe sobre la hoja', () {
    final field = find.byKey(const ValueKey('texto-en-hoja'));

    testWidgets('nuevo, y se corrige en su sitio sin abrir ventanas', (
      tester,
    ) async {
      final book = _Book(1);
      await open(tester, book);
      await tester.tap(find.byTooltip('Texto: toca donde quieras escribir'));
      await tester.pump();
      final top = tester.getTopLeft(sheet('p1'));
      await tester.tapAt(
        top + const Offset(100, 300),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.getRect(field).left, closeTo(top.dx + 100, 10));
      // Las letras son letras, no atajos de la goma o del pincel.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.enterText(field, 'Banderas negras\nGelatina CTB');
      await tester.pumpAndSettle();
      final typed = tester.getRect(field);
      await tester.tapAt(
        top + const Offset(600, 800),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      await tester.pump(const Duration(seconds: 6));
      final box = book.docs['p1']!.boxes.single;
      expect(box.text, 'Banderas negras\nGelatina CTB');

      // Dos toques: cogerlo y escribir. Está donde estaba.
      final center = typed.center;
      await tester.tapAt(center, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.tapAt(center, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getRect(field).topLeft, typed.topLeft);
      await tester.enterText(field, 'Banderas');
      await close(tester);
      expect(book.docs['p1']!.boxes.single.text, 'Banderas');
    });

    testWidgets('con el dedo, y vacío no deja nada', (tester) async {
      final book = _Book(1);
      await open(tester, book);
      await draw(
        tester,
        tester.getTopLeft(sheet('p1')) + const Offset(200, 200),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byTooltip('Texto: toca donde quieras escribir'));
      await tester.pump();
      final top = tester.getTopLeft(sheet('p1'));
      await tester.tapAt(top + const Offset(100, 400));
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      await tester.tapAt(top + const Offset(600, 900));
      await tester.pumpAndSettle();
      await close(tester);
      expect(book.docs['p1']!.boxes, isEmpty);
    });

    testWidgets('desde el menú coge el teclado, y en el iPhone se acerca', (
      tester,
    ) async {
      final book = _Book(2);
      await open(tester, book, size: const Size(390, 800));
      final before = tester.getRect(sheet('p1'));
      await tester.longPressAt(before.center);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Escribir aquí'));
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue);
      expect(
        tester.getRect(sheet('p1')).width,
        greaterThan(before.width * 1.3),
      );
      final area = tester.getRect(field);
      expect(area.left, greaterThanOrEqualTo(0));
      expect(area.right, lessThanOrEqualTo(390));
      tester.testTextInput.enterText('Hola');
      await tester.pump();
      await tester.tapAt(const Offset(200, 760), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getRect(sheet('p1')), before);
      await close(tester);
      expect(book.docs['p1']!.boxes.single.text, 'Hola');
    });

    testWidgets('el teclado no lo tapa', (tester) async {
      final book = _Book(2);
      await open(tester, book);
      await tester.tap(find.byTooltip('Texto: toca donde quieras escribir'));
      await tester.pump();
      await tester.tapAt(
        const Offset(300, 1150),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 500);
      await tester.pumpAndSettle();
      expect(tester.getRect(field).bottom, lessThan(800));
    });
  });

  testWidgets('todas las hojas: se abre una y se ordenan arrastrando', (
    tester,
  ) async {
    final book = _Book(5)..thumbs = true;
    await open(tester, book);
    await tester.tap(find.byTooltip('Ver todas las hojas'));
    await tester.pumpAndSettle();
    expect(find.text('Cuaderno · 5 hojas'), findsOneWidget);
    // Cada celda enseña la imagen de su hoja.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widgetList<RawImage>(find.byType(RawImage))
          .where((i) => i.image != null),
      hasLength(5),
    );
    Finder cell(String uid) => find.byKey(ValueKey('vista-$uid'));

    final g = await tester.startGesture(tester.getCenter(cell('p1')));
    await tester.pump(const Duration(milliseconds: 300));
    final to = tester.getRect(cell('p3'));
    await g.moveTo(to.center);
    await tester.pump();
    await g.moveTo(Offset(to.right - 10, to.center.dy));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(book.order, ['p2', 'p3', 'p1', 'p4', 'p5']);

    await tester.tap(find.text('Añadir hoja'));
    await tester.pumpAndSettle();
    expect(book.order.length, 6);
    await tester.tapAt(tester.getCenter(cell('p4')) - const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(find.text('4 de 6'), findsOneWidget);
    expect(tester.getTopLeft(sheet('p4')).dy, inInclusiveRange(40, 200));
  });

  testWidgets('varios pinceles a mano; el de la biblioteca se queda', (
    tester,
  ) async {
    addTearDown(CustomBrushStore.instance.notebookPens.clear);
    final book = _Book(1);
    await open(tester, book);
    final at = tester.getTopLeft(sheet('p1')) + const Offset(200, 200);
    await draw(tester, at);
    final pencil = BrushCatalog.byId('graphite.hb')!;
    await tester.tap(find.byTooltip(pencil.name));
    await tester.pump();
    await draw(tester, at + const Offset(0, 80));
    await close(tester);
    expect(
      [for (final s in book.docs['p1']!.strokes) s.brushId],
      ['fineliner.03', 'graphite.hb'],
    );
  });

  for (final size in const [Size(375, 780), Size(744, 1133), Size(1366, 900)]) {
    testWidgets('las barras caben a ${size.width.round()}', (tester) async {
      await open(tester, _Book(12), size: size);
      expect(tester.takeException(), isNull);
      expect(sheet('p1'), findsOneWidget);
      await close(tester);
    });
  }
}
