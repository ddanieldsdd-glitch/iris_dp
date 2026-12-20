// Parte de la pantalla del folio: usa su estado.
// ignore_for_file: invalid_use_of_protected_member
part of 'sketch_sheet_screen.dart';

/// Una hoja abierta: su dibujo vivo y lo que queda por guardar.
class _OpenPage {
  final String uid;
  final AnnotationCanvasController controller;
  final GlobalKey sheetKey = GlobalKey();
  String revision;

  /// Lo último guardado entero y lo último guardado a medias (los trazos).
  AnnotationDocument saved;
  AnnotationDocument autosaved;
  Timer? autosaveTimer;
  Timer? saveTimer;
  Future<bool>? saving;

  _OpenPage(this.uid, this.revision, AnnotationDocument document)
    : controller = AnnotationCanvasController(document: document)
        ..bakeOldStrokes = true
        // Una hoja escrita tiene cientos de trazos cortos: se dejan sueltos
        // para poder borrarlos enteros.
        ..bakeLimit = 320
        ..bakeKeep = 240
        ..bakePoints = 14000,
      saved = document,
      autosaved = document;

  bool get dirty => !identical(controller.document, saved);

  void dispose() {
    autosaveTimer?.cancel();
    saveTimer?.cancel();
    controller.dispose();
  }
}

/// Dónde cae una hoja en el cuaderno, sin zoom.
class _PageSlot {
  final int index;
  final NotebookSheetPage page;
  final Rect rect;

  /// Título del apartado que empieza en esta hoja.
  final String? heading;

  const _PageSlot(this.index, this.page, this.rect, this.heading);
}

const double _pageGap = 44;
const double _headingHeight = 48;
const double _bookFooter = 120;
const double _pullToAdd = 64;

/// El cuaderno como documento continuo (docs/PLAN_BLOC.md, CC.1): las hojas
/// van seguidas y cada una tiene su lienzo. Las herramientas son las del
/// folio y actúan sobre la hoja activa: la última que se ha tocado.
extension _NotebookPagesView on _SketchSheetScreenState {
  NotebookPages get _book => widget.notebook!;

  _OpenPage? get _activePage => _open[_activeUid];

  int get _activeIndex => _book.pages.indexWhere((p) => p.uid == _activeUid);

  // ─── Abrir y cerrar hojas ──────────────────────────────────────────────────

  void _startBook() {
    final book = _book;
    book.addListener(_onBookChanged);
    book.flush = _flushBook;
    final wanted = widget.initialPage;
    final pages = book.pages;
    if (pages.isEmpty) return;
    final first = pages.any((p) => p.uid == wanted) ? wanted! : pages.first.uid;
    _openPage(first);
    _activeUid = first;
    _controller = _open[first]?.controller ?? _blank;
    _reveal = first;
  }

  void _stopBook() {
    _book.removeListener(_onBookChanged);
    if (_book.flush == _flushBook) _book.flush = null;
    for (final page in _open.values) {
      page.dispose();
    }
    _open.clear();
    _blank.dispose();
  }

  /// Nulo si su dibujo aún no ha llegado a este equipo.
  _OpenPage? _openPage(String uid) {
    final known = _open[uid];
    if (known != null) return known;
    final info = _book.pages.where((p) => p.uid == uid).firstOrNull;
    final document = info == null ? null : _book.read(uid);
    if (info == null || document == null) return null;
    final page = _OpenPage(uid, info.revision, document);
    page.controller.onUndoStep = () {
      _undoOrder.add(uid);
      if (_undoOrder.length > 200) _undoOrder.removeAt(0);
      _redoOrder.clear();
    };
    page.controller.addListener(() => _onPageEdited(page));
    _open[uid] = page;
    return page;
  }

  void _onPageEdited(_OpenPage page) {
    if (!page.dirty || page.saving != null) return;
    if (!identical(page.controller.document, page.autosaved)) {
      page.autosaveTimer ??= Timer(const Duration(seconds: 5), () {
        page.autosaveTimer = null;
        unawaited(_autosavePage(page));
      });
    }
    _saveSoon(page, const Duration(seconds: 20));
  }

  Future<void> _autosavePage(_OpenPage page) async {
    page.autosaveTimer?.cancel();
    page.autosaveTimer = null;
    final document = page.controller.document;
    if (page.saving != null || identical(document, page.autosaved)) return;
    page.autosaved = document;
    try {
      await _book.autosave(page.uid, document);
    } catch (_) {
      // Se vuelve a intentar con el siguiente cambio, y al guardar entera.
      page.autosaved = page.saved;
    }
  }

