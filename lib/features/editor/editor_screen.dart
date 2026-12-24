import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/preview/media_kit_preview_engine.dart';
import '../../services/preview/preview_engine.dart';
import '../../services/providers.dart';
import '../export/export_dialog.dart';
import '../settings/settings_screen.dart';
import '../shared/cutkel_logo.dart';
import '../timeline/timeline_panel.dart';
import 'editor_controller.dart';
import 'widgets/clip_inspector.dart';
import 'widgets/media_bin_panel.dart';
import 'widgets/preview_stage.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    super.key,
    required this.projectId,
  });

  final String projectId;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen>
    with SingleTickerProviderStateMixin {
  late final EditorSessionController _controller;
  late final PreviewEngine _previewEngine;
  final FocusNode _shortcutFocus = FocusNode();

  int _activeDrawerTab = 0; // 0 = Media, 1 = Text, 2 = Audio
  double _timelineHeight = 290;
  String? _lastShownError;
  String? _lastShownStatus;

  @override
  void initState() {
    super.initState();
    _controller = EditorSessionController(
      projectId: widget.projectId,
      repository: ref.read(projectRepositoryProvider),
      ffmpeg: ref.read(ffmpegExecutorProvider),
      picker: ref.read(mediaPickerProvider),
      cacheManager: ref.read(cacheManagerProvider),
      logger: ref.read(localLoggerProvider),
    );
    _previewEngine = MediaKitPreviewEngine(
      logger: ref.read(localLoggerProvider),
    );
    _previewEngine.attachTicker(this);
    _controller.addListener(_onControllerChanged);
    unawaited(_controller.load());
  }

  void _onControllerChanged() {
    final s = _controller.state;
    if (s != null) {
      unawaited(_previewEngine.syncProject(s.project));

      if (mounted) {
        if (s.errorMessage != null && s.errorMessage != _lastShownError) {
          _lastShownError = s.errorMessage;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(s.errorMessage!)),
          );
          _controller.clearMessages();
          _lastShownError = null;
        } else if (s.statusMessage != null &&
            s.statusMessage != _lastShownStatus &&
            !s.isImporting) {
          _lastShownStatus = s.statusMessage;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(s.statusMessage!),
            ),
          );
          _controller.clearMessages();
          _lastShownStatus = null;
        }
      }
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    unawaited(_controller.saveNow());
    unawaited(_previewEngine.dispose());
    _controller.dispose();
    _shortcutFocus.dispose();
    super.dispose();
  }

  bool get _isEditingText {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return false;
    final ctx = primary.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<TextField>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _isEditingText) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;

    if (key == LogicalKeyboardKey.space) {
      unawaited(_previewEngine.togglePlayPause());
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.keyS && !ctrl) ||
        (key == LogicalKeyboardKey.keyB && ctrl)) {
      _controller.splitAtPlayhead(_previewEngine.playheadMs.value);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      _controller.deleteSelected();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyZ && ctrl) {
      if (shift) {
        _controller.redo();
      } else {
        _controller.undo();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyY && ctrl) {
      _controller.redo();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && !ctrl) {
      _controller.toggleMuteSelected();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final step = shift ? 1000 : 100;
      unawaited(
        _previewEngine.seekTo(_previewEngine.playheadMs.value - step),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final step = shift ? 1000 : 100;
      unawaited(
        _previewEngine.seekTo(_previewEngine.playheadMs.value + step),
      );
      return KeyEventResult.handled;
    }
    if (ctrl &&
        (key == LogicalKeyboardKey.equal ||
            key == LogicalKeyboardKey.numpadAdd)) {
      _controller.zoomIn();
      return KeyEventResult.handled;
    }
    if (ctrl &&
        (key == LogicalKeyboardKey.minus ||
            key == LogicalKeyboardKey.numpadSubtract)) {
      _controller.zoomOut();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (_controller.isLoading) {
      return const Scaffold(
        backgroundColor: AppTheme.background,
        body: Center(
          child: CircularProgressIndicator(color: AppTheme.accent),
        ),
      );
    }

    if (_controller.loadError != null || _controller.state == null) {
      return Scaffold(
        backgroundColor: AppTheme.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.error_outline,
                color: AppTheme.textPrimary,
                size: 34,
              ),
              const SizedBox(height: 12),
              Text(_controller.loadError ?? 'Could not open project.'),
              const SizedBox(height: 18),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Back to Projects'),
              ),
            ],
          ),
        ),
      );
    }

    final state = _controller.state!;
    return Focus(
      focusNode: _shortcutFocus,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: AppTheme.background,
        body: Column(
          children: <Widget>[
            _buildTopBar(state),
            const Divider(height: 1, color: AppTheme.border),
            // Upper Precision Workbench
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildLeftRail(),
                  const VerticalDivider(width: 1, color: AppTheme.border),
                  MediaBinPanel(
                    controller: _controller,
                    editorState: state,
                    activeTab: _activeDrawerTab,
                    onAddText: _addTextAtPlayhead,
                    currentPlayheadMs: () => _previewEngine.playheadMs.value,
                  ),
                  const VerticalDivider(width: 1, color: AppTheme.border),
                  Expanded(
                    child: PreviewStage(
                      previewEngine: _previewEngine,
                      controller: _controller,
                      editorState: state,
                    ),
                  ),
                  const VerticalDivider(width: 1, color: AppTheme.border),
                  ClipInspectorPanel(
                    controller: _controller,
                    editorState: state,
                  ),
                ],
              ),
            ),
            // Resizable horizontal splitter
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (d) {
                setState(() {
                  _timelineHeight =
                      (_timelineHeight - d.delta.dy).clamp(240.0, 480.0);
                });
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeUpDown,
                child: Container(
                  height: 5,
                  color: AppTheme.border,
                  alignment: Alignment.center,
                  child: Container(
                    width: 44,
                    height: 1.5,
                    decoration: BoxDecoration(
                      color: AppTheme.textMuted,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ),
            ),
            // Bottom Multi-Track Timeline
            SizedBox(
              height: _timelineHeight,
              child: TimelinePanel(
                controller: _controller,
                editorState: state,
                playheadMs: _previewEngine.playheadMs,
                onSeek: (ms, {exact = true}) =>
                    unawaited(_previewEngine.seekTo(ms, exact: exact)),
                onSplit: () => _controller
                    .splitAtPlayhead(_previewEngine.playheadMs.value),
                onAddText: _addTextAtPlayhead,
                onImportQuick: () => _controller.importMedia(
                  filter: MediaImportFilter.all,
                  autoAddToTimeline: true,
                  playheadMs: _previewEngine.playheadMs.value,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(EditorState state) {
    final project = state.project;
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: AppTheme.surface,
      child: Row(
        children: <Widget>[
          IconButton(
            tooltip: 'Back to Projects',
            visualDensity: VisualDensity.compact,
            onPressed: () async {
              await _previewEngine.pause();
              await _controller.saveNow();
              if (mounted) Navigator.of(context).pop();
            },
            icon: const Icon(
              Icons.arrow_back,
              size: 18,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(width: 6),
          const CutkelLogo(size: 22, showWordmark: false),
          const SizedBox(width: 8),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _promptRename(project.name),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.edit_outlined,
                    size: 13,
                    color: AppTheme.textMuted,
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          // Aspect ratio monochrome segmented switcher (16:9, 9:16, 1:1)
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: AspectRatioPreset.values.map((preset) {
                final active = project.aspectRatio == preset;
                return InkWell(
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => _controller.setAspectRatio(preset),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: active ? AppTheme.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      preset.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: active ? AppTheme.onAccent : AppTheme.textMuted,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(width: 10),
          IconButton(
            tooltip: 'Undo (Ctrl+Z)',
            visualDensity: VisualDensity.compact,
            onPressed: state.canUndo ? _controller.undo : null,
            icon: const Icon(Icons.undo, size: 18),
          ),
          IconButton(
            tooltip: 'Redo (Ctrl+Y)',
            visualDensity: VisualDensity.compact,
            onPressed: state.canRedo ? _controller.redo : null,
            icon: const Icon(Icons.redo, size: 18),
          ),
          IconButton(
            tooltip: 'Settings & About',
            visualDensity: VisualDensity.compact,
            onPressed: () => openCutkelSettingsScreen(context),
            icon: const Icon(Icons.settings_outlined, size: 18),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              minimumSize: const Size(0, 34),
            ),
            onPressed: () async {
              await _previewEngine.pause();
              await _controller.saveNow();
              if (!mounted) return;
              await showExportDialog(
                context: context,
                project: _controller.state!.project,
                projectDir: _controller.state!.projectDir,
              );
            },
            icon: const Icon(Icons.ios_share, size: 15),
            label: const Text('Export'),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftRail() {
    return Container(
      width: 58,
      color: AppTheme.background,
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        children: <Widget>[
          _railItem(0, Icons.perm_media_outlined, 'Media'),
          const SizedBox(height: 8),
          _railItem(1, Icons.text_fields, 'Text'),
          const SizedBox(height: 8),
          _railItem(2, Icons.graphic_eq, 'Audio'),
        ],
      ),
    );
  }

  Widget _railItem(int index, IconData icon, String label) {
    final active = _activeDrawerTab == index;
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _activeDrawerTab = index),
        child: Container(
          width: 44,
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? AppTheme.elevated : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: active
                ? Border.all(color: AppTheme.accent, width: 1)
                : Border.all(color: Colors.transparent),
          ),
          child: Column(
            children: <Widget>[
              Icon(
                icon,
                size: 18,
                color: active ? AppTheme.textPrimary : AppTheme.textMuted,
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w500,
                  color: active ? AppTheme.textPrimary : AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _addTextAtPlayhead() {
    _controller.addTextOverlay(
      atMs: _previewEngine.playheadMs.value,
      text: 'New Text',
    );
  }

  Future<void> _promptRename(String currentName) async {
    final ctrl = TextEditingController(text: currentName);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Project'),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            onSubmitted: (_) => Navigator.of(ctx).pop(true),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      _controller.renameProject(ctrl.text.trim());
    }
    ctrl.dispose();
  }
}
