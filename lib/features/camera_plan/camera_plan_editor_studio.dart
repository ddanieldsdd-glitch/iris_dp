part of 'camera_plan_editor.dart';

/// El estudio (UI.1): las piezas del editor como pestañas del dock, para
/// colocarlas, partir la pantalla y cambiarlas de tamaño como en Unreal.
extension _EditorStudio on _CameraPlanEditorState {
  /// Herramientas: la paleta de la izquierda.
  Widget _paletteView() {
    return PlanPalette(
      tool: _tool,
      onTool: _setTool,
      onAddCamera: _addCamera,
      onAddActor: () => _addActor(_nextActorColor),
      cast: _paletteCast,
      onAddCast: (name, color) => _addActor(color, name: name),
      scriptProposals: _scriptProposals,
      castGroups: [
        for (final g in _roster.settings.groups)
          (g.name, [for (final m in _roster.membersOf(g)) m.color]),
      ],
      onAddCastGroup: _addCastGroup,
      onManageCast: _manageCast,
      onAddLight: _addLight,
      onAddStreetLamp: _addStreetLamp,
      onAddPalio: _addPalio,
      onAddProp: _addProp,
      onAddBox: _addBox,
      onAddMeter: _addMeter,
      projectLights: _gear.lights,
      onAddCatalogLight: _addCatalogLight,
      onQuickAddLight: _quickAddLight,
      catalogLights: _gear.catalogLights,
      onAddArchitecture: _addArchitecture,
      onAddHall: _openHallBuilder,
      onAddPlace: _addPlace,
      wallsToEnvironment: _linkedSet != null && _linkedSite != null
          ? _wallsToEnvironment
          : null,
      onWallsToEnvironment: (v) => _update(() => _wallsToEnvironment = v),
      mode: _mode,
    );
  }

  /// Las barras de encima de la planta: guía, capas y avisos.
  List<Widget> _planBars(AppPalette palette) => [
    if (_guideStep != null) _buildGuideBar(),
    _buildLayerBar(palette),
    if (_calibrating != null)
      _Notice(
        palette: palette,
        icon: Icons.straighten,
        text: _calibrationPoints.isEmpty
            ? 'Terreno a escala: toca un extremo de algo '
                  'cuya medida conozcas (una calle, una '
                  'fachada).'
            : 'Ahora el otro extremo.',
        actionLabel: 'Cancelar',
        onAction: () => _update(() {
          _calibrating = null;
          _calibrationPoints.clear();
        }),
      )
    else if (_zoneEditRect != null)
      _Notice(
        palette: palette,
        icon: Icons.crop_free,
        text:
            'Arrastra las esquinas para cambiar el tamaño '
            'de la zona, o el interior para moverla.',
        actionLabel: 'Listo',
        onAction: _finishZoneEdit,
      )
    else if (_tool.drawsSegment)
      _Notice(
        palette: palette,
        icon: _tool.icon,
        text:
            '${_tool.label}: toca punto a punto para '
            'encadenar tramos, o arrastra para uno solo. '
            'Doble toque o Esc para terminar.',
        actionLabel: 'Terminar',
        onAction: () => _setTool(PlanTool.select),
      )
    else if (_tool == PlanTool.measure)
      _Notice(
        palette: palette,
        icon: Icons.straighten,
        text: 'Medir: arrastra entre dos puntos.',
        actionLabel: 'Terminar',
        onAction: () => _setTool(PlanTool.select),
      )
    else if (_zoneMode)
      _Notice(
        palette: palette,
        icon: Icons.crop_free,
        text:
            'Arrastra sobre el plano para marcar la zona de '
            '«${(_zoneTarget ?? _linkedSet)?.locationName ?? ''}».',
        actionLabel: 'Cancelar',
        onAction: () => _update(() {
          _zoneMode = false;
          _zoneDraft = null;
          _zoneTarget = null;
        }),
      )
    else if (_misplaced.isNotEmpty)
      _Notice(
        palette: palette,
        icon: Icons.layers_outlined,
        text:
            'Hay cámaras o actores guardados en el entorno. '
            'Pásalos a su capa para vincularlos a planos.',
        actionLabel: 'Ordenar capas',
        onAction: _tidyLayers,
      )
    else if (!_annotationController.document.isEmpty)
      _Notice(
        palette: palette,
        icon: Icons.draw_outlined,
        text:
            'Esta planta tiene un dibujo a mano encima. Los '
            'bocetos a mano van ahora en su propio lienzo.',
        actionLabel: 'Pasar a boceto…',
        onAction: _resolveOldDrawing,
      )
    else if (_lightSetup case final sketch?
        when LightSetupKind.isSketch(sketch))
      _Notice(
        palette: palette,
        icon: Icons.verified_outlined,
        text: 'Esto es un boceto: no lleva planos.',
        actionLabel: 'Hacer planta oficial…',
        onAction: _promoteSketch,
      ),
  ];

