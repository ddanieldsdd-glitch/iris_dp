part of 'camera_plan_editor.dart';

/// El estudio por debajo de 1100 de ancho (UI.8): el iPad en horizontal y
/// en vertical, Split View y el iPhone. Las mismas pestañas que el dock del
/// Mac, colocadas para el dedo:
/// - en horizontal, un raíl de iconos a la izquierda que abre paneles
///   flotantes (o fijados) y Detalles a la derecha al elegir algo;
/// - en vertical y en el iPhone, el raíl va abajo y los paneles suben
///   como hojas sin tapar del todo la planta.
extension _EditorTouchStudio on _CameraPlanEditorState {
  /// Los paneles que ofrece cada modo en el raíl.
  List<String> get _touchTabs => switch (_mode) {
    StageWorkspace.architecture => const [
      StageTabs.tools,
      StageTabs.scene,
      StageTabs.library,
      StageTabs.details,
    ],
    StageWorkspace.cameraLight => const [
      StageTabs.tools,
      StageTabs.scene,
      StageTabs.shots,
      StageTabs.lights,
      StageTabs.details,
    ],
  };

  /// Detalles se abre solo al elegir algo y se cierra con la X; elegir otra
  /// pieza lo vuelve a abrir.
  bool get _detailsShown {
    final sel = _selected ?? _selectedRoomPanelKey;
    if (_detailsForced) return true;
    return sel != null && !identical(sel, _detailsClosedFor);
  }

  /// La sala elegida cuenta como selección para Detalles.
  Object? get _selectedRoomPanelKey =>
      _selectedRoom != null && _lightScene.roomAt(_selectedRoom!) != null
      ? _selectedRoom
      : null;

  /// Abre o cierra un panel del raíl, o uno de los visores.
  void _toggleTouchTab(String tab) {
    _update(() {
      switch (tab) {
        case StageTabs.view3d || StageTabs.camera:
          if (_touchSingleView) {
            _narrowView = _narrowView == tab ? StageTabs.plan : tab;
          } else {
            _touchSecond = _touchSecond == tab ? null : tab;
          }
        case StageTabs.plan:
          _narrowView = StageTabs.plan;
        case StageTabs.details:
          if (_detailsShown) {
            _detailsForced = false;
            _detailsClosedFor = _selected ?? _selectedRoomPanelKey;
          } else {
            _detailsForced = true;
            _detailsClosedFor = null;
            if (_touchBottom) _touchPanel = null;
          }
        default:
          _touchPanel = _touchPanel == tab ? null : tab;
          // Abajo solo cabe una hoja.
          if (_touchBottom && _touchPanel != null) {
            _detailsForced = false;
            _detailsClosedFor = _selected ?? _selectedRoomPanelKey;
          }
      }
    });
  }

  /// Vuelve a mirar por una cámara desde la tira de planos.
  void _touchLookThrough() {
    if (_touchSingleView) {
      _narrowView = StageTabs.camera;
    } else {
      _touchSecond = StageTabs.camera;
    }
  }

  /// En vertical y en el iPhone, el raíl va abajo.
  bool get _touchBottom {
    final size = MediaQuery.sizeOf(context);
    return size.width < 700 || size.height > size.width;
  }

  /// En el iPhone se ve un visor a la vez.
  bool get _touchSingleView => MediaQuery.sizeOf(context).width < 700;

