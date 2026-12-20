import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/navigation/route_observer.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/export_file_saver.dart';
import '../../core/utils/share_origin.dart';
import '../../core/widgets/app_snackbar.dart';
import '../luka_export/luka_manifest_service.dart';
import '../optics_lab/optics_lab_screen.dart';
import '../storage_calculator/storage_calculator_screen.dart';
import 'equipment_detail_screen.dart';
import 'equipment_spec_helpers.dart';
import 'material/material_tab.dart';
import 'rentals/rentals_tab.dart';
import 'widgets/light_quick_add_sheet.dart';
import 'services/catalog_sync_service.dart';
import 'services/equipment_spreadsheet_service.dart';
import '../../shared/equipment/official_catalog_import.dart';
import '../../shared/equipment/project_equipment_roles.dart';
import 'widgets/equipment_brand_grouped_list.dart';
import 'widgets/project_camera_roster_bar.dart';
import 'widgets/equipment_import_sheet.dart';
import 'widgets/lens_set_grouped_list.dart';
import '../notebooks/notebook_entry.dart';
import '../notebooks/notebook_models.dart';

class EquipmentScreen extends ConsumerStatefulWidget {
  final int projectId;

  const EquipmentScreen({super.key, required this.projectId});

  @override
  ConsumerState<EquipmentScreen> createState() => _EquipmentScreenState();
}

