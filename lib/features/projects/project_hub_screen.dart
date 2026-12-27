import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/project.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/providers.dart';
import '../editor/editor_screen.dart';
import '../shared/glass_widgets.dart';
import '../tools/media_tools_logic.dart';
import '../tools/tools_hub_view.dart';
import 'projects_controller.dart';

/// Opens a project in [EditorScreen] and refreshes the local project list when
/// returning to the hub.
Future<void> openProjectInEditor(
  BuildContext context,
  WidgetRef ref,
  String projectId, {
  List<String>? initialImportPaths,
}) async {
  await pushKosmoricRoute<void>(
    context,
    EditorScreen(
      projectId: projectId,
      initialImportPaths: initialImportPaths,
    ),
  );
  if (context.mounted) {
    await ref.read(projectListProvider.notifier).refresh();
  }
}

/// Picks one or more local media files, creates a fresh project named after
/// the first file, and immediately opens it in [EditorScreen] with those files
/// added to the timeline.
Future<void> promptImportMediaToNewProject(
  BuildContext context,
  WidgetRef ref,
) async {
  final paths = await ref
      .read(mediaPickerProvider)
      .pickMediaFiles(filter: MediaImportFilter.all);
  if (paths.isEmpty || !context.mounted) return;

  final baseName = p.basenameWithoutExtension(paths.first).trim();
  final projectName = baseName.isEmpty ? 'Imported Project' : baseName;
  final project = await ref.read(projectListProvider.notifier).createProject(
        name: projectName,
        aspectRatio: AspectRatioPreset.landscape16x9,
      );
  if (context.mounted) {
    await openProjectInEditor(
      context,
      ref,
      project.id,
      initialImportPaths: paths,
    );
  }
}

/// Shows the smoked-glass New Project dialog and immediately opens the newly
/// created local project inside [EditorScreen].
Future<void> promptCreateProjectAndOpen(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await showKosmoricDialog<
      ({
        String name,
        AspectRatioPreset aspectRatio,
        int? customWidth,
        int? customHeight,
      })?>(
    context: context,
    builder: (_) => const _CreateProjectDialog(),
  );

  if (result != null && context.mounted) {
    final project = await ref.read(projectListProvider.notifier).createProject(
          name: result.name,
          aspectRatio: result.aspectRatio,
          customAspectWidth: result.customWidth,
          customAspectHeight: result.customHeight,
        );
    if (context.mounted) {
      await openProjectInEditor(context, ref, project.id);
    }
  }
}

Future<void> promptRenameProject(
  BuildContext context,
  WidgetRef ref,
  ProjectSummary summary,
) async {
  final nextName = await showKosmoricDialog<String>(
    context: context,
    builder: (_) => _RenameHubProjectDialog(initialName: summary.name),
  );

  if (nextName != null && nextName.trim().isNotEmpty && context.mounted) {
    await ref
        .read(projectListProvider.notifier)
        .renameProject(summary.id, nextName.trim());
  }
}

class _RenameHubProjectDialog extends StatefulWidget {
  const _RenameHubProjectDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameHubProjectDialog> createState() =>
      _RenameHubProjectDialogState();
}

class _RenameHubProjectDialogState extends State<_RenameHubProjectDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return KosmoricGlassDialog(
      maxWidth: 380,
      title: Text(l10n.renameProjectTitle),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.actionCancel),
        ),
        TactileScale(
          child: FilledButton(
            onPressed: _submit,
            child: Text(l10n.actionRename),
          ),
        ),
      ],
    );
  }
}

Future<void> promptDuplicateProject(
  BuildContext context,
  WidgetRef ref,
  ProjectSummary summary,
) async {
  final copy =
      await ref.read(projectListProvider.notifier).duplicateProject(summary.id);
  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text('Duplicated as "${copy.name}"'),
        ),
      );
  }
}