  Widget _buildTouchStudio(AppPalette palette) {
    final tabs = _studioTabs(palette);
    final bottom = _touchBottom;
    final single = _touchSingleView;
    final railTabs = _touchTabs;
    // Un panel de otro modo se cierra al cambiar de modo.
    if (_touchPanel case final p? when !railTabs.contains(p)) {
      _touchPanel = null;
    }
    final open = {?_touchPanel, if (_detailsShown) StageTabs.details};
    final rail = StageRail(
      tabs: railTabs,
      open: open,
      horizontal: bottom,
      onTap: _toggleTouchTab,
    );

    final views = _touchViews(palette, tabs, bottom: bottom, single: single);
    final panel = _touchPanel;

    Widget panelOf(String tab, {required bool floating}) => StagePanel(
      tab: tab,
      floating: floating,
      pinned: bottom ? null : _touchPinned,
      onPin: bottom || tab == StageTabs.details
          ? null
          : () => _update(() => _touchPinned = !_touchPinned),
      subtitle: tab == StageTabs.details ? _selectedTitle : null,
      onClose: () => _toggleTouchTab(tab),
      child: tabs[tab]!.builder(context),
    );

    if (bottom) {
      final sheet = _detailsShown ? StageTabs.details : panel;
      return Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => Stack(
                children: [
                  Positioned.fill(child: views),
                  if (sheet != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: c.maxHeight * (single ? 0.55 : 0.45),
                      child: panelOf(sheet, floating: true),
                    ),
                ],
              ),
            ),
          ),
          rail,
        ],
      );
    }

    const panelWidth = 288.0;
    return Row(
      children: [
        rail,
        if (panel != null && _touchPinned)
          SizedBox(width: panelWidth, child: panelOf(panel, floating: false)),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: views),
              if (panel != null && !_touchPinned)
                Positioned(
                  left: AppSpacing.sm,
                  top: AppSpacing.sm,
                  bottom: AppSpacing.sm,
                  width: panelWidth,
                  child: panelOf(panel, floating: true),
                ),
            ],
          ),
        ),
        if (_detailsShown)
          Container(
            width: 340,
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: palette.border)),
            ),
            child: panelOf(StageTabs.details, floating: false),
          ),
      ],
    );
  }

  /// El nombre de lo elegido, junto al título de Detalles.
  String? get _selectedTitle {
    final sel = _selected;
    if (sel == null) return _selectedRoomPanelKey == null ? null : 'Sala';
    final label = sel.label;
    return label == null || label.isEmpty ? null : label;
  }

  /// La planta, sola o con el 3D (o «Por la cámara») al lado o debajo, y
  /// el selector de visores encima.
  Widget _touchViews(
    AppPalette palette,
    Map<String, StageDockTab> tabs, {
    required bool bottom,
    required bool single,
  }) {
    final plan = tabs[StageTabs.plan]!.builder(context);
    final Widget body;
    if (single) {
      body = switch (_narrowView) {
        StageTabs.view3d => tabs[StageTabs.view3d]!.builder(context),
        StageTabs.camera => tabs[StageTabs.camera]!.builder(context),
        _ => plan,
      };
    } else if (_touchSecond case final second?) {
      final axis = bottom ? Axis.vertical : Axis.horizontal;
      body = LayoutBuilder(
        builder: (context, c) {
          final total = axis == Axis.horizontal ? c.maxWidth : c.maxHeight;
          final room = total - StageSplitHandle.thickness;
          final first = (room * _touchSplit).clamp(200.0, room - 200.0);
          final children = [
            SizedBox(
              width: axis == Axis.horizontal ? first : null,
              height: axis == Axis.vertical ? first : null,
              child: plan,
            ),
            StageSplitHandle(
              axis: axis,
              onDrag: (d) => _update(
                () => _touchSplit = ((first + d) / room).clamp(0.2, 0.8),
              ),
            ),
            Expanded(child: tabs[second]!.builder(context)),
          ];
          return axis == Axis.horizontal
              ? Row(children: children)
              : Column(children: children);
        },
      );
    } else {
      body = plan;
    }
    return Stack(
      children: [
        Positioned.fill(child: body),
        Positioned(
          right: AppSpacing.sm,
          bottom: AppSpacing.sm,
          child: _ViewSwitcher(
            single: single,
            mode: _mode,
            current: single ? _narrowView : (_touchSecond ?? StageTabs.plan),
            onPick: (tab) => _update(() {
              if (single) {
                _narrowView = tab;
              } else {
                _touchSecond = tab == StageTabs.plan ? null : tab;
              }
            }),
          ),
        ),
      ],
    );
  }
}

/// Planta · 3D · Por la cámara, abajo a la derecha del visor. En el iPhone
/// cambia de visor; en el iPad, qué se ve junto a la planta.
class _ViewSwitcher extends StatelessWidget {
  final bool single;
  final StageWorkspace mode;
  final String current;
  final ValueChanged<String> onPick;

  const _ViewSwitcher({
    required this.single,
    required this.mode,
    required this.current,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final options = [
      (StageTabs.plan, single ? 'Planta' : 'Solo planta'),
      (StageTabs.view3d, single ? '3D' : '+ 3D'),
      if (mode == StageWorkspace.cameraLight)
        (StageTabs.camera, single ? 'Por la cámara' : '+ Por la cámara'),
    ];
    return Material(
      color: palette.surface.withValues(alpha: 0.95),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.medium,
        side: BorderSide(color: palette.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (tab, label) in options)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: TextButton(
                  key: ValueKey('stage-view-$tab'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    backgroundColor: tab == current
                        ? palette.accentMuted
                        : Colors.transparent,
                    foregroundColor: tab == current
                        ? palette.accent
                        : palette.textSecondary,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadius.small,
                    ),
                  ),
                  onPressed: () => onPick(tab),
                  child: Text(label),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
