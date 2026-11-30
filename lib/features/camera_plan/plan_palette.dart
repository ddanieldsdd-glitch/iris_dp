import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'camera_plan_constants.dart';
import 'light_family.dart';
import 'light_symbols.dart';
import 'light/street_lamp.dart';
import 'prop_box.dart';
import 'rig/stage_workspace.dart';

/// Herramienta activa del lienzo.
enum PlanTool {
  /// Seleccionar, mover y girar.
  select,
  wall,
  street,
  relief,

  /// Pared de tela o plástico que cuelga entre dos amarres.
  drape,

  /// Tramo de truss de un punto a otro.
  truss,

  /// Forjado y volumen (AM.2): un rectángulo de esquina a esquina.
  slab,
  volume,

  /// Escalera (AM.6): del arranque hacia donde sube.
  stair,

  /// Barrido (AM.5): un perfil a lo largo de una línea (barandilla,
  /// bordillo, vía, tablero, casco de vagón…).
  sweep,

  /// Línea de sección (AM.6): por dónde cortar para verla de lado.
  section,

  /// Terreno (AM.7): un rectángulo de esquina a esquina que luego se
  /// trabaja con pinceles.
  terrain,
  measure,
}

extension PlanToolInfo on PlanTool {
  String get label => switch (this) {
    PlanTool.select => 'Seleccionar',
    PlanTool.wall => 'Pared',
    PlanTool.street => 'Calle',
    PlanTool.relief => 'Relieve',
    PlanTool.drape => 'Tela',
    PlanTool.truss => 'Truss',
    PlanTool.slab => 'Forjado',
    PlanTool.volume => 'Volumen',
    PlanTool.stair => 'Escalera',
    PlanTool.sweep => 'Barrido',
    PlanTool.section => 'Sección',
    PlanTool.terrain => 'Terreno',
    PlanTool.measure => 'Medir',
  };

  IconData get icon => switch (this) {
    PlanTool.select => Icons.near_me_outlined,
    PlanTool.wall => Icons.horizontal_rule,
    PlanTool.street => Icons.add_road,
    PlanTool.relief => Icons.terrain_outlined,
    PlanTool.drape => Icons.curtains_outlined,
    PlanTool.truss => Icons.view_week_outlined,
    PlanTool.slab => Icons.layers_outlined,
    PlanTool.volume => Icons.view_in_ar_outlined,
    PlanTool.stair => Icons.stairs_outlined,
    PlanTool.sweep => Icons.fence,
    PlanTool.section => Icons.content_cut,
    PlanTool.terrain => Icons.landscape_outlined,
    PlanTool.measure => Icons.straighten,
  };

  /// Las herramientas que dibujan un tramo punto a punto.
  bool get drawsSegment =>
      this == PlanTool.wall ||
      this == PlanTool.street ||
      this == PlanTool.relief ||
      this == PlanTool.drape ||
      this == PlanTool.truss ||
      this == PlanTool.slab ||
      this == PlanTool.volume ||
      this == PlanTool.stair ||
      this == PlanTool.sweep ||
      this == PlanTool.section ||
      this == PlanTool.terrain;
}

/// Paleta fija de la planta: lo que se puede añadir, siempre a la vista.
/// Tocar un elemento lo coloca en el centro de lo que se está viendo.
class PlanPalette extends StatelessWidget {
  final PlanTool tool;
  final ValueChanged<PlanTool> onTool;
  final VoidCallback onAddCamera;
  final VoidCallback onAddActor;

  /// Personajes que ya existen en el proyecto, con su color.
  final List<(String, Color)> cast;
  final void Function(String name, Color color)? onAddCast;

  /// Nombres del reparto que solo propone el guion: aún en ninguna planta.
  final Set<String> scriptProposals;

  /// Grupos del reparto, cada uno con el color de sus sujetos.
  final List<(String, List<Color>)> castGroups;
  final ValueChanged<String>? onAddCastGroup;
  final VoidCallback? onManageCast;
  final ValueChanged<LightType> onAddLight;

  /// Una farola de la calle, de brazo o de báculo (CA.5).
  final ValueChanged<String>? onAddStreetLamp;

