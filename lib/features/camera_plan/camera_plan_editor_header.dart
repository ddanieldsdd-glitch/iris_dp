part of 'camera_plan_editor.dart';

/// La cabecera del estudio (UI.8): una sola fila con el modo, el nivel,
/// deshacer, rehacer y Guardar. Todo lo demás va en Archivo, Editar, Ver,
/// Ventana y Ayuda: en el Mac, en la barra de menús del sistema; en el
/// iPad, el iPhone y Windows, dentro de «⋯».
extension _EditorHeader on _CameraPlanEditorState {
  /// Las acciones de la cabecera.
  List<Widget> _headerActions(AppPalette palette, {required bool compact}) {
    return [
      if (!compact) ...[
        _modeSwitch(palette),
        ..._archLock(palette),
        if (_mode == StageWorkspace.architecture) _levelPicker(palette),
        const SizedBox(width: AppSpacing.sm),
      ],
      IconButton(
        key: const ValueKey('plan-undo'),
        tooltip: 'Deshacer (${modKey}Z)',
        icon: const Icon(Icons.undo),
        color: palette.textSecondary,
        onPressed: _undoStack.isEmpty ? null : _undo,
      ),
      IconButton(
        key: const ValueKey('plan-redo'),
        tooltip: 'Rehacer (⇧${modKey}Z)',
        icon: const Icon(Icons.redo),
        color: palette.textSecondary,
        onPressed: _redoStack.isEmpty ? null : _redo,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        child: FilledButton(
          key: const ValueKey('plan-save'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(44, 40),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            shape: RoundedRectangleBorder(borderRadius: AppRadius.small),
          ),
          onPressed: _saveCurrentPlan,
          child: const Text('Guardar'),
        ),
      ),
      // En el Mac los menús van en la barra del sistema.
      if (!_systemMenus)
        MenuAnchor(
          menuChildren: _materialMenus(_menuTree(), palette),
          builder: (context, controller, _) => IconButton(
            key: const ValueKey('stage-more'),
            tooltip: 'Archivo, Editar, Ver, Ventana y Ayuda',
            icon: Icon(StageIcons.more, color: palette.textSecondary),
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
          ),
        ),
      const SizedBox(width: AppSpacing.xs),
    ];
  }

