import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../core/theme/app_colors.dart';
import '../../camera_plan/rig/plan_3d_view.dart';
import 'rig_plan.dart';

/// Por dónde va la animación.
typedef RigPlayhead = ({int step, double t, bool playing});

/// Mueve la animación del montaje que se ve en un [RigView].
class RigViewController extends ValueNotifier<RigPlayhead> {
  RigViewController() : super((step: 0, t: 0, playing: false));

  InAppWebViewController? _web;
  final _ready = ValueNotifier(false);

  /// El visor ya pinta: antes no hay imágenes que sacar.
  ValueListenable<bool> get ready => _ready;

  Future<void> _run(String js) async {
    if (_ready.value) await _web?.evaluateJavascript(source: js);
  }

  Future<void> play(bool on) => _run('irisRig.play($on);');

  /// Va a un paso y lo reproduce, o lo enseña ya acabado.
  Future<void> go(int step, {bool animate = true}) async {
    await _run('irisRig.play(false); irisRig.go($step, ${animate ? 0 : 1});');
    if (animate) await _run('irisRig.play(true);');
  }

  /// Cómo queda un paso, en JPEG. Nulo si el visor no puede.
  Future<Uint8List?> still(
    int step, {
    int width = 1200,
    int height = 800,
  }) async {
    if (!_ready.value) return null;
    final data = await _web?.evaluateJavascript(
      source: 'irisRig.still($step, $width, $height);',
    );
    return data is String && data.isNotEmpty ? base64Decode(data) : null;
  }

  @override
  void dispose() {
    _web = null;
    _ready.dispose();
    super.dispose();
  }
}

/// El montaje en 3D, dentro de [scene] (la de un set, de `PlanScene3d`) o en
/// un suelo vacío. Usa el mismo visor que las plantas.
class RigView extends StatefulWidget {
  final RigViewController controller;
  final RigPlan plan;
  final Map<String, dynamic>? scene;

  const RigView({
    super.key,
    required this.controller,
    required this.plan,
    this.scene,
  });

  @override
  State<RigView> createState() => _RigViewState();
}

class _RigViewState extends State<RigView> {
  String? _sentScene;
  String? _sentPlan;
  bool _alive = false;

  @override
  void didUpdateWidget(RigView old) {
    super.didUpdateWidget(old);
    unawaited(_push());
  }

  Future<void> _push() async {
    if (!_alive) return;
    final web = widget.controller._web;
    // Con la luz de trabajo: aquí se explica el montaje, no la foto.
    final scene = jsonEncode({...?widget.scene, 'lightMode': 'work'});
    final plan = jsonEncode(widget.plan.toViewer());
    final newScene = scene != _sentScene;
    if (!newScene && plan == _sentPlan) return;
    _sentScene = scene;
    _sentPlan = plan;
    if (newScene) await web?.evaluateJavascript(source: 'iris.load($scene);');
    await web?.evaluateJavascript(
      source: 'irisRig.load($plan${newScene ? ', true' : ''});',
    );
    if (mounted) widget.controller._ready.value = true;
  }

  dynamic _onMessage(List<dynamic> args) {
    final m = args.isEmpty ? null : args.first;
    if (m is! Map || !mounted) return null;
    switch (m['type']) {
      // No `ready`: ese sale antes de que esté `irisRig`.
      case 'rigReady':
        _alive = true;
        _sentScene = _sentPlan = null;
        unawaited(_push());
      case 'rig':
        widget.controller.value = (
          step: (m['step'] as num?)?.toInt() ?? 0,
          t: (m['t'] as num?)?.toDouble() ?? 0,
          playing: m['playing'] == true,
        );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      _web(),
      ValueListenableBuilder(
        valueListenable: widget.controller.ready,
        // Hasta que pinta, el visor es un rectángulo blanco.
        builder: (context, ready, _) => ready
            ? const SizedBox.shrink()
            : ColoredBox(
                color: context.palette.background,
                child: const Center(child: CircularProgressIndicator()),
              ),
      ),
    ],
  );

  Widget _web() => InAppWebView(
    initialFile: Plan3dView.asset,
    initialSettings: InAppWebViewSettings(
      isInspectable: kDebugMode,
      transparentBackground: false,
      disableContextMenu: true,
      supportZoom: false,
      allowFileAccessFromFileURLs: true,
      allowUniversalAccessFromFileURLs: true,
    ),
    onWebViewCreated: (controller) {
      widget.controller._web = controller;
      controller.addJavaScriptHandler(
        handlerName: 'iris',
        callback: _onMessage,
      );
    },
  );
}