  /// Un palio (2×2 a 6×6, con tela de difusión o rebote).
  final VoidCallback? onAddPalio;
  final ValueChanged<PropType> onAddProp;

  /// Un rectángulo con forma: poyete, barra de bar, estantería (CA.7–CA.8).
  final ValueChanged<String>? onAddBox;
  final VoidCallback onAddMeter;

  /// Luces del proyecto, de la pantalla Equipo.
  final List<Light> projectLights;
  final ValueChanged<Light>? onAddCatalogLight;

  /// Todo el catálogo de Equipo.
  final List<Light> catalogLights;

  /// Dar de alta una luz que no está; recibe lo que se buscaba.
  final ValueChanged<String>? onQuickAddLight;
  final ValueChanged<ArchitectureType> onAddArchitecture;

  /// Constructor de nave: nueva, o la de lo seleccionado.
  final VoidCallback? onAddHall;

  /// Lugar tipo (AM.8): casa, edificio, estación, playa…
  final VoidCallback? onAddPlace;

  /// Dónde van paredes y props. `null` si no hay elección.
  final bool? wallsToEnvironment;
  final ValueChanged<bool>? onWallsToEnvironment;

  /// En el estudio (UI.7), solo lo de ese modo: en Arquitectura, dibujar y
  /// la sala; en Cámara y luz, sujetos, luces y grip. Los objetos sueltos
  /// (huecos, atrezzo, muebles) van a la Biblioteca. Sin modo, todo.
  final StageWorkspace? mode;

  /// Las herramientas de dibujo de Cámara y luz.
  static const cameraLightTools = {
    PlanTool.select,
    PlanTool.drape,
    PlanTool.truss,
    PlanTool.measure,
  };

  /// Lo que la Biblioteca ya ofrece: no se repite aquí en el estudio.
  static const libraryArchitecture = {
    ArchitectureType.doorClosed,
    ArchitectureType.doubleDoor,
    // La puerta abierta y las rejas también son objetos (UI.9).
    ArchitectureType.doorOpen,
    ArchitectureType.window,
    ArchitectureType.opening,
    ArchitectureType.prisonBars,
  };

  const PlanPalette({
    super.key,
    required this.tool,
    required this.onTool,
    required this.onAddCamera,
    required this.onAddActor,
    this.cast = const [],
    this.onAddCast,
    this.scriptProposals = const {},
    this.castGroups = const [],
    this.onAddCastGroup,
    this.onManageCast,
    required this.onAddLight,
    this.onAddStreetLamp,
    this.onAddPalio,
    required this.onAddProp,
    this.onAddBox,
    required this.onAddMeter,
    this.projectLights = const [],
    this.onAddCatalogLight,
    this.catalogLights = const [],
    this.onQuickAddLight,
    required this.onAddArchitecture,
    this.onAddHall,
    this.onAddPlace,
    this.wallsToEnvironment,
    this.onWallsToEnvironment,
    this.mode,
  });

