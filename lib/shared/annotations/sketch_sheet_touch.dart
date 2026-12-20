// Parte de la pantalla del folio: usa su estado.
// ignore_for_file: invalid_use_of_protected_member
part of 'sketch_sheet_screen.dart';

/// Mover y acercar el folio, eligiendo qué toques cuentan: la palma, el
/// lápiz que dibuja y el dedo que arrastra una imagen no mueven el papel.
class _SheetGestures extends StatelessWidget {
  final bool Function(PointerDownEvent event) allow;
  final GestureScaleStartCallback onStart;
  final GestureScaleUpdateCallback onUpdate;
  final GestureScaleEndCallback onEnd;
  final HitTestBehavior behavior;
  final Widget child;

  const _SheetGestures({
    required this.allow,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.behavior,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: behavior,
    gestures: {
      _SheetScaleRecognizer:
          GestureRecognizerFactoryWithHandlers<_SheetScaleRecognizer>(
            _SheetScaleRecognizer.new,
            (recognizer) => recognizer
              ..allow = allow
              ..onStart = onStart
              ..onUpdate = onUpdate
              ..onEnd = onEnd,
          ),
    },
    child: child,
  );
}

class _SheetScaleRecognizer extends ScaleGestureRecognizer {
  bool Function(PointerDownEvent event)? allow;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      super.isPointerAllowed(event) && (allow?.call(event) ?? true);

  /// Un toque que no cuenta no interrumpe a los que sí.
  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}
}

/// Los toques sobre el folio: dibujar con el lápiz con la mano apoyada,
/// deshacer con dos dedos, el menú de mantener pulsado y los pinceles a mano.
extension _SheetTouch on _SketchSheetScreenState {
  /// Tras levantar el lápiz, lo que toque el folio en este rato es la mano
  /// que escribe, no un dedo que quiera mover.
  static const _afterPen = Duration(milliseconds: 700);

  /// Si el lápiz llega antes de esto, lo que se había movido era la palma.
  static const _palmLead = Duration(milliseconds: 1500);

  /// Un contacto así de ancho (puntos) no es la yema de un dedo.
  static const _palmRadius = 55.0;

  static const _pressDelay = Duration(milliseconds: 500);
  static const _maxPens = 8;

  bool get _twoFingers => CustomBrushStore.instance.twoFingers;

  static bool _isPen(PointerEvent event) =>
      event.kind == PointerDeviceKind.stylus ||
      event.kind == PointerDeviceKind.invertedStylus;

  bool _isPalm(PointerDownEvent event) =>
      event.kind == PointerDeviceKind.touch &&
      (_penRecent || (_stylusSeen && event.radiusMajor > _palmRadius));

  /// Si un toque nuevo puede mover el folio.
  bool _movesSheet(PointerDownEvent event) {
    final moves = event.kind == PointerDeviceKind.touch
        ? _grabs.isEmpty && !_isPalm(event)
        : _hand && event.buttons != kSecondaryButton;
    if (moves) _moving.add(event.pointer);
    return moves;
  }

  void _onGrab(int pointer, AnnotationCanvasController controller) {
    _grabs.add(pointer);
    for (final page in _open.values) {
      if (page.controller == controller) return _activate(page.uid);
    }
  }

  // ─── Mover ─────────────────────────────────────────────────────────────────

  void _startGesture() {
    _gestureStart = DateTime.now();
    _gestureDead = (_pens.isNotEmpty && !_hand) || _moving.any(_palms.contains);
  }

  bool get _ignoresGesture => _gestureDead || (_pens.isNotEmpty && !_hand);

  /// La palma se apoya antes que la punta y podía haber movido el folio:
  /// vuelve a donde estaba.
  void _undoPalmMove() {
    if (_gestureDead || !_moving.any(_palms.contains)) return;
    _gestureDead = true;
    final start = _gestureStart;
    _gestureStart = null;
    if (start == null || DateTime.now().difference(start) > _palmLead) return;
    setState(() {
      _zoom = _baseZoom;
      _pan = _basePan;
      _rotation = _baseRotation;
      _pull = 0;
    });
  }

  bool _navigates(ScaleUpdateDetails details) =>
      details.pointerCount >= 2 ||
      (_lastKind == PointerDeviceKind.touch && !_fingerDraws && !_twoFingers);

  // ─── Toques ────────────────────────────────────────────────────────────────

  void _cancelStrokes() {
    _controller.cancelLiveStroke();
    for (final page in _open.values) {
      page.controller.cancelLiveStroke();
    }
  }

