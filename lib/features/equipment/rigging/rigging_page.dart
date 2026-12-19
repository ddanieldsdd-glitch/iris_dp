import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/rig_plan_queries.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/share_origin.dart';
import '../../../core/utils/user_error.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../camera_plan/plan_data.dart';
import '../../camera_plan/rig/plan_scene3d.dart';
import '../../export_center/export_runner.dart';
import '../material/material_tab.dart';
import 'rig_adjust_sheet.dart';
import 'rig_plan.dart';
import 'rig_plan_export.dart';
import 'rig_steps_panel.dart';
import 'rig_view.dart';

/// Montajes por pasos: la animación en 3D, con su explicación al lado, para
/// contársela al equipo.
class RiggingPage extends ConsumerStatefulWidget {
  final int projectId;

  const RiggingPage({super.key, required this.projectId});

  static Future<void> open(BuildContext context, int projectId) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RiggingPage(projectId: projectId),
        ),
      );

  @override
  ConsumerState<RiggingPage> createState() => _RiggingPageState();
}

class _RiggingPageState extends ConsumerState<RiggingPage> {
  late final AppDatabase _db = ref.read(databaseProvider);
  final _view = RigViewController();
  StreamSubscription<List<RigPlanRow>>? _sub;
  Timer? _save;

  List<RigPlanRow>? _rows;
  String? _uid;