Future<void> promptDeleteProject(
  BuildContext context,
  WidgetRef ref,
  ProjectSummary summary,
) async {
  final confirmed = await showKosmoricDialog<bool>(
    context: context,
    builder: (dialogCtx) {
      final l10n = dialogCtx.l10n;
      return KosmoricGlassDialog(
        maxWidth: 390,
        title: Text(l10n.deleteProjectTitle),
        content: Text(
          l10n.deleteProjectConfirm(summary.name),
          style: Theme.of(dialogCtx).textTheme.bodySmall,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(l10n.actionCancel),
          ),
          TactileScale(
            child: FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(l10n.actionDelete),
            ),
          ),
        ],
      );
    },
  );

  if (confirmed == true && context.mounted) {
    await ref.read(projectListProvider.notifier).deleteProject(summary.id);
  }
}

/// Tab 1 (`Projects`) inside Cutkel's unified 4-tab shell:
/// Full local project manager with Search, Sort (`Last modified`, `Name A–Z`,
/// `Duration`), List/Grid toggle, Open, Rename, Duplicate Project, and Delete.
class ProjectsTabView extends ConsumerStatefulWidget {
  const ProjectsTabView({
    super.key,
    required this.isDesktop,
  });

  final bool isDesktop;

  @override
  ConsumerState<ProjectsTabView> createState() => _ProjectsTabViewState();
}

class _ProjectsTabViewState extends ConsumerState<ProjectsTabView> {
  final TextEditingController _searchCtrl = TextEditingController();
  ProjectSortMode _sortMode = ProjectSortMode.recentFirst;
  bool _gridMode = true;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<ProjectSummary> _filterAndSort(List<ProjectSummary> projects) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? List<ProjectSummary>.from(projects)
        : projects
            .where((p) => p.name.toLowerCase().contains(query))
            .toList();

    switch (_sortMode) {
      case ProjectSortMode.recentFirst:
        filtered.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      case ProjectSortMode.nameAsc:
        filtered.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case ProjectSortMode.longestFirst:
        filtered.sort((a, b) => b.durationMs.compareTo(a.durationMs));
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectListProvider);
    final count = projectsAsync.asData?.value.length ?? 0;

