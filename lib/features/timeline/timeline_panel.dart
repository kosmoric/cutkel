import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/editor_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/audio_clip.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/overlay_clip.dart';
import '../../domain/models/project.dart';
import '../../domain/models/text_clip.dart';
import '../../domain/timeline/timeline_ops.dart';
import '../editor/editor_controller.dart';
import 'timeline_painters.dart';

class TimelinePanel extends StatefulWidget {
  const TimelinePanel({
    super.key,
    required this.controller,
    required this.editorState,
    required this.playheadMs,
    required this.onSeek,
    required this.onSplit,
    required this.onAddText,
    required this.onImportQuick,
  });

  final EditorSessionController controller;
  final EditorState editorState;
  final ValueListenable<int> playheadMs;
  final void Function(int ms, {bool exact}) onSeek;
  final VoidCallback onSplit;
  final VoidCallback onAddText;
  final VoidCallback onImportQuick;

  @override
  State<TimelinePanel> createState() => _TimelinePanelState();
}

class _TimelinePanelState extends State<TimelinePanel> {
  static const double _headerWidth = 108;
  static const double _rulerHeight = 28;
  static const double _textLaneHeight = 36;
  static const double _overlayLaneHeight = 42;
  static const double _videoLaneHeight = 64;
  static const double _audioLaneHeight = 54;
  static const double _trimHandleWidth = 7;

  final ScrollController _hScrollCtrl = ScrollController();
  double _lastViewportWidth = 800;

  @override
  void dispose() {
    _hScrollCtrl.dispose();
    super.dispose();
  }

