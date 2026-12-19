import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/share_origin.dart';
import '../../../core/utils/user_error.dart';
import '../../../core/widgets/app_snackbar.dart';
import '../../export_center/export_runner.dart';
import 'material_export.dart';
import 'material_models.dart';

/// Pregunta formato y contenido, y guarda o comparte la lista de material.
Future<void> showMaterialExport(
  BuildContext context, {
  required int projectId,
  required List<MaterialLine> lines,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ExportDialog(projectId: projectId, lines: lines),
);

class _ExportDialog extends ConsumerStatefulWidget {
  final int projectId;
  final List<MaterialLine> lines;

  const _ExportDialog({required this.projectId, required this.lines});

  @override
  ConsumerState<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends ConsumerState<_ExportDialog> {
  bool _word = false;
  bool _onlyUndecided = false;
  bool _busy = false;

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final project = await ref
          .read(databaseProvider)
          .getProject(widget.projectId);
      final name = project?.name ?? 'Proyecto';
      final doc = MaterialExport.document(
        project: name,
        lines: widget.lines,
        date: DateTime.now(),
        onlyUndecided: _onlyUndecided,
      );
      if (!mounted) return;
      final path = await ExportRunner.save([
        ExportFile(
          exportFileName([name, 'material']),
          _word ? 'docx' : 'pdf',
          () => MaterialExport.build(doc, word: _word),
        ),
      ], shareOrigin: shareOrigin(context));
      if (!mounted) return;
      if (path != null) AppSnackBar.show(context, 'Guardado en $path');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.showError(context, userFriendlyError(e));
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final undecided = widget.lines.where((l) => l.undecided).length;
    return AlertDialog(
      title: const Text('Exportar la lista'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('PDF')),
              ButtonSegment(value: true, label: Text('Word')),
            ],
            selected: {_word},
            onSelectionChanged: (v) => setState(() => _word = v.first),
          ),
          if (undecided > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text('Solo lo que falta por definir ($undecided)'),
              value: _onlyUndecided,
              onChanged: (v) => setState(() => _onlyUndecided = v ?? false),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _busy ? null : _export,
          child: Text(_busy ? 'Preparando…' : 'Exportar'),
        ),
      ],
    );
  }
}