    return ColoredBox(
      color: AppTheme.hubBackground,
      child: Column(
        children: <Widget>[
          _buildTopBar(context, count),
          Expanded(
            child: projectsAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: AppTheme.accent),
              ),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(
                        Icons.error_outline,
                        color: AppTheme.textPrimary,
                        size: 34,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Could not read local projects',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        err.toString(),
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 18),
                      OutlinedButton(
                        onPressed: () =>
                            ref.read(projectListProvider.notifier).refresh(),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (projects) {
                final filtered = _filterAndSort(projects);
                if (projects.isEmpty) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        16,
                        20,
                        widget.isDesktop ? 32 : 120,
                      ),
                      child: ProjectEmptyCard(
                        onCreate: () =>
                            promptCreateProjectAndOpen(context, ref),
                      ),
                    ),
                  );
                }
                if (filtered.isEmpty) {
                  return Center(
                    child: Text(
                      'No projects match "${_searchCtrl.text.trim()}"',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                }

                if (!_gridMode) {
                  return ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      widget.isDesktop ? 28 : 16,
                      14,
                      widget.isDesktop ? 28 : 16,
                      widget.isDesktop ? 32 : 124,
                    ),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final s = filtered[index];
                      return ProjectListTile(
                        summary: s,
                        onOpen: () => openProjectInEditor(context, ref, s.id),
                        onRename: () => promptRenameProject(context, ref, s),
                        onDuplicate: () =>
                            promptDuplicateProject(context, ref, s),
                        onDelete: () => promptDeleteProject(context, ref, s),
                      );
                    },
                  );
                }

                return LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    final crossAxisCount =
                        w >= 1120 ? 4 : (w >= 820 ? 3 : (w >= 540 ? 2 : 1));
                    return GridView.builder(
                      padding: EdgeInsets.fromLTRB(
                        widget.isDesktop ? 28 : 16,
                        14,
                        widget.isDesktop ? 28 : 16,
                        widget.isDesktop ? 32 : 124,
                      ),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 16,
                        childAspectRatio: 1.28,
                      ),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final s = filtered[index];
                        return ProjectCard(
                          summary: s,
                          onOpen: () => openProjectInEditor(context, ref, s.id),
                          onRename: () => promptRenameProject(context, ref, s),
                          onDuplicate: () =>
                              promptDuplicateProject(context, ref, s),
                          onDelete: () => promptDeleteProject(context, ref, s),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, int count) {
    final padX = widget.isDesktop ? 28.0 : 16.0;
    final l10n = context.l10n;

    final sortButton = TactileScale(
      child: PopupMenuButton<ProjectSortMode>(
        tooltip: l10n.sortLastModified,
        initialValue: _sortMode,
        onSelected: (mode) => setState(() => _sortMode = mode),
        itemBuilder: (context) => <PopupMenuEntry<ProjectSortMode>>[
          PopupMenuItem(
            value: ProjectSortMode.recentFirst,
            child: Text(l10n.sortLastModified),
          ),
          PopupMenuItem(
            value: ProjectSortMode.nameAsc,
            child: Text(l10n.sortNameAsc),
          ),
          PopupMenuItem(
            value: ProjectSortMode.longestFirst,
            child: Text(l10n.sortDuration),
          ),
        ],
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: Icon(
            Icons.sort,
            size: 22,
            color: AppTheme.textPrimary,
          ),
        ),
      ),
    );

    final viewToggle = TactileScale(
      child: IconButton(
        tooltip: _gridMode ? 'Switch to list view' : 'Switch to grid view',
        visualDensity: VisualDensity.compact,
        onPressed: () => setState(() => _gridMode = !_gridMode),
        icon: Icon(
          _gridMode ? Icons.grid_view_outlined : Icons.view_list_outlined,
          size: 21,
          color: AppTheme.textPrimary,
        ),
      ),
    );

    // Frameless Scankel-parity Files/Projects header directly on #000000
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(padX, 14, padX, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Row 1: Bold "Projects" + 2 clean bare icons (or + New Project on desktop)
            Row(
              children: <Widget>[
                Text(
                  l10n.navProjects,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.45,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                if (widget.isDesktop)
                  TactileScale(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onPressed: () =>
                          promptCreateProjectAndOpen(context, ref),
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(l10n.actionNewProject),
                    ),
                  )
                else ...<Widget>[
                  TactileScale(
                    child: IconButton(
                      tooltip: l10n.actionNewProject,
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          promptCreateProjectAndOpen(context, ref),
                      icon: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 22,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  TactileScale(
                    child: IconButton(
                      tooltip: l10n.actionImportMedia,
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          promptImportMediaToNewProject(context, ref),
                      icon: const Icon(
                        Icons.perm_media_outlined,
                        size: 21,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),

            // Row 2: Full-width sleek dark search bar
            SizedBox(
              height: 42,
              child: TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(
                  fontSize: 14.5,
                  color: AppTheme.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: widget.isDesktop
                      ? l10n.searchLocalProjectsHint
                      : l10n.searchHint,
                  hintStyle: const TextStyle(
                    fontSize: 14.5,
                    color: AppTheme.textMuted,
                  ),
                  filled: true,
                  fillColor: AppTheme.hubInputBg,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                      color: AppTheme.hubHairline,
                      width: 1,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                      color: AppTheme.hubHairline,
                      width: 1,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                      color: AppTheme.borderStrong,
                      width: 1,
                    ),
                  ),
                  prefixIcon: const Icon(
                    Icons.search,
                    size: 19,
                    color: AppTheme.textMuted,
                  ),
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(
                            Icons.close,
                            size: 16,
                            color: AppTheme.textSecondary,
                          ),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {});
                          },
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Row 3: 3-column obsidian quick-action cards (Scankel 1:1)
            Row(
              children: <Widget>[
                Expanded(
                  child: _ProjectQuickActionCard(
                    icon: Icons.perm_media_outlined,
                    label: l10n.actionImportMedia,
                    onTap: () => promptImportMediaToNewProject(context, ref),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ProjectQuickActionCard(
                    icon: Icons.record_voice_over_outlined,
                    label: l10n.toolTextToSpeech,
                    onTap: () => openMediaTool(
                      context,
                      MediaToolKind.textToSpeech,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ProjectQuickActionCard(
                    icon: Icons.create_new_folder_outlined,
                    label: l10n.actionNewProject,
                    onTap: () => promptCreateProjectAndOpen(context, ref),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Row 4: Pure white filter pill + bare crisp Sort & Grid icons
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: const BoxDecoration(
                    color: AppTheme.accent,
                    borderRadius: BorderRadius.all(Radius.circular(999)),
                  ),
                  child: Text(
                    count > 0 ? l10n.allProjectsCount(count) : l10n.allProjects,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.canvasBlack,
                    ),
                  ),
                ),
                const Spacer(),
                sortButton,
                const SizedBox(width: 4),
                viewToggle,
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectQuickActionCard extends StatelessWidget {
  const _ProjectQuickActionCard({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TactileScale(
      pressedScale: 0.96,
      child: Material(
        color: AppTheme.hubCardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppTheme.hubHairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 22, color: AppTheme.textPrimary),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFFE4E4E7),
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

/// Clean frameless empty state for the Projects tab (matching Scankel's exact
/// `Files` empty state: rounded-square folder badge + title + muted subtitle
/// + subtle dark capsule pill button).
class ProjectEmptyCard extends StatelessWidget {
  const ProjectEmptyCard({
    super.key,
    required this.onCreate,
    this.compact = false,
  });

  final VoidCallback onCreate;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: compact ? 18 : 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: compact ? 50 : 58,
              height: compact ? 50 : 58,
              decoration: BoxDecoration(
                color: AppTheme.hubCardBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.hubHairline, width: 1),
              ),
              child: Icon(
                Icons.folder_outlined,
                size: compact ? 22 : 25,
                color: AppTheme.textSecondary,
              ),
            ),
            SizedBox(height: compact ? 14 : 18),
            Text(
              context.l10n.noLocalProjectsYet,
              style: TextStyle(
                fontSize: compact ? 15 : 16,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.25,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.emptyProjectsSubtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.textMuted,
                    height: 1.45,
                  ),
            ),
            SizedBox(height: compact ? 18 : 22),
            TactileScale(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.hubCircleBg,
                  foregroundColor: AppTheme.textPrimary,
                  side: const BorderSide(
                    color: AppTheme.hubHairline,
                    width: 1,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: const StadiumBorder(),
                ),
                onPressed: onCreate,
                child: Text(
                  context.l10n.actionNewProjectLower,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opaque matte project card (zero `BackdropFilter` inside scrolling lists!)
/// with smooth hover elevation, tactile press bounce, and Duplicate option.
class ProjectCard extends StatefulWidget {
  const ProjectCard({
    super.key,
    required this.summary,
    required this.onOpen,
    required this.onRename,
    required this.onDuplicate,
    required this.onDelete,
  });

  final ProjectSummary summary;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  State<ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<ProjectCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final hasCover = s.coverPath != null && File(s.coverPath!).existsSync();
    final updated = DateTime.fromMillisecondsSinceEpoch(s.updatedAtMs);
    final dateStr =
        '${updated.year}-${updated.month.toString().padLeft(2, '0')}-${updated.day.toString().padLeft(2, '0')}';

    return TactileScale(
      pressedScale: 0.97,
      duration: const Duration(milliseconds: 150),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(0, _hovered ? -2.0 : 0.0, 0),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            boxShadow: _hovered
                ? const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 20,
                      offset: Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: _hovered ? AppTheme.elevated : AppTheme.hubCardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: _hovered ? AppTheme.accent : AppTheme.hubHairline,
                width: 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        Container(
                          color: AppTheme.background,
                          child: hasCover
                              ? Image.file(
                                  File(s.coverPath!),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      _placeholderThumb(),
                                )
                              : _placeholderThumb(),
                        ),
                        Positioned(
                          left: 10,
                          top: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.scrim,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: Text(
                              s.aspectRatioLabel,
                              style: AppTheme.monoStyle.copyWith(fontSize: 10),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 10,
                          bottom: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.scrim,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: Text(
                              TimecodeFormatter.formatCompact(s.durationMs),
                              style: AppTheme.monoStyle.copyWith(fontSize: 10),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 11, 6, 11),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '$dateStr • ${s.clipCount} clip${s.clipCount == 1 ? '' : 's'}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _projectMenu(
                          onOpen: widget.onOpen,
                          onRename: widget.onRename,
                          onDuplicate: widget.onDuplicate,
                          onDelete: widget.onDelete,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _placeholderThumb() {
    return const Center(
      child: Icon(
        Icons.movie_creation_outlined,
        size: 30,
        color: AppTheme.textMuted,
      ),
    );
  }
}

/// Compact opaque matte row tile for Recents & Projects list view.
class ProjectListTile extends StatefulWidget {
  const ProjectListTile({
    super.key,
    required this.summary,
    required this.onOpen,
    required this.onRename,
    required this.onDuplicate,
    required this.onDelete,
  });

  final ProjectSummary summary;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  State<ProjectListTile> createState() => _ProjectListTileState();
}

class _ProjectListTileState extends State<ProjectListTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final hasCover = s.coverPath != null && File(s.coverPath!).existsSync();
    final updated = DateTime.fromMillisecondsSinceEpoch(s.updatedAtMs);
    final dateStr =
        '${updated.year}-${updated.month.toString().padLeft(2, '0')}-${updated.day.toString().padLeft(2, '0')}';

    return TactileScale(
      pressedScale: 0.98,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: _hovered ? AppTheme.elevated : AppTheme.hubCardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: _hovered ? AppTheme.accent : AppTheme.hubHairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 68,
                    height: 46,
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: AppTheme.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: hasCover
                        ? Image.file(
                            File(s.coverPath!),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Center(
                              child: Icon(
                                Icons.movie_creation_outlined,
                                size: 18,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          )
                        : const Center(
                            child: Icon(
                              Icons.movie_creation_outlined,
                              size: 18,
                              color: AppTheme.textMuted,
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          s.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${s.aspectRatioLabel} · ${TimecodeFormatter.formatCompact(s.durationMs)} · $dateStr',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.monoStyle.copyWith(
                            fontSize: 10.5,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _projectMenu(
                    onOpen: widget.onOpen,
                    onRename: widget.onRename,
                    onDuplicate: widget.onDuplicate,
                    onDelete: widget.onDelete,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _projectMenu({
  required VoidCallback onOpen,
  required VoidCallback onRename,
  required VoidCallback onDuplicate,
  required VoidCallback onDelete,
}) {
  return PopupMenuButton<String>(
    icon: const Icon(
      Icons.more_vert,
      size: 17,
      color: AppTheme.textSecondary,
    ),
    onSelected: (value) {
      if (value == 'open') onOpen();
      if (value == 'rename') onRename();
      if (value == 'duplicate') onDuplicate();
      if (value == 'delete') onDelete();
    },
    itemBuilder: (context) {
      final l10n = context.l10n;
      return <PopupMenuEntry<String>>[
        PopupMenuItem(value: 'open', child: Text(l10n.actionOpen)),
        PopupMenuItem(value: 'rename', child: Text(l10n.actionRename)),
        PopupMenuItem(value: 'duplicate', child: Text(l10n.actionDuplicate)),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'delete', child: Text(l10n.actionDelete)),
      ];
    },
  );
}

class _CreateProjectDialog extends StatefulWidget {
  const _CreateProjectDialog();

  @override
  State<_CreateProjectDialog> createState() => _CreateProjectDialogState();
}

class _CreateProjectDialogState extends State<_CreateProjectDialog> {
  final TextEditingController _nameCtrl =
      TextEditingController(text: 'Untitled Project');
  final TextEditingController _customWCtrl = TextEditingController(text: '4');
  final TextEditingController _customHCtrl = TextEditingController(text: '5');
  AspectRatioPreset _selectedRatio = AspectRatioPreset.landscape16x9;

  static final List<AspectRatioPreset> _presets = AspectRatioPreset.values
      .where((p) => p != AspectRatioPreset.custom)
      .toList(growable: false);

  @override
  void dispose() {
    _nameCtrl.dispose();
    _customWCtrl.dispose();
    _customHCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final isCustom = _selectedRatio == AspectRatioPreset.custom;
    final cw = isCustom
        ? (int.tryParse(_customWCtrl.text.trim()) ?? 16).clamp(1, 10000)
        : null;
    final ch = isCustom
        ? (int.tryParse(_customHCtrl.text.trim()) ?? 9).clamp(1, 10000)
        : null;
    Navigator.of(context).pop((
      name: _nameCtrl.text,
      aspectRatio: _selectedRatio,
      customWidth: cw,
      customHeight: ch,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cw = int.tryParse(_customWCtrl.text.trim()) ?? 0;
    final ch = int.tryParse(_customHCtrl.text.trim()) ?? 0;
    final customValid = cw >= 1 && ch >= 1;
    final canCreate = _selectedRatio != AspectRatioPreset.custom || customValid;

    final l10n = context.l10n;
    return KosmoricGlassDialog(
      maxWidth: 430,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      title: Text(l10n.actionNewProject),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              l10n.projectNameLabel,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _nameCtrl,
              autofocus: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (canCreate) _submit();
              },
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  l10n.aspectRatioLabel,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  _selectedRatio == AspectRatioPreset.custom
                      ? (customValid
                          ? AspectRatioPreset.custom.resolveLabel(
                              customWidth: cw,
                              customHeight: ch,
                            )
                          : 'Enter W & H')
                      : _selectedRatio.description,
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 11,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var row = 0; row < 2; row++) ...<Widget>[
              if (row > 0) const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  for (var col = 0; col < 3; col++) ...<Widget>[
                    if (col > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _ratioTile(
                        preset: _presets[row * 3 + col],
                        selected: _selectedRatio == _presets[row * 3 + col],
                        onTap: () => setState(
                          () => _selectedRatio = _presets[row * 3 + col],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 8),
            TactileScale(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(
                  () => _selectedRatio = AspectRatioPreset.custom,
                ),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _selectedRatio == AspectRatioPreset.custom
                        ? AppTheme.accent
                        : AppTheme.elevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _selectedRatio == AspectRatioPreset.custom
                          ? AppTheme.accent
                          : AppTheme.border,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        Icons.aspect_ratio,
                        size: 15,
                        color: _selectedRatio == AspectRatioPreset.custom
                            ? AppTheme.onAccent
                            : AppTheme.textPrimary,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'Custom Ratio (W : H)',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _selectedRatio == AspectRatioPreset.custom
                              ? AppTheme.onAccent
                              : AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_selectedRatio == AspectRatioPreset.custom) ...<Widget>[
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _customWCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Width',
                        hintText: 'e.g. 1080',
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      ':',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _customHCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Height',
                        hintText: 'e.g. 1350',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(l10n.actionCancel),
        ),
        TactileScale(
          enabled: canCreate,
          child: FilledButton(
            onPressed: canCreate ? _submit : null,
            child: Text(l10n.actionCreate),
          ),
        ),
      ],
    );
  }

  Widget _ratioTile({
    required AspectRatioPreset preset,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return TactileScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? AppTheme.accent : AppTheme.elevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? AppTheme.accent : AppTheme.border,
            ),
          ),
          child: Column(
            children: <Widget>[
              Text(
                preset.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? AppTheme.onAccent : AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  preset.description,
                  style: TextStyle(
                    fontSize: 10,
                    color: selected ? AppTheme.onAccent : AppTheme.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
