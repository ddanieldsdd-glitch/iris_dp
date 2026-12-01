import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:iris_dp/core/theme/app_theme.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_constants.dart';
import 'package:iris_dp/features/camera_plan/camera_plan_element_model.dart';
import 'package:iris_dp/features/camera_plan/plan_blocking.dart';
import 'package:iris_dp/features/camera_plan/plan_marks.dart';
import 'package:iris_dp/features/camera_plan/plan_playback_bar.dart';

/// La animación de las marcas (UI.14): tiempos por distancia, pausas e
/// interpolación.
void main() {
  const mpu = 0.02; // 50 unidades = 1 m

  PlanElement actor() => PlanElement(
    id: 1,
    type: ElementType.actor,
    position: Offset.zero,
    rotation: 350,
  )..pathPoints = [const Offset(300, 0), const Offset(300, 100)];

  PlanElement camera() => PlanElement(
    id: 2,
    type: ElementType.camera,
    position: const Offset(0, 200),
    cameraLetter: 'A',
  )..pathPoints = [const Offset(100, 200)];

  test('cada tramo dura lo que tarda quien más anda', () {
    final a = actor(), c = camera();
    final b = PlanBlocking.of([a, c], mpu);
    // Tramo 1: el actor anda 6 m (5 s) y la cámara 2 m (2 s).
    expect(b.segments[0], closeTo(5, 1e-9));
    // Tramo 2: solo el actor, 2 m.
    expect(b.segments[1], closeTo(2 / 1.2, 1e-9));
    expect(b.marks, 3);
    expect(b.total, closeTo(5 + 2 / 1.2 + 2 * PlanBlocking.defaultHold, 1e-9));

    expect(b.positionAt(0.2), 0, reason: 'parado en la marca 1');
    expect(b.positionAt(0.5 + 2.5), closeTo(0.5, 1e-9));
    expect(b.positionAt(1000), 2);
    expect(b.arrival(1), closeTo(5.5, 1e-9));
  });

  test('a medio tramo, a medio camino y girando por el lado corto', () {
    final a = actor();
    PlanMarks.setRotation(a, 0, 10);
    final mid = PlanBlocking.poseAt(a, 0.5);
    expect(mid.position.dx, closeTo(150, 1e-9));
    // De 350° a 10°: pasa por 0°, no por 180°.
    expect(mid.rotation % 360, closeTo(0, 1e-9));
    expect(mid.pathPoints, isEmpty);
    expect(a.position, Offset.zero, reason: 'no toca la planta');

    // La cámara tiene menos marcas: se queda en su última.
    final c = camera();
    expect(PlanBlocking.poseAt(c, 1.5).position, const Offset(100, 200));
  });

  test('el reloj avanza, se para en las marcas y vuelve a la 1', () {
    final p = PlanPlayback.instance..debugReset();
    addTearDown(p.debugReset);
    p.load([actor()], mpu);
    expect(p.position, isNull);
    p.seek(3);
    expect(p.active, isTrue);
    expect(p.position, closeTo(0.5, 1e-9));
    p.stop();
    expect(p.position, isNull);
  });

  testWidgets('la barra carga las marcas, reproduce y vuelve a la 1', (
    tester,
  ) async {
    final p = PlanPlayback.instance..debugReset();
    addTearDown(p.debugReset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: PlanPlaybackBar(elements: [actor()], metersPerUnit: mpu),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Marca 1/3 · 0,0 s'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('playback-play')));
    await tester.pump();
    expect(p.playing, isTrue);
    p.seek(5.5 + 0.1);
    await tester.pump();
    expect(find.textContaining('Marca 2/3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('playback-stop')));
    await tester.pump();
    expect(p.position, isNull);
    expect(p.playing, isFalse);
  });
}
