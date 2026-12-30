import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/editor_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/adjustment_clip.dart';
import '../../domain/models/audio_clip.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/overlay_clip.dart';
import '../../domain/models/project.dart';
import '../../domain/models/subtitle_entry.dart';
import '../../domain/models/text_clip.dart';
import '../../domain/models/transform_keyframe.dart';
import '../../domain/models/video_clip.dart';
import '../../domain/timeline/timeline_ops.dart';
import '../editor/editor_controller.dart';
import 'timeline_painters.dart';

class TimelinePanel extends StatefulWidget {
  const TimelinePanel({
    super.key,
    required this.controller,
    required this.editorState,
    required this.playheadMs,
    this.isPlaying,
    required this.onSeek,
    required this.onSplit,
    required this.onAddText,
    required this.onImportQuick,
    required this.onOpenVoiceover,
    this.compact = false,
  });

  final EditorSessionController controller;
  final EditorState editorState;
  final ValueListenable<int> playheadMs;
  final ValueListenable<bool>? isPlaying;
  final void Function(int ms, {bool exact}) onSeek;
  final VoidCallback onSplit;
  final VoidCallback onAddText;
  final VoidCallback onImportQuick;
  final VoidCallback onOpenVoiceover;
  final bool compact;

  /// Computes the next horizontal scroll offset for continuous smooth
  /// follow-scrolling during playback without abrupt page jumps.
  ///
  /// Once the playhead reaches [followAnchorFraction] of the visible viewport
  /// (default `72%`), the timeline glides smoothly underneath it pixel-by-pixel
  /// rather than snapping the playhead back to the left edge. If the playhead
  /// jumps far out of view (e.g., looping back to `00:00`), it eases smoothly
  /// across frames via [lerpFactor].
  static double? computeSmoothFollowScrollOffset({
    required double playheadPx,
    required double currentOffset,
    required double viewportWidth,
    required double maxScrollExtent,
    double followAnchorFraction = 0.72,
    double leftMarginFraction = 0.12,
    double lerpFactor = 0.18,
  }) {
    if (viewportWidth <= 0 || maxScrollExtent <= 0) return null;
    final anchorPx = viewportWidth * followAnchorFraction;
    final leftMarginPx = viewportWidth * leftMarginFraction;

    double? desired;
    if (playheadPx > currentOffset + anchorPx) {
      desired = (playheadPx - anchorPx).clamp(0.0, maxScrollExtent);
    } else if (playheadPx < currentOffset + leftMarginPx &&
        currentOffset > 0.0) {
      desired = (playheadPx - leftMarginPx).clamp(0.0, maxScrollExtent);
    } else {
      return null;
    }

    final diff = desired - currentOffset;
    if (diff.abs() < 0.5) return null;

    // Continuous 1:1 tracking once near the anchor; smooth multi-frame ease
    // when catching up across larger distances (zero page-jump snapping).
    if (diff.abs() <= 16.0) {
      return desired;
    }
    final step = diff * lerpFactor;
    final delta = step.abs() < 2.0 ? (diff > 0 ? 2.0 : -2.0) : step;
    final next = (currentOffset + delta).clamp(0.0, maxScrollExtent);
    if ((next - currentOffset).abs() < 0.5) return null;
    return next;
  }

  @override
  State<TimelinePanel> createState() => _TimelinePanelState();
}

class _TimelinePanelState extends State<TimelinePanel> {
  static const double _desktopHeaderWidth = 108;
  static const double _mobileHeaderWidth = 46;
  static const double _rulerHeight = 26;
  static const double _textLaneHeight = 36;
  static const double _subLaneHeight = 32;
  static const double _adjustmentLaneHeight = 34;
  static const double _overlayLaneHeight = 42;
  static const double _videoLaneHeight = 68;
  static const double _audioLaneHeight = 54;
  static const double _trimHandleWidth = 7;

  bool _showAdjustmentTrack(CutkelProject project) =>
      !widget.compact || project.adjustmentClips.isNotEmpty;

  double get _headerWidth =>
      widget.compact ? _mobileHeaderWidth : _desktopHeaderWidth;

  double _effectiveTextHeight(CutkelProject project) =>
      widget.compact && project.textClips.isEmpty ? 26 : _textLaneHeight;

  double _effectiveSubHeight(CutkelProject project) =>
      widget.compact && project.subtitles.isEmpty ? 24 : _subLaneHeight;

  double _effectiveAdjustmentHeight(CutkelProject project) =>
      widget.compact && project.adjustmentClips.isEmpty
          ? 24
          : _adjustmentLaneHeight;

  double _effectiveOverlayHeight(CutkelProject project) =>
      widget.compact && project.overlayClips.isEmpty ? 26 : _overlayLaneHeight;

  final ScrollController _hScrollCtrl = ScrollController();
  double _lastViewportWidth = 800;
  int? _activeSnapGuideMs;
  int _dragOriginStartMs = 0;
  double _dragAccumulatedDx = 0;
  bool _isProgrammaticScroll = false;
  bool _userPausedAutoFollow = false;
  bool _isUserInteracting = false;

  @override
  void initState() {
    super.initState();
    widget.playheadMs.addListener(_onPlayheadChanged);
    widget.isPlaying?.addListener(_onPlayingStateChanged);
  }

