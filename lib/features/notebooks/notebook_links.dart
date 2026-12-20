import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/scene_text_parts.dart';
import '../../core/widgets/app_snackbar.dart';
import '../camera_plan/floor_plan_repository.dart';
import '../camera_plan/plan_sketch.dart';
import '../camera_plan/plan_target.dart';
import '../camera_plan/plan_workspace_screen.dart';
import '../locations/locations_screen.dart';
import '../script_import/script_import_screen.dart';
import '../shoot_documents/shoot_day_screen.dart';
import '../technical_script/technical_script_screen.dart';
import 'notebook_models.dart';

String notebookSceneLabel(Scene scene) =>
    'Esc ${scene.number}${scene.numberSuffix ?? ''} · '
    '${scene.name.trim().isEmpty ? scene.locationCanonical : scene.name}';

NotebookLink? notebookSceneLink(Scene scene) => scene.uid == null
    ? null
    : NotebookLink(
        type: NotebookLinkType.scene,
        uid: scene.uid!,
        label: notebookSceneLabel(scene),
      );

/// Algo del proyecto con lo que se puede vincular una página.
class NotebookLinkTarget {
  final NotebookLink link;
  final String detail;

  /// Texto de la escena, para elegir un fragmento del guion.
  final Scene? scene;

  const NotebookLinkTarget(this.link, {this.detail = '', this.scene});
}

/// Todo lo que se puede vincular del proyecto, en el orden en que se busca.
Future<List<NotebookLinkTarget>> loadNotebookLinkTargets(
  AppDatabase db,
  int projectId,
) async {
  final scenes = await db.watchScenesForProject(projectId).first;
  final shots = await db.getShotsForProject(projectId);
  final setups = await db.getLightSetupsForProject(projectId);
  final sets = await db.watchLocationsForProject(projectId).first;
  final sites = await db.watchSitesForProject(projectId).first;
  final days = await (db.select(
    db.shootDocuments,
  )..where((d) => d.projectId.equals(projectId))).get();
  final siteNames = {for (final s in sites) s.id: s.name};
  final out = <NotebookLinkTarget>[];
  void add(
    NotebookLinkType type,
    String? uid,
    String label, {
    String? detail,
    Scene? scene,
  }) {
    if (uid == null) return;
    out.add(
      NotebookLinkTarget(
        NotebookLink(type: type, uid: uid, label: label),
        detail: detail ?? '',
        scene: scene,
      ),
    );
  }

  for (final s in scenes) {
    add(
      NotebookLinkType.scene,
      s.uid,
      notebookSceneLabel(s),
      detail: s.locationCanonical,
    );
  }
  for (final s in scenes) {
    for (final shot in shots.where((x) => x.sceneId == s.id)) {
      add(
        NotebookLinkType.shot,
        shot.uid,
        'Esc ${s.number}${s.numberSuffix ?? ''} · Plano ${shot.number}',
        detail: [
          shot.framing,
          shot.lens,
          shot.action ?? shot.description,
        ].whereType<String>().where((t) => t.trim().isNotEmpty).join(' · '),
      );
    }
  }
  for (final s in scenes) {
    if ((s.actionText ?? '').trim().isEmpty) continue;
    add(
      NotebookLinkType.script,
      s.uid,
      notebookSceneLabel(s),
      detail: s.actionText!.replaceAll(RegExp(r'\s+'), ' ').trim(),
      scene: s,
    );
  }
  for (final s in setups) {
    add(
      NotebookLinkType.plan,
      s.uid,
      s.name,
      detail: s.kind == LightSetupKind.sketchFreehand
          ? 'Boceto a mano'
          : lightSetupStatusLabel(s.status),
    );
  }
  for (final s in sets) {
    add(
      NotebookLinkType.set,
      s.uid,
      s.locationName,
      detail: siteNames[s.siteId],
    );
  }
  for (final s in sites) {
    add(NotebookLinkType.site, s.uid, s.name, detail: s.placeLabel);
  }
  for (final d in sortShootDays(
    days.where((d) => d.kind == kShootDayKind).toList(),
  )) {
    add(NotebookLinkType.day, d.uid, d.name, detail: d.shootDate);
  }
  return out;
}

/// Busca y elige con qué vincular la página. Nulo si se cancela.
Future<NotebookLink?> pickNotebookLink(
  BuildContext context,
  AppDatabase db,
  int projectId,
) async {
  final targets = await loadNotebookLinkTargets(db, projectId);
  if (!context.mounted) return null;
  final picked = await showDialog<NotebookLinkTarget>(
    context: context,
    builder: (_) => _LinkPickerDialog(targets: targets),
  );
  if (picked == null || !context.mounted) return null;
  final scene = picked.scene;
  if (scene == null) return picked.link;
  final text = await _pickFragment(context, scene);
  if (text == null) return null;
  return NotebookLink(
    type: NotebookLinkType.script,
    uid: picked.link.uid,
    label: picked.link.label,
    text: text,
  );
}

/// Elige las frases de la escena que son el fragmento.
Future<String?> _pickFragment(BuildContext context, Scene scene) {
  final sentences = sceneTextSentences(scene.actionText);
  final palette = context.palette;
  final chosen = <int>{};
  return showDialog<String>(
    context: context,
    builder: (_) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text(
          notebookSceneLabel(scene),
          style: AppTypography.titleMedium(palette),
        ),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        content: SizedBox(
          width: 560,
          height: 420,
          child: ListView.builder(
            itemCount: sentences.length,
            itemBuilder: (_, i) => CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: chosen.contains(i),
              title: Text(
                sentences[i],
                style: AppTypography.bodyMedium(palette),
              ),
              onChanged: (on) =>
                  setState(() => on == true ? chosen.add(i) : chosen.remove(i)),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: chosen.isEmpty
                ? null
                : () => Navigator.pop(
                    context,
                    [
                      for (var i = 0; i < sentences.length; i++)
                        if (chosen.contains(i)) sentences[i],
                    ].join(' '),
                  ),
            child: const Text('Vincular el fragmento'),
          ),
        ],
      ),
    ),
  );
}