class _EquipmentScreenState extends ConsumerState<EquipmentScreen>
    with SingleTickerProviderStateMixin, RouteAware {
  static const _labTabIndex = 5;

  late final TabController _tabs;
  final _labKey = GlobalKey<OpticsLabScreenState>();
  String? _syncMessage;
  String? _cameraFilter;
  String? _lensFilter;
  String? _lightFilter;
  bool _vintageOnly = false;
  bool _lukaOnly = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 7, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureCatalog());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _tabs.dispose();
    super.dispose();
  }

  @override
  void didPopNext() {
    if (_tabs.index == _labTabIndex) {
      _labKey.currentState?.reload();
    }
  }

  Future<void> _ensureCatalog() async {
    final db = ref.read(databaseProvider);
    // Solo reimporta si cambió la versión del catálogo embebido: así no se
    // pisa lo importado después (catálogo oficial o remoto).
    final result = await CatalogSyncService(db).importEmbeddedCatalog();
    await LukaManifestService(db).recordSyncCheck();
    if (mounted) setState(() => _syncMessage = result.message);
  }

  Future<void> _checkRemote() async {
    final db = ref.read(databaseProvider);
    final result = await CatalogSyncService(db).checkRemoteUpdates();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message ?? 'Sin cambios')),
      );
    }
  }

  Future<void> _exportEquipmentList() async {
    final db = ref.read(databaseProvider);
    final project = await db.getProject(widget.projectId);
    final projectSlug = (project?.name ?? 'proyecto')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_');
    final fileName = 'equipo_${projectSlug}_${DateTime.now().millisecondsSinceEpoch}.xlsx';

    try {
      final bytes = await EquipmentSpreadsheetService(db).exportProjectEquipment(
        projectId: widget.projectId,
        projectName: project?.name,
      );

      final savedPath = await ExportFileSaver.saveBytes(
        dialogTitle: 'Exportar lista de equipo',
        fileName: fileName,
        extension: 'xlsx',
        bytes: bytes,
      );

      if (!mounted) return;

      if (savedPath != null) {
        AppSnackBar.show(context, 'Lista exportada');
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(context, 'Error al exportar: $e', isError: true);
      }
    }
  }

  Future<void> _importEquipmentList() async {
    try {
      final result = await UserFilePicker.pickFiles(
        dialogTitle: 'Importar lista de equipo',
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final bytes = file.bytes ?? await File(file.path!).readAsBytes();
      final db = ref.read(databaseProvider);
      final service = EquipmentSpreadsheetService(db);
      final data = service.parseBytes(bytes);

      if (!mounted) return;

      final preview = await service.buildPreview(
        projectId: widget.projectId,
        data: data,
      );

      if (!mounted) return;

      final applied = await showEquipmentImportSheet(
        context,
        preview: preview,
        onApply: () => service.applyImport(
          projectId: widget.projectId,
          data: data,
        ),
      );

      if (applied == true && mounted) {
        AppSnackBar.show(context, 'Lista de equipo actualizada');
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(context, 'Error al importar: $e', isError: true);
      }
    }
  }

  Future<void> _shareExportedTemplate() async {
    final db = ref.read(databaseProvider);
    try {
      final bytes = await EquipmentSpreadsheetService(db).exportProjectEquipment(
        projectId: widget.projectId,
      );
      final dir = await Directory.systemTemp.createTemp('iris_equipo_');
      final file = File('${dir.path}/equipo_proyecto.xlsx');
      await file.writeAsBytes(bytes);
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'Lista de equipo IRIS',
        sharePositionOrigin: mounted ? shareOrigin(context) : shareOrigin(),
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(context, 'Error al compartir: $e', isError: true);
      }
    }
  }

  /// Catálogo oficial (Cámaras+modos / Ópticas / Luces) ≠ lista de equipo del proyecto.
  Future<void> _importOfficialCatalog() async {
    try {
      final picked = await UserFilePicker.pickFiles(
        dialogTitle: 'Catálogo oficial (JSON v1.7)',
        type: FileType.custom,
        allowedExtensions: ['json'],
        allowMultiple: true,
      );
      if (picked == null || picked.files.isEmpty) return;

      final files = <({String name, String content})>[];
      for (final file in picked.files) {
        final bytes = file.bytes ??
            (file.path != null ? await File(file.path!).readAsBytes() : null);
        if (bytes == null) continue;
        files.add((name: file.name, content: utf8.decode(bytes)));
      }
      if (files.isEmpty) {
        if (mounted) {
          AppSnackBar.show(context, 'No se pudo leer el archivo', isError: true);
        }
        return;
      }

      final db = ref.read(databaseProvider);
      final summary = await importOfficialCatalogJsonFiles(db, files);
      if (!mounted) return;
      setState(() => _syncMessage = summary.snackMessage);
      AppSnackBar.show(
        context,
        summary.snackMessage,
        isError: !summary.ok,
      );
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(context, 'Error al importar catálogo: $e', isError: true);
      }
    }
  }

  Widget _filterBar(AppPalette palette, List<String> chips, String? value, ValueChanged<String?> onChanged) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
      child: Row(
        children: [
          FilterChip(
            label: const Text('Vintage'),
            selected: _vintageOnly,
            onSelected: (v) => setState(() => _vintageOnly = v),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('LUKA'),
            selected: _lukaOnly,
            onSelected: (v) => setState(() => _lukaOnly = v),
          ),
          const SizedBox(width: 8),
          ...chips.map((c) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: Text(c),
                  selected: value == c,
                  onSelected: (sel) => onChanged(sel ? c : null),
                ),
              )),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final db = ref.watch(databaseProvider);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text('Equipo', style: AppTypography.titleMedium(palette)),
        actions: [
          NotebookButton(
            projectId: widget.projectId,
            place: const NotebookPlace(area: NotebookArea.gear),
            title: NotebookArea.gear.label,
          ),
          IconButton(
            tooltip: 'Buscar actualizaciones de catálogo',
            icon: const Icon(Icons.cloud_download_outlined),
            onPressed: _checkRemote,
          ),
          PopupMenuButton<String>(
            tooltip: 'Importar / exportar',
            onSelected: (value) {
              switch (value) {
                case 'export':
                  _exportEquipmentList();
                case 'import':
                  _importEquipmentList();
                case 'import_catalog':
                  _importOfficialCatalog();
                case 'share':
                  _shareExportedTemplate();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'export',
                child: ListTile(
                  leading: Icon(Icons.upload_file_outlined),
                  title: Text('Exportar lista a Excel'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'import',
                child: ListTile(
                  leading: Icon(Icons.download_outlined),
                  title: Text('Importar lista desde Excel'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'import_catalog',
                child: ListTile(
                  leading: Icon(Icons.library_add_outlined),
                  title: Text('Importar catálogo oficial (JSON)'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: 'share',
                child: ListTile(
                  leading: Icon(Icons.share_outlined),
                  title: Text('Compartir lista'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          labelColor: palette.accent,
          unselectedLabelColor: palette.textSecondary,
          indicatorColor: palette.accent,
          isScrollable: true,
          tabs: [
            const Tab(text: 'Material'),
            const Tab(text: 'Reservas'),
            const Tab(text: 'Cámaras'),
            const Tab(text: 'Ópticas'),
            const Tab(text: 'Luces'),
            const Tab(text: 'Laboratorio óptico'),
            Tab(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Almacenamiento'),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.construction,
                    size: 14,
                    color: palette.warning,
                    semanticLabel: 'En desarrollo',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (_syncMessage != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm,
              ),
              color: palette.surfaceElevated,
              child: Text(_syncMessage!, style: AppTypography.caption(palette)),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                MaterialTab(projectId: widget.projectId),
                RentalsTab(projectId: widget.projectId),
                StreamBuilder<List<Camera>>(
                  stream: db.watchAllCameras(),
                  builder: (context, snap) {
                    final items = snap.data ?? [];
                    final mounts = items.map((c) => c.mountType).whereType<String>().toSet().toList()..sort();
                    return Column(
                      children: [
                        _filterBar(palette, mounts, _cameraFilter, (v) => setState(() => _cameraFilter = v)),
                        Expanded(
                          child: StreamBuilder<VisualBible?>(
                            stream: db.watchVisualBibleForProject(widget.projectId),
                            builder: (context, bibleSnap) {
                              final primaryCameraId =
                                  bibleSnap.data?.primaryCameraId;
                              return StreamBuilder<List<ProjectEquipmentData>>(
                                stream: db.watchProjectEquipment(widget.projectId),
                                builder: (context, assignSnap) {
                                  final assigned = assignSnap.data ?? [];
                                  final assignedIds = assigned
                                      .where((a) => a.equipmentType == 'camera')
                                      .map((a) => a.equipmentId)
                                      .toSet();
                                  final assignedCameras = assigned
                                      .where((a) => a.equipmentType == 'camera')
                                      .map(
                                        (a) => items
                                            .where((c) => c.id == a.equipmentId)
                                            .firstOrNull,
                                      )
                                      .whereType<Camera>()
                                      .toList();
                                  final customIds =
                                      items.where((c) => c.isCustom).map((c) => c.id).toSet();
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          AppSpacing.lg,
                                          AppSpacing.sm,
                                          AppSpacing.lg,
                                          0,
                                        ),
                                        child: ProjectCameraRosterBar(
                                          db: db,
                                          projectId: widget.projectId,
                                          activeCameraId: primaryCameraId,
                                          palette: palette,
                                        ),
                                      ),
                                      Expanded(
                                        child: EquipmentBrandGroupedList<Camera>(
                                          items: items,
                                          assignedIds: assignedIds,
                                          customIds: customIds,
                                          activeFilter: _cameraFilter,
                                          vintageOnly: _vintageOnly,
                                          lukaOnly: _lukaOnly,
                                          idOf: (c) => c.id,
                                          brandOf: (c) => c.brand,
                                          seriesOf: (c) => c.series,
                                          titleOf: (c) => '${c.brand} ${c.model}',
                                          subtitleOf: cameraListSubtitle,
                                          filterOf: (c) => c.mountType,
                                          projectRoleLabel: (c) {
                                            if (!assignedIds.contains(c.id)) {
                                              return null;
                                            }
                                            return ProjectEquipmentRoles
                                                .cameraRoleLabel(
                                              cameraId: c.id,
                                              primaryCameraId: primaryCameraId,
                                              assignedInOrder: assignedCameras,
                                            );
                                          },
                                          onTap: (c) => _openDetail(
                                            context,
                                            'camera',
                                            c.id,
                                          ),
                                          onToggleAssign: (c) =>
                                              _toggleAssign(
                                            db,
                                            'camera',
                                            c.id,
                                            assignedIds.contains(c.id),
                                            assigned,
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
                StreamBuilder<List<Lense>>(
                  stream: db.watchAllLenses(),
                  builder: (context, snap) {
                    final items = snap.data ?? [];
                    final coverages = items.map((l) => l.formatCoverage).toSet().toList()..sort();
                    return Column(
                      children: [
                        _filterBar(palette, coverages, _lensFilter, (v) => setState(() => _lensFilter = v)),
                        Expanded(
                          child: StreamBuilder<List<ProjectEquipmentData>>(
                            stream: db.watchProjectEquipment(widget.projectId),
                            builder: (context, assignSnap) {
                              final assigned = assignSnap.data ?? [];
                              final assignedIds = assigned
                                  .where((a) => a.equipmentType == 'lens')
                                  .map((a) => a.equipmentId)
                                  .toSet();
                              final customIds = items.where((l) => l.isCustom).map((l) => l.id).toSet();
                              return LensSetGroupedList(
                                items: items,
                                assignedIds: assignedIds,
                                customIds: customIds,
                                activeFilter: _lensFilter,
                                vintageOnly: _vintageOnly,
                                lukaOnly: _lukaOnly,
                                onTap: (l) => _openDetail(context, 'lens', l.id),
                                onToggleAssign: (l) => _toggleAssign(db, 'lens', l.id, assignedIds.contains(l.id), assigned),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
                StreamBuilder<List<Light>>(
                  stream: db.watchAllLights(),
                  builder: (context, snap) {
                    final items = snap.data ?? [];
                    final types = items.map(lightKindLabel).toSet().toList()..sort();
                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              icon: const Icon(Icons.add_circle_outline, size: 18),
                              label: const Text('Nueva luz que no está en el catálogo'),
                              onPressed: () => _quickAddLight(db),
                            ),
                          ),
                        ),
                        _filterBar(palette, types, _lightFilter, (v) => setState(() => _lightFilter = v)),
                        Expanded(
                          child: StreamBuilder<List<ProjectEquipmentData>>(
                            stream: db.watchProjectEquipment(widget.projectId),
                            builder: (context, assignSnap) {
                              final assigned = assignSnap.data ?? [];
                              final assignedIds = assigned
                                  .where((a) => a.equipmentType == 'light')
                                  .map((a) => a.equipmentId)
                                  .toSet();
                              final customIds = items.where((l) => l.isCustom).map((l) => l.id).toSet();
                              return EquipmentBrandGroupedList<Light>(
                                items: items,
                                assignedIds: assignedIds,
                                customIds: customIds,
                                activeFilter: _lightFilter,
                                vintageOnly: _vintageOnly,
                                lukaOnly: _lukaOnly,
                                idOf: (l) => l.id,
                                brandOf: (l) => l.brand,
                                seriesOf: (l) => l.series,
                                titleOf: (l) => '${l.brand} ${l.model}',
                                subtitleOf: lightListSubtitle,
                                filterOf: lightKindLabel,
                                trailingBuilder: (l) => l.isLukaCompatible
                                    ? _LukaBadge(palette: palette)
                                    : null,
                                onTap: (l) => _openDetail(context, 'light', l.id),
                                onToggleAssign: (l) => _toggleAssign(db, 'light', l.id, assignedIds.contains(l.id), assigned),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
                OpticsLabScreen(
                  key: _labKey,
                  projectId: widget.projectId,
                  showSaveToBible: true,
                  embedded: true,
                ),
                StorageCalculatorScreen(projectId: widget.projectId),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openDetail(BuildContext context, String type, int id) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EquipmentDetailScreen(
          projectId: widget.projectId,
          equipmentType: type,
          equipmentId: id,
        ),
      ),
    );
  }

  /// Alta rápida de una luz: queda en el catálogo, pendiente de
  /// configurar, y entra en el proyecto.
  Future<void> _quickAddLight(AppDatabase db) async {
    final light = await showLightQuickAdd(
      context,
      confirmLabel: 'Añadir al proyecto',
    );
    if (light == null || !mounted) return;
    final assigned = await db.getProjectEquipment(widget.projectId);
    final already = assigned.any(
      (a) => a.equipmentType == 'light' && a.equipmentId == light.id,
    );
    if (!already) {
      await _toggleAssign(db, 'light', light.id, false, assigned);
    }
    if (!mounted) return;
    AppSnackBar.show(
      context,
      '${light.brand} ${light.model} en el proyecto, pendiente de configurar.',
    );
  }

  Future<void> _toggleAssign(
    AppDatabase db,
    String type,
    int id,
    bool inProject,
    List<ProjectEquipmentData> assigned,
  ) async {
    if (inProject) {
      final row = assigned.firstWhere(
        (a) => a.equipmentType == type && a.equipmentId == id,
      );
      await db.unassignProjectEquipment(row.id);
      await db.maybeReconcilePrimaryOnEquipmentUnassign(
        projectId: widget.projectId,
        equipmentType: type,
        equipmentId: id,
      );
    } else {
      await db.assignEquipmentToProject(
        projectId: widget.projectId,
        equipmentType: type,
        equipmentId: id,
      );
      await db.maybePromotePrimaryOnEquipmentAssign(
        projectId: widget.projectId,
        equipmentType: type,
        equipmentId: id,
      );
    }
    // El equipo del proyecto viaja con él: que se suba.
    await db.touchProjectContent(widget.projectId);
  }
}

class _LukaBadge extends StatelessWidget {
  final AppPalette palette;

  const _LukaBadge({required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'LUKA',
        style: AppTypography.caption(palette).copyWith(
          color: palette.accent,
          fontWeight: FontWeight.w700,
          fontSize: 10,
        ),
      ),
    );
  }
}
