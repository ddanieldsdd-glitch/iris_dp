// Parte de la pantalla del folio: usa su estado.
// ignore_for_file: invalid_use_of_protected_member
part of 'sketch_sheet_screen.dart';

/// Un texto que se está escribiendo sobre la hoja.
class _Typing {
  final AnnotationCanvasController controller;

  /// Tal y como estaba al empezar.
  final AnnotationBox box;
  final bool fresh;

  /// La herramienta con la que se empezó.
  final _Mode from;
  final TextEditingController text;
  final FocusNode focus = FocusNode();

  /// Cómo se veía el cuaderno antes de acercarse a escribir.
  ({double zoom, Offset pan})? view;

  _Typing(this.controller, this.box, {required this.fresh, required this.from})
    : text = TextEditingController(text: box.text);

  /// La caja con lo escrito hasta ahora.
  AnnotationBox current(Size size) =>
      AnnotationBoxes.withText(box, size, text.text);

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// Escribir directamente en el papel: el texto se edita en su sitio, con su
/// letra, su color y su ancho.
extension _SheetText on _SketchSheetScreenState {
  void _startTyping(AnnotationBox box, {bool fresh = false}) {
    _finishTyping();
    final from = _hand ? _Mode.select : _mode;
    _selectPlaced();
    if (!fresh) _controller.selectBox(box.id);
    setState(() {
      _typing = _Typing(_controller, box, fresh: fresh, from: from);
      _approachTyping();
    });
    // Al venir de un menú, el foco vuelve al folio: se pide a mano.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final typing = _typing;
      if (mounted && typing != null) typing.focus.requestFocus();
    });
  }

  /// En el iPhone la letra de la hoja no se lee: se acerca mientras se
  /// escribe y se vuelve al acabar.
  void _approachTyping() {
    final typing = _typing;
    if (typing == null || !_notebook) return;
    final width = typing.controller.lastSize.width;
    final letter = typing.box.fontSize * width * _zoom;
    if (letter > 0 && letter < 13) {
      typing.view = (zoom: _zoom, pan: _pan);
      final zoom = math.min(3.0, _zoom * 14 / letter);
      final middle = Offset(_view.width / 2, _view.height / 2);
      _pan = middle - (middle - _pan) / _zoom * zoom;
      _zoom = zoom;
    }
    _keepTypingVisible();
  }

  /// Deja en la hoja lo escrito. Un texto vacío no se queda.
  void _finishTyping() {
    final typing = _typing;
    if (typing == null) return;
    _typing = null;
    if (typing.view case final view?) {
      _zoom = view.zoom;
      _pan = _clampPan(view.pan);
    }
    final controller = typing.controller;
    final text = typing.text.text.trimRight();
    final size = controller.lastSize;
    final box = size.isEmpty
        ? typing.box.copyWith(text: text)
        : AnnotationBoxes.withText(typing.box, size, text);
    final empty = text.trim().isEmpty;
    if (typing.fresh) {
      if (!empty) {
        controller.addBox(box);
      } else {
        _mode = typing.from;
        _resume = null;
      }
    } else if (empty) {
      controller
        ..selectBox(typing.box.id)
        ..deleteSelection();
    } else if (text != typing.box.text) {
      controller
        ..updateBox(box)
        ..selectBox(box.id);
    }
    if (controller != _controller) controller.clearSelection();
    if (mounted) setState(() {});
    // El campo aún está en pantalla hasta el siguiente cuadro.
    WidgetsBinding.instance.addPostFrameCallback((_) => typing.dispose());
  }

  void _placeText(Offset at) {
    final size = _controller.lastSize;
    if (size.isEmpty) return;
    final hit = _controller.hitTestBox(
      Offset(at.dx * size.width, at.dy * size.height),
      size,
    );
    final under = _controller.document.boxes
        .where((b) => b.id == hit && b.isText)
        .firstOrNull;
    // Tocando un texto que ya está, se sigue escribiendo en él.
    if (under != null) return _startTyping(under);
    _startTyping(_textBox('', at), fresh: true);
  }

  /// Una caja de texto con su esquina de arriba a la izquierda en [at].
  AnnotationBox _textBox(String text, Offset at) {
    const width = 0.5;
    return AnnotationBox(
      id: _newBoxId(),
      text: text,
      x: math.min(at.dx, 0.98 - width) + width / 2,
      y: at.dy,
      width: width,
      colorArgb: _highlighting ? 0xFF1A1A1A : _color.toARGB32(),
    );
  }

  void _addText(String text, Offset at) {
    _controller.addBox(_textBox(text, at));
    _selectPlaced();
  }

  /// El campo de texto, encima de la hoja de [controller].
  List<Widget> _buildTyping(AnnotationCanvasController controller) {
    final typing = _typing;
    if (typing == null || typing.controller != controller) return const [];
    return [
      LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final box = typing.current(size);
          final center = AnnotationBoxes.center(box, size);
          final area = AnnotationBoxes.boxSize(box, size);
          final pad = AnnotationBoxes.textPad(box, size);
          final style = AnnotationBoxes.textStyle(box, size);
          const cursor = 2.0;
          return Stack(
            children: [
              Positioned.fromRect(
                rect: Rect.fromCenter(
                  center: center,
                  width: area.width,
                  height: area.height,
                ),
                child: Transform.rotate(
                  angle: box.rotation,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: box.fillArgb == null ? null : Color(box.fillArgb!),
                      borderRadius: BorderRadius.circular(pad * 0.5),
                    ),
                    position: DecorationPosition.background,
                    child: DecoratedBox(
                      position: DecorationPosition.foreground,
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0x662997FF)),
                      ),
                      child: Padding(
                        // El cursor reserva su hueco a la derecha: sin
                        // descontarlo, los renglones partirían en otro sitio.
                        padding: EdgeInsets.fromLTRB(
                          pad,
                          pad,
                          math.max(0, pad - cursor - 1),
                          0,
                        ),
                        child: MediaQuery.withNoTextScaling(
                          child: TextField(
                            key: const ValueKey('texto-en-hoja'),
                            controller: typing.text,
                            focusNode: typing.focus,
                            autofocus: true,
                            maxLines: null,
                            style: style,
                            strutStyle: StrutStyle.disabled,
                            cursorWidth: cursor,
                            cursorColor: const Color(0xFF2997FF),
                            textCapitalization: TextCapitalization.sentences,
                            // Sin los bordes ni el fondo de los campos de la app.
                            decoration: InputDecoration(
                              isCollapsed: true,
                              filled: false,
                              contentPadding: EdgeInsets.zero,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              hintText: 'Escribe aquí',
                              hintStyle: style.copyWith(
                                color: const Color(0x66808080),
                              ),
                            ),
                            onChanged: (_) => setState(_keepTypingVisible),
                            onTapOutside: (_) => _finishTyping(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ];
  }

  /// Que el teclado no tape lo que se escribe.
  void _keepTypingVisible() {
    final typing = _typing;
    if (typing == null || !_notebook) return;
    final slot = _slots.where((s) => s.page.uid == _activeUid).firstOrNull;
    if (slot == null) return;
    final box = typing.current(slot.rect.size);
    final rect = AnnotationBoxes.bounds(
      box,
      slot.rect.size,
    ).shift(slot.rect.topLeft);
    const margin = 24.0;
    final top = rect.top * _zoom + _pan.dy;
    final bottom = rect.bottom * _zoom + _pan.dy;
    var shift = math.min(0.0, _view.height - margin - bottom);
    // Un texto más alto que el hueco: se ve lo último que se escribe.
    if (top + shift < margin && bottom - top < _view.height - 2 * margin) {
      shift = margin - top;
    }
    var side = math.min(
      0.0,
      _view.width - margin - rect.right * _zoom - _pan.dx,
    );
    final left = rect.left * _zoom + _pan.dx;
    if (left + side < margin) side = margin - left;
    if (_zoom == 1) side = 0;
    if (shift != 0 || side != 0) {
      _pan = _clampPan(_pan.translate(side, shift));
    }
  }
}
