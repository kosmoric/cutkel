import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/project.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/preview/media_kit_preview_engine.dart';
import '../../services/preview/preview_engine.dart';
import '../../services/providers.dart';
import '../export/export_dialog.dart';
import '../settings/settings_screen.dart';
import '../shared/custom_ratio_dialog.dart';
import '../shared/cutkel_logo.dart';
import '../shared/glass_widgets.dart';
import '../timeline/timeline_panel.dart';
import 'editor_controller.dart';
import 'mobile/mobile_editor_shell.dart';
import 'widgets/clip_inspector.dart';
import 'widgets/media_bin_panel.dart';
import 'widgets/preview_stage.dart';
import 'widgets/shortcuts_dialog.dart';
import 'widgets/silence_remover_dialog.dart';
import 'widgets/tts_editor_sheet.dart';
import 'widgets/voiceover_dialog.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({
    super.key,
    required this.projectId,
    this.initialImportPaths,
  });

  final String projectId;
  final List<String>? initialImportPaths;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen>
    with SingleTickerProviderStateMixin {
  late final EditorSessionController _controller;
  late final PreviewEngine _previewEngine;
  final FocusNode _shortcutFocus = FocusNode();

  int _activeDrawerTab = 0; // 0 = Media, 1 = Text, 2 = Audio
  bool _isMediaBinCollapsed = false;
  double _timelineHeight = 348;
  String? _lastShownError;
  String? _lastShownStatus;
  bool _isPopping = false;

  Future<void> _handleExitEditor() async {
    if (_isPopping) return;
    setState(() => _isPopping = true);
    try {
      await _previewEngine.pause();
      await _controller.saveNow();
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _controller = EditorSessionController(
      projectId: widget.projectId,
      repository: ref.read(projectRepositoryProvider),
      ffmpeg: ref.read(ffmpegExecutorProvider),
      picker: ref.read(mediaPickerProvider),
      cacheManager: ref.read(cacheManagerProvider),
      fontManager: ref.read(fontManagerProvider),
      logger: ref.read(localLoggerProvider),
      proxyService: ref.read(proxyServiceProvider),
    );
    _previewEngine = MediaKitPreviewEngine(
      logger: ref.read(localLoggerProvider),
    );
    _previewEngine.attachTicker(this);
    _controller.addListener(_onControllerChanged);
    unawaited(_initEditor());
  }

  Future<void> _initEditor() async {
    await _controller.load();
    final initialPaths = widget.initialImportPaths;
    if (mounted && initialPaths != null && initialPaths.isNotEmpty) {
      await _controller.importMediaPaths(
        initialPaths,
        autoAddToTimeline: true,
      );
    }
  }

  void _onControllerChanged() {
    final s = _controller.state;
    if (s != null) {
      _previewEngine.setProxyConfig(
        enabled: s.proxyModeEnabled,
        proxyPathsByAssetId: s.proxyPathsByAssetId,
      );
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
          final sharePath = s.pendingSharePath;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: Duration(seconds: sharePath != null ? 6 : 2),
              content: Text(s.statusMessage!),
              action: sharePath != null
                  ? SnackBarAction(
                      label: 'Share',
                      onPressed: () =>
                          unawaited(_controller.shareLocalFile(sharePath)),
                    )
                  : null,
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
    if (_controller.isDirty) {
      unawaited(_controller.saveNow(notify: false));
    }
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
    if (key == LogicalKeyboardKey.keyD && ctrl) {
      _controller.duplicateSelected();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && !ctrl) {
      _controller.toggleMuteSelected();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyK && !ctrl) {
      _controller.upsertKeyframeAtPlayhead(_previewEngine.playheadMs.value);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      // Frame-by-frame scrub (~1 frame at 30fps), or 0.5s with Shift.
      final step = shift ? 500 : 33;
      unawaited(
        _previewEngine.seekTo(_previewEngine.playheadMs.value - step),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final step = shift ? 500 : 33;
      unawaited(
        _previewEngine.seekTo(_previewEngine.playheadMs.value + step),
      );
      return KeyEventResult.handled;
    }
    // Zoom timeline with plain +/- (or =) as well as Ctrl+±.
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _controller.zoomIn();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _controller.zoomOut();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.slash && shift) {
      unawaited(showShortcutsDialog(context));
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
    return PopScope(
      canPop: _isPopping,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleExitEditor());
        }
      },
      child: Focus(
        focusNode: _shortcutFocus,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          backgroundColor: AppTheme.background,
          body: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 720) {
                return MobileEditorShell(
                  controller: _controller,
                  editorState: state,
                  previewEngine: _previewEngine,
                  onBack: _handleExitEditor,
                onExport: () async {
                  await _previewEngine.pause();
                  await _controller.saveNow();
                  if (!context.mounted) return;
                  await showExportDialog(
                    context: context,
                    project: _controller.state!.project,
                    projectDir: _controller.state!.projectDir,
                  );
                },
                onOpenMediaSheet: _openMobileDrawerSheet,
                onOpenTtsForTextClip: (clip) => unawaited(
                  _openTtsSheet(
                    initialText: clip.text,
                    alignStartMs: clip.timelineStartMs,
                    heading: 'Read Aloud (Male Voice)',
                  ),
                ),
                onOpenSilenceRemover: (target) =>
                    unawaited(_openSilenceRemover(target)),
                onToggleProxyMode: () => unawaited(_toggleProxyModeAndSync()),
              );
            }

            final isCompact = constraints.maxWidth < 940;
            return Column(
              children: <Widget>[
                KosmoricGlass(
                  borderRadius: BorderRadius.zero,
                  bottomEdgeOnly: true,
                  showShadow: false,
                  sigma: 14,
                  tint: AppTheme.glassSurface,
                  child: SafeArea(
                    bottom: false,
                    child: _buildTopBar(state, compact: isCompact),
                  ),
                ),
                if (isCompact)
                  Expanded(
                    child: ColoredBox(
                      color: AppTheme.surface,
                      child: SafeArea(
                        top: false,
                        child: _buildMobileBody(state),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: SafeArea(
                      top: false,
                      child: _buildDesktopBody(state),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
      ),
    );
  }

  Widget _buildDesktopBody(EditorState state) {
    return Column(
      children: <Widget>[
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildLeftRail(),
              const VerticalDivider(width: 1, color: AppTheme.border),
              ClipRect(
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.centerLeft,
                  widthFactor: _isMediaBinCollapsed ? 0.0 : 1.0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      MediaBinPanel(
                        controller: _controller,
                        editorState: state,
                        activeTab: _activeDrawerTab,
                        onAddText: _addTextAtPlayhead,
                        onOpenVoiceover: _openVoiceoverRecorder,
                        onOpenTts: () => unawaited(_openTtsSheet()),
                        currentPlayheadMs: () => _previewEngine.playheadMs.value,
                      ),
                      const VerticalDivider(width: 1, color: AppTheme.border),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: PreviewStage(
                  previewEngine: _previewEngine,
                  controller: _controller,
                  editorState: state,
                ),
              ),
              const VerticalDivider(width: 1, color: AppTheme.border),
              ValueListenableBuilder<int>(
                valueListenable: _previewEngine.playheadMs,
                builder: (context, ms, _) {
                  return ClipInspectorPanel(
                    controller: _controller,
                    editorState: state,
                    playheadMs: ms,
                    onSeek: (target) =>
                        unawaited(_previewEngine.seekTo(target, exact: true)),
                    onReadAloudTextClip: (clip) => unawaited(
                      _openTtsSheet(
                        initialText: clip.text,
                        alignStartMs: clip.timelineStartMs,
                        heading: 'Read Aloud (Male Voice)',
                      ),
                    ),
                    onOpenSilenceRemover: (target) =>
                        unawaited(_openSilenceRemover(target)),
                  );
                },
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
                  (_timelineHeight - d.delta.dy).clamp(280.0, 520.0);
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
        SizedBox(
          height: _timelineHeight,
          child: TimelinePanel(
            controller: _controller,
            editorState: state,
            playheadMs: _previewEngine.playheadMs,
            isPlaying: _previewEngine.isPlaying,
            onSeek: (ms, {exact = true}) =>
                unawaited(_previewEngine.seekTo(ms, exact: exact)),
            onSplit: () =>
                _controller.splitAtPlayhead(_previewEngine.playheadMs.value),
            onAddText: _addTextAtPlayhead,
            onOpenVoiceover: _openVoiceoverRecorder,
            onImportQuick: () => _controller.importMedia(
              filter: MediaImportFilter.all,
              autoAddToTimeline: true,
              playheadMs: _previewEngine.playheadMs.value,
            ),
          ),
        ),
      ],
    );
  }

  /// Touch-friendly clean mobile layout modeled around maximum preview space,
  /// zero duplicate controls, and compact icon-only track headers.
  Widget _buildMobileBody(EditorState state) {
    return Column(
      children: <Widget>[
        Expanded(
          child: PreviewStage(
            previewEngine: _previewEngine,
            controller: _controller,
            editorState: state,
            compact: true,
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        SizedBox(
          height: 274,
          child: TimelinePanel(
            controller: _controller,
            editorState: state,
            playheadMs: _previewEngine.playheadMs,
            isPlaying: _previewEngine.isPlaying,
            compact: true,
            onSeek: (ms, {exact = true}) =>
                unawaited(_previewEngine.seekTo(ms, exact: exact)),
            onSplit: () =>
                _controller.splitAtPlayhead(_previewEngine.playheadMs.value),
            onAddText: _addTextAtPlayhead,
            onOpenVoiceover: _openVoiceoverRecorder,
            onImportQuick: () => _controller.importMedia(
              filter: MediaImportFilter.all,
              autoAddToTimeline: true,
              playheadMs: _previewEngine.playheadMs.value,
            ),
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        Container(
          height: 58,
          color: AppTheme.surface,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: <Widget>[
              _mobileNavButton(Icons.perm_media_outlined, 'Media', () {
                _openMobileDrawerSheet(0);
              }),
              _mobileNavButton(Icons.tune_outlined, 'Edit', () {
                _openMobileInspectorSheet();
              }),
              _mobileNavButton(Icons.text_fields, 'Text', () {
                _openMobileDrawerSheet(1);
              }),
              _mobileNavButton(Icons.graphic_eq, 'Audio', () {
                _openMobileDrawerSheet(2);
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _mobileNavButton(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon, size: 19, color: AppTheme.textPrimary),
            const SizedBox(height: 3),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMobileDrawerSheet(int tab) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.72,
        child: KosmoricGlass(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          sigma: 16,
          tint: AppTheme.glassSurfaceDialog,
          child: ListenableBuilder(
            listenable: _controller,
            builder: (ctx, _) {
              final s = _controller.state;
              if (s == null) return const SizedBox.shrink();
              return MediaBinPanel(
                controller: _controller,
                editorState: s,
                activeTab: tab,
                fullWidth: true,
                onAddText: () {
                  _addTextAtPlayhead();
                  Navigator.of(ctx).pop();
                },
                onOpenVoiceover: () {
                  Navigator.of(ctx).pop();
                  unawaited(_openVoiceoverRecorder());
                },
                onOpenTts: () {
                  Navigator.of(ctx).pop();
                  unawaited(_openTtsSheet());
                },
                currentPlayheadMs: () => _previewEngine.playheadMs.value,
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openMobileInspectorSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.78,
        child: KosmoricGlass(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          sigma: 16,
          tint: AppTheme.glassSurfaceDialog,
          child: ListenableBuilder(
            listenable: _controller,
            builder: (ctx, _) {
              final s = _controller.state;
              if (s == null) return const SizedBox.shrink();
              return ValueListenableBuilder<int>(
                valueListenable: _previewEngine.playheadMs,
                builder: (_, ms, _) => ClipInspectorPanel(
                  controller: _controller,
                  editorState: s,
                  playheadMs: ms,
                  fullWidth: true,
                  onSeek: (target) =>
                      unawaited(_previewEngine.seekTo(target, exact: true)),
                  onReadAloudTextClip: (clip) {
                    Navigator.of(ctx).pop();
                    unawaited(
                      _openTtsSheet(
                        initialText: clip.text,
                        alignStartMs: clip.timelineStartMs,
                        heading: 'Read Aloud (Male Voice)',
                      ),
                    );
                  },
                  onOpenSilenceRemover: (target) {
                    Navigator.of(ctx).pop();
                    unawaited(_openSilenceRemover(target));
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(EditorState state, {required bool compact}) {
    final project = state.project;
    final isOverflowRatio = const <AspectRatioPreset>{
      AspectRatioPreset.portrait4x5,
      AspectRatioPreset.classic4x3,
      AspectRatioPreset.cinema21x9,
      AspectRatioPreset.custom,
    }.contains(project.aspectRatio);
    final selectedRatioKey = switch (project.aspectRatio) {
      AspectRatioPreset.landscape16x9 => '16:9',
      AspectRatioPreset.portrait9x16 => '9:16',
      AspectRatioPreset.square1x1 => '1:1',
      _ => 'more',
    };

    return SizedBox(
      height: 50,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
        child: Row(
          children: <Widget>[
          IconButton(
            tooltip: 'Back to Projects',
            visualDensity: VisualDensity.compact,
            onPressed: _handleExitEditor,
            icon: const Icon(
              Icons.arrow_back,
              size: 18,
              color: AppTheme.textSecondary,
            ),
          ),
          if (!compact) ...<Widget>[
            const SizedBox(width: 4),
            const CutkelLogo(size: 22, showWordmark: false),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _promptRename(project.name),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        project.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    if (!compact) ...<Widget>[
                      const SizedBox(width: 5),
                      const Icon(
                        Icons.edit_outlined,
                        size: 12.5,
                        color: AppTheme.textMuted,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (!compact) ...<Widget>[
            const SizedBox(width: 8),
            Text(
              state.isSaving ? 'Saving...' : 'Saved',
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10,
                color: AppTheme.textMuted,
              ),
            ),
          ],
          const Spacer(),
          // Gliding liquid-glass aspect ratio switcher + overflow ratios (desktop)
          if (!compact) ...<Widget>[
            GlidingGlassSegmentedControl<String>(
              expanded: false,
              segmentWidth: 56,
              borderRadius: 8,
              padding: const EdgeInsets.all(2.5),
              segmentPadding:
                  const EdgeInsets.symmetric(horizontal: 4, vertical: 4.5),
              fontSize: 11,
              selectedValue: selectedRatioKey,
              onSelected: (key) {
                switch (key) {
                  case '16:9':
                    _controller.setAspectRatio(AspectRatioPreset.landscape16x9);
                  case '9:16':
                    _controller.setAspectRatio(AspectRatioPreset.portrait9x16);
                  case '1:1':
                    _controller.setAspectRatio(AspectRatioPreset.square1x1);
                }
              },
              segments: <GlidingSegment<String>>[
                const GlidingSegment<String>(value: '16:9', label: '16:9'),
                const GlidingSegment<String>(value: '9:16', label: '9:16'),
                const GlidingSegment<String>(value: '1:1', label: '1:1'),
                GlidingSegment<String>(
                  value: 'more',
                  label: isOverflowRatio ? project.aspectRatioLabel : 'More',
                  trailingIcon: Icons.arrow_drop_down,
                  customWrapper: (ctx, selected, child) {
                    return PopupMenuButton<AspectRatioPreset>(
                      tooltip: 'More aspect ratios (4:5, 4:3, 21:9, Custom)',
                      initialValue: project.aspectRatio,
                      onSelected: (p) {
                        if (p == AspectRatioPreset.custom) {
                          _promptCustomAspectRatio(project);
                        } else {
                          _controller.setAspectRatio(p);
                        }
                      },
                      itemBuilder: (_) =>
                          const <PopupMenuEntry<AspectRatioPreset>>[
                        PopupMenuItem(
                          value: AspectRatioPreset.portrait4x5,
                          child: Text('4:5 · Social'),
                        ),
                        PopupMenuItem(
                          value: AspectRatioPreset.classic4x3,
                          child: Text('4:3 · Classic'),
                        ),
                        PopupMenuItem(
                          value: AspectRatioPreset.cinema21x9,
                          child: Text('21:9 · Cinema'),
                        ),
                        PopupMenuDivider(height: 1),
                        PopupMenuItem(
                          value: AspectRatioPreset.custom,
                          child: Text('Custom W:H...'),
                        ),
                      ],
                      child: Center(child: child),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(width: 8),
          ],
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
          const SizedBox(width: 4),
          _buildProxyPill(state),
          if (!compact) ...<Widget>[
            IconButton(
              tooltip: 'Keyboard shortcuts (?)',
              visualDensity: VisualDensity.compact,
              onPressed: () => showShortcutsDialog(context),
              icon: const Icon(Icons.keyboard_outlined, size: 18),
            ),
            IconButton(
              tooltip: 'Settings & About',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await openCutkelSettingsScreen(context);
                if (mounted) {
                  await _controller.syncProxySettingsFromDisk();
                }
              },
              icon: const Icon(Icons.settings_outlined, size: 18),
            ),
          ],
          const SizedBox(width: 6),
          TactileScale(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 10 : 14,
                  vertical: 8,
                ),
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
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildLeftRail() {
    const double itemH = 52.0;
    const double gap = 6.0;

    return Container(
      width: 62,
      color: AppTheme.background,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Column(
        children: <Widget>[
          KosmoricGlass(
            borderRadius: BorderRadius.circular(14),
            padding: const EdgeInsets.all(4),
            sigma: 14,
            tint: AppTheme.glassSurface,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 42,
                  height: (itemH * 3) + (gap * 2),
                  child: Stack(
                    children: <Widget>[
                      // Gliding vertical liquid active indicator
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 250),
                        curve: const Cubic(0.22, 1.08, 0.36, 1.0),
                        top: _activeDrawerTab * (itemH + gap),
                        left: 0,
                        right: 0,
                        height: itemH,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          decoration: BoxDecoration(
                            color: _isMediaBinCollapsed
                                ? AppTheme.elevated
                                : AppTheme.accent,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _isMediaBinCollapsed
                                  ? AppTheme.borderStrong
                                  : AppTheme.accent,
                            ),
                            boxShadow: _isMediaBinCollapsed
                                ? null
                                : const <BoxShadow>[
                                    BoxShadow(
                                      color: Color(0x40000000),
                                      blurRadius: 10,
                                      offset: Offset(0, 3),
                                    ),
                                  ],
                          ),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _railItem(
                            0,
                            Icons.perm_media_outlined,
                            'Media',
                            height: itemH,
                          ),
                          const SizedBox(height: gap),
                          _railItem(
                            1,
                            Icons.text_fields,
                            'Text',
                            height: itemH,
                          ),
                          const SizedBox(height: gap),
                          _railItem(
                            2,
                            Icons.graphic_eq,
                            'Audio',
                            height: itemH,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  height: 1,
                  width: 30,
                  color: AppTheme.glassBorderTop,
                ),
                const SizedBox(height: 5),
                _GlassRailTooltip(
                  label: _isMediaBinCollapsed
                      ? 'Expand media panel'
                      : 'Collapse media panel',
                  child: TactileScale(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => setState(
                        () => _isMediaBinCollapsed = !_isMediaBinCollapsed,
                      ),
                      child: SizedBox(
                        width: 42,
                        height: 30,
                        child: Center(
                          child: AnimatedRotation(
                            turns: _isMediaBinCollapsed ? 0.5 : 0.0,
                            duration: const Duration(milliseconds: 240),
                            curve: Curves.easeOutCubic,
                            child: const Icon(
                              Icons.chevron_left,
                              size: 17,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _railItem(
    int index,
    IconData icon,
    String label, {
    required double height,
  }) {
    final active = _activeDrawerTab == index;
    final darkOnWhite = active && !_isMediaBinCollapsed;
    final fg = darkOnWhite
        ? AppTheme.onAccent
        : (active ? AppTheme.textPrimary : AppTheme.textSecondary);

    return _GlassRailTooltip(
      label: active && !_isMediaBinCollapsed ? '$label (click to hide)' : label,
      child: TactileScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() {
              if (_activeDrawerTab == index) {
                _isMediaBinCollapsed = !_isMediaBinCollapsed;
              } else {
                _activeDrawerTab = index;
                _isMediaBinCollapsed = false;
              }
            });
          },
          child: SizedBox(
            width: 42,
            height: height,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 18, color: fg),
                const SizedBox(height: 3),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 9.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: fg,
                  ),
                  child: Text(label),
                ),
              ],
            ),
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

  Future<void> _openVoiceoverRecorder() async {
    final s = _controller.state;
    if (s == null) return;
    await _previewEngine.pause();
    final startMs = _previewEngine.playheadMs.value;
    if (!mounted) return;
    final res = await showVoiceoverRecorderDialog(
      context: context,
      projectDir: s.projectDir,
      startPlayheadMs: startMs,
      onStartPlayback: () {
        unawaited(_previewEngine.seekTo(startMs, exact: true).then((_) {
          if (mounted) unawaited(_previewEngine.play());
        }));
      },
      onStopPlayback: () => unawaited(_previewEngine.pause()),
    );
    if (res != null && mounted) {
      await _controller.importRecordedVoiceover(
        res.path,
        timelineStartMs: res.startMs,
      );
    }
  }

  Future<void> _openTtsSheet({
    String? initialText,
    int? alignStartMs,
    String? heading,
  }) async {
    final s = _controller.state;
    if (s == null) return;
    await _previewEngine.pause();
    final targetMs = alignStartMs ?? _previewEngine.playheadMs.value;
    if (!mounted) return;
    final res = await showEditorTtsSheet(
      context: context,
      projectDir: s.projectDir,
      timelineStartMs: targetMs,
      initialText: initialText,
      heading: heading,
    );
    if (res != null && mounted) {
      await _controller.importGeneratedTtsAudio(
        res.path,
        timelineStartMs: res.startMs,
        voiceName: res.voiceName,
      );
    }
  }

  Future<void> _promptCustomAspectRatio(
    CutkelProject project,
  ) async {
    final res = await showCustomAspectRatioDialog(
      context: context,
      initialWidth: project.customAspectWidth ?? 4,
      initialHeight: project.customAspectHeight ?? 5,
    );
    if (res != null) {
      _controller.setAspectRatio(
        AspectRatioPreset.custom,
        customWidth: res.width,
        customHeight: res.height,
      );
    }
  }

  Future<void> _toggleProxyModeAndSync() async {
    await _controller.toggleProxyMode();
    ref.invalidate(settingsProvider);
  }

  Widget _buildProxyPill(EditorState state) {
    final l10n = context.l10n;
    final proxyOn = state.proxyModeEnabled;
    final proxyBusy = state.isGeneratingProxies;

    return TactileScale(
      child: Tooltip(
        message: proxyOn ? l10n.proxyTooltipOn : l10n.proxyTooltipOff,
        child: InkWell(
          key: const ValueKey<String>('desktop_proxy_toggle'),
          borderRadius: BorderRadius.circular(7),
          onTap: () => unawaited(_toggleProxyModeAndSync()),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: proxyOn ? AppTheme.accent : AppTheme.surface,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: proxyOn ? AppTheme.accent : AppTheme.borderStrong,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (proxyBusy) ...<Widget>[
                  SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: proxyOn ? AppTheme.onAccent : AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  proxyBusy
                      ? l10n.proxyGenerating(
                          state.proxyGeneratingDone,
                          state.proxyGeneratingTotal,
                        )
                      : l10n.proxyPill,
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color:
                        proxyOn ? AppTheme.onAccent : AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSilenceRemover(SelectedClipRef target) async {
    final s = _controller.state;
    if (s == null) return;

    String? sourcePath;
    String clipTitle = 'Clip';
    int sourceInMs = 0;
    int sourceOutMs = 0;

    if (target.track == TrackKind.video) {
      final clip = s.project.videoClipById(target.clipId);
      final asset = clip != null ? s.project.assetById(clip.assetId) : null;
      if (clip == null || asset == null || !asset.hasAudio || asset.isMissing) {
        return;
      }
      sourcePath = asset.path;
      clipTitle = asset.displayName;
      sourceInMs = clip.sourceInMs;
      sourceOutMs = clip.sourceOutMs;
    } else if (target.track == TrackKind.audio) {
      final clip = s.project.audioClipById(target.clipId);
      final asset = clip != null ? s.project.assetById(clip.assetId) : null;
      if (clip == null || asset == null || asset.isMissing) {
        return;
      }
      sourcePath = asset.path;
      clipTitle = asset.displayName;
      sourceInMs = clip.sourceInMs;
      sourceOutMs = clip.sourceOutMs;
    } else {
      return;
    }

    await _previewEngine.pause();
    if (!mounted) return;
    final result = await showSilenceRemoverDialog(
      context: context,
      detector: ref.read(silenceDetectorProvider),
      clipTitle: clipTitle,
      sourcePath: sourcePath,
      sourceInMs: sourceInMs,
      sourceOutMs: sourceOutMs,
    );
    if (result != null && result.hasRemovableSilence && mounted) {
      _controller.applySilenceRemoval(
        target: target,
        keptSegments: result.keptSegments,
      );
    }
  }

  Future<void> _promptRename(String currentName) async {
    final nextName = await showKosmoricDialog<String>(
      context: context,
      builder: (_) => _RenameEditorProjectDialog(initialName: currentName),
    );
    if (nextName != null && nextName.trim().isNotEmpty && mounted) {
      _controller.renameProject(nextName.trim());
    }
  }
}

class _RenameEditorProjectDialog extends StatefulWidget {
  const _RenameEditorProjectDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameEditorProjectDialog> createState() =>
      _RenameEditorProjectDialogState();
}

class _RenameEditorProjectDialogState
    extends State<_RenameEditorProjectDialog> {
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
      maxWidth: 360,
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
            child: Text(l10n.actionSave),
          ),
        ),
      ],
    );
  }
}

/// Crisp frosted-glass floating tooltip for desktop left rail items with a
/// subtle fade + horizontal slide entrance.
class _GlassRailTooltip extends StatefulWidget {
  const _GlassRailTooltip({
    required this.label,
    required this.child,
  });

  final String label;
  final Widget child;

  @override
  State<_GlassRailTooltip> createState() => _GlassRailTooltipState();
}

class _GlassRailTooltipState extends State<_GlassRailTooltip> {
  final LayerLink _link = LayerLink();
  final OverlayPortalController _portal = OverlayPortalController();
  Timer? _hoverTimer;
  bool _visible = false;

  void _onEnter() {
    _hoverTimer?.cancel();
    _hoverTimer = Timer(const Duration(milliseconds: 260), () {
      if (!mounted) return;
      if (!_portal.isShowing) _portal.show();
      setState(() => _visible = true);
    });
  }

  void _onExit() {
    _hoverTimer?.cancel();
    if (_visible && mounted) {
      setState(() => _visible = false);
    }
    if (_portal.isShowing) {
      _portal.hide();
    }
  }

  @override
  void dispose() {
    _hoverTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (context) {
          return Positioned(
            left: 0,
            top: 0,
            child: CompositedTransformFollower(
              link: _link,
              showWhenUnlinked: false,
              targetAnchor: Alignment.centerRight,
              followerAnchor: Alignment.centerLeft,
              offset: const Offset(10, 0),
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0.0, end: _visible ? 1.0 : 0.0),
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, child) {
                    return Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset((1.0 - t) * -5.0, 0),
                        child: child,
                      ),
                    );
                  },
                  child: KosmoricGlass(
                    borderRadius: BorderRadius.circular(7),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    sigma: 12,
                    tint: AppTheme.glassSurfaceDialog,
                    child: Text(
                      widget.label,
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        child: MouseRegion(
          onEnter: (_) => _onEnter(),
          onExit: (_) => _onExit(),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _onExit(),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