  static const double width = 196;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final arch = mode != StageWorkspace.cameraLight;
    final cam = mode != StageWorkspace.architecture;
    final studio = mode != null;

    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, AppSpacing.md, 4, 6),
      child: Text(
        text,
        style: AppTypography.caption(palette).copyWith(
          color: palette.accent,
          letterSpacing: 1.4,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    // 48 de alto: se toca bien con el dedo (UI.8).
    Widget grid(List<Widget> children) => GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        mainAxisExtent: 48,
      ),
      children: children,
    );

    return Container(
      width: studio ? null : width,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, AppSpacing.lg),
        children: [
          header('HERRAMIENTAS'),
          grid([
            // «Relieve» ya no se ofrece: las alturas se ponen con colinas.
            for (final t in PlanTool.values)
              if (t != PlanTool.relief &&
                  (arch || cameraLightTools.contains(t)))
                _PaletteButton(
                  icon: Icon(t.icon, size: 16),
                  label: t.label,
                  selected: t == tool,
                  tooltip: t.label,
                  onTap: () => onTool(t),
                ),
            // El fotómetro, junto a Medir: ya no lleva sección propia (UI.9).
            if (cam)
              _PaletteButton(
                icon: const Icon(Icons.speed_outlined, size: 16),
                label: 'Fotómetro',
                onTap: onAddMeter,
              ),
          ]),
          if (cam) ...[
            // En Cámara y luz, lo primero son las luces; el reparto, plegado
            // si es largo, va después (UI.9).
            header('LUCES'),
            PlanLightBrowser(
              projectLights: projectLights,
              catalogLights: catalogLights,
              onAddLight: onAddLight,
              onAddStreetLamp: onAddStreetLamp,
              onAddCatalogLight: onAddCatalogLight,
              onQuickAdd: onQuickAddLight,
            ),
            header('SUJETOS'),
            grid([
              _PaletteButton(
                icon: const Icon(Icons.person_outline, size: 16),
                label: 'Actor',
                onTap: onAddActor,
              ),
              _PaletteButton(
                icon: const Icon(Icons.videocam_outlined, size: 16),
                label: 'Cámara',
                onTap: onAddCamera,
              ),
            ]),
            if (cast.isNotEmpty ||
                castGroups.isNotEmpty ||
                onManageCast != null)
              _CastSection(
                cast: cast,
                castGroups: castGroups,
                scriptProposals: scriptProposals,
                onManageCast: onManageCast,
                onAddCast: onAddCast,
                onAddCastGroup: onAddCastGroup,
              ),
            for (final (title, types) in const [
              ('GRIP · CORTA', [LightType.flag, LightType.cutter]),
              (
                'GRIP · DIFUNDE Y FILTRA',
                [LightType.diffusionFrame, LightType.net, LightType.gel],
              ),
              ('GRIP · REBOTA', [LightType.bounce]),
              ('SOPORTE Y CORRIENTE', [LightType.cStand, LightType.generator]),
            ]) ...[
              header(title),
              grid([
                for (final type in types)
                  _PaletteButton(
                    icon: LightSymbolPreview(type: type, size: 20),
                    label: type.label,
                    onTap: () => onAddLight(type),
                  ),
                // El palio, entre lo que difunde: lleva tela o rebote.
                if (onAddPalio != null && types.contains(LightType.net))
                  _PaletteButton(
                    icon: const Icon(Icons.crop_square, size: 18),
                    label: 'Palio',
                    tooltip:
                        'Palio de 2×2 a 6×6 con tela de difusión o rebote '
                        '(Grid Cloth, seda, Cinebounce…)',
                    onTap: onAddPalio!,
                  ),
              ]),
            ],
          ],
          if (arch) ...[
            header('SALA'),
            if (wallsToEnvironment != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                  segments: const [
                    ButtonSegment(value: false, label: Text('Al set')),
                    ButtonSegment(value: true, label: Text('Al entorno')),
                  ],
                  selected: {wallsToEnvironment!},
                  onSelectionChanged: (v) =>
                      onWallsToEnvironment?.call(v.first),
                ),
              ),
            grid([
              if (onAddHall != null)
                _PaletteButton(
                  icon: const Icon(Icons.warehouse_outlined, size: 16),
                  label: 'Nave',
                  tooltip:
                      'Constructor de nave: medidas, cubierta, pilares y truss',
                  onTap: onAddHall!,
                ),
              if (onAddPlace != null)
                _PaletteButton(
                  icon: const Icon(Icons.location_city_outlined, size: 16),
                  label: 'Lugar tipo',
                  tooltip:
                      'Lugar tipo: casa, habitación, edificio, puente, estación, '
                      'vagón, montaña o playa',
                  onTap: onAddPlace!,
                ),
              // La pared se dibuja punto a punto con su herramienta: la pieza
              // suelta de tamaño fijo ya no se ofrece.
              for (final type in ArchitectureType.values)
                if (type != ArchitectureType.wall &&
                    !(studio && libraryArchitecture.contains(type)))
                  _PaletteButton(
                    icon: Icon(type.icon, size: 16),
                    label: type.label,
                    onTap: () => onAddArchitecture(type),
                  ),
              if (!studio)
                for (final type in PropType.values)
                  if (type != PropType.meter)
                    _PaletteButton(
                      icon: Icon(type.icon, size: 16),
                      label: type.label,
                      onTap: () => onAddProp(type),
                    ),
              if (onAddBox != null && !studio)
                for (final (name, shape, _, _, _, _) in PropBox.presets)
                  if (shape != PropBox.box)
                    _PaletteButton(
                      icon: Icon(switch (shape) {
                        PropBox.bar => Icons.local_bar_outlined,
                        PropBox.shelf => Icons.shelves,
                        _ => Icons.crop_square,
                      }, size: 16),
                      label: name,
                      onTap: () => onAddBox!(shape),
                    ),
            ]),
          ],
        ],
      ),
    );
  }
}

