import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/project.dart';
import '../editor/editor_screen.dart';
import '../settings/settings_screen.dart';
import '../shared/cutkel_logo.dart';
import '../shared/glass_widgets.dart';
import 'projects_controller.dart';

class ProjectHubScreen extends ConsumerStatefulWidget {
  const ProjectHubScreen({super.key});

  @override
  ConsumerState<ProjectHubScreen> createState() => _ProjectHubScreenState();
}

class _ProjectHubScreenState extends ConsumerState<ProjectHubScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  ProjectSortMode _sortMode = ProjectSortMode.recentFirst;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectListProvider);

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Column(
        children: <Widget>[
          _buildTopBar(context),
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
                  return _buildEmptyState(context);
                }
                if (filtered.isEmpty) {
                  return Center(
                    child: Text(
                      'No projects match "${_searchCtrl.text.trim()}"',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                }
                return _buildProjectGrid(context, filtered);
              },
            ),
          ),
          const Divider(height: 1, color: AppTheme.border),
          ColoredBox(
            color: AppTheme.background,
            child: SafeArea(
              top: false,
              child: Container(
                height: 44,
                width: double.infinity,
                alignment: Alignment.center,
                child: InkWell(
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => openCutkelSettingsScreen(context),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      'Built by Kosmoric',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.25,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return KosmoricGlass(
      borderRadius: BorderRadius.zero,
      bottomEdgeOnly: true,
      showShadow: false,
      sigma: 14,
      tint: AppTheme.glassSurface,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 860;
            final ultraCompact = constraints.maxWidth < 680;

            final sortButton = TactileScale(
              child: PopupMenuButton<ProjectSortMode>(
                tooltip: 'Sort projects',
                initialValue: _sortMode,
                onSelected: (mode) => setState(() => _sortMode = mode),
                itemBuilder: (context) =>
                    const <PopupMenuEntry<ProjectSortMode>>[
                  PopupMenuItem(
                    value: ProjectSortMode.recentFirst,
                    child: Text('Last modified'),
                  ),
                  PopupMenuItem(
                    value: ProjectSortMode.nameAsc,
                    child: Text('Name (A–Z)'),
                  ),
                  PopupMenuItem(
                    value: ProjectSortMode.longestFirst,
                    child: Text('Duration'),
                  ),
                ],
                child: Container(
                  height: ultraCompact ? 40 : 36,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: AppTheme.elevated.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.glassBorderTop),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(
                        Icons.sort,
                        size: 16,
                        color: AppTheme.textPrimary,
                      ),
                      if (!ultraCompact) ...<Widget>[
                        const SizedBox(width: 6),
                        const Text(
                          'Sort',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );

            final searchField = TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: ultraCompact
                    ? 'Search projects...'
                    : (compact ? 'Search...' : 'Search local projects...'),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 17,
                  color: AppTheme.textMuted,
                ),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(
                          Icons.close,
                          size: 15,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      ),
              ),
            );

            if (ultraCompact) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const CutkelLogo(size: 28),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Settings & About',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => openCutkelSettingsScreen(context),
                          icon: const Icon(
                            Icons.settings_outlined,
                            size: 20,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        TactileScale(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              minimumSize: const Size(0, 38),
                            ),
                            onPressed: () => _showCreateProjectDialog(context),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('New'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: SizedBox(height: 40, child: searchField),
                        ),
                        const SizedBox(width: 8),
                        sortButton,
                      ],
                    ),
                  ],
                ),
              );
            }

            return Container(
              height: 66,
              padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 28),
              child: Row(
                children: <Widget>[
                  CutkelLogo(size: compact ? 26 : 30),
                  if (!compact) ...<Widget>[
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.elevated,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: const Text(
                        'OFFLINE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.9,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 14),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: compact ? 190 : 250,
                        ),
                        child: searchField,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  sortButton,
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Settings & About',
                    onPressed: () => openCutkelSettingsScreen(context),
                    icon: const Icon(
                      Icons.settings_outlined,
                      size: 19,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TactileScale(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 12 : 16,
                          vertical: 11,
                        ),
                      ),
                      onPressed: () => _showCreateProjectDialog(context),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('New Project'),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: KosmoricGlass(
          constraints: const BoxConstraints(maxWidth: 440),
          borderRadius: BorderRadius.circular(14),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CutkelLogo(size: 54, showWordmark: false),
              const SizedBox(height: 22),
              Text(
                'No local projects yet',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'Create a blank project and import your own video, image, or audio files. Everything stays on your device.',
                textAlign: TextAlign.center,
                style:
                    Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 24),
              TactileScale(
                child: FilledButton.icon(
                  onPressed: () => _showCreateProjectDialog(context),
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Create First Project'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProjectGrid(
    BuildContext context,
    List<ProjectSummary> projects,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final crossAxisCount = width >= 1280
            ? 4
            : (width >= 900 ? 3 : (width >= 600 ? 2 : 1));
        return GridView.builder(
          padding: EdgeInsets.all(width < 600 ? 16 : 28),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 18,
            crossAxisSpacing: 18,
            childAspectRatio: 1.28,
          ),
          itemCount: projects.length,
          itemBuilder: (context, index) {
            final summary = projects[index];
            return _ProjectCard(
              summary: summary,
              onOpen: () => _openProject(summary.id),
              onRename: () => _showRenameDialog(context, summary),
              onDelete: () => _showDeleteDialog(context, summary),
            );
          },
        );
      },
    );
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

  Future<void> _openProject(String projectId) async {
    await pushKosmoricRoute<void>(
      context,
      EditorScreen(projectId: projectId),
    );
    if (mounted) {
      await ref.read(projectListProvider.notifier).refresh();
    }
  }

  Future<void> _showCreateProjectDialog(BuildContext context) async {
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

    if (result != null && mounted) {
      final project = await ref.read(projectListProvider.notifier).createProject(
            name: result.name,
            aspectRatio: result.aspectRatio,
            customAspectWidth: result.customWidth,
            customAspectHeight: result.customHeight,
          );
      await _openProject(project.id);
    }
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    ProjectSummary summary,
  ) async {
    final ctrl = TextEditingController(text: summary.name);
    final confirmed = await showKosmoricDialog<bool>(
      context: context,
      builder: (dialogCtx) => KosmoricGlassDialog(
        maxWidth: 380,
        title: const Text('Rename Project'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (_) => Navigator.of(dialogCtx).pop(true),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Rename'),
          ),
        ],
      ),
    );

    if (confirmed == true && ctrl.text.trim().isNotEmpty && mounted) {
      await ref
          .read(projectListProvider.notifier)
          .renameProject(summary.id, ctrl.text.trim());
    }
    ctrl.dispose();
  }

  Future<void> _showDeleteDialog(
    BuildContext context,
    ProjectSummary summary,
  ) async {
    final confirmed = await showKosmoricDialog<bool>(
      context: context,
      builder: (dialogCtx) => KosmoricGlassDialog(
        maxWidth: 390,
        title: const Text('Delete Project?'),
        content: Text(
          'Remove "${summary.name}" and its local thumbnails/waveforms? Your original media files will NOT be deleted.',
          style: Theme.of(dialogCtx).textTheme.bodySmall,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(projectListProvider.notifier).deleteProject(summary.id);
    }
  }
}

class _ProjectCard extends StatefulWidget {
  const _ProjectCard({
    required this.summary,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final ProjectSummary summary;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<_ProjectCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final hasCover = s.coverPath != null && File(s.coverPath!).existsSync();
    final updated = DateTime.fromMillisecondsSinceEpoch(s.updatedAtMs);
    final dateStr =
        '${updated.year}-${updated.month.toString().padLeft(2, '0')}-${updated.day.toString().padLeft(2, '0')}';

    // Opaque matte card surface (no BackdropFilter inside scrolling grid items!)
    // enhanced with smooth hover elevation + tactile press scale.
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
            color: _hovered ? AppTheme.elevated : AppTheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: BorderSide(
                color: _hovered ? AppTheme.accent : AppTheme.border,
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
                              errorBuilder: (_, _, _) => _placeholderThumb(),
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
                    PopupMenuButton<String>(
                      icon: const Icon(
                        Icons.more_vert,
                        size: 17,
                        color: AppTheme.textSecondary,
                      ),
                      onSelected: (value) {
                        if (value == 'open') widget.onOpen();
                        if (value == 'rename') widget.onRename();
                        if (value == 'delete') widget.onDelete();
                      },
                      itemBuilder: (context) => const <PopupMenuEntry<String>>[
                        PopupMenuItem(value: 'open', child: Text('Open')),
                        PopupMenuItem(value: 'rename', child: Text('Rename')),
                        PopupMenuDivider(),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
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

    return KosmoricGlassDialog(
      maxWidth: 430,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      title: const Text('New Project'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
                Text(
                  'Project name',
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
                      'Aspect ratio',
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
                            selected:
                                _selectedRatio == _presets[row * 3 + col],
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
                InkWell(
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
          child: const Text('Cancel'),
        ),
        TactileScale(
          enabled: canCreate,
          child: FilledButton(
            onPressed: canCreate ? _submit : null,
            child: const Text('Create'),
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