  /// Guarda la hoja entera cuando lleve [wait] sin tocarse. Pintar su imagen
  /// cuesta un momento: nunca con el lápiz apoyado.
  void _saveSoon(_OpenPage page, Duration wait) {
    page.saveTimer?.cancel();
    page.saveTimer = Timer(wait, () {
      if (!mounted) return;
      if (_pointers.isNotEmpty || _glide.isAnimating) {
        _saveSoon(page, const Duration(seconds: 1));
        return;
      }
      unawaited(_savePage(page));
    });
  }

  Future<bool> _savePage(_OpenPage page) {
    final running = page.saving;
    // Lo dibujado mientras se guardaba también hay que guardarlo.
    if (running != null) return running.then((_) => _savePage(page));
    page.saveTimer?.cancel();
    page.autosaveTimer?.cancel();
    page.autosaveTimer = null;
    if (!page.dirty) return Future.value(true);
    final saving = _writePage(page);
    page.saving = saving;
    return saving.whenComplete(() {
      page.saving = null;
      // Lo dibujado mientras se guardaba.
      if (mounted && page.dirty) _onPageEdited(page);
    });
  }

  Future<bool> _writePage(_OpenPage page) async {
    final document = page.controller.document;
    try {
      page.revision = await _book.save(page.uid, document);
      page.saved = document;
      page.autosaved = document;
      if (mounted) setState(() {});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _flushBook() async {
    _finishTyping();
    var ok = true;
    for (final page in _open.values.toList()) {
      // Una hoja eliminada no se vuelve a escribir.
      if (!_book.pages.any((p) => p.uid == page.uid)) continue;
      if (page.saving != null || page.dirty) {
        ok = await _savePage(page) && ok;
      }
    }
    return ok;
  }

  Future<void> _closeBook() async {
    if (_saving) return;
    setState(() => _saving = true);
    final ok = await _flushBook();
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('No se pudo guardar una hoja'),
          content: const Text(
            'Comprueba que queda espacio en el equipo. Si sales ahora puedes '
            'perder lo último que has dibujado.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Salir igualmente'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Seguir aquí'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  /// Han cambiado las hojas: añadidas, movidas o llegadas de otro equipo.
  void _onBookChanged() {
    if (!mounted) return;
    final pages = {for (final p in _book.pages) p.uid: p};
    for (final page in _open.values.toList()) {
      final info = pages[page.uid];
      if (info == null ||
          info.revision == page.revision ||
          page.saving != null) {
        continue;
      }
      // Con algo a medio dibujar manda lo de aquí.
      if (page.dirty) continue;
      final document = _book.read(page.uid);
      if (document == null) continue;
      page.revision = info.revision;
      if (document.encode() == page.saved.encode()) continue;
      page.saved = document;
      page.autosaved = document;
      page.controller.replaceDocument(document);
    }
    if (pages.isNotEmpty && !pages.containsKey(_activeUid)) {
      final slot = _slots.where((s) => s.page.uid == _activeUid).firstOrNull;
      final at = (slot?.index ?? 0).clamp(0, pages.length - 1);
      _activate(_book.pages[at].uid);
    }
    setState(() {});
  }

  void _activate(String uid) {
    if (_activeUid == uid && _open.containsKey(uid)) return;
    final old = _activePage;
    final page = _openPage(uid);
    if (_activeUid != uid) {
      old?.controller.clearSelection();
      if (old != null && old.dirty) {
        _saveSoon(old, const Duration(seconds: 2));
      }
    }
    setState(() {
      _activeUid = uid;
      _controller = page?.controller ?? _blank;
    });
  }

  // ─── Deshacer en el orden en que se hizo ───────────────────────────────────

  void _undoBook() {
    while (_undoOrder.isNotEmpty) {
      final uid = _undoOrder.removeLast();
      final page = _open[uid];
      if (page == null || !page.controller.canUndo) continue;
      _redoOrder.add(uid);
      _activate(uid);
      page.controller.undo();
      _showPage(uid);
      return;
    }
  }

  void _redoBook() {
    while (_redoOrder.isNotEmpty) {
      final uid = _redoOrder.removeLast();
      final page = _open[uid];
      if (page == null || !page.controller.canRedo) continue;
      _undoOrder.add(uid);
      _activate(uid);
      page.controller.redo();
      _showPage(uid);
      return;
    }
  }

  bool get _bookCanUndo =>
      _undoOrder.any((uid) => _open[uid]?.controller.canUndo ?? false);

  bool get _bookCanRedo =>
      _redoOrder.any((uid) => _open[uid]?.controller.canRedo ?? false);

  // ─── Dónde está cada hoja ──────────────────────────────────────────────────

  /// Coloca las hojas para una ventana de [view]. Si algo cambia de sitio
  /// (giro, hoja nueva), lo que se miraba se queda donde estaba.
  void _layoutBook(Size view) {
    final pages = _book.pages;
    final same =
        view == _view &&
        pages.length == _slots.length &&
        [
          for (var i = 0; i < pages.length; i++)
            pages[i].uid == _slots[i].page.uid &&
                pages[i].section == _slots[i].page.section &&
                pages[i].aspectRatio == _slots[i].page.aspectRatio,
        ].every((ok) => ok);
    if (same && _reveal == null) {
      // Los títulos sí pueden haber cambiado.
      _slots = [
        for (final (i, s) in _slots.indexed)
          _PageSlot(i, pages[i], s.rect, s.heading),
      ];
      return;
    }

    // Ancla: la hoja que hay en el centro y en qué punto.
    final center = _slotAt(_view.height / 2);
    final anchor = center == null
        ? null
        : (
            uid: center.page.uid,
            t:
                (((_view.height / 2 - _pan.dy) / _zoom) - center.rect.top) /
                center.rect.height,
          );

    _view = view;
    final side = view.width >= 700 ? 70.0 : 10.0;
    final width = math.min(view.width - side * 2, 960.0);
    final left = (view.width - width) / 2;
    final slots = <_PageSlot>[];
    var y = 16.0;
    String? section;
    for (final (i, page) in pages.indexed) {
      final heading = page.section != null && page.section != section
          ? page.section
          : null;
      section = page.section;
      if (heading != null) y += _headingHeight;
      final height = width / page.aspectRatio;
      slots.add(
        _PageSlot(i, page, Rect.fromLTWH(left, y, width, height), heading),
      );
      y += height + _pageGap;
    }
    _slots = slots;
    _bookHeight = y - _pageGap + _bookFooter;

    final reveal = slots.where((s) => s.page.uid == _reveal).firstOrNull;
    final kept = slots.where((s) => s.page.uid == anchor?.uid).firstOrNull;
    if (reveal != null) {
      _pan = Offset(_pan.dx, _topFor(reveal));
      _reveal = null;
    } else if (kept != null) {
      final at = kept.rect.top + anchor!.t * kept.rect.height;
      _pan = Offset(_pan.dx, view.height / 2 - at * _zoom);
    }
    _pan = _clampPan(_pan);
    _keepTypingVisible();
  }

  double _topFor(_PageSlot slot) =>
      -(slot.rect.top - (slot.heading == null ? 0 : _headingHeight) - 12) *
      _zoom;

  _PageSlot? _slotAt(double y) {
    _PageSlot? best;
    var distance = double.infinity;
    final at = (y - _pan.dy) / _zoom;
    for (final slot in _slots) {
      final d = at < slot.rect.top
          ? slot.rect.top - at
          : math.max(0.0, at - slot.rect.bottom);
      if (d < distance) {
        distance = d;
        best = slot;
      }
    }
    return best;
  }

  /// Lo que se ve (y [margin] ventanas más por cada lado), sin zoom.
  Rect _visibleRect([double margin = 0]) {
    final h = _view.height;
    return Rect.fromLTRB(
      double.negativeInfinity,
      (-h * margin - _pan.dy) / _zoom,
      double.infinity,
      (h * (1 + margin) - _pan.dy) / _zoom,
    );
  }

  double get _minPanY => math.min(0, _view.height - _bookHeight * _zoom);

  Offset _clampPan(Offset pan) {
    final spare = _view.width - _view.width * _zoom;
    return Offset(
      spare >= 0 ? spare / 2 : pan.dx.clamp(spare, 0.0),
      pan.dy.clamp(_minPanY, 0.0),
    );
  }

  // ─── Moverse ───────────────────────────────────────────────────────────────

  bool get _handMoves =>
      _hand || (_lastKind == PointerDeviceKind.touch && !_fingerDraws);

  void _onBookScaleStart(ScaleStartDetails details) {
    _startGesture();
    _glide.stop();
    _baseZoom = _zoom;
    _basePan = _pan;
    _startFocal = details.localFocalPoint;
    // Solo tira quien ya estaba al final: llegar bajando no añade hojas.
    _canPull = _pan.dy <= _minPanY + 4;
  }

  void _onBookScaleUpdate(ScaleUpdateDetails details) {
    if (_ignoresGesture) return;
    if (details.pointerCount < 2 && (!_handMoves || (_twoFingers && !_hand))) {
      return;
    }
    final zoom = (_baseZoom * details.scale).clamp(0.5, 6.0);
    // Lo que había bajo los dedos sigue bajo los dedos.
    final wanted =
        details.localFocalPoint - (_startFocal - _basePan) / _baseZoom * zoom;
    setState(() {
      _zoom = zoom;
      final pan = _clampPan(wanted);
      // Pasado el final, cede un poco: tirar añade una hoja.
      final pulling = _canPull && (details.scale - 1).abs() < 0.1;
      final over = pulling ? pan.dy - wanted.dy : 0.0;
      _pull = math.min(140, math.max(0, over) * 0.45);
      _pan = pan.translate(0, -_pull);
    });
    _pagesSoon();
  }

  void _onBookScaleEnd(ScaleEndDetails details) {
    _onScaleEnd(details);
    if (_ignoresGesture) {
      if (_pull > 0) setState(() => _pull = 0);
      _settle();
      return;
    }
    if (_pull > 0) {
      final add = _pull >= _pullToAdd;
      setState(() => _pull = 0);
      _panTo(_minPanY);
      if (add) unawaited(_addPage());
      return;
    }
    final speed = details.velocity.pixelsPerSecond.dy;
    if (details.pointerCount > 0 || speed.abs() < 60) {
      _settle();
      return;
    }
    _glide.value = _pan.dy;
    _glide
        .animateWith(
          ClampingScrollSimulation(position: _pan.dy, velocity: speed),
        )
        .whenCompleteOrCancel(_settle);
  }

  void _onGlide() {
    final y = _glide.value.clamp(_minPanY, 0.0);
    if (y != _glide.value) _glide.stop();
    setState(() => _pan = Offset(_pan.dx, y));
    _pagesSoon();
  }

  void _onBookSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _glide.stop();
      final keys = HardwareKeyboard.instance;
      setState(() {
        if (keys.isMetaPressed || keys.isControlPressed) {
          final zoom = (_zoom * math.exp(-event.scrollDelta.dy / 400)).clamp(
            0.5,
            6.0,
          );
          final at = event.localPosition;
          final pan = at - (at - _pan) / _zoom * zoom;
          _zoom = zoom;
          _pan = _clampPan(pan);
        } else {
          _pan = _clampPan(_pan - event.scrollDelta);
        }
      });
      _settleSoon();
    });
  }

  void _settleSoon() {
    _pagesSoon();
    _settleTimer?.cancel();
    _settleTimer = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      _onScaleEnd(ScaleEndDetails());
      _settle();
    });
  }

  /// Al parar: si la hoja activa ya no se ve, pasa a serlo la del centro.
  void _settle() {
    if (!mounted) return;
    final view = _visibleRect();
    final active = _slots.where((s) => s.page.uid == _activeUid).firstOrNull;
    if (active == null || !active.rect.overlaps(view)) {
      final slot = _slotAt(_view.height / 2);
      if (slot != null) _activate(slot.page.uid);
    }
    _pagesSoon();
  }

  void _panTo(double y) {
    _glide.stop();
    _glide.value = _pan.dy;
    _glide
        .animateTo(
          y.clamp(_minPanY, 0.0),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        )
        .whenCompleteOrCancel(_settle);
  }

  /// Va a una hoja y la deja activa.
  void _goToPage(String uid) {
    final slot = _slots.where((s) => s.page.uid == uid).firstOrNull;
    _activate(uid);
    if (slot == null) {
      // Recién añadida: se enseña en cuanto se coloque.
      setState(() => _reveal = uid);
    } else {
      _panTo(_topFor(slot));
    }
  }

  /// Solo si no se ve.
  void _showPage(String uid) {
    final slot = _slots.where((s) => s.page.uid == uid).firstOrNull;
    if (slot != null && !slot.rect.overlaps(_visibleRect())) {
      _panTo(_topFor(slot));
    }
  }

  void _turnPage(int by) {
    final at = _slotAt(_view.height / 2)?.index ?? 0;
    final next = at + by;
    if (next < 0 || next >= _slots.length) return;
    _goToPage(_slots[next].page.uid);
  }

  void _resetBookView() {
    final center = _slotAt(_view.height / 2);
    setState(() {
      _zoom = 1;
      _rasterZoom = 1;
      _pan = center == null
          ? Offset.zero
          : _clampPan(Offset(0, _topFor(center)));
    });
    _pagesSoon();
  }

  void _pagesSoon() {
    if (_pagesPending) return;
    _pagesPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pagesPending = false;
      if (mounted) _updateOpenPages();
    });
  }

  /// Abre las hojas que se ven, de una en una, y suelta las lejanas.
  void _updateOpenPages() {
    // Al pasar deprisa basta con su imagen guardada.
    if (_glide.isAnimating && _glide.velocity.abs() > 1500) return;
    final near = _visibleRect(0.4);
    final far = _visibleRect(2);
    for (final slot in _slots) {
      final uid = slot.page.uid;
      if (!slot.rect.overlaps(near) ||
          _open.containsKey(uid) ||
          _missing[uid] == slot.page.revision) {
        continue;
      }
      if (_openPage(uid) == null) {
        _missing[uid] = slot.page.revision;
      } else if (uid == _activeUid) {
        _controller = _open[uid]!.controller;
      }
      setState(() {});
      _pagesSoon();
      return;
    }
    final keep = {
      _activeUid,
      for (final slot in _slots)
        if (slot.rect.overlaps(far)) slot.page.uid,
    };
    final alive = {for (final slot in _slots) slot.page.uid};
    for (final page in _open.values.toList()) {
      if (keep.contains(page.uid) || page.saving != null) continue;
      if (page.dirty && alive.contains(page.uid)) {
        _saveSoon(page, const Duration(seconds: 1));
        continue;
      }
      if (alive.contains(page.uid) &&
          (page.controller.canUndo || page.controller.canRedo)) {
        // Se puede deshacer lo de esa hoja: se queda, sin sus imágenes.
        page.controller.compositor.dispose();
        continue;
      }
      _open.remove(page.uid);
      page.dispose();
    }
  }

  // ─── Hojas nuevas ──────────────────────────────────────────────────────────

  /// Añade una hoja detrás de [after] (o al final) y va a ella.
  Future<void> _addPage({String? after}) => _changePages(() async {
    final from = after ?? _book.pages.last.uid;
    // El papel de la nueva sale de lo guardado de esta.
    final page = _open[from];
    if (page != null && page.dirty) await _autosavePage(page);
    return _book.addAfter(from);
  }, 'No se pudo añadir la hoja.');

  Future<void> _duplicatePage(String uid) => _changePages(() async {
    final page = _open[uid];
    if (page != null && !await _savePage(page)) throw StateError('guardar');
    return _book.duplicate(uid);
  }, 'No se pudo duplicar la hoja.');

  Future<void> _changePages(
    Future<String> Function() change,
    String problem,
  ) async {
    if (_changing) return;
    _changing = true;
    try {
      final uid = await change();
      if (mounted) _goToPage(uid);
    } catch (_) {
      if (mounted) _say(problem);
    } finally {
      _changing = false;
    }
  }

  Future<void> _deletePage(String uid) async {
    if (_changing) return;
    _changing = true;
    final book = _book;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final page = _open[uid];
      if (page != null && page.dirty) await _savePage(page);
      final last = book.pages.length == 1;
      await book.delete(uid);
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Hoja eliminada.'),
            action: SnackBarAction(
              label: 'Deshacer',
              onPressed: () => unawaited(book.restore(uid)),
            ),
          ),
        );
      if (last) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _say('No se pudo eliminar la hoja.');
    } finally {
      _changing = false;
    }
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _exportBook() async {
    setState(() => _panel = null);
    // Lo último dibujado también sale.
    if (!await _flushBook()) {
      if (mounted) _say('No se pudo guardar una hoja.');
      return;
    }
    if (mounted) await _book.export(context);
  }

  Future<void> _organizeBook() async {
    setState(() => _strip = false);
    if (!await _flushBook() || !mounted) return;
    final uid = await _book.organize(context);
    if (uid != null && mounted) _goToPage(uid);
  }

  Future<void> _openOverview() async {
    setState(() {
      _panel = null;
      _strip = false;
      _overview = true;
    });
    // Que las miniaturas enseñen lo último.
    await _flushBook();
  }

  Widget _buildOverview() => NotebookOverview(
    pages: _book,
    current: _activeUid,
    onClose: () => setState(() => _overview = false),
    onOpen: (uid) {
      _glide.stop();
      _activate(uid);
      setState(() {
        _overview = false;
        _reveal = uid;
      });
    },
    onAdd: (after) => _addPage(after: after),
    onDuplicate: _duplicatePage,
    onDelete: _deletePage,
    onExport: _exportBook,
    onSections: () {
      setState(() => _overview = false);
      unawaited(_organizeBook());
    },
  );

  // ─── Construcción ──────────────────────────────────────────────────────────

  Widget _buildBook() => LayoutBuilder(
    builder: (context, box) {
      _layoutBook(box.biggest);
      _pagesSoon();
      final near = _visibleRect(0.4);
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onAnyPointerDown,
        onPointerMove: _onAnyPointerMove,
        onPointerUp: _onAnyPointerUp,
        onPointerCancel: _onAnyPointerUp,
        onPointerSignal: _onBookSignal,
        child: _SheetGestures(
          behavior: HitTestBehavior.opaque,
          allow: _movesSheet,
          onStart: _onBookScaleStart,
          onUpdate: _onBookScaleUpdate,
          onEnd: _onBookScaleEnd,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minHeight: _bookHeight,
              maxHeight: _bookHeight,
              child: Transform(
                transform: Matrix4.identity()
                  ..translateByDouble(_pan.dx, _pan.dy, 0, 1)
                  ..scaleByDouble(_zoom, _zoom, 1, 1),
                child: Stack(
                  children: [
                    for (final slot in _slots)
                      if (slot.rect
                          .expandToInclude(
                            slot.rect.translate(0, -_headingHeight),
                          )
                          .inflate(_pageGap)
                          .overlaps(near))
                        ..._buildSlot(slot),
                    if (_slots.isNotEmpty)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: _bookHeight - _bookFooter + 24,
                        child: Center(
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white70,
                            ),
                            onPressed: _addPage,
                            icon: const Icon(Icons.add),
                            label: const Text('Añadir hoja'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _buildSlot(_PageSlot slot) {
    final uid = slot.page.uid;
    final last = slot.index == _slots.length - 1;
    return [
      if (slot.heading != null)
        Positioned(
          key: ValueKey('apartado-$uid'),
          left: slot.rect.left,
          width: slot.rect.width,
          top: slot.rect.top - _headingHeight,
          height: _headingHeight,
          child: IgnorePointer(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                slot.heading!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      Positioned.fromRect(
        key: ValueKey('hoja-$uid'),
        rect: slot.rect,
        child: _buildPage(slot),
      ),
      if (!last)
        Positioned(
          key: ValueKey('entre-$uid'),
          left: slot.rect.left,
          width: slot.rect.width,
          top: slot.rect.bottom,
          height: _pageGap,
          child: Center(
            child: IconButton(
              tooltip: 'Añadir una hoja aquí',
              visualDensity: VisualDensity.compact,
              color: Colors.white38,
              iconSize: 20,
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => _addPage(after: uid),
            ),
          ),
        ),
    ];
  }

  Widget _buildPage(_PageSlot slot) {
    final uid = slot.page.uid;
    final page = _open[uid];
    final active = uid == _activeUid;
    final paper = page?.controller.document.paper;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: paper == null
            ? const Color(0xFFFCFCFA)
            : BrushCatalog.paperColor(paper),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: page == null
          ? _buildWaitingPage(slot)
          : Listener(
              onPointerDown: (event) {
                // Pasar el dedo para bajar no cambia de hoja.
                final moves = event.kind == PointerDeviceKind.touch
                    ? _hand || !_fingerDraws
                    : _hand;
                if (!moves && !active) _activate(uid);
              },
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      key: page.sheetKey,
                      child: _buildCanvas(page.controller),
                    ),
                    // Su parte aplanada tarda un instante en leerse: mientras
                    // se ve la imagen guardada, no un hueco.
                    ValueListenableBuilder(
                      valueListenable: BakedLayerImages.loaded,
                      builder: (_, _, _) =>
                          !page.dirty &&
                              page.controller.document.layers.any(
                                (l) =>
                                    l.baked != null &&
                                    BakedLayerImages.peek(l.baked!) == null,
                              )
                          ? IgnorePointer(child: _pageImage(uid))
                          : const SizedBox.shrink(),
                    ),
                    if (active) ..._buildPerspective(),
                    ..._buildTyping(page.controller),
                    if (_eyedropper)
                      Positioned.fill(
                        child: MouseRegion(
                          cursor: SystemMouseCursors.precise,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (d) {
                              _activate(uid);
                              _pickColorAt(d.localPosition);
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _pageImage(String uid) {
    final image = _book.thumbnail(uid);
    return image == null
        ? const SizedBox.expand()
        : Image(
            image: image,
            fit: BoxFit.fill,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          );
  }

  Widget _buildWaitingPage(_PageSlot slot) {
    final missing = _missing[slot.page.uid] == slot.page.revision;
    return Stack(
      fit: StackFit.expand,
      children: [
        _pageImage(slot.page.uid),
        if (missing)
          const Center(
            child: _Banner(
              text: 'Esta hoja aún se está bajando: todavía no se puede editar',
            ),
          ),
      ],
    );
  }

  /// Aviso al tirar pasado el final.
  Widget _buildPullHint() => Positioned(
    left: 0,
    right: 0,
    bottom: 18,
    child: IgnorePointer(
      child: Center(
        child: _Banner(
          text: _pull >= _pullToAdd
              ? 'Suelta para añadir una hoja'
              : 'Sigue tirando para añadir una hoja',
        ),
      ),
    ),
  );

  /// La tira de hojas: saltar, ordenar, duplicar y eliminar.
  Widget _buildStrip(AppPalette palette) {
    final pages = _book.pages;
    return Material(
      color: const Color(0xF2202124),
      elevation: 10,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 172,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      pages.length == 1 ? '1 hoja' : '${pages.length} hojas',
                      style: AppTypography.label(
                        palette,
                      ).copyWith(color: Colors.white70),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Exportar en PDF',
                    visualDensity: VisualDensity.compact,
                    color: Colors.white70,
                    icon: const Icon(Icons.ios_share, size: 20),
                    onPressed: _exportBook,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Ver por apartados',
                    color: Colors.white70,
                    icon: const Icon(Icons.bookmarks_outlined, size: 20),
                    onPressed: _organizeBook,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                itemCount: pages.length,
                // El mango de ordenador taparía la miniatura: se coge
                // manteniendo pulsada la hoja en todas partes.
                buildDefaultDragHandles: false,
                onReorderItem: (from, to) {
                  final rest = [...pages];
                  final moved = rest.removeAt(from);
                  if (to == from) return;
                  unawaited(
                    _book.move(
                      moved.uid,
                      before: to < rest.length ? rest[to].uid : null,
                    ),
                  );
                },
                itemBuilder: (_, i) => ReorderableDelayedDragStartListener(
                  key: ValueKey('tira-${pages[i].uid}'),
                  index: i,
                  child: _buildStripPage(palette, pages[i], i),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStripPage(AppPalette palette, NotebookSheetPage page, int i) {
    final active = page.uid == _activeUid;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: () => _goToPage(page.uid),
            child: AspectRatio(
              aspectRatio: page.aspectRatio,
              child: Container(
                foregroundDecoration: BoxDecoration(
                  border: Border.all(
                    color: active ? palette.accent : Colors.white24,
                    width: active ? 3 : 1,
                  ),
                ),
                color: const Color(0xFFFCFCFA),
                child: _pageImage(page.uid),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${i + 1} · ${page.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(
                    palette,
                  ).copyWith(color: Colors.white70),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Opciones de la hoja ${i + 1}',
                color: palette.surfaceElevated,
                icon: const Icon(
                  Icons.more_horiz,
                  size: 18,
                  color: Colors.white70,
                ),
                onSelected: (action) => switch (action) {
                  'add' => _addPage(after: page.uid),
                  'copy' => _duplicatePage(page.uid),
                  _ => _deletePage(page.uid),
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'add', child: Text('Añadir detrás')),
                  PopupMenuItem(value: 'copy', child: Text('Duplicar')),
                  PopupMenuItem(value: 'delete', child: Text('Eliminar')),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
