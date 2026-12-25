import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/database/material_mark_queries.dart';
import '../../core/sync/material_marks_sync.dart';
import '../../core/sync/server_clock.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/utils/media_storage.dart';
import '../../core/utils/photo_source_picker.dart';
import '../../core/widgets/app_snackbar.dart';
import 'light_crew_data.dart';

/// El material de una jornada para marcarlo de pie, en el camión o en el set
/// (B.5): cuántas unidades van cargadas, montadas, probadas y recogidas, y
/// los problemas. Se guarda aquí y sube cuando hay red.
class MaterialMarksView extends ConsumerStatefulWidget {
  final int projectId;

  /// uid de la jornada; vacío si no hay jornadas.
  final String dayUid;
  final List<CrewMaterialLine> lines;

  /// Falso: solo se ve cómo va.
  final bool canMark;

  const MaterialMarksView({
    super.key,
    required this.projectId,
    required this.dayUid,
    required this.lines,
    required this.canMark,
  });

  @override
  ConsumerState<MaterialMarksView> createState() => _MaterialMarksViewState();
}

class _MaterialMarksViewState extends ConsumerState<MaterialMarksView> {
  /// Mientras está abierta se mira si los demás han marcado algo, por si se
  /// pierde un aviso en vivo.
  static const _poll = Duration(seconds: 30);
  static const _afterMark = Duration(seconds: 1);

  late final AppDatabase _db = ref.read(databaseProvider);
  late final MaterialMarksSync _sync = ref.read(materialMarksSyncProvider);
  late Stream<List<MaterialMark>> _marks;
  late Stream<List<MaterialIssue>> _issues;
  late final Stream<int> _pending = _db.watchPendingMaterial(widget.projectId);
  late final Timer _ticker;
  Timer? _debounce;
  MaterialStep _step = MaterialStep.loaded;

  @override
  void initState() {
    super.initState();
    _watch();
    unawaited(_sync.sync(widget.projectId));
    _ticker = Timer.periodic(_poll, (_) => _sync.sync(widget.projectId));
  }

  @override
  void didUpdateWidget(MaterialMarksView old) {
    super.didUpdateWidget(old);
    if (old.dayUid != widget.dayUid) _watch();
  }

  void _watch() {
    _marks = _db.watchMaterialMarks(widget.projectId, widget.dayUid);
    _issues = _db.watchMaterialIssues(widget.projectId, widget.dayUid);
  }

