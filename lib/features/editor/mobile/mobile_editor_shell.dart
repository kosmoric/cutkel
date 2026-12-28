import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/media_asset.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/timeline/timeline_ops.dart';
import '../../../services/media_import/media_picker_service.dart';
import '../../../services/preview/preview_engine.dart';
import '../../shared/glass_widgets.dart';
import '../editor_controller.dart';
import '../widgets/preview_stage.dart';
import 'mobile_bottom_toolbar.dart';
import 'mobile_timeline.dart';
import 'mobile_tool_panel.dart';

/// Dedicated ultra-clean Mobile Editor UI (`width < 720px`) with:
/// - Minimal `48px` top bar (`←` · `1080p` quick pill · crisp white `Export`)
/// - Edge-to-edge borderless `#09090B` preview (~46% height + fullscreen)
/// - Single slim `44px` playback control row (no cluttered middle pill row!)
/// - Modern fixed-center-playhead [MobileTimeline] with dynamic tracks only
/// - Context-aware [MobileBottomToolbar] + live-preview [MobileToolPanel]
class MobileEditorShell extends StatefulWidget {
  const MobileEditorShell({
    super.key,
    required this.controller,
    required this.editorState,
    required this.previewEngine,
    required this.onBack,
    required this.onExport,
    required this.onOpenMediaSheet,
    this.onOpenTtsForTextClip,
    this.onOpenSilenceRemover,
    this.onToggleProxyMode,
  });

  final EditorSessionController controller;
  final EditorState editorState;
  final PreviewEngine previewEngine;
  final VoidCallback onBack;
  final VoidCallback onExport;
  final void Function(int tab) onOpenMediaSheet;
  final void Function(TextClip clip)? onOpenTtsForTextClip;
  final void Function(SelectedClipRef target)? onOpenSilenceRemover;
  final VoidCallback? onToggleProxyMode;

  @override
  State<MobileEditorShell> createState() => _MobileEditorShellState();
}

class _MobileEditorShellState extends State<MobileEditorShell> {
  MobileToolKind? _activeTool;
  String? _transitionClipId;
  bool _fullscreen = false;

  bool _requiresSelection(MobileToolKind kind) => switch (kind) {
        MobileToolKind.ratio ||
        MobileToolKind.canvas ||
        MobileToolKind.adjust ||
        MobileToolKind.subtitles ||
        MobileToolKind.transition =>
          false,
        _ => true,
      };