  @override
  void didUpdateWidget(covariant TimelinePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playheadMs != widget.playheadMs) {
      oldWidget.playheadMs.removeListener(_onPlayheadChanged);
      widget.playheadMs.addListener(_onPlayheadChanged);
    }
    if (oldWidget.isPlaying != widget.isPlaying) {
      oldWidget.isPlaying?.removeListener(_onPlayingStateChanged);
      widget.isPlaying?.addListener(_onPlayingStateChanged);
    }
  }

  @override
  void dispose() {
    widget.playheadMs.removeListener(_onPlayheadChanged);
    widget.isPlaying?.removeListener(_onPlayingStateChanged);
    _hScrollCtrl.dispose();
    super.dispose();
  }

  void _onPlayingStateChanged() {
    if (widget.isPlaying?.value == true) {
      _userPausedAutoFollow = false;
      _onPlayheadChanged();
    }
  }

  void _onPlayheadChanged() {
    if (widget.isPlaying?.value != true) return;
    if (_userPausedAutoFollow || _isUserInteracting) return;
    if (!_hScrollCtrl.hasClients) return;
    final position = _hScrollCtrl.position;
    final nextOffset = TimelinePanel.computeSmoothFollowScrollOffset(
      playheadPx: _msToPx(widget.playheadMs.value),
      currentOffset: position.pixels,
      viewportWidth: _lastViewportWidth,
      maxScrollExtent: position.maxScrollExtent,
    );
    if (nextOffset == null) return;
    _isProgrammaticScroll = true;
    try {
      _hScrollCtrl.jumpTo(nextOffset);
    } finally {
      _isProgrammaticScroll = false;
    }
  }

  int _snapIfEnabled(int rawMs, {String? excludeClipId, bool showGuide = false}) {
    final s = widget.editorState;
    final clamped = rawMs < 0 ? 0 : rawMs;
    if (!s.snapEnabled) {
      if (showGuide && _activeSnapGuideMs != null) {
        setState(() => _activeSnapGuideMs = null);
      }
      return clamped;
    }
    final thresholdMs =
        ((EditorConstants.snapThresholdPx / s.pixelsPerSecond) * 1000).round();
    final anchors = <int>{
      ...TimelineOps.snapPoints(s.project, excludeClipId: excludeClipId),
      widget.playheadMs.value,
    }.toList()
      ..sort();
    final snapped = TimelineOps.snapTime(clamped, anchors, thresholdMs);
    if (showGuide) {
      final didSnap = snapped != clamped;
      final nextGuide = didSnap ? snapped : null;
      if (_activeSnapGuideMs != nextGuide) {
        setState(() => _activeSnapGuideMs = nextGuide);
      }
    }
    return snapped;
  }

  void _clearSnapGuide() {
    if (_activeSnapGuideMs != null) {
      setState(() => _activeSnapGuideMs = null);
    }
  }

  int _dxToMs(double dx) =>
      ((dx / widget.editorState.pixelsPerSecond) * 1000).round();

  double _msToPx(int ms) =>
      (ms / 1000.0) * widget.editorState.pixelsPerSecond;

  @override
  Widget build(BuildContext context) {
    final state = widget.editorState;
    final project = state.project;
    final pps = state.pixelsPerSecond;
    final slots = TimelineOps.computeVideoSlots(project.videoClips);

    return Container(
      color: AppTheme.surface,
      child: Column(
        children: <Widget>[
          _buildToolbar(state),
          const Divider(height: 1, color: AppTheme.border),
          Expanded(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: LayoutBuilder(
              builder: (context, constraints) {
                final trackViewportWidth =
                    math.max(200.0, constraints.maxWidth - _headerWidth);
                _lastViewportWidth = trackViewportWidth;
                final extentPx = _msToPx(project.timelineExtentMs + 8000);
                final contentWidth = math.max(trackViewportWidth, extentPx);
                final totalTracksHeight = _rulerHeight +
                    _effectiveTextHeight(project) +
                    1 +
                    _effectiveSubHeight(project) +
                    1 +
                    (_showAdjustmentTrack(project)
                        ? _effectiveAdjustmentHeight(project) + 1
                        : 0) +
                    _effectiveOverlayHeight(project) +
                    1 +
                    _videoLaneHeight +
                    1 +
                    _audioLaneHeight;
                final contentHeight =
                    math.max(constraints.maxHeight, totalTracksHeight);

                return SingleChildScrollView(
                  child: SizedBox(
                    height: contentHeight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _buildTrackHeaders(project),
                        const VerticalDivider(width: 1, color: AppTheme.border),
                        Expanded(
                          child: Scrollbar(
                            controller: _hScrollCtrl,
                            thumbVisibility: !widget.compact,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                if (_isProgrammaticScroll) return false;
                                if ((notification is UserScrollNotification &&
                                        notification.direction !=
                                            ScrollDirection.idle) ||
                                    (notification is ScrollUpdateNotification &&
                                        (notification.scrollDelta?.abs() ??
                                                0.0) >
                                            0.5)) {
                                  _userPausedAutoFollow = true;
                                }
                                return false;
                              },
                              child: SingleChildScrollView(
                                key: const ValueKey<String>(
                                  'timeline_horizontal_scroll',
                                ),
                                controller: _hScrollCtrl,
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                width: contentWidth,
                                child: Stack(
                                  children: <Widget>[
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: <Widget>[
                                        _buildRuler(contentWidth, pps),
                                        _buildTextLane(project, contentWidth),
                                        const Divider(
                                          height: 1,
                                          color: AppTheme.border,
                                        ),
                                        _buildSubtitleLane(
                                          project,
                                          contentWidth,
                                        ),
                                        const Divider(
                                          height: 1,
                                          color: AppTheme.border,
                                        ),
                                        if (_showAdjustmentTrack(project)) ...<Widget>[
                                          _buildAdjustmentLane(
                                            project,
                                            contentWidth,
                                          ),
                                          const Divider(
                                            height: 1,
                                            color: AppTheme.border,
                                          ),
                                        ],
                                        _buildOverlayLane(
                                          project,
                                          contentWidth,
                                        ),
                                        const Divider(
                                          height: 1,
                                          color: AppTheme.border,
                                        ),
                                        _buildVideoLane(
                                          project,
                                          slots,
                                          contentWidth,
                                        ),
                                        const Divider(
                                          height: 1,
                                          color: AppTheme.border,
                                        ),
                                        _buildAudioLane(project, contentWidth),
                                        const Expanded(
                                          child: ColoredBox(
                                            color: AppTheme.timelineTrackBg,
                                          ),
                                        ),
                                      ],
                                    ),
                                    // Subtle white magnetic snap guide line
                                    if (_activeSnapGuideMs != null)
                                      Positioned(
                                        left: _msToPx(_activeSnapGuideMs!) - 0.5,
                                        top: 0,
                                        bottom: 0,
                                        child: IgnorePointer(
                                          child: Container(
                                            width: 1,
                                            color: AppTheme.accent
                                                .withValues(alpha: 0.72),
                                          ),
                                        ),
                                      ),
                                    // Pure white Playhead line & handle
                                    ValueListenableBuilder<int>(
                                      valueListenable: widget.playheadMs,
                                      builder: (context, ms, _) {
                                        final x = _msToPx(ms);
                                        return Positioned(
                                          left: x - 6,
                                          top: 0,
                                          bottom: 0,
                                          child: IgnorePointer(
                                            child: SizedBox(
                                              width: 12,
                                              child: Column(
                                                children: <Widget>[
                                                  Container(
                                                    width: 10,
                                                    height: 11,
                                                    decoration:
                                                        const BoxDecoration(
                                                      color: AppTheme.playhead,
                                                      borderRadius:
                                                          BorderRadius.vertical(
                                                        top: Radius.circular(2),
                                                        bottom:
                                                            Radius.circular(5),
                                                      ),
                                                    ),
                                                  ),
                                                  Expanded(
                                                    child: Container(
                                                      width: 1.5,
                                                      color: AppTheme.playhead,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(EditorState state) {
    final hasSelection = state.selection != null;
    if (widget.compact) {
      // Sleek non-clipped mobile quick strip (Undo/Redo live in top bar;
      // Text/Sub/Voice live cleanly in bottom tabs).
      return Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        color: AppTheme.surface,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            _toolButton(
              icon: Icons.content_cut,
              label: 'Split',
              tooltip: 'Split clip at playhead',
              onTap: widget.onSplit,
            ),
            _toolButton(
              icon: Icons.delete_outline,
              label: 'Del',
              tooltip: 'Delete selected clip',
              enabled: hasSelection,
              onTap: hasSelection ? widget.controller.deleteSelected : null,
            ),
            _toolButton(
              icon: Icons.ac_unit,
              label: 'Freeze',
              tooltip: 'Insert 3s freeze frame',
              onTap: () => widget.controller
                  .freezeFrameAtPlayhead(widget.playheadMs.value),
            ),
            _toolButton(
              icon: Icons.diamond_outlined,
              label: 'KF',
              tooltip: 'Add / update keyframe',
              enabled: hasSelection &&
                  state.selection!.track != TrackKind.audio &&
                  state.selection!.track != TrackKind.subtitle &&
                  state.selection!.track != TrackKind.adjustment,
              onTap: () => widget.controller
                  .upsertKeyframeAtPlayhead(widget.playheadMs.value),
            ),
            _toolButton(
              icon: Icons.align_horizontal_left,
              label: 'Snap',
              tooltip: 'Magnetic snap',
              active: state.snapEnabled,
              onTap: widget.controller.toggleSnap,
            ),
          ],
        ),
      );
    }

    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: AppTheme.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            IconButton(
              tooltip: 'Undo (Ctrl+Z)',
              visualDensity: VisualDensity.compact,
              onPressed: state.canUndo ? widget.controller.undo : null,
              icon: const Icon(Icons.undo, size: 17),
            ),
            IconButton(
              tooltip: 'Redo (Ctrl+Y)',
              visualDensity: VisualDensity.compact,
              onPressed: state.canRedo ? widget.controller.redo : null,
              icon: const Icon(Icons.redo, size: 17),
            ),
            const SizedBox(width: 6),
            Container(width: 1, height: 18, color: AppTheme.border),
            const SizedBox(width: 8),
            _toolButton(
              icon: Icons.content_cut,
              label: 'Split',
              tooltip: 'Split clip at playhead (S / Ctrl+B)',
              onTap: widget.onSplit,
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.copy_all_outlined,
              label: 'Duplicate',
              tooltip: 'Duplicate selected clip (Ctrl+D)',
              enabled: hasSelection,
              onTap: hasSelection ? widget.controller.duplicateSelected : null,
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.delete_outline,
              label: 'Delete',
              tooltip: 'Delete selected clip (Del)',
              enabled: hasSelection,
              onTap: hasSelection ? widget.controller.deleteSelected : null,
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.text_fields,
              label: 'Text',
              tooltip: 'Add text overlay at playhead',
              onTap: widget.onAddText,
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.subtitles_outlined,
              label: 'Sub',
              tooltip: 'Add manual subtitle entry at playhead',
              onTap: () => widget.controller
                  .addSubtitleEntry(atMs: widget.playheadMs.value),
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.mic_none_outlined,
              label: 'Voice',
              tooltip: 'Record local voiceover onto Audio track',
              onTap: widget.onOpenVoiceover,
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.ac_unit,
              label: 'Freeze',
              tooltip: 'Insert 3s freeze frame at playhead',
              onTap: () => widget.controller
                  .freezeFrameAtPlayhead(widget.playheadMs.value),
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.auto_fix_high_outlined,
              label: context.l10n.edAdjustmentShort,
              tooltip: context.l10n.edAddAdjustmentLayer,
              onTap: () => widget.controller
                  .addAdjustmentLayer(atMs: widget.playheadMs.value),
            ),
            const SizedBox(width: 6),
            _toolButton(
              icon: Icons.diamond_outlined,
              label: 'Keyframe',
              tooltip: 'Add / update keyframe at playhead (K)',
              enabled: hasSelection &&
                  state.selection!.track != TrackKind.audio &&
                  state.selection!.track != TrackKind.subtitle &&
                  state.selection!.track != TrackKind.adjustment,
              onTap: () => widget.controller
                  .upsertKeyframeAtPlayhead(widget.playheadMs.value),
            ),
            const SizedBox(width: 10),
            Container(width: 1, height: 18, color: AppTheme.border),
            const SizedBox(width: 10),
            _toolButton(
              icon: Icons.align_horizontal_left,
              label: 'Snap',
              tooltip: 'Magnetic snap to clip edges & playhead',
              active: state.snapEnabled,
              onTap: widget.controller.toggleSnap,
            ),
            const SizedBox(width: 22),
            IconButton(
              tooltip: 'Zoom out (−)',
              visualDensity: VisualDensity.compact,
              onPressed: widget.controller.zoomOut,
              icon: const Icon(Icons.zoom_out, size: 17),
            ),
            SizedBox(
              width: 110,
              child: Slider(
                value: state.pixelsPerSecond.clamp(
                  EditorConstants.minPixelsPerSecond,
                  EditorConstants.maxPixelsPerSecond,
                ),
                min: EditorConstants.minPixelsPerSecond,
                max: EditorConstants.maxPixelsPerSecond,
                onChanged: widget.controller.setZoom,
              ),
            ),
            IconButton(
              tooltip: 'Zoom in (+)',
              visualDensity: VisualDensity.compact,
              onPressed: widget.controller.zoomIn,
              icon: const Icon(Icons.zoom_in, size: 17),
            ),
            TextButton(
              onPressed: () => widget.controller.fitToWidth(_lastViewportWidth),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                minimumSize: const Size(0, 28),
              ),
              child: const Text('Fit', style: TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolButton({
    required IconData icon,
    required String label,
    required String tooltip,
    VoidCallback? onTap,
    bool enabled = true,
    bool active = false,
  }) {
    final fg = !enabled
        ? AppTheme.textMuted
        : (active ? AppTheme.onAccent : AppTheme.textPrimary);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: enabled ? onTap : null,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: active ? AppTheme.accent : AppTheme.elevated,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active ? AppTheme.accent : AppTheme.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13.5, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrackHeaders(CutkelProject project) {
    return Container(
      width: _headerWidth,
      color: AppTheme.surface,
      child: Column(
        children: <Widget>[
          SizedBox(
            height: _rulerHeight,
            child: widget.compact
                ? const SizedBox.shrink()
                : const Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: 12),
                      child: Text(
                        'TIMELINE',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.8,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ),
                  ),
          ),
          _trackHeaderCell(
            height: _effectiveTextHeight(project),
            icon: Icons.title,
            label: 'Text',
          ),
          const Divider(height: 1, color: AppTheme.border),
          _trackHeaderCell(
            height: _effectiveSubHeight(project),
            icon: Icons.subtitles_outlined,
            label: 'Sub',
          ),
          const Divider(height: 1, color: AppTheme.border),
          if (_showAdjustmentTrack(project)) ...<Widget>[
            _trackHeaderCell(
              height: _effectiveAdjustmentHeight(project),
              icon: Icons.auto_fix_high_outlined,
              label: context.l10n.edAdjustmentShort,
            ),
            const Divider(height: 1, color: AppTheme.border),
          ],
          _trackHeaderCell(
            height: _effectiveOverlayHeight(project),
            icon: Icons.picture_in_picture_alt_outlined,
            label: 'Overlay',
          ),
          const Divider(height: 1, color: AppTheme.border),
          _trackHeaderCell(
            height: _videoLaneHeight,
            icon: Icons.videocam_outlined,
            label: 'Video',
            muted: project.videoTrackMuted,
            onToggleMute: widget.controller.toggleVideoTrackMute,
          ),
          const Divider(height: 1, color: AppTheme.border),
          _trackHeaderCell(
            height: _audioLaneHeight,
            icon: Icons.graphic_eq,
            label: 'Audio',
            muted: project.audioTrackMuted,
            onToggleMute: widget.controller.toggleAudioTrackMute,
          ),
          const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }

  Widget _trackHeaderCell({
    required double height,
    required IconData icon,
    required String label,
    bool muted = false,
    VoidCallback? onToggleMute,
  }) {
    if (widget.compact) {
      return SizedBox(
        height: height,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              icon,
              size: 14,
              color: muted ? AppTheme.textMuted : AppTheme.textPrimary,
            ),
            if (onToggleMute != null) ...<Widget>[
              const SizedBox(height: 5),
              InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: onToggleMute,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    muted
                        ? Icons.volume_off_outlined
                        : Icons.volume_up_outlined,
                    size: 12.5,
                    color: muted ? AppTheme.textPrimary : AppTheme.textMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: <Widget>[
            Icon(
              icon,
              size: 14,
              color: muted ? AppTheme.textMuted : AppTheme.textPrimary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: muted ? AppTheme.textMuted : AppTheme.textSecondary,
                ),
              ),
            ),
            if (onToggleMute != null)
              InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: onToggleMute,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    muted
                        ? Icons.volume_off_outlined
                        : Icons.volume_up_outlined,
                    size: 14,
                    color: muted ? AppTheme.textPrimary : AppTheme.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRuler(double contentWidth, double pps) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (details) {
        _userPausedAutoFollow = false;
        final rawMs = _dxToMs(details.localPosition.dx);
        widget.onSeek(_snapIfEnabled(rawMs), exact: true);
      },
      onHorizontalDragStart: (_) {
        _isUserInteracting = true;
        _userPausedAutoFollow = false;
      },
      onHorizontalDragUpdate: (details) {
        final rawMs = _dxToMs(details.localPosition.dx);
        widget.onSeek(_snapIfEnabled(rawMs, showGuide: true), exact: false);
      },
      onHorizontalDragEnd: (_) {
        _isUserInteracting = false;
        _clearSnapGuide();
        widget.onSeek(widget.playheadMs.value, exact: true);
      },
      onHorizontalDragCancel: () {
        _isUserInteracting = false;
        _clearSnapGuide();
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.text,
        child: SizedBox(
          height: _rulerHeight,
          width: contentWidth,
          child: CustomPaint(
            painter: TimelineRulerPainter(
              pixelsPerSecond: pps,
              totalWidthPx: contentWidth,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextLane(CutkelProject project, double contentWidth) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (details) {
        widget.controller.selectClip(null);
        widget.onSeek(
          _snapIfEnabled(_dxToMs(details.localPosition.dx)),
          exact: true,
        );
      },
      child: Container(
        height: _effectiveTextHeight(project),
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: Stack(
          children: project.textClips
              .map((clip) => _buildTextClipWidget(clip))
              .toList(),
        ),
      ),
    );
  }

  Widget _buildTextClipWidget(TextClip clip) {
    final left = _msToPx(clip.timelineStartMs);
    final width = math.max(24.0, _msToPx(clip.durationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.text, clipId: clip.id);

    return Positioned(
      left: left,
      top: 4,
      width: width,
      height: _textLaneHeight - 8,
      child: GestureDetector(
        onTap: () => widget.controller.selectClip(
          SelectedClipRef(track: TrackKind.text, clipId: clip.id),
        ),
        onHorizontalDragStart: (_) {
          widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.text, clipId: clip.id),
          );
          final current = widget.editorState.project.textClipById(clip.id);
          _dragOriginStartMs = current?.timelineStartMs ?? clip.timelineStartMs;
          _dragAccumulatedDx = 0;
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.textClipById(clip.id);
          if (current == null) return;
          _dragAccumulatedDx += d.delta.dx;
          final rawStart = _dragOriginStartMs + _dxToMs(_dragAccumulatedDx);
          final snapped = _snapIfEnabled(
            rawStart,
            excludeClipId: clip.id,
            showGuide: true,
          );
          widget.controller.updateTextClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) {
          _clearSnapGuide();
          widget.controller.endGesture();
        },
        child: _ClipFrame(
          color: AppTheme.clipTextBg,
          borderColor:
              selected ? AppTheme.clipSelectedBorder : AppTheme.clipTextBorder,
          selected: selected,
          onTrimLeft: (dx) {
            final current = widget.editorState.project.textClipById(clip.id);
            if (current == null) return;
            widget.controller.trimTextClip(
              clip.id,
              newStartMs: current.timelineStartMs + _dxToMs(dx),
            );
          },
          onTrimRight: (dx) {
            final current = widget.editorState.project.textClipById(clip.id);
            if (current == null) return;
            widget.controller.trimTextClip(
              clip.id,
              newEndMs: current.timelineEndMs + _dxToMs(dx),
            );
          },
          onTrimStart: widget.controller.beginGesture,
          onTrimEnd: widget.controller.endGesture,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.title,
                      size: 12,
                      color: AppTheme.textPrimary,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        clip.text.isEmpty
                            ? 'Text'
                            : clip.text.replaceAll('\n', ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: containsRtlCharacters(clip.text)
                            ? TextDirection.rtl
                            : TextDirection.ltr,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              ..._buildKeyframeDiamonds(
                keyframes: clip.keyframes,
                clipStartMs: clip.timelineStartMs,
                clipWidth: width,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdjustmentLane(CutkelProject project, double contentWidth) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (details) {
        widget.controller.selectClip(null);
        widget.onSeek(
          _snapIfEnabled(_dxToMs(details.localPosition.dx)),
          exact: true,
        );
      },
      child: Container(
        height: _effectiveAdjustmentHeight(project),
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: project.adjustmentClips.isEmpty
            ? (widget.compact
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        context.l10n.edAdjustmentLaneHint,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ),
                  ))
            : Stack(
                children: project.adjustmentClips
                    .map(_buildAdjustmentClipWidget)
                    .toList(),
              ),
      ),
    );
  }

  Widget _buildAdjustmentClipWidget(AdjustmentClip clip) {
    final left = _msToPx(clip.timelineStartMs);
    final width = math.max(24.0, _msToPx(clip.durationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.adjustment, clipId: clip.id);

    final tags = <String>[
      if (clip.colorAdjustments.hasLut) 'LUT',
      if (clip.hasShake) 'SHAKE',
      if (clip.hasColorGrading && !clip.colorAdjustments.hasLut) 'GRADE',
    ];
    final suffix = tags.isEmpty ? '' : ' · ${tags.join('/')}';

    return Positioned(
      left: left,
      top: 4,
      width: width,
      height: _adjustmentLaneHeight - 8,
      child: GestureDetector(
        onTap: () => widget.controller.selectClip(
          SelectedClipRef(track: TrackKind.adjustment, clipId: clip.id),
        ),
        onHorizontalDragStart: (_) {
          widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.adjustment, clipId: clip.id),
          );
          final current =
              widget.editorState.project.adjustmentClipById(clip.id);
          _dragOriginStartMs =
              current?.timelineStartMs ?? clip.timelineStartMs;
          _dragAccumulatedDx = 0;
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current =
              widget.editorState.project.adjustmentClipById(clip.id);
          if (current == null) return;
          _dragAccumulatedDx += d.delta.dx;
          final rawStart = _dragOriginStartMs + _dxToMs(_dragAccumulatedDx);
          final snapped = _snapIfEnabled(
            rawStart,
            excludeClipId: clip.id,
            showGuide: true,
          );
          widget.controller.updateAdjustmentClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) {
          _clearSnapGuide();
          widget.controller.endGesture();
        },
        child: _ClipFrame(
          color: AppTheme.elevated,
          borderColor:
              selected ? AppTheme.clipSelectedBorder : AppTheme.borderStrong,
          selected: selected,
          onTrimLeft: (dx) {
            final current =
                widget.editorState.project.adjustmentClipById(clip.id);
            if (current == null) return;
            widget.controller.trimAdjustmentClip(
              clip.id,
              newStartMs: current.timelineStartMs + _dxToMs(dx),
            );
          },
          onTrimRight: (dx) {
            final current =
                widget.editorState.project.adjustmentClipById(clip.id);
            if (current == null) return;
            widget.controller.trimAdjustmentClip(
              clip.id,
              newEndMs: current.timelineEndMs + _dxToMs(dx),
            );
          },
          onTrimStart: widget.controller.beginGesture,
          onTrimEnd: widget.controller.endGesture,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.auto_fix_high_outlined,
                  size: 12,
                  color: AppTheme.textPrimary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${clip.name}$suffix',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubtitleLane(CutkelProject project, double contentWidth) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (details) {
        widget.controller.selectClip(null);
        widget.onSeek(
          _snapIfEnabled(_dxToMs(details.localPosition.dx)),
          exact: true,
        );
      },
      child: Container(
        height: _effectiveSubHeight(project),
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: project.subtitles.isEmpty
            ? (widget.compact
                ? const SizedBox.shrink()
                : const Padding(
                    padding: EdgeInsets.only(left: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Manual .srt subtitles — click Sub above or import .srt in the Text tab',
                        style:
                            TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                      ),
                    ),
                  ))
            : Stack(
                children: project.subtitles
                    .map(_buildSubtitleClipWidget)
                    .toList(),
              ),
      ),
    );
  }

  Widget _buildSubtitleClipWidget(SubtitleEntry sub) {
    final left = _msToPx(sub.startMs);
    final width = math.max(24.0, _msToPx(sub.durationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.subtitle, clipId: sub.id);

    return Positioned(
      left: left,
      top: 4,
      width: width,
      height: _subLaneHeight - 8,
      child: GestureDetector(
        onTap: () => widget.controller.selectClip(
          SelectedClipRef(track: TrackKind.subtitle, clipId: sub.id),
        ),
        onHorizontalDragStart: (_) {
          widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.subtitle, clipId: sub.id),
          );
          final current = widget.editorState.project.subtitleById(sub.id);
          _dragOriginStartMs = current?.startMs ?? sub.startMs;
          _dragAccumulatedDx = 0;
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.subtitleById(sub.id);
          if (current == null) return;
          _dragAccumulatedDx += d.delta.dx;
          final rawStart = _dragOriginStartMs + _dxToMs(_dragAccumulatedDx);
          final snapped = _snapIfEnabled(
            rawStart,
            excludeClipId: sub.id,
            showGuide: true,
          );
          final clampedStart = snapped < 0 ? 0 : snapped;
          widget.controller.updateSubtitleEntry(
            sub.id,
            startMs: clampedStart,
            endMs: clampedStart + current.durationMs,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) {
          _clearSnapGuide();
          widget.controller.endGesture();
        },
        child: _ClipFrame(
          color: AppTheme.clipTextBg,
          borderColor:
              selected ? AppTheme.clipSelectedBorder : AppTheme.clipTextBorder,
          selected: selected,
          onTrimLeft: (dx) {
            final current = widget.editorState.project.subtitleById(sub.id);
            if (current == null) return;
            widget.controller.trimSubtitleEntry(
              sub.id,
              newStartMs: current.startMs + _dxToMs(dx),
            );
          },
          onTrimRight: (dx) {
            final current = widget.editorState.project.subtitleById(sub.id);
            if (current == null) return;
            widget.controller.trimSubtitleEntry(
              sub.id,
              newEndMs: current.endMs + _dxToMs(dx),
            );
          },
          onTrimStart: widget.controller.beginGesture,
          onTrimEnd: widget.controller.endGesture,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.subtitles_outlined,
                  size: 11,
                  color: AppTheme.textSecondary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    sub.text.isEmpty
                        ? 'Subtitle'
                        : sub.text.replaceAll('\n', ' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: containsRtlCharacters(sub.text)
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOverlayLane(CutkelProject project, double contentWidth) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (details) {
        widget.controller.selectClip(null);
        widget.onSeek(
          _snapIfEnabled(_dxToMs(details.localPosition.dx)),
          exact: true,
        );
      },
      child: Container(
        height: _effectiveOverlayHeight(project),
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: project.overlayClips.isEmpty
            ? (widget.compact
                ? const SizedBox.shrink()
                : const Padding(
                    padding: EdgeInsets.only(left: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'PiP overlay track — click the PiP icon on any video or image in Media Bin',
                        style:
                            TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                      ),
                    ),
                  ))
            : Stack(
                children: project.overlayClips
                    .map((clip) => _buildOverlayClipWidget(project, clip))
                    .toList(),
              ),
      ),
    );
  }

  Widget _buildOverlayClipWidget(CutkelProject project, OverlayClip clip) {
    final asset = project.assetById(clip.assetId);
    final left = _msToPx(clip.timelineStartMs);
    final width = math.max(24.0, _msToPx(clip.timelineDurationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.overlay, clipId: clip.id);

    return Positioned(
      left: left,
      top: 5,
      width: width,
      height: _overlayLaneHeight - 10,
      child: GestureDetector(
        onTap: () => widget.controller.selectClip(
          SelectedClipRef(track: TrackKind.overlay, clipId: clip.id),
        ),
        onHorizontalDragStart: (_) {
          widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.overlay, clipId: clip.id),
          );
          final current = widget.editorState.project.overlayClipById(clip.id);
          _dragOriginStartMs = current?.timelineStartMs ?? clip.timelineStartMs;
          _dragAccumulatedDx = 0;
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.overlayClipById(clip.id);
          if (current == null) return;
          _dragAccumulatedDx += d.delta.dx;
          final rawStart = _dragOriginStartMs + _dxToMs(_dragAccumulatedDx);
          final snapped = _snapIfEnabled(
            rawStart,
            excludeClipId: clip.id,
            showGuide: true,
          );
          widget.controller.updateOverlayClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) {
          _clearSnapGuide();
          widget.controller.endGesture();
        },
        child: _ClipFrame(
          color: AppTheme.clipOverlayBg,
          borderColor: selected
              ? AppTheme.clipSelectedBorder
              : AppTheme.clipOverlayBorder,
          selected: selected,
          onTrimLeft: (dx) {
            widget.controller.trimOverlayClip(
              clip.id,
              deltaStartTimelineMs: _dxToMs(dx),
            );
          },
          onTrimRight: (dx) {
            widget.controller.trimOverlayClip(
              clip.id,
              deltaEndTimelineMs: _dxToMs(dx),
            );
          },
          onTrimStart: widget.controller.beginGesture,
          onTrimEnd: widget.controller.endGesture,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.picture_in_picture_alt_outlined,
                      size: 12,
                      color: AppTheme.textPrimary,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        asset?.displayName ?? 'Overlay',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    if (clip.opacity < 0.99)
                      _miniBadge('${(clip.opacity * 100).round()}%'),
                  ],
                ),
              ),
              ..._buildKeyframeDiamonds(
                keyframes: clip.keyframes,
                clipStartMs: clip.timelineStartMs,
                clipWidth: width,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVideoLane(
    CutkelProject project,
    List<VideoClipSlot> slots,
    double contentWidth,
  ) {
    if (slots.isEmpty) {
      return Container(
        height: _videoLaneHeight,
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 16),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: widget.onImportQuick,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 16,
                  color: AppTheme.textPrimary,
                ),
                const SizedBox(width: 8),
                Text(
                  widget.compact
                      ? 'Add media'
                      : 'Import video or image to start timeline',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (details) {
        widget.controller.selectClip(null);
        widget.onSeek(
          _snapIfEnabled(_dxToMs(details.localPosition.dx)),
          exact: true,
        );
      },
      child: Container(
        height: _videoLaneHeight,
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: Stack(
          children: <Widget>[
            for (final slot in slots) _buildVideoClipWidget(project, slot),
            for (var i = 0; i < slots.length - 1; i++)
              _buildTransitionJunction(slots[i], slots[i + 1]),
          ],
        ),
      ),
    );
  }

  Widget _buildTransitionJunction(VideoClipSlot left, VideoClipSlot right) {
    final seamMs = left.outgoingTransitionMs > 0
        ? left.timelineEndMs - (left.outgoingTransitionMs ~/ 2)
        : right.timelineStartMs;
    final x = _msToPx(seamMs);
    final active = left.clip.transitionOut.type != TransitionType.none;

    return Positioned(
      left: x - 11,
      top: (_videoLaneHeight / 2) - 11,
      width: 22,
      height: 22,
      child: Tooltip(
        message: active
            ? '${left.clip.transitionOut.type.label} (${(left.clip.transitionOut.clampedDurationMs / 1000).toStringAsFixed(1)}s) — click to edit'
            : 'Add transition between clips',
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.video, clipId: left.clip.id),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: active ? AppTheme.accent : AppTheme.surface,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: active ? AppTheme.accent : AppTheme.borderStrong,
                width: 1,
              ),
            ),
            child: Icon(
              active ? Icons.compare_arrows : Icons.add,
              size: 13,
              color: active ? AppTheme.onAccent : AppTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVideoClipWidget(CutkelProject project, VideoClipSlot slot) {
    final clip = slot.clip;
    final asset = project.assetById(clip.assetId);
    final left = _msToPx(slot.timelineStartMs);
    final width = math.max(24.0, _msToPx(slot.timelineDurationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.video, clipId: clip.id);
    final thumbs = widget.editorState.thumbnailsByAssetId[clip.assetId] ??
        const <String>[];

    return Positioned(
      left: left,
      top: 5,
      width: width,
      height: _videoLaneHeight - 10,
      child: DragTarget<int>(
        onWillAcceptWithDetails: (details) => details.data != slot.index,
        onAcceptWithDetails: (details) {
          widget.controller.reorderVideoClip(details.data, slot.index);
        },
        builder: (context, candidateData, _) {
          final isDropTarget = candidateData.isNotEmpty;
          return Draggable<int>(
            data: slot.index,
            axis: Axis.horizontal,
            feedback: Material(
              color: Colors.transparent,
              child: Container(
                width: math.min(width, 200),
                height: _videoLaneHeight - 12,
                decoration: BoxDecoration(
                  color: AppTheme.clipVideoBg.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppTheme.clipSelectedBorder,
                    width: 1.5,
                  ),
                ),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  asset?.displayName ?? 'Clip',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ),
            childWhenDragging: Opacity(
              opacity: 0.3,
              child: _videoClipContent(asset, slot, thumbs, width),
            ),
            child: GestureDetector(
              onTap: () => widget.controller.selectClip(
                SelectedClipRef(track: TrackKind.video, clipId: clip.id),
              ),
              onSecondaryTapDown: (details) => _showVideoContextMenu(
                details.globalPosition,
                project,
                clip,
                asset,
              ),
              child: _ClipFrame(
                color: AppTheme.clipVideoBg,
                borderColor: (selected || isDropTarget)
                    ? AppTheme.clipSelectedBorder
                    : AppTheme.clipVideoBorder,
                selected: selected || isDropTarget,
                onTrimStart: widget.controller.beginGesture,
                onTrimEnd: widget.controller.endGesture,
                onTrimLeft: (dx) {
                  final current =
                      widget.editorState.project.videoClipById(clip.id);
                  if (current == null) return;
                  final srcDelta = (_dxToMs(dx) * current.clampedSpeed).round();
                  widget.controller.trimVideoClip(
                    clip.id,
                    newSourceInMs: current.sourceInMs + srcDelta,
                  );
                },
                onTrimRight: (dx) {
                  final current =
                      widget.editorState.project.videoClipById(clip.id);
                  if (current == null) return;
                  final srcDelta = (_dxToMs(dx) * current.clampedSpeed).round();
                  widget.controller.trimVideoClip(
                    clip.id,
                    newSourceOutMs: current.sourceOutMs + srcDelta,
                  );
                },
                child: _videoClipContent(asset, slot, thumbs, width),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showVideoContextMenu(
    Offset globalPosition,
    CutkelProject project,
    VideoClip clip,
    MediaAsset? asset,
  ) async {
    widget.controller.selectClip(
      SelectedClipRef(track: TrackKind.video, clipId: clip.id),
    );
    final canDetach =
        asset != null && asset.type == MediaAssetType.video && asset.hasAudio;
    final choice = await showMenu<String>(
      context: context,
      color: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: AppTheme.border),
      ),
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        globalPosition.dx + 1,
        globalPosition.dy + 1,
      ),
      items: <PopupMenuEntry<String>>[
        if (canDetach)
          const PopupMenuItem<String>(
            value: 'detach',
            child: Row(
              children: <Widget>[
                Icon(Icons.call_split, size: 15, color: AppTheme.textPrimary),
                SizedBox(width: 8),
                Text('Detach Audio', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        const PopupMenuItem<String>(
          value: 'freeze',
          child: Row(
            children: <Widget>[
              Icon(Icons.ac_unit, size: 15, color: AppTheme.textPrimary),
              SizedBox(width: 8),
              Text('Freeze Frame (3s)', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        if (asset != null && asset.type == MediaAssetType.video)
          PopupMenuItem<String>(
            value: 'reverse',
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.fast_rewind_outlined,
                  size: 15,
                  color: AppTheme.textPrimary,
                ),
                const SizedBox(width: 8),
                Text(
                  clip.isReversed ? 'Unreverse Clip' : 'Reverse Clip',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        const PopupMenuItem<String>(
          value: 'keyframe',
          child: Row(
            children: <Widget>[
              Icon(Icons.diamond_outlined, size: 15, color: AppTheme.textPrimary),
              SizedBox(width: 8),
              Text('Add Keyframe', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'split',
          child: Row(
            children: <Widget>[
              Icon(Icons.content_cut, size: 15, color: AppTheme.textPrimary),
              SizedBox(width: 8),
              Text('Split at Playhead', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'duplicate',
          child: Row(
            children: <Widget>[
              Icon(
                Icons.copy_all_outlined,
                size: 15,
                color: AppTheme.textPrimary,
              ),
              SizedBox(width: 8),
              Text('Duplicate Clip', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        const PopupMenuDivider(height: 1),
        const PopupMenuItem<String>(
          value: 'delete',
          child: Row(
            children: <Widget>[
              Icon(Icons.delete_outline, size: 15, color: AppTheme.textPrimary),
              SizedBox(width: 8),
              Text('Delete Clip', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ],
    );

    if (!mounted || choice == null) return;
    switch (choice) {
      case 'detach':
        widget.controller.detachAudioFromVideo(clip.id);
      case 'freeze':
        widget.controller.freezeFrameAtPlayhead(widget.playheadMs.value);
      case 'reverse':
        widget.controller.toggleReverseVideoClip(clip.id);
      case 'keyframe':
        widget.controller.upsertKeyframeAtPlayhead(
          widget.playheadMs.value,
          target: SelectedClipRef(track: TrackKind.video, clipId: clip.id),
        );
      case 'split':
        widget.onSplit();
      case 'duplicate':
        widget.controller.duplicateClip(
          SelectedClipRef(track: TrackKind.video, clipId: clip.id),
        );
      case 'delete':
        widget.controller.deleteSelected();
    }
  }

  Widget _videoClipContent(
    MediaAsset? asset,
    VideoClipSlot slot,
    List<String> thumbs,
    double clipWidth,
  ) {
    final clip = slot.clip;
    final project = widget.editorState.project;
    final speed = clip.clampedSpeed;
    final isMuted = clip.isMuted;
    final isImage = asset?.type == MediaAssetType.image;
    final hasColor = !clip.colorAdjustments.isNeutral;
    final hasTransform = !clip.transform.isIdentity;
    final hasFade = clip.fadeInMs > 0 || clip.fadeOutMs > 0;
    final isReversing =
        widget.editorState.reversingClipIds.contains(clip.id);
    final peaks = (!isImage && asset?.hasAudio == true)
        ? (widget.editorState.waveformsByAssetId[clip.assetId] ??
            const <double>[])
        : const <double>[];
    final assetDur = math.max(1, asset?.durationMs ?? clip.sourceOutMs);
    final tlDur = math.max(1, slot.timelineDurationMs);

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (thumbs.isNotEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (var i = 0; i < thumbs.length; i++)
                  Expanded(
                    child: Image.file(
                      File(thumbs[i]),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
              ],
            ),
          ),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[AppTheme.scrim, AppTheme.scrimSoft],
            ),
          ),
        ),
        if (peaks.isNotEmpty)
          Positioned(
            left: 2,
            right: 2,
            bottom: 2,
            height: (_videoLaneHeight - 10) * 0.42,
            child: IgnorePointer(
              child: CustomPaint(
                painter: AudioWaveformPainter(
                  peaks: peaks,
                  color: AppTheme.textPrimary.withValues(alpha: 0.72),
                  inRatio: clip.sourceInMs / assetDur,
                  outRatio: clip.sourceOutMs / assetDur,
                  volume: clip.volume,
                  isMuted: isMuted || project.videoTrackMuted,
                  fadeInRatio: clip.fadeInMs / tlDur,
                  fadeOutRatio: clip.fadeOutMs / tlDur,
                ),
              ),
            ),
          ),
        Positioned(
          left: 10,
          right: 10,
          top: 5,
          child: Row(
            children: <Widget>[
              if (asset?.isMissing == true)
                const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Icon(
                    Icons.warning_amber_rounded,
                    size: 13,
                    color: AppTheme.textPrimary,
                  ),
                ),
              Expanded(
                child: Text(
                  asset?.displayName ?? 'Missing Media',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              if (isReversing)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: AppTheme.accent,
                    ),
                  ),
                )
              else if (clip.isReversed)
                _miniBadge('REV'),
              if (hasFade) _miniBadge('F'),
              if (hasTransform) _miniBadge('XF'),
              if (hasColor) _miniBadge('ADJ'),
              if (isImage)
                _miniBadge('IMG')
              else if ((speed - 1.0).abs() > 0.01)
                _miniBadge('${_fmtSpeed(speed)}x'),
              if (!isImage && isMuted)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.volume_off_outlined,
                    size: 12,
                    color: AppTheme.textPrimary,
                  ),
                ),
            ],
          ),
        ),
        ..._buildKeyframeDiamonds(
          keyframes: clip.keyframes,
          clipStartMs: slot.timelineStartMs,
          clipWidth: clipWidth,
        ),
      ],
    );
  }

  /// Renders crisp pure-white diamond markers along the bottom edge of a clip
  /// for each keyframe timestamp.
  List<Widget> _buildKeyframeDiamonds({
    required List<TransformKeyframe> keyframes,
    required int clipStartMs,
    required double clipWidth,
  }) {
    if (keyframes.isEmpty) return const <Widget>[];
    return keyframes.map((kf) {
      final localX = _msToPx(kf.timeOffsetMs).clamp(6.0, clipWidth - 6.0);
      return Positioned(
        left: localX - 4,
        bottom: 4,
        child: IgnorePointer(
          child: Transform.rotate(
            angle: math.pi / 4,
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: AppTheme.accent,
                border: Border.all(color: AppTheme.background, width: 1),
              ),
            ),
          ),
        ),
      );
    }).toList();
  }

  Widget _buildAudioLane(CutkelProject project, double contentWidth) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: (details) {
        widget.controller.selectClip(null);
        widget.onSeek(
          _snapIfEnabled(_dxToMs(details.localPosition.dx)),
          exact: true,
        );
      },
      child: Container(
        height: _audioLaneHeight,
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: Stack(
          children: project.audioClips
              .map((clip) => _buildAudioClipWidget(project, clip))
              .toList(),
        ),
      ),
    );
  }

  Widget _buildAudioClipWidget(CutkelProject project, AudioClip clip) {
    final asset = project.assetById(clip.assetId);
    final left = _msToPx(clip.timelineStartMs);
    final width = math.max(24.0, _msToPx(clip.timelineDurationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.audio, clipId: clip.id);
    final peaks = widget.editorState.waveformsByAssetId[clip.assetId] ??
        const <double>[];
    final assetDur = math.max(1, asset?.durationMs ?? clip.sourceOutMs);
    final tlDur = math.max(1, clip.timelineDurationMs);
    final hasFade = clip.fadeInMs > 0 || clip.fadeOutMs > 0;

    return Positioned(
      left: left,
      top: 5,
      width: width,
      height: _audioLaneHeight - 10,
      child: GestureDetector(
        onTap: () => widget.controller.selectClip(
          SelectedClipRef(track: TrackKind.audio, clipId: clip.id),
        ),
        onHorizontalDragStart: (_) {
          widget.controller.selectClip(
            SelectedClipRef(track: TrackKind.audio, clipId: clip.id),
          );
          final current = widget.editorState.project.audioClipById(clip.id);
          _dragOriginStartMs = current?.timelineStartMs ?? clip.timelineStartMs;
          _dragAccumulatedDx = 0;
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.audioClipById(clip.id);
          if (current == null) return;
          _dragAccumulatedDx += d.delta.dx;
          final rawStart = _dragOriginStartMs + _dxToMs(_dragAccumulatedDx);
          final snapped = _snapIfEnabled(
            rawStart,
            excludeClipId: clip.id,
            showGuide: true,
          );
          widget.controller.updateAudioClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) {
          _clearSnapGuide();
          widget.controller.endGesture();
        },
        child: _ClipFrame(
          color: AppTheme.clipAudioBg,
          borderColor:
              selected ? AppTheme.clipSelectedBorder : AppTheme.clipAudioBorder,
          selected: selected,
          onTrimStart: widget.controller.beginGesture,
          onTrimEnd: widget.controller.endGesture,
          onTrimLeft: (dx) {
            widget.controller.trimAudioClip(
              clip.id,
              deltaStartTimelineMs: _dxToMs(dx),
            );
          },
          onTrimRight: (dx) {
            widget.controller.trimAudioClip(
              clip.id,
              deltaEndTimelineMs: _dxToMs(dx),
            );
          },
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 3),
                child: CustomPaint(
                  painter: AudioWaveformPainter(
                    peaks: peaks,
                    color: AppTheme.textSecondary,
                    inRatio: clip.sourceInMs / assetDur,
                    outRatio: clip.sourceOutMs / assetDur,
                    volume: clip.volume,
                    isMuted: clip.isMuted || project.audioTrackMuted,
                    fadeInRatio: clip.fadeInMs / tlDur,
                    fadeOutRatio: clip.fadeOutMs / tlDur,
                  ),
                ),
              ),
              Positioned(
                left: 10,
                right: 10,
                top: 3,
                child: Row(
                  children: <Widget>[
                    const Icon(
                      Icons.graphic_eq,
                      size: 11,
                      color: AppTheme.textPrimary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        asset?.displayName ?? 'Audio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    if (hasFade) _miniBadge('F'),
                    if (clip.isMuted)
                      const Icon(
                        Icons.volume_off_outlined,
                        size: 11,
                        color: AppTheme.textPrimary,
                      )
                    else if ((clip.volume - 1.0).abs() > 0.01)
                      _miniBadge('${(clip.volume * 100).round()}%'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniBadge(String text) {
    return Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: AppTheme.scrim,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: AppTheme.border),
      ),
      child: Text(
        text,
        style: AppTheme.monoStyle.copyWith(
          fontSize: 9,
          color: AppTheme.textPrimary,
        ),
      ),
    );
  }

  String _fmtSpeed(double s) {
    final fixed = s.toStringAsFixed(2);
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}

class _ClipFrame extends StatelessWidget {
  const _ClipFrame({
    required this.color,
    required this.borderColor,
    required this.selected,
    required this.child,
    required this.onTrimLeft,
    required this.onTrimRight,
    required this.onTrimStart,
    required this.onTrimEnd,
  });

  final Color color;
  final Color borderColor;
  final bool selected;
  final Widget child;
  final void Function(double dx) onTrimLeft;
  final void Function(double dx) onTrimRight;
  final VoidCallback onTrimStart;
  final VoidCallback onTrimEnd;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: borderColor,
          width: selected ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          child,
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: _TimelinePanelState._trimHandleWidth,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => onTrimStart(),
                onHorizontalDragUpdate: (d) => onTrimLeft(d.delta.dx),
                onHorizontalDragEnd: (_) => onTrimEnd(),
                child: selected
                    ? Container(color: AppTheme.accent)
                    : const SizedBox.shrink(),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: _TimelinePanelState._trimHandleWidth,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => onTrimStart(),
                onHorizontalDragUpdate: (d) => onTrimRight(d.delta.dx),
                onHorizontalDragEnd: (_) => onTrimEnd(),
                child: selected
                    ? Container(color: AppTheme.accent)
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