  void _onAnyPointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    final palm = _isPalm(event);
    if (palm) {
      _palms.add(event.pointer);
      return;
    }
    _lastKind = event.kind;
    if (_notebook) _glide.stop();
    if (_panel != null) setState(() => _panel = null);
    if (_isPen(event)) return _onPenDown(event);
    if (event.kind != PointerDeviceKind.touch) {
      if (event.buttons == kSecondaryButton) {
        unawaited(_openSheetMenu(event.position));
      }
      return;
    }
    if (_touches.isEmpty) {
      _touchStart = DateTime.now();
      _touchMoved = false;
      _maxTouches = 0;
    }
    _touches[event.pointer] = event.position;
    _maxTouches = math.max(_maxTouches, _touches.length);
    if (_touches.length >= 2) {
      _pressTimer?.cancel();
      if (_grabs.isEmpty) _cancelStrokes();
    } else {
      _waitPress(event);
    }
  }

  void _onPenDown(PointerDownEvent event) {
    _pens.add(event.pointer);
    _penTimer?.cancel();
    _pressTimer?.cancel();
    // Lo que ya estaba apoyado es la mano.
    _palms.addAll(_touches.keys);
    _touches.clear();
    if (!_hand) _undoPalmMove();
    // Con Apple Pencil, el dedo pasa a mover el folio (se puede cambiar en
    // Ajustes).
    if (!_stylusSeen) {
      setState(() {
        _stylusSeen = true;
        _fingerDraws = false;
      });
      CustomBrushStore.instance.markPencilSeen();
    }
    // Dibujando, parar el lápiz endereza: el menú solo sin dibujar.
    if (_hand || _mode == _Mode.select) _waitPress(event);
  }

  void _waitPress(PointerDownEvent event) {
    _pressTimer?.cancel();
    _pressAt = event.position;
    // En un texto abierto, mantener pulsado es del propio texto.
    if (_typing != null) return;
    _pressTimer = Timer(_pressDelay, () {
      if (!mounted || _watching) return;
      // Este toque ya es del menú: ni dibuja ni mueve.
      _palms.add(event.pointer);
      _touches.remove(event.pointer);
      _gestureDead = true;
      _cancelStrokes();
      unawaited(HapticFeedback.mediumImpact());
      unawaited(_openSheetMenu(event.position));
    });
  }

  void _onAnyPointerMove(PointerMoveEvent event) {
    if (_palms.contains(event.pointer)) return;
    if ((_pens.contains(event.pointer) ||
            _touches.containsKey(event.pointer)) &&
        (event.position - _pressAt).distance > 10) {
      _pressTimer?.cancel();
    }
    final start = _touches[event.pointer];
    if (start != null && (event.position - start).distance > 12) {
      _touchMoved = true;
    }
  }

  void _onAnyPointerUp(PointerEvent event) {
    final pointer = event.pointer;
    _pointers.remove(pointer);
    _moving.remove(pointer);
    final grabbed = _grabs.remove(pointer);
    final palm = _palms.remove(pointer);
    if (_pens.remove(pointer)) {
      _pressTimer?.cancel();
      if (_pens.isEmpty) _penTimer = Timer(_afterPen, () {});
    }
    if (!palm && _touches.remove(pointer) != null && _touches.isEmpty) {
      _pressTimer?.cancel();
      _onTouchesUp(grabbed: grabbed);
    }
    _resumeTool();
  }

  void _onTouchesUp({required bool grabbed}) {
    final started = _touchStart;
    if (started == null || _touchMoved) return;
    final quick =
        DateTime.now().difference(started) < const Duration(milliseconds: 350);
    if (!quick) return;
    if (_maxTouches == 1 &&
        !grabbed &&
        !_fingerDraws &&
        _mode == _Mode.select) {
      _controller.clearSelection();
    }
    // Con el lápiz a mano el dedo no dibuja, pero sí dice dónde escribir.
    if (_maxTouches == 1 &&
        !_fingerDraws &&
        !_hand &&
        _mode == _Mode.text &&
        _typing == null) {
      final place = _sheetAt(_pressAt);
      if (place != null) {
        if (place.uid != null) _activate(place.uid!);
        if (_notebook) _placeText(place.at);
      }
    }
    if (_maxTouches == 2) _undo();
    if (_maxTouches == 3) _redo();
  }

  // ─── Pegar y mover lo pegado ───────────────────────────────────────────────

  /// Deja cogido lo recién puesto. Al soltarlo se sigue con lo de antes.
  void _selectPlaced() => setState(() {
    final tool = _hand ? null : _mode;
    _hand = false;
    _panel = null;
    if (tool == _Mode.paint ||
        tool == _Mode.smudge ||
        tool == _Mode.erase ||
        tool == _Mode.eraseStroke) {
      _resume = tool;
    }
    _mode = _Mode.select;
  });

  void _resumeTool() {
    final tool = _resume;
    if (tool == null || _mode != _Mode.select || _controller.hasSelection) {
      return;
    }
    setState(() {
      _mode = tool;
      _resume = null;
    });
  }

  static final _imageText = RegExp(
    r'^(https?:|file:|data:image|/|<)',
    caseSensitive: false,
  );

  /// Pega lo copiado, sea imagen o texto, en [at] o en el centro de lo que se
  /// ve.
  Future<void> _paste({Offset? at}) async {
    if (_watching || _placing) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Preguntar si hay texto no hace saltar el aviso de pegar del iPad.
    var text = '';
    try {
      if (await Clipboard.hasStrings()) {
        text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      }
    } catch (_) {
      // Sin texto que leer: puede haber una imagen.
    }
    if (!mounted) return;
    text = text.trim();
    // Una imagen de internet se copia también como su dirección.
    if (text.isEmpty || _imageText.hasMatch(text)) {
      if (await _addImage(SheetImageSource.paste, at: at)) return;
      if (text.isEmpty || !mounted) return;
      messenger?.hideCurrentSnackBar();
    }
    if (_notebook && at == null) {
      final slot = _slotAt(_view.height / 2);
      if (slot != null) _activate(slot.page.uid);
    }
    if (_notebook && _activePage == null) return;
    _addText(text, at ?? _visibleCenter());
  }

  /// La hoja que hay en [global] y en qué punto (0–1).
  ({String? uid, Offset at, Size size})? _sheetAt(Offset global) {
    ({String? uid, Offset at, Size size})? on(String? uid, GlobalKey key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || box.size.isEmpty) return null;
      final local = box.globalToLocal(global);
      if (!(Offset.zero & box.size).contains(local)) return null;
      return (
        uid: uid,
        at: Offset(local.dx / box.size.width, local.dy / box.size.height),
        size: box.size,
      );
    }

    if (!_notebook) return on(null, _ownSheetKey);
    for (final page in _open.values) {
      final hit = on(page.uid, page.sheetKey);
      if (hit != null) return hit;
    }
    return null;
  }

  /// Mantener pulsado o botón derecho: pegar ahí, o lo que se puede hacer con
  /// la imagen o el texto que haya debajo.
  Future<void> _openSheetMenu(Offset global) async {
    if (_watching || _saving || _typing != null) return;
    final place = _sheetAt(global);
    if (place == null) return;
    if (place.uid != null) _activate(place.uid!);
    final controller = _controller;
    final point = Offset(
      place.at.dx * place.size.width,
      place.at.dy * place.size.height,
    );
    final id =
        controller.hitTestBox(point, place.size) ??
        controller.hitTestBox(point, place.size, locked: true);
    final box = controller.document.boxes.where((b) => b.id == id).firstOrNull;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final origin = overlay.globalToLocal(global);
    final images = _notebook || widget.imagePicker != null;

    PopupMenuItem<VoidCallback> item(
      IconData icon,
      String label,
      VoidCallback action,
    ) => PopupMenuItem(
      value: action,
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        contentPadding: EdgeInsets.zero,
      ),
    );

    final action = await showMenu<VoidCallback>(
      context: context,
      color: context.palette.surfaceElevated,
      position: RelativeRect.fromRect(
        origin & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (box != null) ...[
          item(Icons.open_with, 'Mover y cambiar tamaño', () {
            if (box.locked) controller.updateBox(box.copyWith(locked: false));
            _selectPlaced();
            controller.selectBox(box.id);
          }),
          if (box.isText)
            item(Icons.edit_outlined, 'Editar texto', () {
              controller.selectBox(box.id);
              unawaited(_editTextBox(box));
            }),
          item(Icons.copy_outlined, 'Copiar', () => _copyBox(box)),
          item(Icons.delete_outline, 'Quitar', () {
            controller
              ..selectBox(box.id)
              ..deleteSelection();
          }),
          const PopupMenuDivider(),
        ],
        item(
          Icons.content_paste,
          'Pegar aquí',
          () => unawaited(_paste(at: place.at)),
        ),
        item(Icons.title, 'Escribir aquí', () => _placeText(place.at)),
        if (images) ...[
          item(
            Icons.photo_library_outlined,
            'Foto o archivo',
            () => unawaited(_addImage(SheetImageSource.pick, at: place.at)),
          ),
          item(
            Icons.dashboard_outlined,
            'Del moodboard',
            () =>
                unawaited(_addImage(SheetImageSource.moodboard, at: place.at)),
          ),
        ],
      ],
    );
    if (mounted) action?.call();
  }

  Future<void> _copyBox(AnnotationBox box) async {
    final path = box.isText ? null : AnnotationImageFiles.pathOf(box.imageRef!);
    if (box.isText) {
      await Clipboard.setData(ClipboardData(text: box.text));
    } else if (path != null) {
      await ClipboardImageReader.copyImageFile(path);
    }
  }

  // ─── Pinceles a mano ───────────────────────────────────────────────────────

  /// Los de la barra del cuaderno, en su orden.
  List<BrushSpec> get _penCase {
    final saved = CustomBrushStore.instance.notebookPens;
    List<BrushSpec> known(Iterable<String> ids) => [
      for (final id in ids)
        if (id != _SketchSheetScreenState._highlighterId)
          ?BrushCatalog.byId(id),
    ];
    final pens = known(saved);
    return pens.isEmpty ? known(_style.shelf) : pens;
  }

  /// El pincel elegido en la biblioteca se queda en la barra.
  void _keepPen(String id) {
    _penId = id;
    final ids = [for (final pen in _penCase) pen.id];
    if (ids.contains(id)) return;
    ids.add(id);
    if (ids.length > _maxPens) ids.removeAt(0);
    unawaited(CustomBrushStore.instance.setNotebookPens(ids));
  }

  void _useBrush(String id) {
    _hand = false;
    _eyedropper = false;
    _panel = null;
    _selectBrush(BrushCatalog.byId(id)!, notify: false);
    _mode = _Mode.paint;
    _color = _penColor;
  }

  Widget _buildPen(AppPalette palette, BrushSpec brush) {
    final active = !_hand && _mode == _Mode.paint && _paintBrushId == brush.id;
    return Tooltip(
      message: brush.name,
      // Mantener pulsado abre su menú.
      triggerMode: TooltipTriggerMode.manual,
      child: Builder(
        builder: (context) => InkResponse(
          radius: 24,
          onTap: () {
            if (active) {
              _togglePanel(_Panel.brushes);
              _autoImport();
            } else {
              setState(() => _useBrush(brush.id));
            }
          },
          onLongPress: () => _penMenu(context, brush),
          child: Container(
            width: 42,
            height: 34,
            margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: active ? palette.accent : Colors.white24,
                width: active ? 3 : 1,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: BrushPreviewPainter(
                    brush: brush,
                    color: _penColor,
                    paper: AnnotationPaper.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _penMenu(BuildContext context, BrushSpec brush) async {
    final pens = _penCase;
    if (pens.length < 2) return;
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final remove = await showMenu<bool>(
      context: context,
      color: this.context.palette.surfaceElevated,
      position: RelativeRect.fromRect(
        box.localToGlobal(Offset(0, box.size.height), ancestor: overlay) &
            box.size,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(value: true, child: Text('Quitar «${brush.name}»')),
      ],
    );
    if (remove != true || !mounted) return;
    final rest = [
      for (final pen in pens)
        if (pen.id != brush.id) pen.id,
    ];
    unawaited(CustomBrushStore.instance.setNotebookPens(rest));
    setState(() {
      if (_penId == brush.id) {
        _penId = rest.first;
        if (_mode == _Mode.paint && !_highlighting) _useBrush(_penId);
      }
    });
  }

  Widget _buildTwoFingersTile() => SwitchListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: const Text('Mover solo con dos dedos'),
    subtitle: const Text('Un dedo suelto, o la mano, no mueve la hoja.'),
    value: _twoFingers,
    onChanged: (v) {
      unawaited(CustomBrushStore.instance.setTwoFingers(v));
      setState(() {});
    },
  );

  // ─── Doble toque del Apple Pencil ──────────────────────────────────────────

  void _noteEraser(_Mode eraser) {
    if (_mode != _Mode.erase && _mode != _Mode.eraseStroke) {
      _beforeEraser = _mode;
    }
    _eraser = eraser;
  }

  void _onPencilTap(PencilTapAction action) {
    if (!mounted || _watching || _overview) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (action == PencilTapAction.palette) return _togglePanel(_Panel.color);
    final erasing = _mode == _Mode.erase || _mode == _Mode.eraseStroke;
    _setTool(erasing ? _beforeEraser : _eraser);
  }
}
