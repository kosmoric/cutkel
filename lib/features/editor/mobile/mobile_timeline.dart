import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/clip_transition.dart';
import '../../../domain/models/media_asset.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/models/transform_keyframe.dart';
import '../../../domain/timeline/timeline_ops.dart';
import '../../timeline/timeline_painters.dart';
import '../editor_controller.dart';

/// Modern mobile timeline with a fixed center playhead, 50% leading/trailing
/// scroll padding, pinch-to-zoom, dynamic tracks only, zero fixed left icon
/// sidebar, clean thumbnail filmstrips (no filenames over clips), seam `[+]`
/// transition buttons, end `[+]` add-media button, and thumb-friendly trim handles.
class MobileTimeline extends StatefulWidget {
  const MobileTimeline({
    super.key,
    required this.controller,
    required this.editorState,
    required this.playheadMs,
    required this.onSeek,
    required this.onAddMedia,
    required this.onAddAudio,
    required this.onOpenTransition,
  });

  final EditorSessionController controller;
  final EditorState editorState;
  final ValueListenable<int> playheadMs;
  final void Function(int ms, {bool exact}) onSeek;
  final VoidCallback onAddMedia;
  final VoidCallback onAddAudio;
  final void Function(String videoClipId) onOpenTransition;

  @override
  State<MobileTimeline> createState() => _MobileTimelineState();
}

class _MobileTimelineState extends State<MobileTimeline> {
  static const double _videoLaneHeight = 56;
  static const double _secondaryLaneHeight = 30;
  static const double _rulerHeight = 22;
  static const double _trimHandleWidth = 14;
  static const double _muteBoxWidth = 34;

  final ScrollController _scrollCtrl = ScrollController();
  bool _isUserScrolling = false;
  bool _syncingFromPlayhead = false;
  double _lastViewportWidth = 390;

  // Multi-touch pinch-to-zoom state.
  final Map<int, Offset> _pointers = <int, Offset>{};
  double? _pinchStartDist;
  double? _pinchStartPps;

  @override
  void initState() {
    super.initState();
    widget.playheadMs.addListener(_onPlayheadChanged);
    _scrollCtrl.addListener(_onScrollChanged);
  }