/// El reparto en Herramientas (UI.9): plegado si son más de seis, y en
/// chips que se reparten en filas.
class _CastSection extends StatefulWidget {
  final List<(String, Color)> cast;
  final List<(String, List<Color>)> castGroups;
  final Set<String> scriptProposals;
  final VoidCallback? onManageCast;
  final void Function(String name, Color color)? onAddCast;
  final ValueChanged<String>? onAddCastGroup;

  const _CastSection({
    required this.cast,
    required this.castGroups,
    required this.scriptProposals,
    required this.onManageCast,
    required this.onAddCast,
    required this.onAddCastGroup,
  });

  /// Con más, empieza plegado.
  static const foldAbove = 6;

  @override
  State<_CastSection> createState() => _CastSectionState();
}

class _CastSectionState extends State<_CastSection> {
  late bool _open =
      widget.cast.length + widget.castGroups.length <= _CastSection.foldAbove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = widget.cast.length + widget.castGroups.length;
    Widget chip(Widget dot, String label, String tip, VoidCallback onTap) =>
        Tooltip(
          message: tip,
          waitDuration: const Duration(milliseconds: 600),
          child: Material(
            color: palette.surfaceElevated,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    dot,
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: AppTypography.caption(
                        palette,
                      ).copyWith(color: palette.textPrimary, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextButton.icon(
                key: const ValueKey('palette-cast-toggle'),
                style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  minimumSize: const Size(0, 44),
                ),
                onPressed: count == 0
                    ? null
                    : () => setState(() => _open = !_open),
                icon: Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                ),
                label: Text(count == 0 ? 'Reparto' : 'Reparto · $count'),
              ),
            ),
            if (widget.onManageCast case final manage?)
              IconButton(
                key: const ValueKey('palette-cast-manage'),
                tooltip: 'Gestionar el reparto',
                icon: const Icon(Icons.groups_outlined, size: 18),
                onPressed: manage,
              ),
          ],
        ),
        if (_open && count > 0)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (name, colors) in widget.castGroups)
                chip(
                  _GroupDots(colors: colors),
                  name,
                  'Colocar el grupo $name',
                  () => widget.onAddCastGroup?.call(name),
                ),
              // Cada personaje vuelve con su nombre y su color. Los que solo
              // propone el guion van con el círculo hueco.
              for (final (name, color) in widget.cast)
                chip(
                  widget.scriptProposals.contains(name)
                      ? _HollowDot(color: color)
                      : CircleAvatar(backgroundColor: color, radius: 6),
                  name,
                  widget.scriptProposals.contains(name)
                      ? 'Propuesto por el guion. Añadir a $name'
                      : 'Añadir a $name',
                  () => widget.onAddCast?.call(name, color),
                ),
            ],
          ),
      ],
    );
  }
}

class _HollowDot extends StatelessWidget {
  final Color color;

  const _HollowDot({required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: 12,
    height: 12,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: color, width: 2),
    ),
  );
}

/// Los colores de un grupo, hasta tres.
class _GroupDots extends StatelessWidget {
  final List<Color> colors;

  const _GroupDots({required this.colors});

  @override
  Widget build(BuildContext context) {
    if (colors.isEmpty) return const Icon(Icons.group_outlined, size: 16);
    final shown = colors.take(3).toList();
    return SizedBox(
      width: 12 + (shown.length - 1) * 6,
      height: 12,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * 6,
              child: CircleAvatar(backgroundColor: shown[i], radius: 6),
            ),
        ],
      ),
    );
  }
}

