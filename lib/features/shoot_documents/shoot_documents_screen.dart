import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../../core/settings/app_prefs.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/widgets/app_card.dart';
import 'shoot_document_composer.dart';
import 'shoot_document_editor_screen.dart';
import 'shoot_document_prefs.dart';
import 'shoot_document_service.dart';
import 'shoot_document_template_picker.dart';
import '../../core/templates/user_template_service.dart';
import 'shoot_template_editor_screen.dart';
import 'package:drift/drift.dart' show Value;
import '../camera_plan/camera_plan_screen.dart';
import '../notebooks/notebook_entry.dart';
import '../notebooks/notebook_page_editor.dart';
import '../notebooks/notebooks_screen.dart';
import 'shoot_agenda.dart';
import 'shoot_calendar_screen.dart';
import 'shoot_day_widgets.dart';
import 'shoot_day_on_set.dart';
import 'shoot_day_screen.dart';
import '../../core/theme/app_layout.dart';
import '../settings/settings_launcher.dart';
import 'import/shoot_plan_import_screen.dart';
import 'shoot_days_board.dart';
import 'shoot_plan.dart';
import '../export_center/export_center_screen.dart';
import '../export_center/export_selection.dart';
import '../technical_script/technical_script_export.dart';

/// Las dos partes de Documentos.
enum _Part { pre, rodaje }

/// Documentos del proyecto: los de pre (cuadernos, material, plantas) y los
/// de rodaje (plan, jornadas, guion del día), que son la referencia en set.
class ShootDocumentsScreen extends ConsumerStatefulWidget {
  final int projectId;
  final String projectName;
  final String projectStatus;

  const ShootDocumentsScreen({
    super.key,
    required this.projectId,
    required this.projectName,
    this.projectStatus = 'preproduction',
  });

  @override
  ConsumerState<ShootDocumentsScreen> createState() =>
      _ShootDocumentsScreenState();
}

class _ShootDocumentsScreenState extends ConsumerState<ShootDocumentsScreen> {
  String? _dateFilter;
  late _Part _part = _initialPart();

  _Part _initialPart() {
    final last = AppPrefs.instance.get(
      ShootDocumentPrefs.lastPart,
      projectId: widget.projectId,
    );
    return _Part.values.where((p) => p.name == last).firstOrNull ??
        (widget.projectStatus == 'shooting' ? _Part.rodaje : _Part.pre);
  }