class _LinkPickerDialog extends StatefulWidget {
  final List<NotebookLinkTarget> targets;

  const _LinkPickerDialog({required this.targets});

  @override
  State<_LinkPickerDialog> createState() => _LinkPickerDialogState();
}

class _LinkPickerDialogState extends State<_LinkPickerDialog> {
  String _query = '';
  NotebookLinkType? _type;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = notebookFold(_query).split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    final hits = [
      for (final t in widget.targets)
        if ((_type == null || t.link.type == _type) &&
            words.every(
              notebookFold(
                '${t.link.type.label} ${t.link.label} ${t.detail}',
              ).contains,
            ))
          t,
    ];
    final present = {for (final t in widget.targets) t.link.type};
    return Dialog(
      backgroundColor: palette.surfaceElevated,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 600),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Vincular con… (escena, plano, planta, set)',
                  prefixIcon: Icon(Icons.search, size: 18),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                children: [
                  for (final type in NotebookLinkType.values)
                    if (present.contains(type))
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(type.label),
                          selected: _type == type,
                          visualDensity: VisualDensity.compact,
                          onSelected: (on) =>
                              setState(() => _type = on ? type : null),
                        ),
                      ),
                ],
              ),
            ),
            Expanded(
              child: hits.isEmpty
                  ? Center(
                      child: Text(
                        'Nada con ese nombre en el proyecto.',
                        style: AppTypography.caption(palette),
                      ),
                    )
                  : ListView.builder(
                      itemCount: hits.length,
                      itemBuilder: (_, i) {
                        final t = hits[i];
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            t.link.type.icon,
                            size: 20,
                            color: palette.textSecondary,
                          ),
                          title: Text(
                            t.link.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.bodyMedium(palette),
                          ),
                          subtitle: t.detail.isEmpty
                              ? null
                              : Text(
                                  t.detail,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.caption(palette),
                                ),
                          onTap: () => Navigator.pop(context, t),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Abre aquello con lo que está vinculada una página.
Future<void> openNotebookLink(
  BuildContext context,
  AppDatabase db,
  int projectId,
  NotebookLink link,
) async {
  void gone() =>
      AppSnackBar.show(context, '«${link.label}» ya no está en el proyecto.');
  Future<void> push(Widget screen) => Navigator.of(
    context,
    rootNavigator: true,
  ).push(MaterialPageRoute<void>(builder: (_) => screen));

  switch (link.type) {
    case NotebookLinkType.script:
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(link.label),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: SelectableText(link.text ?? ''),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                push(ScriptImportScreen(projectId: projectId));
              },
              child: const Text('Abrir el guion'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    case NotebookLinkType.scene:
      final scenes = await db.watchScenesForProject(projectId).first;
      final scene = scenes.where((s) => s.uid == link.uid).firstOrNull;
      final shots = await db.getShotsForProject(projectId);
      if (!context.mounted) return;
      if (scene == null) return gone();
      await push(
        TechnicalScriptScreen(
          projectId: projectId,
          initialShotId: shots
              .where((s) => s.sceneId == scene.id)
              .firstOrNull
              ?.id,
        ),
      );
    case NotebookLinkType.shot:
      final shots = await db.getShotsForProject(projectId);
      final shot = shots.where((s) => s.uid == link.uid).firstOrNull;
      if (!context.mounted) return;
      if (shot == null) return gone();
      await push(
        TechnicalScriptScreen(projectId: projectId, initialShotId: shot.id),
      );
    case NotebookLinkType.plan:
      final setups = await db.getLightSetupsForProject(projectId);
      final setup = setups.where((s) => s.uid == link.uid).firstOrNull;
      if (!context.mounted) return;
      if (setup == null) return gone();
      if (setup.kind == LightSetupKind.sketchFreehand) {
        return openPlanSketch(context, setup);
      }
      await push(
        PlanWorkspaceScreen(
          projectId: projectId,
          initial: PlanTarget.lightSetup(setup.id, setup.name),
        ),
      );
    case NotebookLinkType.set:
      final sets = await db.watchLocationsForProject(projectId).first;
      final set = sets.where((s) => s.uid == link.uid).firstOrNull;
      if (!context.mounted) return;
      if (set == null) return gone();
      await push(
        LocationsScreen(
          projectId: projectId,
          initialSiteId: set.siteId,
          initialSetId: set.id,
        ),
      );
    case NotebookLinkType.site:
      final sites = await db.watchSitesForProject(projectId).first;
      final site = sites.where((s) => s.uid == link.uid).firstOrNull;
      if (!context.mounted) return;
      if (site == null) return gone();
      await push(LocationsScreen(projectId: projectId, initialSiteId: site.id));
    case NotebookLinkType.day:
      final day =
          await (db.select(db.shootDocuments)..where(
                (d) => d.projectId.equals(projectId) & d.uid.equals(link.uid),
              ))
              .getSingleOrNull();
      if (!context.mounted) return;
      if (day == null) return gone();
      await push(ShootDayScreen(projectId: projectId, documentId: day.id));
  }
}