class _PaletteButton extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final String? tooltip;

  const _PaletteButton({
    this.selected = false,
    this.tooltip,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: tooltip ?? 'Añadir $label',
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        color: selected
            ? palette.accent.withValues(alpha: 0.28)
            : palette.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                IconTheme(
                  data: IconThemeData(color: palette.textSecondary),
                  child: icon,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: palette.textPrimary, fontSize: 11),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Las luces de la paleta, por familias: LED, HMI, tungsteno… Dentro de
/// cada una, sus tipos; y en cada tipo, primero las del proyecto, luego
/// la genérica y, al desplegar, las del catálogo de Equipo.
class PlanLightBrowser extends StatefulWidget {
  final List<Light> projectLights;
  final List<Light> catalogLights;
  final ValueChanged<LightType> onAddLight;
  final ValueChanged<String>? onAddStreetLamp;
  final ValueChanged<Light>? onAddCatalogLight;
  final ValueChanged<String>? onQuickAdd;

  const PlanLightBrowser({
    super.key,
    required this.projectLights,
    required this.catalogLights,
    required this.onAddLight,
    this.onAddStreetLamp,
    this.onAddCatalogLight,
    this.onQuickAdd,
  });

  @override
  State<PlanLightBrowser> createState() => _PlanLightBrowserState();
}

class _PlanLightBrowserState extends State<PlanLightBrowser> {
  final _openFamilies = <LightFamily>{};
  final _openGroups = <String>{};
  final _openBrands = <String>{};

  static List<String> brandsOf(List<Light> lights) =>
      {for (final l in lights) l.brand}.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  String _query = '';

  static String _nameOf(Light l) => '${l.brand} ${l.model}';

  /// El catálogo trae aparatos repetidos: uno por nombre.
  List<Light> _unique(Iterable<Light> lights) {
    final seen = <String>{};
    return [
      for (final l in lights)
        if (seen.add(_nameOf(l).toLowerCase())) l,
    ]..sort((a, b) => _nameOf(a).compareTo(_nameOf(b)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final projectIds = {for (final l in widget.projectLights) l.id};
    final project = _unique(widget.projectLights);
    final catalog = _unique(
      widget.catalogLights.where((l) => !projectIds.contains(l.id)),
    );
    final q = _query.trim().toLowerCase();

    Widget fixture(
      Light light, {
      required bool inProject,
      bool short = false,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SizedBox(
        height: 34,
        child: _PaletteButton(
          icon: Icon(
            inProject ? Icons.star_rounded : Icons.wb_incandescent_outlined,
            size: 15,
            color: inProject ? palette.accent : null,
          ),
          // Bajo su marca, basta el modelo.
          label: short ? light.model : _nameOf(light),
          tooltip:
              '${_nameOf(light)} · ${light.powerW} W'
              '${inProject ? ' · en el proyecto' : ''}',
          onTap: () => widget.onAddCatalogLight?.call(light),
        ),
      ),
    );

    Widget generic(LightType type, String name) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SizedBox(
        height: 34,
        child: _PaletteButton(
          icon: LightSymbolPreview(type: type, size: 18),
          label: name,
          tooltip: 'Añadir $name (genérica)',
          onTap: () => switch (StreetLamp.styleForName(name)) {
            final style? when widget.onAddStreetLamp != null =>
              widget.onAddStreetLamp!(style),
            _ => widget.onAddLight(type),
          },
        ),
      ),
    );

    final search = Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: TextField(
        style: AppTypography.caption(
          palette,
        ).copyWith(color: palette.textPrimary),
        decoration: const InputDecoration(
          isDense: true,
          prefixIcon: Icon(Icons.search, size: 16),
          prefixIconConstraints: BoxConstraints(minWidth: 28),
          hintText: 'Buscar luz…',
        ),
        onChanged: (v) => setState(() => _query = v),
      ),
    );

    final quickAdd = widget.onQuickAdd == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: SizedBox(
              height: 34,
              child: _PaletteButton(
                icon: const Icon(Icons.add_circle_outline, size: 15),
                label: q.isEmpty
                    ? 'Nueva luz…'
                    : 'Dar de alta «${_query.trim()}»',
                tooltip:
                    'Una luz que no está en el catálogo: formato, marca, '
                    'modelo, color y vatios',
                onTap: () => widget.onQuickAdd!(_query.trim()),
              ),
            ),
          );

    if (q.isNotEmpty) {
      final found = [
        ...project.where((l) => _nameOf(l).toLowerCase().contains(q)),
        ...catalog.where((l) => _nameOf(l).toLowerCase().contains(q)),
      ];
      final generics = [
        for (final group in kLightGroups)
          for (final (type, name) in group.generics)
            if (name.toLowerCase().contains(q)) (type, name),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          search,
          for (final (type, name) in generics) generic(type, name),
          for (final light in found.take(40))
            fixture(light, inProject: projectIds.contains(light.id)),
          if (found.isEmpty && generics.isEmpty)
            Text(
              'Nada con ese nombre.',
              style: AppTypography.caption(
                palette,
              ).copyWith(color: palette.textTertiary),
            ),
          ?quickAdd,
        ],
      );
    }

    Widget row({
      required String label,
      required int count,
      required bool open,
      required VoidCallback onTap,
      bool sub = false,
    }) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: EdgeInsets.fromLTRB(sub ? 10 : 2, 6, 2, 6),
        child: Row(
          children: [
            Icon(
              open ? Icons.expand_more : Icons.chevron_right,
              size: 16,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Text(
                label,
                style: AppTypography.caption(palette).copyWith(
                  color: sub ? palette.textSecondary : palette.textPrimary,
                  fontWeight: sub ? FontWeight.w500 : FontWeight.w700,
                  fontSize: sub ? 11 : 12,
                ),
              ),
            ),
            if (count > 0)
              Text(
                '$count',
                style: AppTypography.caption(
                  palette,
                ).copyWith(color: palette.textTertiary, fontSize: 10),
              ),
          ],
        ),
      ),
    );

    final children = <Widget>[search, ?quickAdd];
    for (final family in LightFamily.values) {
      final groups = kLightGroups.where((g) => g.family == family).toList();
      bool inFamily(Light l) =>
          lightGroupForCatalogType(l.lightType).family == family;
      final familyOpen = _openFamilies.contains(family);
      children.add(
        row(
          label: family.label,
          count:
              project.where(inFamily).length + catalog.where(inFamily).length,
          open: familyOpen,
          onTap: () => setState(() {
            if (!_openFamilies.remove(family)) _openFamilies.add(family);
          }),
        ),
      );
      if (!familyOpen) continue;
      for (final group in groups) {
        bool inGroup(Light l) =>
            lightGroupForCatalogType(l.lightType).id == group.id;
        final mine = project.where(inGroup).toList();
        final others = catalog.where(inGroup).toList();
        final groupOpen = _openGroups.contains(group.id);
        // Con un solo tipo en la familia, sobra el segundo nivel.
        if (groups.length > 1) {
          children.add(
            row(
              label: group.name,
              count: mine.length + others.length,
              open: groupOpen,
              sub: true,
              onTap: () => setState(() {
                if (!_openGroups.remove(group.id)) _openGroups.add(group.id);
              }),
            ),
          );
        }
        if (groups.length > 1 && !groupOpen) continue;
        children.add(
          Padding(
            padding: EdgeInsets.only(left: groups.length > 1 ? 12 : 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final light in mine) fixture(light, inProject: true),
                for (final (type, name) in group.generics) generic(type, name),
                // El catálogo, por marcas: ARRI, Aputure…
                for (final brand in brandsOf(others)) ...[
                  row(
                    label: brand,
                    count: others.where((l) => l.brand == brand).length,
                    open: _openBrands.contains('${group.id}|$brand'),
                    sub: true,
                    onTap: () => setState(() {
                      final key = '${group.id}|$brand';
                      if (!_openBrands.remove(key)) _openBrands.add(key);
                    }),
                  ),
                  if (_openBrands.contains('${group.id}|$brand'))
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final light in others)
                            if (light.brand == brand)
                              fixture(light, inProject: false, short: true),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}