  /// Lo que se ve: manda sobre la base mientras se ajusta.
  RigPlan? _plan;
  Map<String, dynamic>? _scene;
  String? _sceneOf;
  bool _adjusting = false;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _sub = _db.watchRigPlans(widget.projectId).listen(_onRows);
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_save?.isActive ?? false) {
      _save!.cancel();
      unawaited(_write());
    }
    _view.dispose();
    super.dispose();
  }

  void _onRows(List<RigPlanRow> rows) {
    if (!mounted) return;
    final current = rows.where((r) => r.uid == _uid).firstOrNull;
    setState(() {
      _rows = rows;
      // Con un cambio aún sin guardar, lo de la pantalla es lo último.
      if (current != null && (_save?.isActive ?? false)) return;
      final row = current ?? rows.firstOrNull;
      _uid = row?.uid;
      _plan = row == null ? null : RigPlan.parse(row.name, row.dataJson);
    });
    unawaited(_loadScene());
  }

  Future<void> _write() async {
    final plan = _plan, uid = _uid;
    if (plan == null || uid == null) return;
    await _db.saveRigPlan(
      widget.projectId,
      uid: uid,
      name: plan.name,
      dataJson: plan.encode(),
    );
  }

  void _change(RigPlan plan) {
    setState(() => _plan = plan);
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 500), _write);
    unawaited(_loadScene());
  }

  Future<void> _show(String uid) async {
    if (_save?.isActive ?? false) {
      _save!.cancel();
      await _write();
    }
    final row = _rows?.where((r) => r.uid == uid).firstOrNull;
    if (!mounted || row == null) return;
    setState(() {
      _uid = uid;
      _plan = RigPlan.parse(row.name, row.dataJson);
      _adjusting = false;
    });
    await _loadScene();
    await _view.go(0, animate: false);
  }

  Future<void> _create() async {
    final count = _rows?.length ?? 0;
    final plan = RigPlan(
      name: count == 0 ? 'Top light 6×6' : 'Top light ${count + 1}',
    );
    final uid = const Uuid().v4();
    if (_save?.isActive ?? false) {
      _save!.cancel();
      await _write();
    }
    _uid = uid;
    await _db.saveRigPlan(
      widget.projectId,
      uid: uid,
      name: plan.name,
      dataJson: plan.encode(),
    );
  }

  /// La escena del esquema de luz elegido, si hay alguno.
  Future<void> _loadScene() async {
    final uid = _plan?.setupUid;
    if (uid == _sceneOf) return;
    _sceneOf = uid;
    Map<String, dynamic>? scene;
    if (uid != null) {
      final data = await PlanProjectData.load(_db, widget.projectId);
      final setup = data.setups.where((s) => s.uid == uid).firstOrNull;
      if (setup != null) {
        final sheet = data.lightSheetOf(setup);
        scene = PlanScene3d.build(
          sheet.elements,
          metersPerUnit: sheet.metersPerUnit,
          name: setup.name,
        );
      }
    }
    if (mounted && _sceneOf == uid) setState(() => _scene = scene);
  }

  Future<void> _pickSet() async {
    final data = await PlanProjectData.load(_db, widget.projectId);
    if (!mounted) return;
    final picked = await showDialog<(String?,)>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('¿Dónde se monta?'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, (null,)),
            child: const Text('En un suelo vacío'),
          ),
          for (final s in data.setups)
            if (s.uid != null && s.kind == 'planta')
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, (s.uid,)),
                child: Text(
                  [
                    ?data.set(s.locationBasePlanId)?.locationName,
                    s.name,
                  ].join(' · '),
                ),
              ),
        ],
      ),
    );
    if (picked == null || !mounted || _plan == null) return;
    _change(
      _plan!.copyWith(setupUid: () => picked.$1, atX: 0, atY: 0, rotDeg: 0),
    );
  }

  Future<void> _rename() async {
    final text = TextEditingController(text: _plan?.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nombre del montaje'),
        content: TextField(controller: text, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, text.text.trim()),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted || _plan == null) return;
    _change(_plan!.copyWith(name: name));
  }

  Future<void> _delete() async {
    final uid = _uid;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Quitar «${_plan?.name}»?'),
        content: const Text('Se quita del proyecto en todos los aparatos.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    if (ok != true || uid == null) return;
    _save?.cancel();
    await _db.softDeleteRigPlan(widget.projectId, uid);
  }

  Future<void> _export({required bool word}) async {
    final plan = _plan;
    if (plan == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      await _view.play(false);
      final stills = <Uint8List?>[
        for (var i = 0; i < plan.steps.length; i++) await _view.still(i),
      ];
      final project =
          (await _db.getProject(widget.projectId))?.name ?? 'Proyecto';
      if (!mounted) return;
      final path = await ExportRunner.save([
        ExportFile(
          exportFileName([project, plan.name]),
          word ? 'docx' : 'pdf',
          () => (word ? RigPlanExport.word : RigPlanExport.pdf)(
            project: project,
            plan: plan,
            stills: stills,
          ),
        ),
      ], shareOrigin: shareOrigin(context));
      if (mounted && path != null) {
        AppSnackBar.show(context, 'Guardado en $path');
      }
    } catch (e) {
      if (mounted) AppSnackBar.showError(context, userFriendlyError(e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final plan = _plan;
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: rows == null || rows.length < 2 || plan == null
            ? Text(
                plan?.name ?? 'Montajes',
                style: AppTypography.titleMedium(palette),
              )
            : PopupMenuButton<String>(
                tooltip: 'Cambiar de montaje',
                onSelected: _show,
                itemBuilder: (_) => [
                  for (final r in rows)
                    PopupMenuItem(value: r.uid, child: Text(r.name)),
                ],
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        plan.name,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.titleMedium(palette),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
        actions: [
          if (plan != null) ...[
            IconButton(
              tooltip: _adjusting ? 'Ver los pasos' : 'Ajustar',
              isSelected: _adjusting,
              icon: const Icon(Icons.tune),
              onPressed: () => setState(() => _adjusting = !_adjusting),
            ),
            IconButton(
              tooltip: 'Verlo en un set',
              isSelected: plan.setupUid != null,
              icon: const Icon(Icons.view_in_ar_outlined),
              onPressed: _pickSet,
            ),
            if (_exporting)
              const Padding(
                padding: EdgeInsets.all(AppSpacing.md),
                child: SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              ValueListenableBuilder(
                valueListenable: _view.ready,
                builder: (context, ready, _) => PopupMenuButton<bool>(
                  tooltip: 'Exportar los pasos',
                  enabled: ready,
                  icon: const Icon(Icons.ios_share),
                  onSelected: (word) => _export(word: word),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: false,
                      child: Text('PDF con imágenes'),
                    ),
                    PopupMenuItem(value: true, child: Text('Word')),
                  ],
                ),
              ),
            PopupMenuButton<VoidCallback>(
              onSelected: (run) => run(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _create,
                  child: const Text('Nuevo top light'),
                ),
                PopupMenuItem(
                  value: _rename,
                  child: const Text('Cambiar el nombre'),
                ),
                PopupMenuItem(value: _delete, child: const Text('Quitar')),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(
        top: false,
        child: rows == null
            ? const Center(child: CircularProgressIndicator())
            : plan == null
            ? _Empty(onCreate: _create)
            : LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 720;
                  final view = RigView(
                    key: const ValueKey('rig-view'),
                    controller: _view,
                    plan: plan,
                    scene: _scene,
                  );
                  final panel = Material(
                    color: palette.surface,
                    child: _adjusting
                        ? MaterialData(
                            projectId: widget.projectId,
                            builder: (context, catalog, lines) =>
                                RigAdjustPanel(
                                  key: ValueKey((_uid, plan.setupUid)),
                                  plan: plan,
                                  catalog: catalog,
                                  lines: lines,
                                  onChanged: _change,
                                ),
                          )
                        : ValueListenableBuilder(
                            valueListenable: _view,
                            builder: (context, head, _) => RigStepsPanel(
                              plan: plan,
                              playhead: head,
                              onStep: _view.go,
                              onPlay: _view.play,
                            ),
                          ),
                  );
                  return Flex(
                    direction: wide ? Axis.horizontal : Axis.vertical,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: view),
                      SizedBox(
                        width: wide ? 340 : null,
                        height: wide ? null : box.maxHeight * 0.5,
                        child: panel,
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onCreate;

  const _Empty({required this.onCreate});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Explica un montaje paso a paso, en 3D',
            textAlign: TextAlign.center,
            style: AppTypography.titleMedium(context.palette),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Bajar el truss, colgar los focos, cablear, poner motores y telas '
            'y subirlo. Después cambias medidas, focos y pasos.',
            textAlign: TextAlign.center,
            style: AppTypography.bodyMedium(context.palette),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            onPressed: onCreate,
            icon: const Icon(Icons.add),
            label: const Text('Top light 6×6'),
          ),
        ],
      ),
    ),
  );
}