  /// En el iPhone, el modo va en una segunda fila: en la primera no cabe.
  PreferredSizeWidget? _headerBottom(
    AppPalette palette, {
    required bool compact,
  }) {
    if (!compact || _loading) return null;
    return PreferredSize(
      preferredSize: const Size.fromHeight(52),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.sm,
          0,
          AppSpacing.sm,
          AppSpacing.sm,
        ),
        child: Row(
          children: [
            Expanded(child: _modeSwitch(palette)),
            ..._archLock(palette),
            if (_mode == StageWorkspace.architecture) _levelPicker(palette),
          ],
        ),
      ),
    );
  }

  /// Arquitectura | Cámara y luz (teclas 1 y 2).
  Widget _modeSwitch(AppPalette palette) => SegmentedButton<StageWorkspace>(
    key: const ValueKey('stage-mode'),
    showSelectedIcon: false,
    style: SegmentedButton.styleFrom(
      minimumSize: const Size(44, 40),
      selectedBackgroundColor: palette.accentMuted,
      selectedForegroundColor: palette.accent,
      foregroundColor: palette.textSecondary,
      side: BorderSide(color: palette.border),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    ),
    segments: [
      for (final (i, ws) in StageWorkspace.values.indexed)
        ButtonSegment(
          value: ws,
          tooltip: '${ws.hint} · tecla ${i + 1}',
          label: Text(ws.label, key: ValueKey('stage-ws-${ws.name}')),
        ),
    ],
    selected: {_mode},
    onSelectionChanged: (s) => _setMode(s.first),
  );

  /// El candado de la arquitectura en Cámara y luz.
  List<Widget> _archLock(AppPalette palette) => [
    if (_mode == StageWorkspace.cameraLight)
      IconButton(
        key: const ValueKey('stage-arch-lock'),
        tooltip: _archUnlocked
            ? 'La arquitectura se puede mover: toca para fijarla'
            : 'La arquitectura está fija: toca para poder moverla',
        icon: Icon(
          _archUnlocked ? Icons.lock_open : Icons.lock_outline,
          size: 20,
          color: _archUnlocked ? palette.warning : palette.textSecondary,
        ),
        onPressed: () => _update(() => _archUnlocked = !_archUnlocked),
      ),
  ];

  /// El nivel que se ve y «+ Nivel», a la vista (AM.6): antes estaban
  /// dentro del menú de la vista.
  Widget _levelPicker(AppPalette palette) {
    final active = _activeStorey;
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.sm),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MenuAnchor(
            menuChildren: [
              CheckboxMenuButton(
                value: _activeLevelM == null,
                onChanged: (_) => _showLevel(null),
                child: const Text('Todos los niveles'),
              ),
              for (final st in _storeys.reversed)
                CheckboxMenuButton(
                  value: active?.elevationM == st.elevationM,
                  onChanged: (_) => _showLevel(st.elevationM),
                  child: Text(PlanLevels.label(st)),
                ),
            ],
            builder: (context, controller, _) => TextButton.icon(
              key: const ValueKey('stage-level'),
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 40),
                foregroundColor: palette.textPrimary,
              ),
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              icon: Icon(StageIcons.levels, size: 18, color: palette.accent),
              label: Text(
                active == null ? 'Todos los niveles' : PlanLevels.label(active),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('stage-level-add'),
            tooltip: 'Añadir un nivel encima',
            icon: Icon(Icons.add, color: palette.accent),
            onPressed: () => unawaited(_addStorey()),
          ),
        ],
      ),
    );
  }

  /// En el Mac, Archivo, Editar, Ver, Ventana y Ayuda van en la barra de
  /// menús del sistema (fuera de la ventana).
  bool get _systemMenus =>
      !_loading &&
      defaultTargetPlatform == TargetPlatform.macOS &&
      WidgetsBinding.instance.platformMenuDelegate
          is DefaultPlatformMenuDelegate;

  /// Archivo, Editar, Ver, Ventana y Ayuda, como datos: se pintan como
  /// menús de la ventana («⋯») o como la barra de menús del Mac.
  List<_MenuNode> _menuTree() {
    final dock = _dock;
    final has = _selection.isNotEmpty;
    final clear = _clearOptions();
    final set = _linkedSet;
    _MenuNode pref(
      String label,
      bool value,
      PrefKey<bool> key,
      void Function(bool) apply,
    ) => _MenuNode.check(label, value, () {
      _update(() => apply(!value));
      _setViewPref(key, !value);
    });
    return [
      _MenuNode.sub('Archivo', key: 'stage-menu-file', [
        _MenuNode.sub(
          'Imagen en la planta',
          icon: Icons.add_photo_alternate_outlined,
          [
            _MenuNode(
              'Pegar imagen',
              () => _onAddImage('paste'),
              hint: '${modKey}V',
            ),
            _MenuNode('Del moodboard…', () => _onAddImage('moodboard')),
            if (_isShotMode)
              _MenuNode(
                'Storyboard de este plano',
                _shot?.storyboardImagePath == null
                    ? null
                    : () => _onAddImage('storyboard'),
              ),
            _MenuNode('Archivo…', () => _onAddImage('file')),
          ],
        ),
        if (_isShotMode && _shot != null)
          _MenuNode(
            'Bocetos de planta del plano…',
            () => showShotImageMenu(
              context,
              _shot!,
              target: ShotImageTarget.planSketch,
            ),
            icon: Icons.image_outlined,
          ),
        if (!_isShotMode && set != null)
          _MenuNode(
            'Vincular planos a «${set.locationName}»…',
            _associateToLinkedSet,
            icon: Icons.playlist_add_check,
          ),
        _MenuNode(
          'Biblioteca de Unreal…',
          () => UnrealLibraryScreen.open(
            context,
            projectId: widget.projectId,
            onPlace: _placeFromLibrary,
          ),
          icon: Icons.collections_outlined,
        ),
        _MenuNode.divider,
        _MenuNode('Alzado y perfil…', _showElevation, icon: StageIcons.view3d),
        _MenuNode(
          'Hoja de luz (PDF)…',
          _exportLightSheet,
          icon: Icons.picture_as_pdf_outlined,
        ),
        if (widget.shotId != null || _lightSetup != null)
          _MenuNode(
            'Sección para documentos…',
            _pickDocumentSection,
            icon: StageIcons.section,
          ),
        _MenuNode(
          'Renumerar focos',
          _renumberLights,
          icon: Icons.format_list_numbered,
        ),
        _MenuNode.divider,
        if (clear.isNotEmpty)
          _MenuNode.sub('Vaciar', icon: Icons.layers_clear_outlined, [
            for (final option in clear)
              _MenuNode(option.$4, () => _clearPlan(option)),
          ]),
        _MenuNode(
          'Ajustes de esta pantalla…',
          () => openScreenSettings(
            context,
            sectionId: SettingsSectionIds.cameraPlan,
            projectId: widget.projectId,
          ),
          icon: Icons.settings_outlined,
        ),
        _MenuNode(
          'Cerrar',
          () => Navigator.of(context).maybePop(),
          icon: Icons.close,
        ),
      ]),
      _MenuNode.sub('Editar', key: 'stage-menu-edit', [
        _MenuNode(
          'Deshacer',
          _undoStack.isEmpty ? null : _undo,
          icon: Icons.undo,
          hint: '${modKey}Z',
        ),
        _MenuNode(
          'Rehacer',
          _redoStack.isEmpty ? null : _redo,
          icon: Icons.redo,
          hint: '⇧${modKey}Z',
        ),
        _MenuNode.divider,
        _MenuNode('Copiar', has ? _copySelection : null, hint: '${modKey}C'),
        _MenuNode('Cortar', has ? _cutSelection : null, hint: '${modKey}X'),
        _MenuNode(
          'Pegar',
          _CameraPlanEditorState._clipboard == null ? null : _paste,
          hint: '${modKey}V',
        ),
        _MenuNode(
          'Duplicar',
          has ? _duplicateSelection : null,
          icon: Icons.copy_all_outlined,
          hint: '${modKey}D',
        ),
        _MenuNode(
          'Borrar',
          has ? _deleteSelected : null,
          icon: Icons.delete_outline,
          hint: '⌫',
        ),
        _MenuNode(
          'Seleccionar todo',
          _selectAll,
          icon: Icons.select_all,
          hint: '${modKey}A',
        ),
      ]),
      _MenuNode.sub('Ver', key: 'stage-menu-view', [
        for (final view in LightView.values)
          _MenuNode.check(
            'Luz: ${view.label.toLowerCase()}',
            view == _lightView,
            () => _update(() => _lightView = view),
          ),
        _MenuNode.check(
          'Falso color',
          _exposureMap,
          () => _update(() => _exposureMap = !_exposureMap),
          key: 'stage-view-falsecolor',
        ),
        pref(
          'Conos de luz',
          _showBeams,
          _CameraPlanEditorState._beamsKey,
          (v) => _showBeams = v,
        ),
        _MenuNode.check(
          'Lecturas de los actores',
          _showReadings,
          () => _update(() => _showReadings = !_showReadings),
        ),
        _MenuNode.check(
          'Rótulos de equipo',
          _gearLabels,
          () => _update(() => _gearLabels = !_gearLabels),
        ),
        _MenuNode.divider,
        pref(
          'Colorear por tipo',
          _colorByType,
          _CameraPlanEditorState._colorByTypeKey,
          (v) => _colorByType = v,
        ),
        pref(
          'Nombres',
          _showNames,
          _CameraPlanEditorState._namesKey,
          (v) => _showNames = v,
        ),
        pref(
          'Vista de assets de Unreal',
          _assetView,
          _CameraPlanEditorState._assetViewKey,
          (v) => _assetView = v,
        ),
        _MenuNode.sub('Qué se ve', [
          for (final c in PlanClass.values)
            _MenuNode.check(
              c.label,
              !_hiddenClasses.contains(c),
              () => _toggleClass(c),
            ),
        ]),
        _MenuNode.divider,
        _MenuNode.check('Imán', _snap, () => _update(() => _snap = !_snap)),
        _MenuNode(
          'Encajar todo',
          _fitAll,
          icon: Icons.fit_screen_outlined,
          hint: '${modKey}0',
        ),
        _MenuNode(
          'Acercar',
          () => _zoomBy(0.1),
          icon: Icons.add,
          hint: '$modKey=',
        ),
        _MenuNode(
          'Alejar',
          () => _zoomBy(-0.1),
          icon: Icons.remove,
          hint: '$modKey−',
        ),
      ]),
      _MenuNode.sub('Ventana', key: 'stage-menu-window', [
        for (final tab in _wide ? StageTabs.all : _touchTabs)
          _MenuNode.check(
            StageIcons.titleOf(tab),
            _wide
                ? dock.contains(tab)
                : (tab == StageTabs.details
                      ? _detailsShown
                      : _touchPanel == tab),
            // La planta no se cierra: es la que lleva el teclado.
            tab == StageTabs.plan ? null : () => _toggleDockTab(tab),
            key: 'stage-window-$tab',
          ),
        if (_wide) ...[
          _MenuNode.divider,
          _MenuNode(
            'Guardar esta disposición',
            () => StageLayouts.save(_mode, dock),
            icon: Icons.save_outlined,
          ),
          for (final m in StageWorkspace.values)
            _MenuNode(
              'Restablecer la pantalla de ${m.label}',
              () => _resetDockFor(m),
              key: 'stage-window-reset-${m.name}',
              icon: Icons.dashboard_customize_outlined,
            ),
        ],
      ]),
      _MenuNode.sub('Ayuda', key: 'stage-menu-help', [
        _MenuNode('Atajos', _showShortcuts, icon: Icons.keyboard_outlined),
      ]),
    ];
  }

  /// Los menús de la ventana (MenuAnchor de «⋯»).
  List<Widget> _materialMenus(List<_MenuNode> nodes, AppPalette palette) => [
    for (final n in nodes)
      if (n.isDivider)
        const Divider(height: 8)
      else if (n.children case final kids?)
        SubmenuButton(
          key: n.key == null ? null : ValueKey<String>(n.key!),
          leadingIcon: n.icon == null ? null : Icon(n.icon, size: 18),
          menuChildren: _materialMenus(kids, palette),
          child: Text(n.label),
        )
      else if (n.checked case final on?)
        CheckboxMenuButton(
          key: n.key == null ? null : ValueKey<String>(n.key!),
          value: on,
          onChanged: n.onTap == null ? null : (_) => n.onTap!(),
          child: Text(n.label),
        )
      else
        MenuItemButton(
          key: n.key == null ? null : ValueKey<String>(n.key!),
          leadingIcon: n.icon == null ? null : Icon(n.icon, size: 18),
          trailingIcon: n.hint == null
              ? null
              : Text(n.hint!, style: AppTypography.caption(palette)),
          onPressed: n.onTap,
          child: Text(n.label),
        ),
  ];

  /// La barra de menús del Mac: el menú de la app (Acerca de, Ocultar,
  /// Salir) y los del estudio. Los atajos los sigue llevando la planta, para
  /// que ⌘A o ⌘Z no se coman los de un campo de texto.
  List<PlatformMenuItem> _platformMenus(List<_MenuNode> nodes) {
    List<PlatformMenuItem> items(List<_MenuNode> list) {
      final groups = <List<PlatformMenuItem>>[[]];
      for (final n in list) {
        if (n.isDivider) {
          groups.add([]);
          continue;
        }
        final label = switch (n.checked) {
          true => '✓ ${n.label}',
          false => '    ${n.label}',
          null => n.label,
        };
        groups.last.add(
          n.children != null
              ? PlatformMenu(label: label, menus: items(n.children!))
              : PlatformMenuItem(label: label, onSelected: n.onTap),
        );
      }
      final full = groups.where((g) => g.isNotEmpty).toList();
      if (full.length == 1) return full.single;
      return [for (final g in full) PlatformMenuItemGroup(members: g)];
    }

    PlatformMenuItem provided(PlatformProvidedMenuItemType type) =>
        PlatformProvidedMenuItem(type: type);
    return [
      PlatformMenu(
        label: 'IRIS',
        menus: [
          if (PlatformProvidedMenuItem.hasMenu(
            PlatformProvidedMenuItemType.about,
          ))
            PlatformMenuItemGroup(
              members: [provided(PlatformProvidedMenuItemType.about)],
            ),
          PlatformMenuItemGroup(
            members: [
              for (final type in const [
                PlatformProvidedMenuItemType.hide,
                PlatformProvidedMenuItemType.hideOtherApplications,
                PlatformProvidedMenuItemType.showAllApplications,
              ])
                if (PlatformProvidedMenuItem.hasMenu(type)) provided(type),
            ],
          ),
          if (PlatformProvidedMenuItem.hasMenu(
            PlatformProvidedMenuItemType.quit,
          ))
            PlatformMenuItemGroup(
              members: [provided(PlatformProvidedMenuItemType.quit)],
            ),
        ],
      ),
      for (final n in nodes)
        if (n.children case final kids?)
          PlatformMenu(label: n.label, menus: items(kids)),
    ];
  }
}

/// Una entrada de los menús del estudio: una acción, una casilla, un
/// submenú o una raya.
class _MenuNode {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  /// El atajo que se enseña a la derecha (solo texto: el atajo de verdad
  /// lo lleva la planta).
  final String? hint;
  final bool? checked;
  final List<_MenuNode>? children;
  final String? key;
  final bool isDivider;

  const _MenuNode(this.label, this.onTap, {this.icon, this.hint, this.key})
    : checked = null,
      children = null,
      isDivider = false;

  const _MenuNode.check(this.label, bool value, this.onTap, {this.key})
    : checked = value,
      icon = null,
      hint = null,
      children = null,
      isDivider = false;

  const _MenuNode.sub(
    this.label,
    List<_MenuNode> this.children, {
    this.icon,
    this.key,
  }) : onTap = null,
       hint = null,
       checked = null,
       isDivider = false;

  const _MenuNode._divider()
    : label = '',
      onTap = null,
      icon = null,
      hint = null,
      checked = null,
      children = null,
      key = null,
      isDivider = true;

  static const divider = _MenuNode._divider();
}