  /// La planta en 2D.
  Widget _planCanvas(AppPalette palette) {
    return _stripDropTarget(
      LayoutBuilder(
        builder: (context, constraints) {
          _canvasSize = constraints.biggest;
          final fit = _pendingFit;
          if (fit != null) {
            _pendingFit = null;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _fitTo(fit);
            });
          }
          return ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  ignoring: false,
                  child: CallbackShortcuts(
                    bindings: _shortcuts,
                    child: Focus(
                      focusNode: _canvasFocus,
                      autofocus: true,
                      child: MouseRegion(
                        // Al entrar con el ratón, el
                        // lienzo coge el foco (salvo
                        // que se esté escribiendo):
                        // así los atajos responden.
                        onEnter: (_) {
                          final focused = FocusManager
                              .instance
                              .primaryFocus
                              ?.context
                              ?.widget;
                          if (focused is! EditableText) {
                            _canvasFocus.requestFocus();
                          }
                        },
                        cursor: _tool == PlanTool.select
                            ? MouseCursor.defer
                            : SystemMouseCursors.precise,
                        onHover: (e) {
                          if (_tool.drawsSegment && _segmentStart != null) {
                            _update(
                              () => _segmentHover = _snapSegmentPoint(
                                _toCanvasCoords(e.localPosition),
                              ),
                            );
                          }
                        },
                        child: Listener(
                          onPointerHover: (e) =>
                              _cursor = _toCanvasCoords(e.localPosition),
                          onPointerDown: (e) {
                            _cursor = _toCanvasCoords(e.localPosition);
                            _downLocal = e.localPosition;
                            _downGlobal = e.position;
                            if (e.buttons == kMiddleMouseButton) {
                              _middlePan = true;
                            } else if (e.buttons == kSecondaryMouseButton) {
                              _canvasFocus.requestFocus();
                              _rightDown = e.position;
                              _rightDownCanvas = _cursor;
                              _rightPanned = false;
                            }
                          },
                          onPointerMove: (e) {
                            if (_middlePan) {
                              _canvasOffset += e.delta;
                            } else if (_rightDown != null &&
                                e.buttons == kSecondaryMouseButton) {
                              // Más de 4 px: es un
                              // arrastre, no un clic.
                              if (!_rightPanned &&
                                  (e.position - _rightDown!).distance > 4) {
                                _rightPanned = true;
                              }
                              if (_rightPanned) {
                                _canvasOffset += e.delta;
                              }
                            }
                          },
                          onPointerUp: (e) {
                            _middlePan = false;
                            final down = _rightDown;
                            final at = _rightDownCanvas;
                            _rightDown = null;
                            if (down != null && at != null && !_rightPanned) {
                              _showContextMenu(down, at);
                            }
                            _rightPanned = false;
                          },
                          onPointerCancel: (_) {
                            _middlePan = false;
                            _rightDown = null;
                            _rightPanned = false;
                          },
                          // La rueda del ratón: zoom
                          // hacia el cursor.
                          onPointerSignal: (e) {
                            if (e is PointerScrollEvent) {
                              GestureBinding.instance.pointerSignalResolver
                                  .register(
                                    e,
                                    (_) => _zoomAt(
                                      e.localPosition,
                                      math.exp(-e.scrollDelta.dy / 400),
                                    ),
                                  );
                            }
                          },
                          // El trackpad: dos dedos
                          // mueven la vista y el
                          // pellizco hace zoom.
                          onPointerPanZoomStart: (_) => _pinchScale = 1,
                          onPointerPanZoomUpdate: (e) {
                            if (HardwareKeyboard.instance.isMetaPressed ||
                                HardwareKeyboard.instance.isControlPressed) {
                              _zoomAt(
                                e.localPosition,
                                math.exp(-e.localPanDelta.dy / 300),
                              );
                              return;
                            }
                            if (e.scale != _pinchScale) {
                              _zoomAt(e.localPosition, e.scale / _pinchScale);
                              _pinchScale = e.scale;
                            }
                            _canvasOffset += e.localPanDelta;
                          },
                          child: GestureDetector(
                            // El trackpad no arrastra
                            // elementos con dos dedos:
                            // eso mueve la vista.
                            supportedDevices: const {
                              ui.PointerDeviceKind.touch,
                              ui.PointerDeviceKind.mouse,
                              ui.PointerDeviceKind.stylus,
                              ui.PointerDeviceKind.invertedStylus,
                            },
                            // El arrastre empieza donde se tocó, no donde se
                            // reconoció: si no, las asas pequeñas se escapan
                            // en pantalla táctil.
                            dragStartBehavior: DragStartBehavior.down,
                            // Un dedo mueve o dibuja; dos dedos pellizcan y
                            // desplazan la vista (UI.8).
                            onScaleStart: _onScaleStart,
                            onScaleUpdate: _onScaleUpdate,
                            onScaleEnd: _onScaleEnd,
                            // El toque largo es el clic derecho del iPad.
                            onLongPressStart: (d) => _showContextMenu(
                              d.globalPosition,
                              _toCanvasCoords(d.localPosition),
                            ),
                            onTapDown: _onTapCanvas,
                            onDoubleTapDown: _onDoubleTapCanvas,
                            // Un solo sitio repinta en
                            // cada fotograma: el lienzo.
                            child: RepaintBoundary(
                              child: ListenableBuilder(
                                listenable: Listenable.merge([
                                  _canvasTick,
                                  PlanPlayback.instance,
                                ]),
                                builder: (context, _) => CustomPaint(
                                  size: Size(
                                    constraints.maxWidth,
                                    constraints.maxHeight,
                                  ),
                                  painter: CameraPlanPainter(
                                    showRotationHandle: _gizmo2d == 'all',
                                    activeLevelM: _activeLevelM,
                                    viewPosition: _shownPosition,
                                    images: _imageDraws,
                                    elements: _playbackPosed(_visibleElements),
                                    inheritedElements: [
                                      if (_showOtherCameras) ..._otherCameras,
                                      ..._playbackTrails(_visibleElements),
                                    ],
                                    ambient: _lightSetup == null
                                        ? null
                                        : _effectiveAmbient,
                                    zones: _zoneDraws,
                                    alsoSelected: _multi,
                                    rotating: _isRotating,
                                    marquee: _marquee,
                                    lightMap: _lightMap,
                                    interacting:
                                        _dragDirty ||
                                        PlanPlayback.instance.playing,
                                    selectedRoom: _selectedRoom,
                                    segmentPreview:
                                        _segmentStart != null &&
                                            _segmentHover != null
                                        ? (
                                            from: _segmentStart!,
                                            to: _segmentHover!,
                                            kind: _segmentKind,
                                          )
                                        : null,
                                    measure: _measure,
                                    zoneHandles: _zoneEditRect,
                                    metersPerUnit: _metersPerUnit,
                                    exposure: _exposure,
                                    targetStop: _targetStop,
                                    showReadings: _showReadings,
                                    exposureMap: _exposureMap,
                                    lightView: _lightView,
                                    gearLabels: _gearLabels,
                                    lightLabels:
                                        _mode == StageWorkspace.cameraLight,
                                    colorByType: _colorByType,
                                    showNames: _showNames,
                                    assetView: _assetView,
                                    showBeams: _showBeams,
                                    hiddenClasses: _hiddenClasses,
                                    thumbOf: _thumbOf,
                                    selectedElement: _selected,
                                    selectedPathIndex: _selectedPathIndex,
                                    view: _canvasView,
                                    palette: palette,
                                    backgroundImage: _backgroundImage,
                                    backgroundRect: _backgroundRect,
                                    backgroundOpacity: _backgroundOpacity,
                                  ),
                                  child: Container(color: Colors.transparent),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Un dibujo a mano de antes se ve,
                // pero ya no se dibuja encima de la
                // planta: va a un boceto aparte.
                IgnorePointer(
                  child: ListenableBuilder(
                    listenable: _canvasView,
                    builder: (context, _) => AnnotationCanvas(
                      controller: _annotationController,
                      enabled: false,
                      tool: AnnotationToolType.pen,
                      color: const Color(0xFF007AFF),
                      width: 6,
                      viewport: AnnotationViewport(
                        documentSize:
                            _CameraPlanEditorState._annotationDocumentSize,
                        offset: _canvasOffset,
                        scale: _scale,
                      ),
                      onChanged: _saveAnnotations,
                    ),
                  ),
                ),
                // El gizmo del centro (UI.7), con W, E o R.
                if (_gizmo2d == 'move' ||
                    _gizmo2d == 'rotate' ||
                    _gizmo2d == 'scale')
                  IgnorePointer(
                    child: ListenableBuilder(
                      listenable: _canvasTick,
                      builder: (context, _) => CustomPaint(
                        painter: _GizmoPainter(
                          mode: _gizmo2d,
                          element: _selected,
                          mpu: _metersPerUnit,
                          offset: _canvasOffset,
                          scale: _scale,
                          active: _gizmoDrag?.grip,
                          readout: _gizmoReadout,
                          cursor: _gizmoCursor,
                        ),
                      ),
                    ),
                  ),
                // Las asas de medida (UI.4), con R.
                if (_gizmo2d == 'scale')
                  IgnorePointer(
                    child: ListenableBuilder(
                      listenable: _canvasTick,
                      builder: (context, _) => CustomPaint(
                        painter: _ResizeHandlesPainter(
                          box: _selected == null || _multi.length > 1
                              ? null
                              : PlanResize.boxOf(_selected!, _metersPerUnit),
                          offset: _canvasOffset,
                          scale: _scale,
                          color: palette.accent,
                        ),
                      ),
                    ),
                  ),
                if (_selectedImage case final image?)
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
                    child: Center(child: _imageToolbar(image)),
                  )
                else
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Plan3dGizmoBar(
                      key: const ValueKey('plan-gizmo-bar'),
                      mode: _gizmo2d,
                      onMode: _setGizmo2d,
                    ),
                  ),
                // La animación de las marcas (UI.14), la misma que en el 3D.
                if (_shot != null && _positionCount > 1)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: PlanPlaybackBar(
                          compact: constraints.maxWidth < 560,
                          elements: _elements,
                          metersPerUnit: _metersPerUnit,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Con la animación de las marcas en marcha (UI.14), actores y cámaras
  /// en la pose de ese momento; lo demás, igual.
  List<PlanElement> _playbackPosed(List<PlanElement> elements) {
    final pos = PlanPlayback.instance.position;
    if (pos == null) return elements;
    return [
      for (final el in elements)
        el.type != ElementType.light && PlanBlocking.moves(el)
            ? PlanBlocking.poseAt(el, pos)
            : el,
    ];
  }

  /// Mientras se anima, el recorrido y las marcas de quien se mueve se ven
  /// en tenue, debajo.
  List<PlanElement> _playbackTrails(List<PlanElement> elements) {
    if (PlanPlayback.instance.position == null) return const [];
    return [
      for (final el in elements)
        if (el.type != ElementType.light && PlanBlocking.moves(el)) el,
    ];
  }

  /// El 3D junto a la planta.
  Widget _view3dPanel() {
    return Plan3dView(
      elements: _elements3d,
      metersPerUnit: _metersPerUnit,
      name: _planName,
      selected: _selected,
      onSelect: _selectFrom3d,
      canPick: _picks,
      workspace: _mode,
      onWorkspace: _setMode,
      onAdd: (el) => _addElement(el, keepPosition: true, select: false),
      ambient: _lightSetup == null ? null : _effectiveAmbient,
      environment: _environment,
      onChanged: _changedFrom3d,
      onExpand: _open3dScreen,
      onClose: _toggle3d,
      unrealWorld: _unrealWorld,
      onUnrealCapture: widget.shotId == null ? null : _saveUnrealCapture,
      onOpenUnreal: _openInUnreal,
      projectId: widget.projectId,
      onScanTop: _addScanTop,
      scanRequests: _scanRequest,
      onCapture: _saveCapture,
      onRoom: _saveRoom,
      exposure: _exposure3d,
      autoNd: _freeNd,
      stop: _targetStop,
      navTarget: _navTarget,
      onNavigate: _navigateFrom3d,
      // El 3D no mira por cámaras (UI.15): eso es «Por la cámara» y el VF.
      onLookCamera: _openVf,
      editing: _editing3d,
      onCameraStill: widget.shotId == null ? null : _saveCameraStill,
      beforeChange: _beforeChangeFrom3d,
      // En el estudio, la tira va en el panel Planos.
      showShotStrip: false,
    );
  }

  /// «Por la cámara» (UI.7): un segundo 3D que mira por la cámara del
  /// plano, con su luz. Se pilota igual (arrastrar mira, WASD mueve).
  Widget _cameraPanel(AppPalette palette) {
    final hasCamera = _elements3d.any((e) => e.type == ElementType.camera);
    if (!hasCamera) {
      return _emptyPanel(
        palette,
        'No hay cámaras en esta planta: pon una desde Herramientas',
      );
    }
    return Plan3dView(
      key: const ValueKey('stage-camera-view'),
      elements: _elements3d,
      metersPerUnit: _metersPerUnit,
      name: _planName,
      workspace: _mode,
      canPick: _picks,
      ambient: _lightSetup == null ? null : _effectiveAmbient,
      environment: _environment,
      onChanged: _changedFrom3d,
      projectId: widget.projectId,
      exposure: _exposure3d,
      autoNd: _freeNd,
      stop: _targetStop,
      navTarget: _navTarget,
      lookThrough: true,
      showShotStrip: false,
      lookRequests: _shotLook,
      primary: false,
      // El VF pequeño: los datos de cámara en el marco y un botón al VF
      // grande, donde está «Para el storyboard».
      onOpenVf: _openVf,
    );
  }

  /// Planos (UI.6–UI.7): la tira con número, escena e imagen de cada plano
  /// del set. Tocar uno mira por su cámara en «Por la cámara».
  Widget _shotsPanel(AppPalette palette) {
    final target = _navTarget;
    if (target == null) {
      return _emptyPanel(
        palette,
        'Los planos salen al abrir un plano o un esquema de luz',
      );
    }
    return PlanDataBuilder(
      projectId: widget.projectId,
      builder: (context, data) => Align(
        alignment: Alignment.topLeft,
        child: Plan3dShotStrip(
          nav: Plan3dNav.of(data, target, _elements3d),
          view: _cameraView,
          onView: (_) {},
          onLook: _lookFromStrip,
          onNavigate: _navigateFrom3d,
        ),
      ),
    );
  }

  void _lookFromStrip(Plan3dShot shot, String cameraId) {
    final dock = _dock;
    if (_wide) {
      StageLayouts.reopen(_mode, dock, StageTabs.camera);
    } else {
      _touchLookThrough();
    }
    _update(() => _cameraView = 'cam:$cameraId');
    // Otra vez el mismo plano también cuenta.
    _shotLook.value = null;
    _shotLook.value = (shot, cameraId);
    _dockChanged(dock);
  }

  Widget _emptyPanel(AppPalette palette, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: AppTypography.caption(palette),
      ),
    ),
  );

  /// Detalles de lo elegido (o la sala, o la lista de material).
  List<Widget> _detailsPanel(AppPalette palette, {bool fill = false}) => [
    if (_selected != null)
      _ElementPanel(
        width: fill ? null : 240,
        palette: palette,
        element: _selected!,
        projectId: widget.projectId,
        scopeNotice: _scopeNotice(_selected!.layer),
        moveTargets: [
          for (final layer in PlanLayer.values)
            if (layer != _selected!.layer && _hasLayer(layer)) layer,
        ],
        onMove: (layer) => _moveToLayer(_selected!, layer),
        selectedPathIndex: _selectedPathIndex,
        onManageGear: _manageGear,
        cast: _knownCast,
        onRecolourCast: (color) => _recolourCast(_selected!, color),
        onAddPathPoint: _addPathPointAhead,
        onDeletePathPoint: _deleteSelectedPathPoint,
        onClearPath: _clearCameraPath,
        onPreview: () => _update(() {}),
        onUpdate: _updateSelected,
        header: fill
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PlanTransformFields(
                    key: ValueKey('tf-${_selected.hashCode}'),
                    element: _selected!,
                    elements: _elements,
                    metersPerUnit: _metersPerUnit,
                    onUpdate: _updateSelected,
                    hint3d: false,
                  ),
                  // La foto de la localización como textura (UI.8): antes
                  // solo estaba en el 3D a pantalla completa.
                  if (PhotoTexture.applies(_selected!)) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Material · foto',
                      style: AppTypography.caption(palette),
                    ),
                    PhotoTextureButtons(
                      element: _selected!,
                      metersPerUnit: _metersPerUnit,
                      projectId: widget.projectId,
                      onUpdate: _updateSelected,
                    ),
                  ],
                ],
              )
            : null,
        onAddElements: (els) async {
          for (final e in els) {
            await _addElement(e, keepPosition: true, select: false);
          }
        },
        onDelete: _deleteSelected,
        onDuplicate: _duplicateSelection,
        selectionCount: _selection.length,
        metersPerUnit: _metersPerUnit,
        exposure: _exposure,
        targetStop: _targetStop,
        gear: _gear,
        canOverride:
            _shot != null &&
            _CameraPlanEditorState._canShotOverride(_selected!),
        onOverride: (own) => _setShotOverride(_selected!, own),
        canUse: _canToggleUse(_selected!),
        onApplyToScene: _shot == null
            ? null
            : () => _applyLightToScene(_selected!),
        onUse: (used) => _setLightUsed(_selected!, used),
        onLinkShots: _canLinkShots(_selected!)
            ? () => _linkCameraToShots(_selected!)
            : null,
        linkedShots: _cameraLinks[LightOverrides.uidOf(_selected!)] ?? 0,
        followLabels: _followLabels,
        mountLabel: _mountLabel(_selected!),
        elements: _elements,
        reading:
            _selected!.type == ElementType.actor ||
                _selected!.propType == PropType.meter
            ? _readingFor(_selected!)
            : null,
        lengthLabel: PlanSegment.isSegment(_selected!)
            ? formatMeters(PlanSegment.length(_selected!), _metersPerUnit)
            : null,
      )
    else if (_selectedRoom != null &&
        _lightScene.roomAt(_selectedRoom!) != null)
      Container(
        width: fill ? null : 280,
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.border)),
        ),
        child: PlanRoomPanel(
          room: _lightScene.roomAt(_selectedRoom!)!,
          metersPerUnit: _metersPerUnit,
          anchor: _selectedRoom!,
          onChanged: _saveRoom,
          onClose: () => _update(() => _selectedRoom = null),
        ),
      )
    // En Arquitectura la lista de material de luz no pinta nada (UI.10):
    // sin nada elegido, Detalles explica qué se puede tocar.
    else if (_mode == StageWorkspace.architecture)
      _archDetailsHint(palette, fill: fill)
    else
      Container(
        width: fill ? null : 240,
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border(left: BorderSide(color: palette.border)),
        ),
        child: PlanGearListPanel(
          gear: _gearList,
          title: _gearTitle,
          onPick: _pickGearLine,
          onPower: _openPower,
        ),
      ),
  ];

  /// Detalles de Arquitectura sin nada elegido: qué se toca y para qué.
  Widget _archDetailsHint(AppPalette palette, {required bool fill}) {
    Widget tip(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: palette.textTertiary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: AppTypography.caption(palette))),
        ],
      ),
    );
    return Container(
      key: const ValueKey('arch-details-hint'),
      width: fill ? null : 240,
      padding: const EdgeInsets.all(AppSpacing.md),
      color: palette.surface,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nada elegido', style: AppTypography.label(palette)),
            const SizedBox(height: AppSpacing.sm),
            tip(
              Icons.touch_app_outlined,
              'Toca una pared, un hueco o una pieza para ver sus medidas, '
              'su material y su altura.',
            ),
            tip(
              Icons.meeting_room_outlined,
              'Toca dentro de una sala para cambiar su suelo, su techo y '
              'su altura.',
            ),
            tip(
              Icons.widgets_outlined,
              'Puertas, ventanas, muebles y escaneos están en la Biblioteca.',
            ),
          ],
        ),
      ),
    );
  }

  /// Si [el] se coge tocándolo en los visores, según el modo (UI.2).
  bool _picks(PlanElement el) => _mode.picks(el, unlocked: _archUnlocked);

  StageDockLayout get _dock => _dockLayout ??= StageLayouts.load(_mode);

  /// Cambia de modo: su layout, sus herramientas y lo que se coge.
  void _setMode(StageWorkspace mode) {
    if (mode == _mode) return;
    _update(() {
      _mode = mode;
      _dockLayout = StageLayouts.load(mode);
      _archUnlocked = false;
      StageLayouts.saveLastMode(mode);
      if (_selected case final sel? when !_mode.picks(sel)) {
        _selected = null;
        _multi.clear();
      }
    });
  }

  void _dockChanged(StageDockLayout layout) {
    _update(() {});
    StageLayouts.save(_mode, layout);
  }

  /// Vuelve la pantalla de [mode] a como venía; si es otra, se pasa a ella.
  Future<void> _resetDockFor(StageWorkspace mode) async {
    await StageLayouts.reset(mode);
    if (mode != _mode) {
      _setMode(mode);
      return;
    }
    _update(() => _dockLayout = StageLayouts.initial(_mode));
  }

  /// Abre o cierra una pestaña del estudio (el 3D, la lista…). Al
  /// abrirla vuelve a su sitio de siempre.
  /// Pide un escaneo al 3D desde la Biblioteca (UI.8): si el 3D no está a
  /// la vista, se abre antes.
  void _requestScan(Plan3dScanAction action) {
    final open = _wide
        ? _dock.contains(StageTabs.view3d)
        : (_touchSingleView
              ? _narrowView == StageTabs.view3d
              : _touchSecond == StageTabs.view3d);
    if (!open) _toggleDockTab(StageTabs.view3d);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final serial = ++_scanSerial;
      // Se sirve al momento; luego se borra para que un 3D que se abra más
      // tarde no lo repita.
      _scanRequest.value = (action: action, serial: serial);
      _scanRequest.value = null;
    });
  }

  List<StageLibraryAction> _scanActions() => [
    if (_mode == StageWorkspace.architecture) ...[
      StageLibraryAction(
        id: 'import',
        icon: Icons.file_open_outlined,
        label: 'Importar escaneo',
        hint: 'GLB, OBJ o PLY de RealityScan, Polycam o Luma AI',
        onTap: () => _requestScan(Plan3dScanAction.importFile),
      ),
      if (ScanBuilderSheet.supported)
        StageLibraryAction(
          id: 'build',
          icon: Icons.photo_camera_back_outlined,
          label: 'Crear escaneo desde fotos o vídeo',
          onTap: () => _requestScan(Plan3dScanAction.build),
        ),
      StageLibraryAction(
        id: 'plan-from-capture',
        icon: Icons.architecture_outlined,
        label: 'Sacar la planta de una captura',
        onTap: () => _requestScan(Plan3dScanAction.planFromCapture),
      ),
      if (defaultTargetPlatform == TargetPlatform.iOS)
        StageLibraryAction(
          id: 'capture',
          icon: Icons.photo_camera_outlined,
          label: 'Capturar la localización con el iPhone',
          onTap: () => _requestScan(Plan3dScanAction.captureWithPhone),
        ),
    ],
  ];

  void _toggleDockTab(String tab) {
    if (!_wide) return _toggleTouchTab(tab);
    final dock = _dock;
    if (dock.contains(tab)) {
      if (tab == StageTabs.plan) return; // la planta siempre está
      dock.close(tab);
    } else {
      StageLayouts.reopen(_mode, dock, tab);
    }
    _dockChanged(dock);
  }

  /// El estudio en el Mac y el iPad en horizontal (UI.1): paneles y
  /// visores en un dock que se parte y se ajusta.
  Widget _buildStudio(AppPalette palette) {
    final dock = _dock;
    return StageDockView(
      key: ValueKey('stage-dock-${_mode.name}'),
      layout: dock,
      onChanged: _dockChanged,
      tabs: _studioTabs(palette),
    );
  }

  /// Las pestañas del estudio, las mismas en el dock del Mac y en el raíl
  /// del iPad (UI.8).
  Map<String, StageDockTab> _studioTabs(AppPalette palette) {
    StageDockTab tab(
      String id,
      WidgetBuilder builder, {
      bool closable = true,
    }) => StageDockTab(
      id: id,
      title: StageIcons.titleOf(id),
      icon: StageIcons.forTab(id),
      closable: closable,
      builder: builder,
    );
    return {
      StageTabs.tools: tab(StageTabs.tools, (_) => _paletteView()),
      StageTabs.plan: tab(
        StageTabs.plan,
        closable: false,
        (_) => Column(
          children: [
            ..._planBars(palette),
            Expanded(
              child: DragTarget<Plan3dAddItem>(
                onAcceptWithDetails: (d) {
                  // El lienzo es lo que lleva el foco de la planta.
                  final box =
                      _canvasFocus.context?.findRenderObject() as RenderBox?;
                  if (box == null) return;
                  // El punto de la pieza arrastrada: el centro de su ficha.
                  final local = box.globalToLocal(
                    d.offset + const Offset(45, 40),
                  );
                  d.data.add(_toCanvasCoords(local));
                },
                builder: (context, _, _) => _planCanvas(palette),
              ),
            ),
          ],
        ),
      ),
      StageTabs.view3d: tab(StageTabs.view3d, (_) => _view3dPanel()),
      StageTabs.camera: tab(StageTabs.camera, (_) => _cameraPanel(palette)),
      StageTabs.shots: tab(StageTabs.shots, (_) => _shotsPanel(palette)),
      StageTabs.scene: tab(StageTabs.scene, (_) => _outliner()),
      StageTabs.library: tab(
        StageTabs.library,
        (_) => StageLibraryPanel(
          // Solo los objetos sueltos: lo demás está en Herramientas.
          items: _editing3d.only(_mode.libraryOffers).items,
          onUnreal: _editing3d.pickAsset == null
              ? null
              : () async {
                  final item = await _editing3d.pickAsset!();
                  item?.add(_toCanvasCoords(_canvasSize.center(Offset.zero)));
                },
          onAdd: (item) =>
              item.add(_toCanvasCoords(_canvasSize.center(Offset.zero))),
          scanActions: _scanActions(),
        ),
      ),
      StageTabs.lights: tab(
        StageTabs.lights,
        (_) => StageLightDesk(
          elements: _elements,
          selected: _selected,
          onSelect: _selectFrom3d,
          onPreview: () => _update(() {}),
          onBeforeEdit: _beforeChangeFrom3d,
          onSave: (el) async {
            _update(() {});
            await _persistElement(el);
          },
        ),
      ),
      StageTabs.details: tab(StageTabs.details, (_) {
        final panel = _detailsPanel(palette, fill: true);
        if (panel.isNotEmpty) return panel.first;
        return Center(
          child: Text(
            'Elige una pieza para ver sus detalles',
            style: AppTypography.caption(palette),
          ),
        );
      }),
    };
  }

  /// Guarda lo elegido tras cambiarlo en Detalles.
  Future<void> _updateSelected() async {
    final el = _selected!;
    // Un lugar tipo (AM.8) se rehace.
    if (ArchRecipe.isRecipe(el)) {
      await _regenerateRecipe(el);
      return;
    }
    ArchRecipe.markTouched(el);
    await _syncCameraSensor(el);
    // Una luz de pared se pega a la pared.
    if (LightWallMount.isOn(el)) {
      LightWallMount.snap(el, _visibleElements, _metersPerUnit);
    }
    final hung = _settleRig([el]);
    if (mounted) _update(() {});
    await _persistElement(el);
    if (hung.isNotEmpty) await _persistMany(hung);
  }

  /// Q, W, E y R en la planta (UI.4).
  void _setGizmo2d(String mode) => _update(() => _gizmo2d = mode);

  /// El eje del gizmo del centro bajo [p] (UI.7).
  String? _gizmoHitAt(Offset p) {
    final el = _selected;
    if (el == null || !_picks(el)) return null;
    if (_gizmo2d != 'move' && _gizmo2d != 'rotate' && _gizmo2d != 'scale') {
      return null;
    }
    if (_gizmo2d != 'move' && _multi.length > 1) return null;
    return PlanGizmo2d.hit(_gizmo2d, el, _metersPerUnit, _scale, p);
  }

  /// El asa de medida de lo elegido bajo [p], en modo escalar.
  String? _resizeHandleAt(Offset p) {
    final el = _selected;
    if (_gizmo2d != 'scale' || el == null || _multi.length > 1) return null;
    final box = PlanResize.boxOf(el, _metersPerUnit);
    if (box == null) return null;
    // 20 de alcance: con el dedo, el asa se coge aunque se dibuje pequeña.
    return PlanResize.handleAt(box, p, 20 / _scale);
  }
}