  @override
  void didUpdateWidget(covariant MobileTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playheadMs != widget.playheadMs) {
      oldWidget.playheadMs.removeListener(_onPlayheadChanged);
      widget.playheadMs.addListener(_onPlayheadChanged);
    }
  }

  @override
  void dispose() {
    widget.playheadMs.removeListener(_onPlayheadChanged);
    _scrollCtrl.removeListener(_onScrollChanged);
    _scrollCtrl.dispose();
    super.dispose();
  }

  double _msToPx(int ms) =>
      (ms / 1000.0) * widget.editorState.pixelsPerSecond;

  int _pxToMs(double px) =>
      ((px / widget.editorState.pixelsPerSecond) * 1000.0).round();

  void _onPlayheadChanged() {
    if (_isUserScrolling || !_scrollCtrl.hasClients) return;
    final targetOffset = _msToPx(widget.playheadMs.value)
        .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
    if ((targetOffset - _scrollCtrl.offset).abs() < 1.0) return;
    _syncingFromPlayhead = true;
    _scrollCtrl.jumpTo(targetOffset);
    _syncingFromPlayhead = false;
  }

  void _onScrollChanged() {
    if (_syncingFromPlayhead || !_scrollCtrl.hasClients) return;
    if (!_isUserScrolling) return;
    final project = widget.editorState.project;
    final maxMs = math.max(project.timelineExtentMs, 0);
    final rawMs = _pxToMs(_scrollCtrl.offset).clamp(0, maxMs);
    widget.onSeek(rawMs, exact: false);
  }

  void _handlePointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2) {
      final pts = _pointers.values.toList();
      _pinchStartDist = (pts[0] - pts[1]).distance;
      _pinchStartPps = widget.editorState.pixelsPerSecond;
    }
  }

  void _handlePointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2 &&
        _pinchStartDist != null &&
        _pinchStartPps != null &&
        _pinchStartDist! > 12) {
      final pts = _pointers.values.toList();
      final dist = (pts[0] - pts[1]).distance;
      final scale = (dist / _pinchStartDist!).clamp(0.25, 4.0);
      widget.controller.setZoom(_pinchStartPps! * scale);
    }
  }

  void _handlePointerUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2) {
      _pinchStartDist = null;
      _pinchStartPps = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.editorState;
    final project = state.project;
    final pps = state.pixelsPerSecond;
    final slots = TimelineOps.computeVideoSlots(project.videoClips);

    final hasText = project.textClips.isNotEmpty;
    final hasSubs = project.subtitles.isNotEmpty;
    final hasOverlays = project.overlayClips.isNotEmpty;
    final hasAudio = project.audioClips.isNotEmpty;

    return ColoredBox(
      color: AppTheme.background,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewportW = constraints.maxWidth;
          _lastViewportWidth = viewportW;
          final halfPad = viewportW / 2;
          final trackExtentMs = math.max(project.timelineExtentMs, 4000);
          final innerWidth = math.max(180.0, _msToPx(trackExtentMs));

          return Listener(
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: _handlePointerUp,
            onPointerCancel: _handlePointerUp,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                NotificationListener<ScrollNotification>(
                  onNotification: (notif) {
                    if (notif is ScrollStartNotification &&
                        notif.dragDetails != null) {
                      _isUserScrolling = true;
                    } else if (notif is ScrollEndNotification) {
                      if (_isUserScrolling) {
                        _isUserScrolling = false;
                        final maxMs = math.max(project.timelineExtentMs, 0);
                        final rawMs = _pxToMs(
                          _scrollCtrl.hasClients ? _scrollCtrl.offset : 0,
                        ).clamp(0, maxMs);
                        widget.onSeek(rawMs, exact: true);
                      }
                    }
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: _scrollCtrl,
                    scrollDirection: Axis.horizontal,
                    physics: _pointers.length >= 2
                        ? const NeverScrollableScrollPhysics()
                        : const ClampingScrollPhysics(),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: halfPad),
                      child: SizedBox(
                        width: innerWidth + 72, // space for trailing [+] button
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            _buildRuler(innerWidth, pps),
                            const SizedBox(height: 6),
                            if (hasText) ...<Widget>[
                              _buildTextLane(project, innerWidth),
                              const SizedBox(height: 5),
                            ],
                            if (hasSubs) ...<Widget>[
                              _buildSubtitleLane(project, innerWidth),
                              const SizedBox(height: 5),
                            ],
                            if (hasOverlays) ...<Widget>[
                              _buildOverlayLane(project, innerWidth),
                              const SizedBox(height: 5),
                            ],
                            _buildMainVideoLane(project, slots, innerWidth),
                            const SizedBox(height: 8),
                            if (hasAudio)
                              _buildAudioLane(project, innerWidth)
                            else
                              _buildAddAudioStrip(innerWidth),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Fixed center playhead line (pure white)
                Positioned(
                  left: halfPad - 1,
                  top: 6,
                  bottom: 6,
                  child: IgnorePointer(
                    child: Column(
                      children: <Widget>[
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: AppTheme.playhead,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Container(
                            width: 1.8,
                            color: AppTheme.playhead,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildRuler(double width, double pps) {
    return SizedBox(
      height: _rulerHeight,
      width: width,
      child: CustomPaint(
        painter: _MobileRulerPainter(
          pixelsPerSecond: pps,
          totalWidthPx: width,
        ),
      ),
    );
  }

  Widget _buildMainVideoLane(
    CutkelProject project,
    List<VideoClipSlot> slots,
    double innerWidth,
  ) {
    return SizedBox(
      height: _videoLaneHeight,
      width: innerWidth + 72,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          // Tiny unobtrusive Mute button scrolling just left of clip 0.
          Positioned(
            left: -_muteBoxWidth - 8,
            top: (_videoLaneHeight - 30) / 2,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: widget.controller.toggleVideoTrackMute,
              child: Container(
                width: _muteBoxWidth,
                height: 30,
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Icon(
                  project.videoTrackMuted
                      ? Icons.volume_off_outlined
                      : Icons.volume_up_outlined,
                  size: 15,
                  color: project.videoTrackMuted
                      ? AppTheme.textPrimary
                      : AppTheme.textSecondary,
                ),
              ),
            ),
          ),

          if (slots.isEmpty)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: widget.onAddMedia,
                child: Container(
                  width: math.min(200, _lastViewportWidth * 0.45),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(Icons.add, size: 17, color: AppTheme.textPrimary),
                      SizedBox(width: 6),
                      Text(
                        'Add media',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...<Widget>[
            for (final slot in slots) _buildVideoClip(project, slot),
            for (var i = 0; i < slots.length - 1; i++)
              _buildTransitionButton(slots[i], slots[i + 1]),
            // Trailing crisp [+] add-media button at the end of the main track.
            Positioned(
              left: _msToPx(slots.last.timelineEndMs) + 10,
              top: (_videoLaneHeight - 36) / 2,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: widget.onAddMedia,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderStrong),
                  ),
                  child: const Icon(
                    Icons.add,
                    size: 19,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVideoClip(CutkelProject project, VideoClipSlot slot) {
    final clip = slot.clip;
    final asset = project.assetById(clip.assetId);
    final left = _msToPx(slot.timelineStartMs);
    final width = math.max(28.0, _msToPx(slot.timelineDurationMs));
    final selected = widget.editorState.selection ==
        SelectedClipRef(track: TrackKind.video, clipId: clip.id);
    final thumbs = widget.editorState.thumbnailsByAssetId[clip.assetId] ??
        const <String>[];
    final isReversing =
        widget.editorState.reversingClipIds.contains(clip.id);

    return Positioned(
      left: left,
      top: 0,
      width: width,
      height: _videoLaneHeight,
      child: GestureDetector(
        onTap: () => widget.controller.selectClip(
          selected
              ? null
              : SelectedClipRef(track: TrackKind.video, clipId: clip.id),
        ),
        child: _MobileClipFrame(
          selected: selected,
          backgroundColor: AppTheme.clipVideoBg,
          borderColor: AppTheme.clipVideoBorder,
          onTrimStart: widget.controller.beginGesture,
          onTrimEnd: widget.controller.endGesture,
          onTrimLeft: (dx) {
            final cur = widget.editorState.project.videoClipById(clip.id);
            if (cur == null) return;
            final delta = (_pxToMs(dx) * cur.clampedSpeed).round();
            widget.controller.trimVideoClip(
              clip.id,
              newSourceInMs: cur.sourceInMs + delta,
            );
          },
          onTrimRight: (dx) {
            final cur = widget.editorState.project.videoClipById(clip.id);
            if (cur == null) return;
            final delta = (_pxToMs(dx) * cur.clampedSpeed).round();
            widget.controller.trimVideoClip(
              clip.id,
              newSourceOutMs: cur.sourceOutMs + delta,
            );
          },
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Pure continuous thumbnail filmstrip — NO filename clutter!
              if (thumbs.isNotEmpty)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (var i = 0; i < math.max(1, (width / 46).ceil()); i++)
                      Expanded(
                        child: Image.file(
                          File(
                            thumbs[(i * thumbs.length) ~/
                                math.max(1, (width / 46).ceil())],
                          ),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) =>
                              const ColoredBox(color: AppTheme.clipVideoBg),
                        ),
                      ),
                  ],
                )
              else
                Center(
                  child: Icon(
                    asset?.type == MediaAssetType.image
                        ? Icons.image_outlined
                        : Icons.videocam_outlined,
                    size: 16,
                    color: AppTheme.textMuted,
                  ),
                ),

              if (isReversing)
                const Center(
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.accent,
                    ),
                  ),
                ),

              ..._buildKeyframeDiamonds(
                keyframes: clip.keyframes,
                clipWidth: width,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTransitionButton(VideoClipSlot left, VideoClipSlot right) {
    final seamMs = left.outgoingTransitionMs > 0
        ? left.timelineEndMs - (left.outgoingTransitionMs ~/ 2)
        : right.timelineStartMs;
    final x = _msToPx(seamMs);
    final active = left.clip.transitionOut.type != TransitionType.none;

    return Positioned(
      left: x - 11,
      top: (_videoLaneHeight - 22) / 2,
      width: 22,
      height: 22,
      child: GestureDetector(
        onTap: () => widget.onOpenTransition(left.clip.id),
        child: Container(
          decoration: BoxDecoration(
            color: active ? AppTheme.accent : AppTheme.background,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: AppTheme.accent,
              width: active ? 1.5 : 1.0,
            ),
          ),
          child: Icon(
            active ? Icons.compare_arrows : Icons.add,
            size: 13,
            color: active ? AppTheme.onAccent : AppTheme.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildAddAudioStrip(double innerWidth) {
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: widget.onAddAudio,
      child: Container(
        height: 30,
        width: math.max(150, math.min(innerWidth, _lastViewportWidth * 0.56)),
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: AppTheme.border),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.add, size: 14, color: AppTheme.textSecondary),
            SizedBox(width: 6),
            Text(
              'Add audio',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioLane(CutkelProject project, double innerWidth) {
    return SizedBox(
      height: _secondaryLaneHeight + 8,
      width: innerWidth,
      child: Stack(
        children: project.audioClips.map((clip) {
          final asset = project.assetById(clip.assetId);
          final left = _msToPx(clip.timelineStartMs);
          final width = math.max(28.0, _msToPx(clip.timelineDurationMs));
          final selected = widget.editorState.selection ==
              SelectedClipRef(track: TrackKind.audio, clipId: clip.id);
          final peaks = widget.editorState.waveformsByAssetId[clip.assetId] ??
              const <double>[];
          final assetDur = math.max(1, asset?.durationMs ?? clip.sourceOutMs);
          final tlDur = math.max(1, clip.timelineDurationMs);

          return Positioned(
            left: left,
            top: 0,
            width: width,
            height: _secondaryLaneHeight + 8,
            child: GestureDetector(
              onTap: () => widget.controller.selectClip(
                selected
                    ? null
                    : SelectedClipRef(track: TrackKind.audio, clipId: clip.id),
              ),
              child: _MobileClipFrame(
                selected: selected,
                backgroundColor: AppTheme.clipAudioBg,
                borderColor: AppTheme.clipAudioBorder,
                onTrimStart: widget.controller.beginGesture,
                onTrimEnd: widget.controller.endGesture,
                onTrimLeft: (dx) {
                  widget.controller.trimAudioClip(
                    clip.id,
                    deltaStartTimelineMs: _pxToMs(dx),
                  );
                },
                onTrimRight: (dx) {
                  widget.controller.trimAudioClip(
                    clip.id,
                    deltaEndTimelineMs: _pxToMs(dx),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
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
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildTextLane(CutkelProject project, double innerWidth) {
    return SizedBox(
      height: _secondaryLaneHeight,
      width: innerWidth,
      child: Stack(
        children: project.textClips.map((clip) {
          final left = _msToPx(clip.timelineStartMs);
          final width = math.max(28.0, _msToPx(clip.durationMs));
          final selected = widget.editorState.selection ==
              SelectedClipRef(track: TrackKind.text, clipId: clip.id);

          return Positioned(
            left: left,
            top: 0,
            width: width,
            height: _secondaryLaneHeight,
            child: GestureDetector(
              onTap: () => widget.controller.selectClip(
                selected
                    ? null
                    : SelectedClipRef(track: TrackKind.text, clipId: clip.id),
              ),
              child: _MobileClipFrame(
                selected: selected,
                backgroundColor: AppTheme.clipTextBg,
                borderColor: AppTheme.clipTextBorder,
                onTrimStart: widget.controller.beginGesture,
                onTrimEnd: widget.controller.endGesture,
                onTrimLeft: (dx) {
                  final cur = widget.editorState.project.textClipById(clip.id);
                  if (cur == null) return;
                  widget.controller.trimTextClip(
                    clip.id,
                    newStartMs: cur.timelineStartMs + _pxToMs(dx),
                  );
                },
                onTrimRight: (dx) {
                  final cur = widget.editorState.project.textClipById(clip.id);
                  if (cur == null) return;
                  widget.controller.trimTextClip(
                    clip.id,
                    newEndMs: cur.timelineEndMs + _pxToMs(dx),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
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
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildSubtitleLane(CutkelProject project, double innerWidth) {
    return SizedBox(
      height: _secondaryLaneHeight - 4,
      width: innerWidth,
      child: Stack(
        children: project.subtitles.map((sub) {
          final left = _msToPx(sub.startMs);
          final width = math.max(26.0, _msToPx(sub.durationMs));
          final selected = widget.editorState.selection ==
              SelectedClipRef(track: TrackKind.subtitle, clipId: sub.id);

          return Positioned(
            left: left,
            top: 0,
            width: width,
            height: _secondaryLaneHeight - 4,
            child: GestureDetector(
              onTap: () => widget.controller.selectClip(
                selected
                    ? null
                    : SelectedClipRef(
                        track: TrackKind.subtitle,
                        clipId: sub.id,
                      ),
              ),
              child: _MobileClipFrame(
                selected: selected,
                backgroundColor: AppTheme.clipTextBg,
                borderColor: AppTheme.clipTextBorder,
                onTrimStart: widget.controller.beginGesture,
                onTrimEnd: widget.controller.endGesture,
                onTrimLeft: (dx) {
                  final cur = widget.editorState.project.subtitleById(sub.id);
                  if (cur == null) return;
                  widget.controller.trimSubtitleEntry(
                    sub.id,
                    newStartMs: cur.startMs + _pxToMs(dx),
                  );
                },
                onTrimRight: (dx) {
                  final cur = widget.editorState.project.subtitleById(sub.id);
                  if (cur == null) return;
                  widget.controller.trimSubtitleEntry(
                    sub.id,
                    newEndMs: cur.endMs + _pxToMs(dx),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      sub.text.replaceAll('\n', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: containsRtlCharacters(sub.text)
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildOverlayLane(CutkelProject project, double innerWidth) {
    return SizedBox(
      height: _secondaryLaneHeight,
      width: innerWidth,
      child: Stack(
        children: project.overlayClips.map((clip) {
          final left = _msToPx(clip.timelineStartMs);
          final width = math.max(28.0, _msToPx(clip.timelineDurationMs));
          final selected = widget.editorState.selection ==
              SelectedClipRef(track: TrackKind.overlay, clipId: clip.id);
          final thumbs = widget.editorState.thumbnailsByAssetId[clip.assetId] ??
              const <String>[];

          return Positioned(
            left: left,
            top: 0,
            width: width,
            height: _secondaryLaneHeight,
            child: GestureDetector(
              onTap: () => widget.controller.selectClip(
                selected
                    ? null
                    : SelectedClipRef(
                        track: TrackKind.overlay,
                        clipId: clip.id,
                      ),
              ),
              child: _MobileClipFrame(
                selected: selected,
                backgroundColor: AppTheme.clipOverlayBg,
                borderColor: AppTheme.clipOverlayBorder,
                onTrimStart: widget.controller.beginGesture,
                onTrimEnd: widget.controller.endGesture,
                onTrimLeft: (dx) {
                  widget.controller.trimOverlayClip(
                    clip.id,
                    deltaStartTimelineMs: _pxToMs(dx),
                  );
                },
                onTrimRight: (dx) {
                  widget.controller.trimOverlayClip(
                    clip.id,
                    deltaEndTimelineMs: _pxToMs(dx),
                  );
                },
                child: thumbs.isNotEmpty
                    ? Image.file(
                        File(thumbs.first),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )
                    : const Center(
                        child: Icon(
                          Icons.layers_outlined,
                          size: 13,
                          color: AppTheme.textSecondary,
                        ),
                      ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  List<Widget> _buildKeyframeDiamonds({
    required List<TransformKeyframe> keyframes,
    required double clipWidth,
  }) {
    if (keyframes.isEmpty) return const <Widget>[];
    return keyframes.map((kf) {
      final localX = _msToPx(kf.timeOffsetMs).clamp(8.0, clipWidth - 8.0);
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
}

class _MobileClipFrame extends StatelessWidget {
  const _MobileClipFrame({
    required this.selected,
    required this.backgroundColor,
    required this.borderColor,
    required this.child,
    required this.onTrimStart,
    required this.onTrimEnd,
    required this.onTrimLeft,
    required this.onTrimRight,
  });

  final bool selected;
  final Color backgroundColor;
  final Color borderColor;
  final Widget child;
  final VoidCallback onTrimStart;
  final VoidCallback onTrimEnd;
  final void Function(double dx) onTrimLeft;
  final void Function(double dx) onTrimRight;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: selected ? AppTheme.accent : borderColor,
          width: selected ? 2.0 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          child,
          if (selected) ...<Widget>[
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: _MobileTimelineState._trimHandleWidth,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => onTrimStart(),
                onHorizontalDragUpdate: (d) => onTrimLeft(d.delta.dx),
                onHorizontalDragEnd: (_) => onTrimEnd(),
                child: Container(
                  color: AppTheme.accent,
                  alignment: Alignment.center,
                  child: Container(
                    width: 2,
                    height: 18,
                    decoration: BoxDecoration(
                      color: AppTheme.onAccent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: _MobileTimelineState._trimHandleWidth,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => onTrimStart(),
                onHorizontalDragUpdate: (d) => onTrimRight(d.delta.dx),
                onHorizontalDragEnd: (_) => onTrimEnd(),
                child: Container(
                  color: AppTheme.accent,
                  alignment: Alignment.center,
                  child: Container(
                    width: 2,
                    height: 18,
                    decoration: BoxDecoration(
                      color: AppTheme.onAccent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MobileRulerPainter extends CustomPainter {
  const _MobileRulerPainter({
    required this.pixelsPerSecond,
    required this.totalWidthPx,
  });

  final double pixelsPerSecond;
  final double totalWidthPx;

  @override
  void paint(Canvas canvas, Size size) {
    final majorSec = pixelsPerSecond >= 90
        ? 1.0
        : (pixelsPerSecond >= 40 ? 2.0 : (pixelsPerSecond >= 16 ? 5.0 : 10.0));
    final tickPaint = Paint()
      ..color = AppTheme.borderStrong
      ..strokeWidth = 1;

    final maxSec = (totalWidthPx / pixelsPerSecond) + majorSec;
    for (var s = 0.0; s <= maxSec; s += majorSec) {
      final x = s * pixelsPerSecond;
      if (x > size.width + 2) break;
      final label = TimecodeFormatter.formatCompact((s * 1000).round());
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: AppTheme.monoStyle.copyWith(
            fontSize: 9.5,
            color: AppTheme.textMuted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x, 2));
      canvas.drawLine(
        Offset(x, size.height - 4),
        Offset(x, size.height),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MobileRulerPainter old) =>
      old.pixelsPerSecond != pixelsPerSecond ||
      old.totalWidthPx != totalWidthPx;
}