  int _snapIfEnabled(int rawMs, {String? excludeClipId}) {
    final s = widget.editorState;
    if (!s.snapEnabled) return rawMs < 0 ? 0 : rawMs;
    final thresholdMs =
        ((EditorConstants.snapThresholdPx / s.pixelsPerSecond) * 1000).round();
    final anchors =
        TimelineOps.snapPoints(s.project, excludeClipId: excludeClipId);
    return TimelineOps.snapTime(rawMs, anchors, thresholdMs);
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
            child: LayoutBuilder(
              builder: (context, constraints) {
                final trackViewportWidth =
                    math.max(200.0, constraints.maxWidth - _headerWidth);
                _lastViewportWidth = trackViewportWidth;
                final extentPx = _msToPx(project.timelineExtentMs + 8000);
                final contentWidth = math.max(trackViewportWidth, extentPx);

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildTrackHeaders(project),
                    const VerticalDivider(width: 1, color: AppTheme.border),
                    Expanded(
                      child: Scrollbar(
                        controller: _hScrollCtrl,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _hScrollCtrl,
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: contentWidth,
                            child: Stack(
                              children: <Widget>[
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    _buildRuler(contentWidth, pps),
                                    _buildTextLane(project, contentWidth),
                                    const Divider(
                                      height: 1,
                                      color: AppTheme.border,
                                    ),
                                    _buildOverlayLane(project, contentWidth),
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
                                                decoration: const BoxDecoration(
                                                  color: AppTheme.playhead,
                                                  borderRadius:
                                                      BorderRadius.vertical(
                                                    top: Radius.circular(2),
                                                    bottom: Radius.circular(5),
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
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(EditorState state) {
    final hasSelection = state.selection != null;
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: AppTheme.surface,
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
          const SizedBox(width: 10),
          _toolButton(
            icon: Icons.content_cut,
            label: 'Split',
            tooltip: 'Split clip at playhead (S / Ctrl+B)',
            onTap: widget.onSplit,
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
          const SizedBox(width: 12),
          Container(width: 1, height: 18, color: AppTheme.border),
          const SizedBox(width: 12),
          _toolButton(
            icon: Icons.align_horizontal_left,
            label: 'Snap',
            tooltip: 'Snap edges & playhead to clips',
            active: state.snapEnabled,
            onTap: widget.controller.toggleSnap,
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Zoom out (Ctrl+-)',
            visualDensity: VisualDensity.compact,
            onPressed: widget.controller.zoomOut,
            icon: const Icon(Icons.zoom_out, size: 17),
          ),
          SizedBox(
            width: 120,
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
            tooltip: 'Zoom in (Ctrl++)',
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
          padding: const EdgeInsets.symmetric(horizontal: 10),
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
              Icon(icon, size: 14, color: fg),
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
          const SizedBox(
            height: _rulerHeight,
            child: Align(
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
            height: _textLaneHeight,
            icon: Icons.title,
            label: 'Text',
          ),
          const Divider(height: 1, color: AppTheme.border),
          _trackHeaderCell(
            height: _overlayLaneHeight,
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
        final rawMs = _dxToMs(details.localPosition.dx);
        widget.onSeek(_snapIfEnabled(rawMs), exact: true);
      },
      onHorizontalDragUpdate: (details) {
        final rawMs = _dxToMs(details.localPosition.dx);
        widget.onSeek(_snapIfEnabled(rawMs), exact: false);
      },
      onHorizontalDragEnd: (_) {
        widget.onSeek(widget.playheadMs.value, exact: true);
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
        height: _textLaneHeight,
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
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.textClipById(clip.id);
          if (current == null) return;
          final rawStart = current.timelineStartMs + _dxToMs(d.delta.dx);
          final snapped = _snapIfEnabled(rawStart, excludeClipId: clip.id);
          widget.controller.updateTextClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) => widget.controller.endGesture(),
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
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: <Widget>[
                const Icon(Icons.title, size: 12, color: AppTheme.textPrimary),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    clip.text.isEmpty ? 'Text' : clip.text.replaceAll('\n', ' '),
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
        height: _overlayLaneHeight,
        width: contentWidth,
        color: AppTheme.timelineTrackBg,
        child: project.overlayClips.isEmpty
            ? const Padding(
                padding: EdgeInsets.only(left: 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'PiP overlay track — click the PiP icon on any video or image in Media Bin',
                    style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                  ),
                ),
              )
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
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.overlayClipById(clip.id);
          if (current == null) return;
          final rawStart = current.timelineStartMs + _dxToMs(d.delta.dx);
          final snapped = _snapIfEnabled(rawStart, excludeClipId: clip.id);
          widget.controller.updateOverlayClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) => widget.controller.endGesture(),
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
          child: Padding(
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
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 16,
                  color: AppTheme.textPrimary,
                ),
                SizedBox(width: 8),
                Text(
                  'Import video or image to start timeline',
                  style: TextStyle(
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
            // Transition boundary badges between adjacent clips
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
              child: _videoClipContent(asset, clip, thumbs),
            ),
            child: GestureDetector(
              onTap: () => widget.controller.selectClip(
                SelectedClipRef(track: TrackKind.video, clipId: clip.id),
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
                child: _videoClipContent(asset, clip, thumbs),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _videoClipContent(
    MediaAsset? asset,
    dynamic clip,
    List<String> thumbs,
  ) {
    final speed = (clip.clampedSpeed as double);
    final isMuted = (clip.isMuted as bool);
    final isImage = asset?.type == MediaAssetType.image;
    final hasColor = !(clip.colorAdjustments.isNeutral as bool);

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
      ],
    );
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
          widget.controller.beginGesture();
        },
        onHorizontalDragUpdate: (d) {
          final current = widget.editorState.project.audioClipById(clip.id);
          if (current == null) return;
          final rawStart = current.timelineStartMs + _dxToMs(d.delta.dx);
          final snapped = _snapIfEnabled(rawStart, excludeClipId: clip.id);
          widget.controller.updateAudioClip(
            clip.id,
            timelineStartMs: snapped < 0 ? 0 : snapped,
            recordUndo: false,
          );
        },
        onHorizontalDragEnd: (_) => widget.controller.endGesture(),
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