  @override
  void dispose() {
    _ticker.cancel();
    // Lo recién marcado no espera a la próxima pasada.
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      unawaited(_sync.sync(widget.projectId));
    }
    super.dispose();
  }

  void _sendSoon() {
    _debounce?.cancel();
    _debounce = Timer(_afterMark, () => _sync.sync(widget.projectId));
  }

  Future<void> _set(CrewMaterialLine line, int count) async {
    await _db.setMaterialMark(
      projectId: widget.projectId,
      dayUid: widget.dayUid,
      itemKey: line.key,
      itemName: line.name,
      step: _step,
      count: count.clamp(0, line.quantity),
      now: ServerClock.nowUtc(),
    );
    if (mounted) _sendSoon();
  }

  Future<void> _report(CrewMaterialLine line) async {
    final draft = await showDialog<({String note, String? photo})>(
      context: context,
      builder: (_) => MaterialIssueDialog(itemName: line.name),
    );
    if (draft == null) return;
    String? photo;
    if (draft.photo case final source?) {
      photo = await MediaStorage.copyFileIntoProject(
        projectId: widget.projectId,
        sourcePath: source,
        subfolder: 'material_issues',
        fileName: '${const Uuid().v4()}${p.extension(source)}',
      );
      if (photo == null && mounted) {
        AppSnackBar.showError(
          context,
          'No se pudo guardar la foto. El aviso va sin ella.',
        );
      }
    }
    await _db.addMaterialIssue(
      projectId: widget.projectId,
      dayUid: widget.dayUid,
      itemKey: line.key,
      itemName: line.name,
      note: draft.note,
      photoPath: photo,
      now: ServerClock.nowUtc(),
    );
    if (mounted) _sendSoon();
  }

  Future<void> _resolve(MaterialIssue issue) async {
    await _db.setMaterialIssueResolved(
      issue,
      resolved: true,
      now: ServerClock.nowUtc(),
    );
    if (mounted) _sendSoon();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (widget.lines.isEmpty) {
      return Text(
        'Esta jornada no tiene material: ni luces en sus plantas ni nada en '
        'la lista de material.',
        style: AppTypography.bodyMedium(palette),
      );
    }
    return StreamBuilder<List<MaterialMark>>(
      stream: _marks,
      builder: (context, marksSnap) => StreamBuilder<List<MaterialIssue>>(
        stream: _issues,
        builder: (context, issuesSnap) {
          final marks = {
            for (final m in marksSnap.data ?? const <MaterialMark>[])
              if (m.step == _step.code) m.itemKey: m,
          };
          final issues = <String, List<MaterialIssue>>{};
          for (final i in issuesSnap.data ?? const <MaterialIssue>[]) {
            if (i.resolvedAt == null) (issues[i.itemKey] ??= []).add(i);
          }
          int done(CrewMaterialLine l) =>
              (marks[l.key]?.count ?? 0).clamp(0, l.quantity);
          final total = widget.lines.fold(0, (n, l) => n + l.quantity);
          final ready = widget.lines.fold(0, (n, l) => n + done(l));
          final open = issues.values.fold(0, (n, l) => n + l.length);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final s in MaterialStep.values)
                    ChoiceChip(
                      label: Text(s.label),
                      selected: s == _step,
                      onSelected: (_) => setState(() => _step = s),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: total == 0 ? 0 : ready / total,
                  minHeight: 6,
                  color: palette.success,
                  backgroundColor: palette.divider,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                [
                  '$ready de $total · ${_step.label.toLowerCase()}',
                  if (open > 0) open == 1 ? '1 problema' : '$open problemas',
                ].join(' · '),
                style: AppTypography.caption(palette),
              ),
              StreamBuilder<int>(
                stream: _pending,
                builder: (context, snap) {
                  final n = snap.data ?? 0;
                  if (n == 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Text(
                      n == 1
                          ? '1 cambio guardado aquí, por enviar'
                          : '$n cambios guardados aquí, por enviar',
                      style: AppTypography.caption(
                        palette,
                      ).copyWith(color: palette.warning),
                    ),
                  );
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final (i, line) in widget.lines.indexed) ...[
                if (line.fromList &&
                    (i == 0 || !widget.lines[i - 1].fromList)) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'De la lista de material',
                    style: AppTypography.titleMedium(palette),
                  ),
                ],
                MaterialLineTile(
                  line: line,
                  count: done(line),
                  mark: marks[line.key],
                  issues: issues[line.key] ?? const [],
                  canMark: widget.canMark,
                  onCount: (n) => _set(line, n),
                  onReport: () => _report(line),
                  onResolve: _resolve,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// «hace 4 min», «hoy 09:12», «24/12 18:40».
String materialWhen(String iso, DateTime now) {
  final at = DateTime.tryParse(iso)?.toLocal();
  if (at == null) return '';
  final ago = now.difference(at);
  if (ago.inMinutes < 1) return 'ahora';
  if (ago.inMinutes < 60) return 'hace ${ago.inMinutes} min';
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(at.hour)}:${two(at.minute)}';
  final today =
      at.year == now.year && at.month == now.month && at.day == now.day;
  return today ? 'hoy $time' : '${at.day}/${at.month} $time';
}

/// Una línea de material con lo hecho. Sin [onReport] no ofrece avisar de
/// problemas (el ejemplo de `MaterialHowTo`).
class MaterialLineTile extends StatelessWidget {
  final CrewMaterialLine line;
  final int count;
  final MaterialMark? mark;
  final List<MaterialIssue> issues;
  final bool canMark;
  final ValueChanged<int> onCount;
  final VoidCallback? onReport;
  final ValueChanged<MaterialIssue>? onResolve;

  const MaterialLineTile({
    super.key,
    required this.line,
    required this.count,
    required this.canMark,
    required this.onCount,
    this.mark,
    this.issues = const [],
    this.onReport,
    this.onResolve,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final full = count >= line.quantity;
    final now = DateTime.now();

    Widget button(IconData icon, String tip, int? to) => IconButton(
      tooltip: '$tip: ${line.name}',
      icon: Icon(icon),
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      onPressed: to == null ? null : () => onCount(to),
    );

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line.name, style: AppTypography.bodyLarge(palette)),
                    if (line.detail.isNotEmpty)
                      Text(line.detail, style: AppTypography.caption(palette)),
                    if (line.stockWarning case final warning?)
                      Text(
                        warning,
                        style: AppTypography.caption(
                          palette,
                        ).copyWith(color: palette.warning),
                      ),
                    if (mark case final m?)
                      Text(
                        '${m.byName ?? 'Tú'} · ${materialWhen(m.markedAt, now)}',
                        style: AppTypography.caption(palette),
                      ),
                  ],
                ),
              ),
              if (canMark)
                button(
                  Icons.remove,
                  'Quitar uno',
                  count > 0 ? count - 1 : null,
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 52),
                child: Text(
                  '$count / ${line.quantity}',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodyLarge(palette).copyWith(
                    fontWeight: FontWeight.w600,
                    color: full ? palette.success : palette.textPrimary,
                  ),
                ),
              ),
              if (canMark) ...[
                button(Icons.add, 'Sumar uno', full ? null : count + 1),
                button(Icons.done_all, 'Todos', full ? null : line.quantity),
              ],
            ],
          ),
          for (final issue in issues)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Row(
                children: [
                  Icon(Icons.warning_amber, size: 18, color: palette.error),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      '${issue.note} (${issue.byName ?? 'Tú'}, '
                      '${materialWhen(issue.createdAt, now)})',
                      style: AppTypography.bodyMedium(
                        palette,
                      ).copyWith(color: palette.error),
                    ),
                  ),
                  if (issue.photoPath != null || issue.photoUrl != null)
                    IconButton(
                      tooltip: 'Ver la foto',
                      icon: const Icon(Icons.photo_outlined),
                      onPressed: () => _showPhoto(context, issue),
                    ),
                  if (canMark && onResolve != null)
                    TextButton(
                      onPressed: () => onResolve!(issue),
                      child: const Text('Resuelto'),
                    ),
                ],
              ),
            ),
          if (canMark && onReport != null)
            TextButton.icon(
              onPressed: onReport,
              icon: const Icon(Icons.report_problem_outlined, size: 18),
              label: const Text('Avisar de un problema'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: palette.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  void _showPhoto(BuildContext context, MaterialIssue issue) {
    final path = issue.photoPath;
    final local = path != null && File(path).existsSync();
    final url = issue.photoUrl;
    Widget failed(BuildContext context, Object _, StackTrace? _) => Padding(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Text(
        'La foto no se puede ver ahora.',
        style: AppTypography.bodyMedium(context.palette),
      ),
    );
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: InteractiveViewer(
          child: local
              ? Image.file(File(path), errorBuilder: failed)
              : Image.network(url ?? '', errorBuilder: failed),
        ),
      ),
    );
  }
}

/// Qué le pasa a una pieza, con foto si hace falta.
class MaterialIssueDialog extends StatefulWidget {
  final String itemName;
  const MaterialIssueDialog({super.key, required this.itemName});

  @override
  State<MaterialIssueDialog> createState() => _MaterialIssueDialogState();
}

class _MaterialIssueDialogState extends State<MaterialIssueDialog> {
  final _note = TextEditingController();
  String? _photo;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await PhotoSourcePicker.pickImages(
      context,
      allowMultiple: false,
    );
    if (picked.isNotEmpty && mounted) setState(() => _photo = picked.first);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Problema con ${widget.itemName}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _note,
          autofocus: true,
          maxLength: 300,
          maxLines: 3,
          minLines: 1,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Qué pasa',
            hintText: 'Un tubo no enciende',
          ),
          onChanged: (_) => setState(() {}),
        ),
        TextButton.icon(
          onPressed: _pick,
          icon: Icon(_photo == null ? Icons.add_a_photo_outlined : Icons.check),
          label: Text(_photo == null ? 'Añadir foto' : 'Foto añadida'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: _note.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, (
                note: _note.text.trim(),
                photo: _photo,
              )),
        child: const Text('Avisar'),
      ),
    ],
  );
}