  void _show(_Part part) {
    setState(() => _part = part);
    unawaited(
      AppPrefs.instance.setIn(
        ShootDocumentPrefs.lastPart,
        SettingsScope.project(widget.projectId),
        part.name,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final db = ref.watch(databaseProvider);
    final isShooting = widget.projectStatus == 'shooting';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text('Documentos', style: AppTypography.titleMedium(palette)),
        actions: [
          ScreenSettingsButton(
            sectionId: SettingsSectionIds.shootDocuments,
            projectId: widget.projectId,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              0,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<_Part>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: _Part.pre, label: Text('De pre')),
                    ButtonSegment(
                      value: _Part.rodaje,
                      label: Text('De rodaje'),
                    ),
                  ],
                  selected: {_part},
                  onSelectionChanged: (v) => _show(v.single),
                ),
              ),
            ),
          ),
          Expanded(
            child: switch (_part) {
              _Part.pre => _preBody(palette),
              _Part.rodaje => _shootBody(palette, db, isShooting),
            },
          ),
        ],
      ),
    );
  }

  /// Tarjetas de unos 320 px: una columna en el móvil.
  static Widget _cards(double width, List<Widget> cards) {
    final columns = (width / 320).floor().clamp(1, 4);
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.md,
      children: [
        for (final card in cards)
          SizedBox(
            width: (width - AppSpacing.md * (columns - 1)) / columns,
            child: card,
          ),
      ],
    );
  }

  /// Lo que se prepara antes de rodar.
  Widget _preBody(AppPalette palette) => LayoutBuilder(
    builder: (context, constraints) => ListView(
      key: const PageStorageKey('documentos-pre'),
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        _cards(constraints.maxWidth - AppSpacing.lg * 2, [
          _CreateCard(
            icon: Icons.auto_stories_outlined,
            title: 'Cuadernos',
            description:
                'El bloc de notas del proyecto: apunta, dibuja y pega '
                'imágenes, por localización, planta o equipo.',
            highlighted: true,
            opens: true,
            onTap: () =>
                NotebooksScreen.open(context, projectId: widget.projectId),
          ),
          _CreateCard(
            icon: Icons.inventory_2_outlined,
            title: 'Material',
            description:
                'La lista de material por bloques: luz, hierros, grip, telas '
                'y gelatinas.',
            opens: true,
            onTap: () => openShootRentals(context, projectId: widget.projectId),
          ),
          _CreateCard(
            icon: Icons.architecture_outlined,
            title: 'Plantas',
            description: 'Planta de cámara y luz de cada set y cada plano.',
            opens: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CameraPlanScreen(projectId: widget.projectId),
              ),
            ),
          ),
          _CreateCard(
            icon: Icons.menu_book_outlined,
            title: 'Guion técnico completo',
            description:
                'Todo el guion técnico en orden de guion, con índice. En PDF '
                'o Word.',
            opens: true,
            onTap: () => _openExport(context),
          ),
          _CreateCard(
            icon: Icons.ios_share,
            title: 'Exportar',
            description:
                'Storyboard, plantas, hojas de luz y cuadernos en PDF.',
            opens: true,
            onTap: () =>
                ExportCenterScreen.open(context, projectId: widget.projectId),
          ),
        ]),
        _RecentNotes(projectId: widget.projectId),
      ],
    ),
  );

  Widget _shootBody(AppPalette palette, AppDatabase db, bool isShooting) =>
      StreamBuilder<List<ShootDocument>>(
        stream: db.watchShootDocumentsForProject(widget.projectId),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final allDocs = snap.data!;
          final dates =
              allDocs
                  .map((d) => d.shootDate)
                  .whereType<String>()
                  .toSet()
                  .toList()
                ..sort();
          final docs = _dateFilter == null
              ? allDocs
              : allDocs.where((d) => d.shootDate == _dateFilter).toList();

          // Por jornada, en orden de fecha; los que no tienen, al final.
          final groups = <String?, List<ShootDocument>>{};
          for (final date in [...dates, null]) {
            final inDate = _inShootOrder(
              docs.where((d) => d.shootDate == date).toList(),
            );
            if (inDate.isNotEmpty) groups[date] = inDate;
          }

          return StreamBuilder<List<Scene>>(
            stream: db.watchScenesForProject(widget.projectId),
            builder: (context, sceneSnap) {
              final scenes = {
                for (final s in sceneSnap.data ?? const <Scene>[]) s.id: s,
              };
              return LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth - AppSpacing.lg * 2;
                  Widget grid(List<Widget> cards) => _cards(width, cards);

                  return ListView(
                    key: const PageStorageKey('documentos-rodaje'),
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    children: [
                      ShootAgendaSection(projectId: widget.projectId),
                      Text('Herramientas', style: AppTypography.label(palette)),
                      const SizedBox(height: AppSpacing.sm),
                      _ToolRow(
                        width: width,
                        tools: [
                          _Tool(
                            Icons.view_week_outlined,
                            'Plan de rodaje',
                            () => ShootDaysBoardScreen.open(
                              context,
                              projectId: widget.projectId,
                            ),
                          ),
                          _Tool(
                            Icons.calendar_month_outlined,
                            'Calendario',
                            () => ShootCalendarScreen.open(
                              context,
                              projectId: widget.projectId,
                            ),
                          ),
                          _Tool(
                            Icons.playlist_add_outlined,
                            'Importar plan',
                            () => openShootPlanImport(
                              context,
                              projectId: widget.projectId,
                            ),
                          ),
                          _Tool(
                            Icons.ios_share,
                            'Exportar',
                            () => ExportCenterScreen.open(
                              context,
                              projectId: widget.projectId,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text('Crear', style: AppTypography.label(palette)),
                      const SizedBox(height: AppSpacing.sm),
                      grid([
                        _CreateCard(
                          icon: Icons.view_week_outlined,
                          title: 'Plan de rodaje',
                          description:
                              'Reparte las escenas por días y ordénalas. De '
                              'ahí salen el guion técnico, la planta y el '
                              'storyboard de cada jornada.',
                          highlighted: true,
                          onTap: () => ShootDaysBoardScreen.open(
                            context,
                            projectId: widget.projectId,
                          ),
                        ),
                        _CreateCard(
                          icon: Icons.event_note,
                          title: 'Guion técnico de rodaje',
                          description:
                              'Una jornada: escenas en el orden en que se '
                              'ruedan, con índice, sol y previsión.',
                          onTap: () => _createShootDay(context),
                        ),
                        _CreateCard(
                          icon: Icons.dashboard_customize_outlined,
                          title: 'Documento libre',
                          description:
                              'Desde una plantilla: bloques de guion, planos, '
                              'personajes y referencias.',
                          onTap: () => _createDocument(context),
                        ),
                      ]),
                      if (isShooting) ...[
                        const SizedBox(height: AppSpacing.lg),
                        AppCard(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Row(
                            children: [
                              Icon(Icons.star, color: palette.accent, size: 20),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  'Marca un documento como «activo hoy» para '
                                  'abrirlo rápido en el set.',
                                  style: AppTypography.bodyMedium(palette),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: AppSpacing.xl),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Jornadas y documentos',
                              style: AppTypography.titleMedium(palette),
                            ),
                          ),
                          Text(
                            '${allDocs.length}',
                            style: AppTypography.caption(palette),
                          ),
                        ],
                      ),
                      if (dates.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Wrap(
                          spacing: AppSpacing.sm,
                          runSpacing: AppSpacing.sm,
                          children: [
                            FilterChip(
                              label: const Text('Todas las jornadas'),
                              selected: _dateFilter == null,
                              onSelected: (_) =>
                                  setState(() => _dateFilter = null),
                            ),
                            for (final date in dates)
                              FilterChip(
                                label: Text(_shortDate(date)),
                                selected: _dateFilter == date,
                                onSelected: (_) =>
                                    setState(() => _dateFilter = date),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: AppSpacing.md),
                      if (allDocs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.xl,
                          ),
                          child: Text(
                            'Aún no hay documentos. Empieza por un guion '
                            'técnico de rodaje: eliges las escenas del día, '
                            'las ordenas y lo exportas con su índice.',
                            style: AppTypography.bodyMedium(palette),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else if (docs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.xl,
                          ),
                          child: Text(
                            'Ningún documento para esta jornada.',
                            style: AppTypography.bodyMedium(palette),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        for (final group in groups.entries) ...[
                          Padding(
                            padding: const EdgeInsets.only(
                              top: AppSpacing.sm,
                              bottom: AppSpacing.sm,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  group.key == null
                                      ? Icons.inbox_outlined
                                      : Icons.calendar_today_outlined,
                                  size: 14,
                                  color: palette.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    group.key == null
                                        ? 'Sin fecha'
                                        : formatShootDate(group.key),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.label(palette),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          grid([
                            for (final doc in group.value)
                              _DocumentCard(
                                doc: doc,
                                scenes: scenes,
                                onTap: () => _openEditor(context, doc),
                                onOpenOnSet: doc.kind == kShootDayKind
                                    ? () => ShootDayOnSetScreen.open(
                                        context,
                                        projectId: widget.projectId,
                                        documentId: doc.id,
                                        title: doc.name,
                                      )
                                    : null,
                                onExport: doc.kind == kShootDayKind
                                    ? (word) => _openExport(
                                        context,
                                        dayId: doc.id,
                                        word: word,
                                      )
                                    : null,
                                onSetPrimary: () => db.setPrimaryShootDocument(
                                  widget.projectId,
                                  doc.id,
                                ),
                                onDelete: () async {
                                  final ok = await _confirmDelete(
                                    context,
                                    doc.name,
                                  );
                                  if (ok == true) {
                                    await db.deleteShootDocument(doc.id);
                                  }
                                },
                              ),
                          ]),
                          const SizedBox(height: AppSpacing.md),
                        ],
                    ],
                  );
                },
              );
            },
          );
        },
      );

  /// «12/10» de una fecha "2026-10-12".
  static String _shortDate(String iso) {
    final date = DateTime.tryParse(iso);
    return date == null ? iso : '${date.day}/${date.month}';
  }

  /// El centro de exportación, con el documento de partida.
  void _openExport(BuildContext context, {int? dayId, bool? word}) =>
      ExportCenterScreen.open(
        context,
        projectId: widget.projectId,
        document: ExportDocument.technicalScript,
        dayId: dayId,
        word: word,
      );

  Future<void> _createDocument(BuildContext context) async {
    final db = ref.read(databaseProvider);
    final choice = await resolveShootDocumentCreationTemplate(
      context: context,
      db: db,
      projectId: widget.projectId,
    );
    if (choice == null || !context.mounted) return;

    if (choice.createTemplate) {
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => const ShootTemplateEditorScreen()),
      );
      return;
    }

    final defaultName = choice.isUserTemplate
        ? 'Documento — ${widget.projectName}'
        : choice.builtinTemplate == ShootDocumentTemplate.empty
        ? 'Plani — ${widget.projectName}'
        : '${choice.builtinTemplate!.label} — ${widget.projectName}';

    final nameCtrl = TextEditingController(text: defaultName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final palette = context.palette;
        return AlertDialog(
          backgroundColor: palette.surfaceElevated,
          title: Text(
            'Nombre del documento',
            style: AppTypography.titleLarge(palette),
          ),
          content: TextField(controller: nameCtrl, autofocus: true),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
              child: Text(
                'Crear',
                style: AppTypography.bodyMedium(
                  palette,
                ).copyWith(color: palette.accent),
              ),
            ),
          ],
        );
      },
    );
    if (name == null || name.isEmpty || !context.mounted) return;

    final int docId;
    if (choice.isUserTemplate) {
      docId = await UserTemplateService.createShootDocumentFromUserTemplate(
        db: db,
        projectId: widget.projectId,
        name: name,
        templateId: choice.userTemplateId!,
      );
    } else {
      docId = await ShootDocumentService.createDocument(
        db: db,
        projectId: widget.projectId,
        name: name,
        template: choice.builtinTemplate ?? ShootDocumentTemplate.empty,
      );
    }

    if (!context.mounted) return;
    final doc = await db.getShootDocument(docId);
    if (!context.mounted) return;
    if (doc != null) _openEditor(context, doc);
  }

  /// Crea una jornada nueva y la abre: fecha, lugar, meteorología y los
  /// planos del guion técnico en su orden de rodaje.
  Future<void> _createShootDay(BuildContext context) async {
    final db = ref.read(databaseProvider);
    final existing = await db
        .watchShootDocumentsForProject(widget.projectId)
        .first;
    final id = await db.insertShootDocument(
      ShootDocumentsCompanion.insert(
        projectId: widget.projectId,
        name: nextShootDayName(existing.where((d) => d.kind == kShootDayKind)),
        kind: const Value(kShootDayKind),
      ),
    );
    if (!context.mounted) return;
    final doc = await db.getShootDocument(id);
    if (!context.mounted || doc == null) return;
    _openEditor(context, doc);
  }

  void _openEditor(BuildContext context, ShootDocument doc) {
    if (doc.kind == kShootDayKind) {
      // En el iPhone, la jornada se consulta y se marca en el set (IP.2).
      if (AppLayout.isCompact(context)) {
        ShootDayOnSetScreen.open(
          context,
          projectId: widget.projectId,
          documentId: doc.id,
          title: doc.name,
        );
        return;
      }
      Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) =>
              ShootDayScreen(projectId: widget.projectId, documentId: doc.id),
        ),
      );
      return;
    }
    Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ShootDocumentEditorScreen(
          projectId: widget.projectId,
          documentId: doc.id,
        ),
      ),
    );
  }

  Future<bool?> _confirmDelete(BuildContext context, String name) {
    final palette = context.palette;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: palette.surfaceElevated,
        title: Text(
          'Eliminar documento',
          style: AppTypography.titleLarge(palette),
        ),
        content: Text(
          '¿Eliminar «$name»?',
          style: AppTypography.bodyLarge(palette),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancelar', style: AppTypography.bodyMedium(palette)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Eliminar',
              style: AppTypography.bodyMedium(
                palette,
              ).copyWith(color: palette.error),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tarjeta para crear un tipo de documento.
/// Las jornadas de un mismo día, como en el plan; el resto, detrás y como
/// estaban.
List<ShootDocument> _inShootOrder(List<ShootDocument> docs) => [
  ...sortShootDays(docs.where((d) => d.kind == kShootDayKind).toList()),
  ...docs.where((d) => d.kind != kShootDayKind),
];

class _Tool {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _Tool(this.icon, this.label, this.onTap);
}

/// Accesos a las herramientas: cinco en fila, o tres por fila en el iPhone.
class _ToolRow extends StatelessWidget {
  final double width;
  final List<_Tool> tools;

  const _ToolRow({required this.width, required this.tools});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final perRow = width < 560 ? 3 : tools.length;
    final tileWidth = (width - AppSpacing.sm * (perRow - 1)) / perRow;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final tool in tools)
          SizedBox(
            width: tileWidth,
            child: AppCard(
              onTap: tool.onTap,
              padding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: AppSpacing.md,
              ),
              child: Column(
                children: [
                  Icon(tool.icon, size: 24, color: palette.accent),
                  const SizedBox(height: 6),
                  Text(
                    tool.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption(
                      palette,
                    ).copyWith(color: palette.textPrimary),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Dónde y a qué hora, y las portadas de los planos de la jornada.
class _DayGlance extends ConsumerWidget {
  final ShootDocument doc;
  final List<ShootDocumentBlock> blocks;

  const _DayGlance({required this.doc, required this.blocks});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final db = ref.watch(databaseProvider);
    return StreamBuilder<List<LocationSite>>(
      stream: db.watchSitesForProject(doc.projectId),
      builder: (context, sites) => StreamBuilder<List<Shot>>(
        stream: db.watchShotsForProject(doc.projectId),
        builder: (context, allShots) {
          final site = sites.data
              ?.where((s) => s.id == doc.locationSiteId)
              .firstOrNull;
          final shotById = {
            for (final s in allShots.data ?? const <Shot>[]) s.id: s,
          };
          final shots = [for (final b in blocks) ?shotById[b.shotId]];
          final line = [
            if (doc.shootFromTime != null)
              doc.shootToTime == null
                  ? doc.shootFromTime!
                  : '${doc.shootFromTime} – ${doc.shootToTime}',
            ?site?.name,
          ].join(' · ');
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (line.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(palette),
                ),
              ],
              if (shots.isNotEmpty) ...[
                const SizedBox(height: 6),
                LayoutBuilder(
                  builder: (context, box) {
                    const thumb = 48.0;
                    const gap = 4.0;
                    final fit = ((box.maxWidth + gap) / (thumb + gap))
                        .floor()
                        .clamp(1, 12);
                    return Row(
                      children: [
                        for (final shot in shots.take(fit))
                          Padding(
                            padding: const EdgeInsets.only(right: gap),
                            child: ShootShotThumb(
                              shot: shot,
                              width: thumb,
                              height: 27,
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 2),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Los últimos cuadernos tocados, para volver a ellos. Cuadernos y no hojas:
/// un bloc puede tener cuantas quiera.
class _RecentNotes extends ConsumerWidget {
  final int projectId;

  const _RecentNotes({required this.projectId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final data = ref.watch(notebookDataProvider(projectId)).valueOrNull;
    if (data == null || data.pages.isEmpty) return const SizedBox.shrink();
    final books = recentNotebooks(data).take(8).toList();
    if (books.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.lg),
        Text('Últimos cuadernos', style: AppTypography.label(palette)),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 210,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: books.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (_, i) => SizedBox(
              width: 140,
              child: NotebookCover.of(
                books[i],
                onTap: () => openNotebookPage(
                  context,
                  ref.read(databaseProvider),
                  lastNotebookPage(books[i]),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CreateCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final bool highlighted;

  /// Abre algo que ya está, en vez de crear.
  final bool opens;
  final VoidCallback onTap;

  const _CreateCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    this.highlighted = false,
    this.opens = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppCard(
      onTap: onTap,
      focused: highlighted,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 96),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: palette.accent, size: 22),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTypography.titleMedium(palette)),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption(palette),
                  ),
                ],
              ),
            ),
            Icon(
              opens ? Icons.chevron_right : Icons.add,
              size: 18,
              color: palette.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Tarjeta de un documento: qué es, qué escenas lleva y exportación
/// directa si es un guion técnico de rodaje.
class _DocumentCard extends ConsumerWidget {
  final ShootDocument doc;
  final Map<int, Scene> scenes;
  final VoidCallback onTap;

  /// Exporta a PDF (falso) o Word (verdadero); nulo si no se exporta desde
  /// aquí.
  final ValueChanged<bool>? onExport;
  final VoidCallback? onOpenOnSet;
  final VoidCallback onSetPrimary;
  final VoidCallback onDelete;

  const _DocumentCard({
    required this.doc,
    required this.scenes,
    required this.onTap,
    required this.onExport,
    this.onOpenOnSet,
    required this.onSetPrimary,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final db = ref.watch(databaseProvider);
    final isDay = doc.kind == kShootDayKind;

    return AppCard(
      onTap: onTap,
      focused: doc.isPrimaryOnSet,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: StreamBuilder<List<ShootDocumentBlock>>(
        stream: db.watchBlocksForShootDocument(doc.id),
        builder: (context, snap) {
          final blocks = snap.data ?? const <ShootDocumentBlock>[];
          final shots = blocks.where((b) => b.shotId != null).length;
          // Escenas en el orden del documento, sin repetir.
          final sceneIds = <int>[];
          for (final b in blocks) {
            final id = b.sceneId;
            if (id != null && !sceneIds.contains(id)) sceneIds.add(id);
          }
          final sceneLabels = [
            for (final id in sceneIds)
              if (scenes[id] != null) scenes[id]!.label,
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isDay ? Icons.event_note : Icons.description_outlined,
                    size: 18,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isDay ? 'Guion técnico de rodaje' : 'Documento libre',
                      style: AppTypography.caption(palette),
                    ),
                  ),
                  if (doc.isPrimaryOnSet)
                    Tooltip(
                      message: 'Activo hoy en set',
                      child: Icon(Icons.star, size: 18, color: palette.accent),
                    ),
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: PopupMenuButton<String>(
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      color: palette.surfaceElevated,
                      onSelected: (v) {
                        if (v == 'primary') onSetPrimary();
                        if (v == 'delete') onDelete();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'primary',
                          child: Text('Marcar activo hoy'),
                        ),
                        PopupMenuItem(value: 'delete', child: Text('Eliminar')),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                doc.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.titleMedium(palette),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (sceneIds.isNotEmpty)
                    '${sceneIds.length} '
                        '${sceneIds.length == 1 ? 'escena' : 'escenas'}',
                  if (shots > 0) '$shots ${shots == 1 ? 'plano' : 'planos'}',
                  if (sceneIds.isEmpty && shots == 0) 'Vacío',
                ].join(' · '),
                style: AppTypography.caption(palette),
              ),
              if (isDay) _DayGlance(doc: doc, blocks: blocks),
              if (sceneLabels.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  'ESC ${sceneLabels.join(', ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(
                    palette,
                  ).copyWith(color: palette.textPrimary),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (onExport != null)
                    Wrap(
                      spacing: 6,
                      children: [
                        OutlinedButton.icon(
                          onPressed: shots == 0 ? null : () => onExport!(false),
                          icon: const Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 16,
                          ),
                          label: const Text('PDF'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: shots == 0 ? null : () => onExport!(true),
                          icon: const Icon(
                            Icons.description_outlined,
                            size: 16,
                          ),
                          label: const Text('Word'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ],
                    ),
                  Wrap(
                    children: [
                      // En el iPhone, «Abrir» ya lleva a En set.
                      if (onOpenOnSet != null && !AppLayout.isCompact(context))
                        TextButton.icon(
                          onPressed: shots == 0 ? null : onOpenOnSet,
                          icon: const Icon(Icons.task_alt, size: 16),
                          label: const Text('En set'),
                        ),
                      TextButton(onPressed: onTap, child: const Text('Abrir')),
                    ],
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
