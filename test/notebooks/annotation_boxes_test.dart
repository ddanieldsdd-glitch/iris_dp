import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/shared/annotations/annotation_boxes.dart';
import 'package:iris_dp/shared/annotations/annotation_canvas.dart';
import 'package:iris_dp/shared/annotations/annotation_document.dart';

/// Imágenes y textos colocados en el folio: cogerlos, moverlos, escalarlos y
/// girarlos, y que un documento de antes siga igual.
void main() {
  const size = Size(600, 600);
  const image = AnnotationBox(id: 'a', imageRef: 'img', width: 0.5, ratio: 0.5);

  test('viajan en el documento y uno de antes no cambia', () {
    const doc = AnnotationDocument(
      ruling: AnnotationRuling.grid,
      boxes: [
        image,
        AnnotationBox(id: 't', text: 'Rebote\na 3/4', fillArgb: 0xFFFFF3B0),
      ],
    );
    final back = AnnotationDocument.decode(doc.encode());
    expect(back.encode(), doc.encode());
    expect(back.ruling, AnnotationRuling.grid);
    expect(back.boxes.first.ratio, 0.5);
    expect(back.boxes.last.isText, isTrue);
    expect(back.isEmpty, isFalse);

    const old = AnnotationDocument();
    expect(old.toJson().containsKey('boxes'), isFalse);
    expect(old.toJson().containsKey('ruling'), isFalse);
  });

  test('se tocan donde están, también giradas', () {
    // 300 × 150 px en el centro.
    expect(AnnotationBoxes.contains(image, size, const Offset(440, 300)), true);
    expect(
      AnnotationBoxes.contains(image, size, const Offset(300, 400)),
      false,
    );
    final turned = image.copyWith(rotation: math.pi / 2);
    expect(
      AnnotationBoxes.contains(turned, size, const Offset(440, 300)),
      false,
    );
    expect(
      AnnotationBoxes.contains(turned, size, const Offset(300, 440)),
      true,
    );
  });

  late AnnotationCanvasController controller;

  Future<void> pump(WidgetTester tester, {AnnotationBox box = image}) async {
    controller = AnnotationCanvasController(
      document: AnnotationDocument(boxes: [box]),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: AnnotationCanvas(
              controller: controller,
              enabled: true,
              acceptTouch: true,
              tool: AnnotationToolType.select,
              color: Colors.black,
              width: 3,
            ),
          ),
        ),
      ),
    );
  }

  AnnotationBox now() => controller.document.boxes.single;

  testWidgets('arrastrar mueve, y deshacer la devuelve', (tester) async {
    await pump(tester);
    await tester.dragFrom(const Offset(300, 300), const Offset(60, 120));
    await tester.pump();
    expect(now().x, closeTo(0.6, 0.001));
    expect(now().y, closeTo(0.7, 0.001));
    expect(controller.selectedBox?.id, 'a');
    controller.undo();
    expect(now().x, 0.5);
    expect(now().y, 0.5);
  });

  testWidgets('la esquina escala sin deformar y el tirador gira', (
    tester,
  ) async {
    await pump(tester);
    await tester.tapAt(const Offset(300, 300));
    await tester.pump();
    // Esquina de abajo a la derecha (450, 375), al doble desde el centro.
    await tester.dragFrom(const Offset(450, 375), const Offset(150, 75));
    await tester.pump();
    expect(now().width, closeTo(1, 0.001));
    expect(now().ratio, 0.5);
    controller.undo();

    // El tirador de giro está encima (300, 199); llevarlo a la derecha.
    await tester.dragFrom(const Offset(300, 199), const Offset(101, 101));
    await tester.pump();
    expect(now().rotation, closeTo(math.pi / 2, 0.02));
    expect(now().width, 0.5);
  });

  testWidgets('el ancho de un texto se estira sin mover su borde izquierdo', (
    tester,
  ) async {
    const text = AnnotationBox(
      id: 't',
      text: 'Texto largo que ocupa varias líneas en una caja estrecha',
      width: 0.3,
    );
    await pump(tester, box: text);
    await tester.tapAt(const Offset(300, 300));
    await tester.pump();
    final before = AnnotationBoxes.boxSize(text, size);
    await tester.dragFrom(const Offset(390, 300), const Offset(120, 0));
    await tester.pump();
    expect(now().width, closeTo(0.5, 0.001));
    expect((now().x - now().width / 2) * 600, closeTo(210, 0.5));
    expect(
      AnnotationBoxes.boxSize(now(), size).height,
      lessThan(before.height),
    );
  });

  testWidgets('fija al papel no se arrastra, pero un toque la selecciona', (
    tester,
  ) async {
    await pump(tester, box: image.copyWith(locked: true));
    await tester.dragFrom(const Offset(300, 300), const Offset(60, 60));
    await tester.pump();
    expect(now().x, 0.5);
    expect(controller.selectedBox, isNull);
    await tester.tapAt(const Offset(300, 300));
    await tester.pump();
    expect(controller.selectedBox?.id, 'a');
    await tester.dragFrom(const Offset(300, 300), const Offset(60, 60));
    await tester.pump();
    expect(now().x, 0.5);
  });

  testWidgets('el lazo coge la imagen con lo apuntado encima y va junto', (
    tester,
  ) async {
    await pump(tester, box: image.copyWith(width: 0.2));
    controller.addStroke(
      const AnnotationStroke(
        id: 's',
        tool: AnnotationToolType.pen,
        colorArgb: 0xFF000000,
        width: 3,
        points: [
          AnnotationPoint(x: 0.48, y: 0.5),
          AnnotationPoint(x: 0.52, y: 0.5),
        ],
      ),
    );
    controller.selectInLasso(const [
      Offset(0.3, 0.3),
      Offset(0.7, 0.3),
      Offset(0.7, 0.7),
      Offset(0.3, 0.7),
    ]);
    expect(controller.selectionCount, 2);
    controller.translateSelection(const Offset(0.1, 0));
    expect(now().x, closeTo(0.6, 1e-9));
    expect(
      controller.document.strokes.single.points.first.x,
      closeTo(0.58, 1e-9),
    );
    controller.deleteSelection();
    expect(controller.document.isEmpty, isTrue);
  });
}