/// Las asas de medida sobre la planta: la caja de la pieza y un cuadrado
/// en cada lado y esquina.
class _ResizeHandlesPainter extends CustomPainter {
  final PlanResizeBox? box;
  final Offset offset;
  final double scale;
  final Color color;

  _ResizeHandlesPainter({
    required this.box,
    required this.offset,
    required this.scale,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final b = box;
    if (b == null) return;
    Offset s(Offset p) => offset + p * scale;
    final r = b.rotation * math.pi / 180;
    final c = math.cos(r), sn = math.sin(r);
    Offset at(double x, double y) =>
        s(b.center + Offset(x * c - y * sn, x * sn + y * c));
    final outline = Paint()
      ..color = color.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawPath(
      Path()..addPolygon([
        at(-b.halfW, -b.halfD),
        at(b.halfW, -b.halfD),
        at(b.halfW, b.halfD),
        at(-b.halfW, b.halfD),
      ], true),
      outline,
    );
    final fill = Paint()..color = color;
    final edge = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final (_, p) in PlanResize.handles(b)) {
      final rect = Rect.fromCenter(center: s(p), width: 9, height: 9);
      canvas.drawRect(rect, fill);
      canvas.drawRect(rect, edge);
    }
  }

  @override
  bool shouldRepaint(_ResizeHandlesPainter old) => true;
}