  @override
  void didUpdateWidget(covariant MobileEditorShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editorState.selection != null &&
        widget.editorState.selection == null &&
        _activeTool != null &&
        _requiresSelection(_activeTool!)) {
      _activeTool = null;
      _transitionClipId = null;
    }
  }

  void _openTool(MobileToolKind kind, {String? transitionClipId}) {
    setState(() {
      _activeTool = kind;
      _transitionClipId = transitionClipId;
    });
  }

  void _closeTool() {
    setState(() {
      _activeTool = null;
      _transitionClipId = null;
    });
  }

  void _handleToolbarAction(String id) {
    final playhead = widget.previewEngine.playheadMs.value;
    final sel = widget.editorState.selection;
    switch (id) {
      case 'media':
        final project = widget.editorState.project;
        if (project.videoClips.isEmpty) {
          widget.onOpenMediaSheet(0);
        } else {
          final frame = TimelineOps.resolveAt(project, playhead);
          final targetId =
              frame.videoSlot?.clip.id ?? project.videoClips.first.id;
          widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.video, clipId: targetId),
          );
        }
      case 'audio':
        widget.onOpenMediaSheet(2);
      case 'text':
        widget.controller.addTextOverlay(atMs: playhead, text: 'New Text');
        _openTool(MobileToolKind.editText);
      case 'overlay':
        unawaited(
          widget.controller.importMedia(
            filter: MediaImportFilter.all,
            autoAddToTimeline: true,
            addAsOverlay: true,
            playheadMs: playhead,
          ),
        );
      case 'subtitles':
        _openTool(MobileToolKind.subtitles);
      case 'ratio':
        _openTool(MobileToolKind.ratio);
      case 'canvas':
        _openTool(MobileToolKind.canvas);
      case 'adjust':
        _openTool(MobileToolKind.adjust);
      case 'split':
        widget.controller.splitAtPlayhead(playhead);
      case 'speed':
        _openTool(MobileToolKind.speed);
      case 'volume':
        _openTool(MobileToolKind.volume);
      case 'opacity':
        _openTool(MobileToolKind.opacity);
      case 'chroma_key':
        _openTool(MobileToolKind.chromaKey);
      case 'mask':
        _openTool(MobileToolKind.mask);
      case 'fade':
        _openTool(MobileToolKind.fade);
      case 'crop':
        _openTool(MobileToolKind.crop);
      case 'rotate':
        _openTool(MobileToolKind.rotate);
      case 'reorder':
        _openTool(MobileToolKind.reorder);
      case 'keyframe':
        _openTool(MobileToolKind.keyframe);
      case 'freeze':
        unawaited(widget.controller.freezeFrameAtPlayhead(playhead));
      case 'snapshot':
        unawaited(widget.controller.saveSnapshotAtPlayhead(playhead));
      case 'reverse':
        if (sel != null && sel.track == TrackKind.video) {
          unawaited(widget.controller.toggleReverseVideoClip(sel.clipId));
        }
      case 'detach':
        if (sel != null && sel.track == TrackKind.video) {
          widget.controller.detachAudioFromVideo(sel.clipId);
        }
      case 'silence':
        if (sel != null &&
            (sel.track == TrackKind.video || sel.track == TrackKind.audio)) {
          widget.onOpenSilenceRemover?.call(sel);
        }
      case 'duplicate':
        widget.controller.duplicateSelected();
      case 'delete':
        _closeTool();
        widget.controller.deleteSelected();
      case 'edit_text':
        _openTool(MobileToolKind.editText);
      case 'voice_tts':
        if (sel != null && sel.track == TrackKind.text) {
          final textClip = widget.editorState.project.textClipById(sel.clipId);
          if (textClip != null) {
            widget.onOpenTtsForTextClip?.call(textClip);
          }
        }
      case 'style':
        _openTool(MobileToolKind.textStyle);
      case 'font':
        _openTool(MobileToolKind.textFont);
      case 'animate':
        _openTool(MobileToolKind.textAnimate);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.editorState;
    final project = state.project;
    final sel = state.selection;

    final selectedVideo = sel?.track == TrackKind.video
        ? project.videoClipById(sel!.clipId)
        : null;
    final selectedAsset =
        selectedVideo != null ? project.assetById(selectedVideo.assetId) : null;
    final canDetach = selectedAsset != null &&
        selectedAsset.type == MediaAssetType.video &&
        selectedAsset.hasAudio;

    return ColoredBox(
      color: AppTheme.background,
      child: Column(
        children: <Widget>[
          // A) Ultra-clean 48px top bar
          ColoredBox(
            color: AppTheme.background,
            child: SafeArea(
              bottom: false,
              child: _buildTopBar(project, state),
            ),
          ),

          // B) Large edge-to-edge frameless preview area (~46%+ height)
          Expanded(
            flex: _fullscreen ? 1 : 10,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                PreviewStage(
                  previewEngine: widget.previewEngine,
                  controller: widget.controller,
                  editorState: state,
                  compact: true,
                  frameless: true,
                  hideTransport: true,
                  onEditText: () => _openTool(MobileToolKind.editText),
                ),
                if (_fullscreen)
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: TactileScale(
                      child: KosmoricGlass(
                        borderRadius: BorderRadius.circular(20),
                        sigma: 14,
                        tint: AppTheme.glassSurface,
                        child: IconButton(
                          tooltip: 'Exit fullscreen',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _fullscreen = false),
                          icon: const Icon(
                            Icons.fullscreen_exit,
                            size: 20,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          if (!_fullscreen) ...<Widget>[
            // C) Slim single-row 44px playback control bar
            _buildPlaybackBar(state, project, sel),

            // D) Fixed-center-playhead Timeline OR inline live-preview Tool Panel
            Expanded(
              flex: 11,
              child: SafeArea(
                top: false,
                child: Column(
                  children: <Widget>[
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        reverseDuration: const Duration(milliseconds: 180),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) {
                          return Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              ...previousChildren,
                              ?currentChild,
                            ],
                          );
                        },
                        transitionBuilder: (child, animation) {
                          final keyVal = child.key is ValueKey<String>
                              ? (child.key! as ValueKey<String>).value
                              : '';
                          final isPanel = keyVal.startsWith('tool_');
                          final slide = Tween<Offset>(
                            begin: isPanel
                                ? const Offset(0, 0.12)
                                : const Offset(0, 0.03),
                            end: Offset.zero,
                          ).animate(animation);
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: slide,
                              child: child,
                            ),
                          );
                        },
                        child: _activeTool != null
                            ? KeyedSubtree(
                                key: ValueKey<String>(
                                  'tool_${_activeTool!.name}',
                                ),
                                child: ValueListenableBuilder<int>(
                                  valueListenable:
                                      widget.previewEngine.playheadMs,
                                  builder: (_, ms, _) => MobileToolPanel(
                                    kind: _activeTool!,
                                    controller: widget.controller,
                                    editorState: state,
                                    playheadMs: ms,
                                    transitionClipId: _transitionClipId,
                                    onSeek: (targetMs) => unawaited(
                                      widget.previewEngine
                                          .seekTo(targetMs, exact: true),
                                    ),
                                    onOpenSilenceRemover:
                                        widget.onOpenSilenceRemover,
                                    onDone: _closeTool,
                                  ),
                                ),
                              )
                            : KeyedSubtree(
                                key: const ValueKey<String>('mobile_timeline'),
                                child: MobileTimeline(
                                  controller: widget.controller,
                                  editorState: state,
                                  playheadMs: widget.previewEngine.playheadMs,
                                  onSeek: (ms, {exact = true}) => unawaited(
                                    widget.previewEngine
                                        .seekTo(ms, exact: exact),
                                  ),
                                  onAddMedia: () =>
                                      widget.controller.importMedia(
                                    filter: MediaImportFilter.all,
                                    autoAddToTimeline: true,
                                    playheadMs:
                                        widget.previewEngine.playheadMs.value,
                                  ),
                                  onAddAudio: () => widget.onOpenMediaSheet(2),
                                  onOpenTransition: (clipId) => _openTool(
                                    MobileToolKind.transition,
                                    transitionClipId: clipId,
                                  ),
                                ),
                              ),
                      ),
                    ),

                    // E) Context-aware bottom toolbar
                    if (_activeTool == null)
                      MobileBottomToolbar(
                        selection: sel,
                        isReversed: selectedVideo?.isReversed ?? false,
                        canDetachAudio: canDetach,
                        canReorderVideo: project.videoClips.length > 1,
                        onDeselect: () {
                          _closeTool();
                          widget.controller.selectClip(null);
                        },
                        onAction: _handleToolbarAction,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTopBar(CutkelProject project, EditorState state) {
    final l10n = context.l10n;
    final proxyOn = state.proxyModeEnabled;
    final proxyBusy = state.isGeneratingProxies;

    return SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: <Widget>[
            IconButton(
              tooltip: 'Back to Projects',
              visualDensity: VisualDensity.compact,
              onPressed: widget.onBack,
              icon: const Icon(
                Icons.arrow_back,
                size: 20,
                color: AppTheme.textPrimary,
              ),
            ),
            const Spacer(),
            if (widget.onToggleProxyMode != null) ...<Widget>[
              TactileScale(
                child: Tooltip(
                  message: proxyOn ? l10n.proxyTooltipOn : l10n.proxyTooltipOff,
                  child: InkWell(
                    key: const ValueKey<String>('mobile_proxy_toggle'),
                    borderRadius: BorderRadius.circular(7),
                    onTap: widget.onToggleProxyMode,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(
                        color: proxyOn ? AppTheme.accent : AppTheme.surface,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: proxyOn
                              ? AppTheme.accent
                              : AppTheme.borderStrong,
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
                                color: proxyOn
                                    ? AppTheme.onAccent
                                    : AppTheme.textPrimary,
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
                              color: proxyOn
                                  ? AppTheme.onAccent
                                  : AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            TactileScale(
              child: KosmoricGlass(
                height: 30,
                borderRadius: BorderRadius.circular(7),
                sigma: 12,
                showShadow: false,
                tint: AppTheme.glassSurface,
                child: InkWell(
                  borderRadius: BorderRadius.circular(7),
                  onTap: () => _openTool(MobileToolKind.ratio),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Center(
                      child: Text(
                        project.aspectRatioLabel,
                        style: AppTheme.monoStyle.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            TactileScale(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                onPressed: widget.onExport,
                child: Text(
                  context.l10n.actionExport,
                  style: const TextStyle(
                    fontSize: 12,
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

  Widget _buildPlaybackBar(
    EditorState state,
    CutkelProject project,
    SelectedClipRef? sel,
  ) {
    final totalMs = math.max(project.videoDurationMs, project.timelineExtentMs);
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: AppTheme.background,
        border: Border(
          top: BorderSide(color: Color(0xFF1F1F23)),
          bottom: BorderSide(color: Color(0xFF1F1F23)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: widget.previewEngine.playheadMs,
              builder: (_, ms, _) => Text(
                '${TimecodeFormatter.formatCompact(ms)} / ${TimecodeFormatter.formatCompact(totalMs)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: widget.previewEngine.isPlaying,
            builder: (_, playing, _) => IconButton(
              tooltip: playing ? 'Pause' : 'Play',
              visualDensity: VisualDensity.compact,
              onPressed: widget.previewEngine.togglePlayPause,
              icon: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 26,
                color: AppTheme.accent,
              ),
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                _tinyIcon(
                  icon: Icons.undo,
                  tooltip: 'Undo',
                  onTap: state.canUndo ? widget.controller.undo : null,
                ),
                _tinyIcon(
                  icon: Icons.redo,
                  tooltip: 'Redo',
                  onTap: state.canRedo ? widget.controller.redo : null,
                ),
                if (sel != null &&
                    sel.track != TrackKind.audio &&
                    sel.track != TrackKind.subtitle &&
                    sel.track != TrackKind.adjustment)
                  _tinyIcon(
                    icon: Icons.diamond_outlined,
                    tooltip: 'Keyframe',
                    active: _activeTool == MobileToolKind.keyframe,
                    onTap: () => _openTool(MobileToolKind.keyframe),
                  ),
                _tinyIcon(
                  icon: Icons.align_horizontal_left,
                  tooltip: 'Snap',
                  active: state.snapEnabled,
                  onTap: widget.controller.toggleSnap,
                ),
                _tinyIcon(
                  icon: Icons.fullscreen,
                  tooltip: 'Fullscreen preview',
                  onTap: () => setState(() => _fullscreen = true),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tinyIcon({
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
    bool active = false,
  }) {
    return SizedBox(
      width: 28,
      height: 28,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
        icon: Icon(
          icon,
          size: 17,
          color: onTap == null
              ? AppTheme.textMuted.withValues(alpha: 0.4)
              : (active ? AppTheme.accent : AppTheme.textSecondary),
        ),
      ),
    );
  }
}
