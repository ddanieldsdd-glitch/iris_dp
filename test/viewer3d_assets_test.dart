import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iris_dp/features/camera_plan/light/ambient.dart';

/// El visor 3D carga un único script clásico (sin módulos, que fallan en
/// `file://`) y depende de dos parches sobre los shaders de three.js. Si al
/// actualizar three cambia ese texto, la luz dejaría de cuadrar en silencio.
void main() {
  final html = File('assets/viewer3d/index.html').readAsStringSync();
  final viewer = File('assets/viewer3d/viewer.js').readAsStringSync();
  final bundle = File(
    'assets/viewer3d/vendor/three.iris.js',
  ).readAsStringSync();

  test('index.html carga scripts clásicos que existen', () {
    final sources = RegExp(
      r'<script src="([^"]+)"',
    ).allMatches(html).map((m) => m[1]!).toList();
    expect(sources, ['vendor/three.iris.js', 'viewer.js', 'rigging.js']);
    for (final src in sources) {
      expect(File('assets/viewer3d/$src').existsSync(), isTrue, reason: src);
    }
    expect(html, isNot(contains('type="module"')));
  });

  test('el paquete trae lo que usa el visor', () {
    for (final name in [
      'OrbitControls',
      'GLTFExporter',
      'GLTFLoader',
      'OBJLoader',
      'PLYLoader',
      'RectAreaLightUniformsLib',
    ]) {
      expect(viewer, contains('THREE.$name'), reason: name);
      expect(bundle, contains(name), reason: name);
    }
  });

  test('el visor responde a lo que le pide el editor 3D (ED.2, ED.5)', () {
    // Colocar, atajos y la vista de la cámara para el storyboard.
    expect(viewer, contains("if ('place' in o) setPlacing"));
    expect(viewer, contains("type: 'place'"));
    expect(viewer, contains("type: 'key'"));
    expect(viewer, contains('    cameraStill,'));
  });

  test('sin las API retiradas de three', () {
    for (final old in [
      'sRGBEncoding',
      'outputEncoding',
      'physicallyCorrectLights',
      'PCFSoftShadowMap',
    ]) {
      expect(viewer, isNot(contains(old)), reason: old);
    }
  });

  test('los textos que parchea la calibración siguen en three', () {
    for (final name in ['FALLOFF_HEAD', 'AMBIENT_LOSS']) {
      final patched = RegExp("const $name = '([^']+)'").firstMatch(viewer)?[1];
      expect(patched, isNotNull, reason: name);
      expect(bundle, contains(patched), reason: name);
    }
  });

  test('los textos del salto de luces siguen en three (G.9b)', () {
    // Si faltan, el visor se ve igual pero vuelve a ir lento.
    final body = RegExp(
      r'function skipFarLights\(chunk\) \{(.*?)\n  \}\n',
      dotAll: true,
    ).firstMatch(viewer)?[1];
    expect(body, isNotNull);
    final patched = RegExp(
      r"'((?:get\w+LightInfo|RE_Direct\w*)\([^']+;)'",
    ).allMatches(body!).map((m) => m[1]!).toList();
    expect(patched, hasLength(4));
    for (final text in patched) {
      expect(bundle, contains(text));
    }
  });

  test('los textos de las sondas de rebote siguen en three (G.6)', () {
    // Si faltan, no hay rebote y vuelve el relleno parejo.
    for (final name in [
      'GI_INSIDE',
      'GI_RESULT',
      'GI_AHEAD',
      'GI_GRID',
      'GI_RES',
      'GI_LOW',
      'GI_DEPTH',
      'GI_BASE',
    ]) {
      final text = RegExp("\\b$name = '([^']+)'").firstMatch(viewer)?[1];
      expect(text, isNotNull, reason: name);
      expect(bundle, contains(text), reason: name);
    }
    expect(bundle, contains('isLightProbeGrid'));
    expect(bundle, contains('diffuseColor *= sampledDiffuseColor;'));
  });

  test('los textos de la respuesta rápida siguen en three (R.4)', () {
    // Si faltan, el rebote sale a oscuras: los puntos guardados no se pintan.
    for (final chunk in [
      'beginnormal_vertex',
      'begin_vertex',
      'fog_vertex',
      'normal_fragment_begin',
      'color_fragment',
      'lights_physical_fragment',
    ]) {
      expect(viewer, contains("'#include <$chunk>'"), reason: chunk);
      expect(bundle, contains('#include <$chunk>'), reason: chunk);
    }
    for (final chunk in [
      'emissivemap_fragment',
      'opaque_fragment',
      'clipping_planes_pars_fragment',
    ]) {
      expect(viewer, contains('ShaderChunk.$chunk'), reason: chunk);
      expect(bundle, contains('#include <$chunk>'), reason: chunk);
    }
    for (final text in [
      'specularF90',
      'specularColorBlended',
      'EXT_color_buffer_float',
    ]) {
      expect(bundle, contains(text), reason: text);
    }
  });

  test('los textos de la sombra de contacto siguen en three (R.1)', () {
    expect(viewer, contains('withContact('));
    expect(bundle, contains('#ifdef USE_AOMAP\n\tfloat ambientOcclusion'));
    expect(bundle, contains('reflectedLight.indirectDiffuse *= ambient'));
    expect(bundle, contains('#define OPAQUE'));
  });

  test('los textos de los reflejos siguen en three (R.2)', () {
    // Si faltan, los metales y cristales vuelven a verse apagados.
    for (final name in ['IBL_DIFFUSE', 'IBL_GLOSS']) {
      final text = RegExp("$name = '([^']+)'").firstMatch(viewer)?[1];
      expect(text, isNotNull, reason: name);
      expect(bundle, contains(text), reason: name);
    }
    expect(bundle, contains('PMREMGenerator'));
  });

  test('los textos del aire lejano siguen en three', () {
    // Si faltan, vuelve la raya entre el suelo y el cielo.
    for (final name in ['FOG_DEPTH', 'FOG_MIX']) {
      final text = RegExp("$name = '([^']+)'").firstMatch(viewer)?[1];
      expect(text, isNotNull, reason: name);
      expect(bundle, contains(text), reason: name);
    }
  });

  test('cada cielo de IRIS tiene el suyo en el visor (N.2)', () {
    for (final name in [
      ...SkyCondition.values.map((c) => c.name),
      ...NightSky.values.map((n) => n.name),
    ]) {
      expect(viewer, matches(RegExp('\\n    $name: +\\[')), reason: name);
    }
  });

  test('los textos de tubos y sombras siguen en three (G.1, G.2)', () {
    // Si faltan, un tubo vuelve a alumbrar desde su centro y las sombras
    // usan el margen de siempre.
    final body = RegExp(
      r'function metricShadows\(chunk\) \{(.*?)\n  \}\n',
      dotAll: true,
    ).firstMatch(viewer)?[1];
    expect(body, isNotNull);
    final patched = RegExp(
      r"'((?:spot|point)LightShadow\.shadowBias,[^']+)'",
    ).allMatches(body!).map((m) => m[1]!).toList();
    expect(patched, hasLength(2));
    for (final text in patched) {
      expect(bundle, contains(text));
    }
    expect(viewer, contains('metricShadows(lineLights(skipFarLights('));
  });
}