/// El gizmo de la planta (UI.7): ejes, aro o cubos en el centro de la
/// pieza, del mismo tamaño con cualquier zoom, y lo que cambia junto al
/// cursor mientras se arrastra.
class _GizmoPainter extends CustomPainter {
  final String mode;
  final PlanElement? element;
  final double mpu;
  final Offset offset;
  final double scale;
  final String? active;
  final String? readout;
  final Offset? cursor;

  _GizmoPainter({
    required this.mode,
    required this.element,
    required this.mpu,
    required this.offset,
    required this.scale,
    required this.active,
    required this.readout,
    required this.cursor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final el = element;
    if (el == null) return;
    Offset s(Offset p) => offset + p * scale;
    final c = s(PlanGizmo2d.centerOf(el, mpu));
    final grips = PlanGizmo2d.grips(mode, el, mpu, scale);
    Color tint(String id, Color base) =>
        active == null || active == id ? base : base.withValues(alpha: 0.35);
    Paint stroke(Color color, [double w = 3]) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    final shadow = stroke(const Color(0x99000000), 5);

    void arrow(Offset tip, Color color) {
      final dir = (tip - c) / (tip - c).distance;
      final side = Offset(-dir.dy, dir.dx);
      canvas.drawLine(c, tip - dir * 10, shadow);
      canvas.drawLine(c, tip - dir * 10, stroke(color));
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(
            (tip - dir * 14 + side * 6).dx,
            (tip - dir * 14 + side * 6).dy,
          )
          ..lineTo(
            (tip - dir * 14 - side * 6).dx,
            (tip - dir * 14 - side * 6).dy,
          )
          ..close(),
        Paint()..color = color,
      );
    }

    void cube(Offset at, Color color, [double side = 11]) {
      final r = Rect.fromCenter(center: at, width: side, height: side);
      canvas.drawRect(r.inflate(1.5), Paint()..color = const Color(0x99000000));
      canvas.drawRect(r, Paint()..color = color);
    }

    switch (mode) {
      case 'move':
        for (final (id, at) in grips) {
          final p = s(at);
          switch (id) {
            case 'x':
              arrow(p, tint('x', PlanGizmo2d.red));
            case 'y':
              arrow(p, tint('y', PlanGizmo2d.green));
            case 'xy':
              // El cuadrado del plano, entre los dos ejes.
              final r = Rect.fromPoints(c, p + (p - c) * 0.25);
              canvas.drawRect(
                r,
                Paint()
                  ..color = tint(
                    'xy',
                    PlanGizmo2d.yellow,
                  ).withValues(alpha: active == 'xy' ? 0.7 : 0.35),
              );
              canvas.drawRect(r, stroke(tint('xy', PlanGizmo2d.yellow), 1.5));
          }
        }
        canvas.drawCircle(c, 3.5, Paint()..color = PlanGizmo2d.white);
      case 'rotate':
        if (grips.isEmpty) return;
        canvas.drawCircle(c, PlanGizmo2d.ringPx, shadow);
        canvas.drawCircle(
          c,
          PlanGizmo2d.ringPx,
          stroke(tint('ring', PlanGizmo2d.blue)),
        );
        // Hacia dónde mira la pieza.
        final r = (el.rotation - 90) * math.pi / 180;
        final face = c + Offset(math.cos(r), math.sin(r)) * PlanGizmo2d.ringPx;
        canvas.drawLine(
          c,
          face,
          stroke(PlanGizmo2d.blue.withValues(alpha: 0.6), 1.5),
        );
        cube(face, PlanGizmo2d.blue, 9);
      case 'scale':
        for (final (id, at) in grips) {
          final p = s(at);
          switch (id) {
            case 'sx':
              canvas.drawLine(c, p, shadow);
              canvas.drawLine(c, p, stroke(tint('sx', PlanGizmo2d.red)));
              cube(p, tint('sx', PlanGizmo2d.red));
            case 'sy':
              canvas.drawLine(c, p, shadow);
              canvas.drawLine(c, p, stroke(tint('sy', PlanGizmo2d.green)));
              cube(p, tint('sy', PlanGizmo2d.green));
          }
        }
        if (grips.isNotEmpty) cube(c, tint('sall', PlanGizmo2d.white), 13);
    }

    final text = readout, at = cursor;
    if (text != null && text.isNotEmpty && at != null) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final box = Rect.fromLTWH(
        s(at).dx + 16,
        s(at).dy + 14,
        tp.width + 12,
        tp.height + 6,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(5)),
        Paint()..color = const Color(0xE0101214),
      );
      tp.paint(canvas, box.topLeft + const Offset(6, 3));
    }
  }

  @override
  bool shouldRepaint(_GizmoPainter old) => true;
}
