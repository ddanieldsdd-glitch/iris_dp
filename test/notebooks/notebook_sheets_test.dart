import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/notebooks/notebook_store.dart';
import 'package:iris_dp/shared/annotations/annotation_document.dart';
import 'package:iris_dp/shared/annotations/notebook_sheet.dart';
import 'package:iris_dp/shared/annotations/sketch_sheet_screen.dart';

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
  ImageProvider? thumbnail(String uid) => null;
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

  for (final size in const [Size(375, 780), Size(744, 1133), Size(1366, 900)]) {
    testWidgets('las barras caben a ${size.width.round()}', (tester) async {
      await open(tester, _Book(12), size: size);
      expect(tester.takeException(), isNull);
      expect(sheet('p1'), findsOneWidget);
      await close(tester);
    });
  }
}
