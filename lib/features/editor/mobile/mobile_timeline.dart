import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/editor_constants.dart';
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

/// Modern mobile timeline with:
/// - Fixed pure-white center playhead + 50% leading/trailing scroll padding
/// - Pinch-to-zoom and dynamic tracks only
/// - Instant ScrollView locking on trim/drag/reorder (`NeverScrollableScrollPhysics`)
/// - 36px invisible touch targets over sleek 14px white trim handles
/// - Dynamic runway expansion + edge auto-scroll while trimming or moving clips
/// - Live monospace duration pill (`3.0s`), magnetic snap guide line, and haptics
/// - Free drag-to-move on Text, Subtitle, PiP Overlay, and Audio clips
/// - Long-press drag-to-reorder on Main Video clips with insertion seam indicator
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
  static const double _secondaryLaneHeight = 32;
  static const double _rulerHeight = 22;
  static const double _trimHandleWidth = 14;
  static const double _trimHitWidth = 36;
  static const double _trimOutward = _trimHitWidth - _trimHandleWidth; // 22px
  static const double _muteBoxWidth = 34;
  static const double _autoScrollEdgePx = 52;
  static const double _maxAutoScrollPxPerTick = 12;

  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();

  bool _isUserScrolling = false;
  bool _syncingFromPlayhead = false;
  double _lastViewportWidth = 390;

  // Scroll-lock & active interaction flags.
  bool _isTrimming = false;
  bool _isDraggingClip = false;
  bool _isReorderingVideo = false;
  bool _bodyPointerLock = false;

  // Active trim baseline state (eliminates sub-pixel drift & enables clean snap).
  SelectedClipRef? _activeTrimRef;
  bool _trimIsLeft = false;
  double _trimAccumulatedPx = 0;
  int _trimBaseA = 0; // sourceInMs or timelineStartMs
  int _trimBaseB = 0; // sourceOutMs or timelineEndMs
  double _trimBaseSpeed = 1.0;
  bool _trimHitBound = false;

  // Active secondary clip drag-to-move state.
  SelectedClipRef? _draggingClipRef;
  int _dragOriginStartMs = 0;
  int _dragClipDurationMs = 0;
  double _dragAccumulatedPx = 0;
  double _dragLastLongPressOffsetX = 0;

  // Active main video track drag-to-reorder state.
  String? _reorderingClipId;
  int? _reorderSourceIndex;
  int? _reorderTargetIndex;
  double _reorderDragOffsetPx = 0;
  double _reorderLastLongPressOffsetX = 0;
  double? _reorderSeamX;

  // Active magnetic snap indicator line (timeline ms).
  int? _activeSnapMs;

  // Edge auto-scroll tracking.
  Timer? _autoScrollTimer;
  double? _activeGlobalX;
  void Function(double scrollDeltaPx)? _onAutoScrollDelta;

  // Multi-touch pinch-to-zoom state.
  final Map<int, Offset> _pointers = <int, Offset>{};
  double? _pinchStartDist;
  double? _pinchStartPps;

  bool get _scrollLocked =>
      _isTrimming ||
      _isDraggingClip ||
      _isReorderingVideo ||
      _bodyPointerLock ||
      _pointers.length >= 2;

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
    _stopAutoScroll();
    widget.playheadMs.removeListener(_onPlayheadChanged);
    _scrollCtrl.removeListener(_onScrollChanged);
    _scrollCtrl.dispose();
    super.dispose();
  }

  double _msToPx(int ms) =>
      (ms / 1000.0) * widget.editorState.pixelsPerSecond;

  int _pxToMs(double px) =>
      ((px / widget.editorState.pixelsPerSecond) * 1000.0).round();

  String _formatDurationPill(int ms) =>
      '${(ms / 1000.0).toStringAsFixed(1)}s';

  void _onPlayheadChanged() {
    if (_isUserScrolling || _scrollLocked || !_scrollCtrl.hasClients) return;
    final targetOffset = _msToPx(widget.playheadMs.value)
        .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
    if ((targetOffset - _scrollCtrl.offset).abs() < 1.0) return;
    _syncingFromPlayhead = true;
    _scrollCtrl.jumpTo(targetOffset);
    _syncingFromPlayhead = false;
  }

  void _onScrollChanged() {
    if (_syncingFromPlayhead || _scrollLocked || !_scrollCtrl.hasClients) return;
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
      setState(() {});
    }
  }

  void _handlePointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2 &&
        !_isTrimming &&
        !_isDraggingClip &&
        !_isReorderingVideo &&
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
    final wasPinching = _pointers.length >= 2;
    _pointers.remove(e.pointer);
    if (_pointers.length < 2) {
      _pinchStartDist = null;
      _pinchStartPps = null;
      if (wasPinching && mounted) setState(() {});
    }
  }

  // ---------------------------------------------------------------------------
  // Edge Auto-Scroll Engine (60 Hz)
  // ---------------------------------------------------------------------------

  void _startAutoScroll(void Function(double scrollDeltaPx) onDelta) {
    _onAutoScrollDelta = onDelta;
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _tickAutoScroll(),
    );
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _activeGlobalX = null;
    _onAutoScrollDelta = null;
  }

  void _tickAutoScroll() {
    if (!mounted || !_scrollCtrl.hasClients || _activeGlobalX == null) return;
    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final localX = box.globalToLocal(Offset(_activeGlobalX!, 0)).dx;
    final w = box.size.width;

    double step = 0;
    if (localX > w - _autoScrollEdgePx) {
      final ratio = ((localX - (w - _autoScrollEdgePx)) / _autoScrollEdgePx)
          .clamp(0.0, 1.5);
      step = _maxAutoScrollPxPerTick * ratio;
    } else if (localX < _autoScrollEdgePx) {
      final ratio =
          ((_autoScrollEdgePx - localX) / _autoScrollEdgePx).clamp(0.0, 1.5);
      step = -_maxAutoScrollPxPerTick * ratio;
    }
    if (step.abs() < 0.25) return;

    final cur = _scrollCtrl.offset;
    final maxExt = _scrollCtrl.position.maxScrollExtent;
    final next = (cur + step).clamp(0.0, maxExt);
    final actualDelta = next - cur;
    if (actualDelta.abs() < 0.1) return;

    _syncingFromPlayhead = true;
    _scrollCtrl.jumpTo(next);
    _syncingFromPlayhead = false;
    _onAutoScrollDelta?.call(actualDelta);
  }

  // ---------------------------------------------------------------------------
  // Magnetic Snapping Helpers
  // ---------------------------------------------------------------------------

  List<int> _snapAnchors({String? excludeClipId}) {
    final anchors = TimelineOps.snapPoints(
      widget.editorState.project,
      excludeClipId: excludeClipId,
    );
    anchors.add(widget.playheadMs.value);
    return anchors;
  }

  int _applySnapEdge(int candidateMs, {String? excludeClipId}) {
    if (!widget.editorState.snapEnabled) {
      _setSnapLine(null);
      return candidateMs < 0 ? 0 : candidateMs;
    }
    final thresholdMs = _pxToMs(EditorConstants.snapThresholdPx).clamp(25, 500);
    final anchors = _snapAnchors(excludeClipId: excludeClipId);
    final snapped = TimelineOps.snapTime(candidateMs, anchors, thresholdMs);
    if (snapped != candidateMs) {
      _setSnapLine(snapped);
      return snapped;
    }
    _setSnapLine(null);
    return candidateMs < 0 ? 0 : candidateMs;
  }

  int _applySnapMoveRange(
    int candidateStartMs,
    int durationMs, {
    String? excludeClipId,
  }) {
    final clampedStart = candidateStartMs < 0 ? 0 : candidateStartMs;
    if (!widget.editorState.snapEnabled) {
      _setSnapLine(null);
      return clampedStart;
    }
    final thresholdMs = _pxToMs(EditorConstants.snapThresholdPx).clamp(25, 500);
    final anchors = _snapAnchors(excludeClipId: excludeClipId);

    final snappedStart =
        TimelineOps.snapTime(clampedStart, anchors, thresholdMs);
    final startDist = (snappedStart - clampedStart).abs();

    final candidateEnd = clampedStart + durationMs;
    final snappedEnd = TimelineOps.snapTime(candidateEnd, anchors, thresholdMs);
    final endDist = (snappedEnd - candidateEnd).abs();

    if (snappedStart != clampedStart &&
        (snappedEnd == candidateEnd || startDist <= endDist)) {
      _setSnapLine(snappedStart);
      return snappedStart;
    }
    if (snappedEnd != candidateEnd) {
      final adjustedStart = snappedEnd - durationMs;
      if (adjustedStart >= 0) {
        _setSnapLine(snappedEnd);
        return adjustedStart;
      }
    }
    _setSnapLine(null);
    return clampedStart;
  }

  void _setSnapLine(int? ms) {
    if (_activeSnapMs == ms) return;
    if (ms != null) {
      HapticFeedback.selectionClick();
    }
    setState(() => _activeSnapMs = ms);
  }

  void _triggerBoundHaptic(bool atBound) {
    if (atBound && !_trimHitBound) {
      HapticFeedback.selectionClick();
    }
    _trimHitBound = atBound;
  }

  // ---------------------------------------------------------------------------
  // Trim Session Lifecycle (Pointer-Lock + Baseline Accumulation + Auto-Scroll)
  // ---------------------------------------------------------------------------

  void _setTrimPointerLock(bool locked) {
    if (_isTrimming == locked) return;
    setState(() => _isTrimming = locked);
  }

  void _beginTrim(SelectedClipRef ref, {required bool isLeft}) {
    final project = widget.editorState.project;
    widget.controller.beginGesture();
    HapticFeedback.selectionClick();

    _activeTrimRef = ref;
    _trimIsLeft = isLeft;
    _trimAccumulatedPx = 0;
    _trimHitBound = false;

    switch (ref.track) {
      case TrackKind.video:
        final c = project.videoClipById(ref.clipId);
        if (c != null) {
          _trimBaseA = c.sourceInMs;
          _trimBaseB = c.sourceOutMs;
          _trimBaseSpeed = c.clampedSpeed;
        }
      case TrackKind.audio:
        final c = project.audioClipById(ref.clipId);
        if (c != null) {
          _trimBaseA = c.timelineStartMs;
          _trimBaseB = c.timelineEndMs;
          _trimBaseSpeed = c.clampedSpeed;
        }
      case TrackKind.overlay:
        final c = project.overlayClipById(ref.clipId);
        if (c != null) {
          _trimBaseA = c.timelineStartMs;
          _trimBaseB = c.timelineEndMs;
          _trimBaseSpeed = c.clampedSpeed;
        }
      case TrackKind.text:
        final c = project.textClipById(ref.clipId);
        if (c != null) {
          _trimBaseA = c.timelineStartMs;
          _trimBaseB = c.timelineEndMs;
          _trimBaseSpeed = 1.0;
        }
      case TrackKind.subtitle:
        final s = project.subtitleById(ref.clipId);
        if (s != null) {
          _trimBaseA = s.startMs;
          _trimBaseB = s.endMs;
          _trimBaseSpeed = 1.0;
        }
    }

    setState(() => _isTrimming = true);
    _startAutoScroll((scrollDeltaPx) => _applyTrimDeltaPx(scrollDeltaPx));
  }

  void _updateTrim(DragUpdateDetails details) {
    _activeGlobalX = details.globalPosition.dx;
    _applyTrimDeltaPx(details.delta.dx);
  }

  void _applyTrimDeltaPx(double dx) {
    final ref = _activeTrimRef;
    if (ref == null) return;
    _trimAccumulatedPx += dx;
    final totalTimelineDeltaMs = _pxToMs(_trimAccumulatedPx);
    final project = widget.editorState.project;

    switch (ref.track) {
      case TrackKind.video:
        final cur = project.videoClipById(ref.clipId);
        if (cur == null) return;
        final asset = project.assetById(cur.assetId);
        final maxSourceMs = asset?.type == MediaAssetType.image
            ? EditorConstants.maxImageDurationMs
            : (asset?.durationMs ?? cur.sourceOutMs);
        final minSourceSpan =
            (EditorConstants.minClipDurationMs * _trimBaseSpeed).ceil();
        final sourceDelta = (totalTimelineDeltaMs * _trimBaseSpeed).round();
        if (_trimIsLeft) {
          final desired = _trimBaseA + sourceDelta;
          final clamped =
              desired.clamp(0, (_trimBaseB - minSourceSpan).clamp(0, maxSourceMs));
          _triggerBoundHaptic(desired <= 0 || desired >= _trimBaseB - minSourceSpan);
          widget.controller.trimVideoClip(ref.clipId, newSourceInMs: clamped);
        } else {
          final slots = TimelineOps.computeVideoSlots(project.videoClips);
          final slotIdx = slots.indexWhere((sl) => sl.clip.id == ref.clipId);
          var desiredSourceOut = _trimBaseB + sourceDelta;
          if (slotIdx >= 0 && widget.editorState.snapEnabled) {
            final baseTimelineDur =
                ((_trimBaseB - _trimBaseA) / _trimBaseSpeed).round();
            final candidateEndMs =
                slots[slotIdx].timelineStartMs + baseTimelineDur + totalTimelineDeltaMs;
            final snappedEnd =
                _applySnapEdge(candidateEndMs, excludeClipId: ref.clipId);
            if (snappedEnd != candidateEndMs) {
              final snappedDur =
                  snappedEnd - slots[slotIdx].timelineStartMs;
              desiredSourceOut =
                  _trimBaseA + (snappedDur * _trimBaseSpeed).round();
            }
          } else {
            _setSnapLine(null);
          }
          final minOut = (_trimBaseA + minSourceSpan).clamp(0, maxSourceMs);
          final clamped = desiredSourceOut.clamp(minOut, maxSourceMs);
          _triggerBoundHaptic(
            desiredSourceOut <= minOut || desiredSourceOut >= maxSourceMs,
          );
          widget.controller.trimVideoClip(ref.clipId, newSourceOutMs: clamped);
        }

      case TrackKind.text:
        final cur = project.textClipById(ref.clipId);
        if (cur == null) return;
        if (_trimIsLeft) {
          final rawStart = _trimBaseA + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawStart, excludeClipId: ref.clipId);
          final maxStart = _trimBaseB - EditorConstants.minClipDurationMs;
          final clamped = snapped.clamp(0, maxStart < 0 ? 0 : maxStart);
          _triggerBoundHaptic(rawStart <= 0 || rawStart >= maxStart);
          widget.controller.trimTextClip(ref.clipId, newStartMs: clamped);
        } else {
          final rawEnd = _trimBaseB + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawEnd, excludeClipId: ref.clipId);
          final minEnd = _trimBaseA + EditorConstants.minClipDurationMs;
          final clamped = snapped < minEnd ? minEnd : snapped;
          _triggerBoundHaptic(rawEnd <= minEnd);
          widget.controller.trimTextClip(ref.clipId, newEndMs: clamped);
        }

      case TrackKind.subtitle:
        final cur = project.subtitleById(ref.clipId);
        if (cur == null) return;
        if (_trimIsLeft) {
          final rawStart = _trimBaseA + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawStart, excludeClipId: ref.clipId);
          final maxStart = _trimBaseB - EditorConstants.minClipDurationMs;
          final clamped = snapped.clamp(0, maxStart < 0 ? 0 : maxStart);
          _triggerBoundHaptic(rawStart <= 0 || rawStart >= maxStart);
          widget.controller.trimSubtitleEntry(ref.clipId, newStartMs: clamped);
        } else {
          final rawEnd = _trimBaseB + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawEnd, excludeClipId: ref.clipId);
          final minEnd = _trimBaseA + EditorConstants.minClipDurationMs;
          final clamped = snapped < minEnd ? minEnd : snapped;
          _triggerBoundHaptic(rawEnd <= minEnd);
          widget.controller.trimSubtitleEntry(ref.clipId, newEndMs: clamped);
        }

      case TrackKind.audio:
        final cur = project.audioClipById(ref.clipId);
        if (cur == null) return;
        if (_trimIsLeft) {
          final rawStart = _trimBaseA + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawStart, excludeClipId: ref.clipId);
          final deltaFromCur = snapped - cur.timelineStartMs;
          if (deltaFromCur != 0) {
            final prevStart = cur.timelineStartMs;
            widget.controller.trimAudioClip(
              ref.clipId,
              deltaStartTimelineMs: deltaFromCur,
            );
            final after =
                widget.editorState.project.audioClipById(ref.clipId);
            _triggerBoundHaptic(
              after != null && after.timelineStartMs == prevStart,
            );
          }
        } else {
          final rawEnd = _trimBaseB + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawEnd, excludeClipId: ref.clipId);
          final deltaFromCur = snapped - cur.timelineEndMs;
          if (deltaFromCur != 0) {
            final prevEnd = cur.timelineEndMs;
            widget.controller.trimAudioClip(
              ref.clipId,
              deltaEndTimelineMs: deltaFromCur,
            );
            final after =
                widget.editorState.project.audioClipById(ref.clipId);
            _triggerBoundHaptic(
              after != null && after.timelineEndMs == prevEnd,
            );
          }
        }

      case TrackKind.overlay:
        final cur = project.overlayClipById(ref.clipId);
        if (cur == null) return;
        if (_trimIsLeft) {
          final rawStart = _trimBaseA + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawStart, excludeClipId: ref.clipId);
          final deltaFromCur = snapped - cur.timelineStartMs;
          if (deltaFromCur != 0) {
            final prevStart = cur.timelineStartMs;
            widget.controller.trimOverlayClip(
              ref.clipId,
              deltaStartTimelineMs: deltaFromCur,
            );
            final after =
                widget.editorState.project.overlayClipById(ref.clipId);
            _triggerBoundHaptic(
              after != null && after.timelineStartMs == prevStart,
            );
          }
        } else {
          final rawEnd = _trimBaseB + totalTimelineDeltaMs;
          final snapped = _applySnapEdge(rawEnd, excludeClipId: ref.clipId);
          final deltaFromCur = snapped - cur.timelineEndMs;
          if (deltaFromCur != 0) {
            final prevEnd = cur.timelineEndMs;
            widget.controller.trimOverlayClip(
              ref.clipId,
              deltaEndTimelineMs: deltaFromCur,
            );
            final after =
                widget.editorState.project.overlayClipById(ref.clipId);
            _triggerBoundHaptic(
              after != null && after.timelineEndMs == prevEnd,
            );
          }
        }
    }
  }

  void _endTrim() {
    if (_activeTrimRef != null) {
      widget.controller.endGesture();
    }
    _stopAutoScroll();
    _activeTrimRef = null;
    _trimHitBound = false;
    if (mounted) {
      setState(() {
        _isTrimming = false;
        _activeSnapMs = null;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Secondary Clip Free Drag-to-Move (Text, Subtitle, Overlay, Audio)
  // ---------------------------------------------------------------------------

  void _beginMoveSecondary(
    SelectedClipRef ref, {
    required int originStartMs,
    required int durationMs,
    required double globalX,
  }) {
    widget.controller.selectClip(ref);
    widget.controller.beginGesture();
    HapticFeedback.mediumImpact();

    _draggingClipRef = ref;
    _dragOriginStartMs = originStartMs;
    _dragClipDurationMs = durationMs;
    _dragAccumulatedPx = 0;
    _dragLastLongPressOffsetX = 0;
    _activeGlobalX = globalX;

    setState(() => _isDraggingClip = true);
    _startAutoScroll((scrollDeltaPx) => _applyMoveSecondaryDelta(scrollDeltaPx));
  }

  void _updateMoveSecondary(double dx, double globalX) {
    _activeGlobalX = globalX;
    _applyMoveSecondaryDelta(dx);
  }

  void _applyMoveSecondaryDelta(double dx) {
    final ref = _draggingClipRef;
    if (ref == null) return;
    _dragAccumulatedPx += dx;
    final rawStartMs = _dragOriginStartMs + _pxToMs(_dragAccumulatedPx);
    final nextStartMs = _applySnapMoveRange(
      rawStartMs,
      _dragClipDurationMs,
      excludeClipId: ref.clipId,
    );

    switch (ref.track) {
      case TrackKind.text:
        widget.controller.updateTextClip(
          ref.clipId,
          timelineStartMs: nextStartMs,
          recordUndo: false,
        );
      case TrackKind.subtitle:
        widget.controller.updateSubtitleEntry(
          ref.clipId,
          startMs: nextStartMs,
          endMs: nextStartMs + _dragClipDurationMs,
          recordUndo: false,
        );
      case TrackKind.overlay:
        widget.controller.updateOverlayClip(
          ref.clipId,
          timelineStartMs: nextStartMs,
          recordUndo: false,
        );
      case TrackKind.audio:
        widget.controller.updateAudioClip(
          ref.clipId,
          timelineStartMs: nextStartMs,
          recordUndo: false,
        );
      case TrackKind.video:
        break;
    }
  }

  void _endMoveSecondary() {
    if (_draggingClipRef != null) {
      widget.controller.endGesture();
    }
    _stopAutoScroll();
    _draggingClipRef = null;
    if (mounted) {
      setState(() {
        _isDraggingClip = false;
        _bodyPointerLock = false;
        _activeSnapMs = null;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Main Video Track Drag-to-Reorder
  // ---------------------------------------------------------------------------

  void _beginReorderVideo(String clipId, int index, double globalX) {
    final slots = TimelineOps.computeVideoSlots(
      widget.editorState.project.videoClips,
    );
    if (slots.length < 2 || index < 0 || index >= slots.length) return;

    widget.controller.selectClip(
      SelectedClipRef(track: TrackKind.video, clipId: clipId),
    );
    HapticFeedback.mediumImpact();

    _activeGlobalX = globalX;
    _reorderLastLongPressOffsetX = 0;
    setState(() {
      _isReorderingVideo = true;
      _reorderingClipId = clipId;
      _reorderSourceIndex = index;
      _reorderTargetIndex = index;
      _reorderDragOffsetPx = 0;
      _reorderSeamX = _msToPx(slots[index].timelineStartMs);
    });
    _startAutoScroll((scrollDeltaPx) => _applyReorderDelta(scrollDeltaPx));
  }

  void _updateReorderVideo(double dx, double globalX) {
    _activeGlobalX = globalX;
    _applyReorderDelta(dx);
  }

  void _applyReorderDelta(double dx) {
    final srcIdx = _reorderSourceIndex;
    if (!_isReorderingVideo || srcIdx == null) return;
    final slots = TimelineOps.computeVideoSlots(
      widget.editorState.project.videoClips,
    );
    if (srcIdx < 0 || srcIdx >= slots.length) return;

    final nextOffset = _reorderDragOffsetPx + dx;
    final srcSlot = slots[srcIdx];
    final draggedCenterX =
        _msToPx(srcSlot.timelineStartMs + srcSlot.timelineDurationMs ~/ 2) +
            nextOffset;

    var targetIdx = slots.length - 1;
    for (var i = 0; i < slots.length; i++) {
      final midX =
          _msToPx(slots[i].timelineStartMs + slots[i].timelineDurationMs ~/ 2);
      if (draggedCenterX < midX) {
        targetIdx = i;
        break;
      }
    }

    final seamX = targetIdx > srcIdx
        ? _msToPx(slots[targetIdx].timelineEndMs)
        : _msToPx(slots[targetIdx].timelineStartMs);

    if (targetIdx != _reorderTargetIndex) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _reorderDragOffsetPx = nextOffset;
      _reorderTargetIndex = targetIdx;
      _reorderSeamX = seamX;
    });
  }

  void _endReorderVideo({bool cancelled = false}) {
    final srcIdx = _reorderSourceIndex;
    final dstIdx = _reorderTargetIndex;
    _stopAutoScroll();
    if (!cancelled &&
        srcIdx != null &&
        dstIdx != null &&
        srcIdx != dstIdx) {
      widget.controller.reorderVideoClip(srcIdx, dstIdx);
      HapticFeedback.mediumImpact();
    }
    if (mounted) {
      setState(() {
        _isReorderingVideo = false;
        _reorderingClipId = null;
        _reorderSourceIndex = null;
        _reorderTargetIndex = null;
        _reorderDragOffsetPx = 0;
        _reorderSeamX = null;
      });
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
        key: _viewportKey,
        builder: (context, constraints) {
          final viewportW = constraints.maxWidth;
          _lastViewportWidth = viewportW;
          final halfPad = viewportW / 2;
          final baseExtentMs = math.max(project.timelineExtentMs, 4000);
          final extraRunwayMs =
              (_isTrimming || _isDraggingClip || _isReorderingVideo) ? 8000 : 0;
          final innerWidth =
              math.max(180.0, _msToPx(baseExtentMs + extraRunwayMs));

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
                    if (_scrollLocked) return false;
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
                    physics: _scrollLocked
                        ? const NeverScrollableScrollPhysics()
                        : const ClampingScrollPhysics(),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: halfPad),
                      child: SizedBox(
                        width: innerWidth + 72,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                _buildRuler(innerWidth, pps),
                                const SizedBox(height: 10),
                                if (hasText) ...<Widget>[
                                  _buildTextLane(project, innerWidth),
                                  const SizedBox(height: 8),
                                ],
                                if (hasSubs) ...<Widget>[
                                  _buildSubtitleLane(project, innerWidth),
                                  const SizedBox(height: 8),
                                ],
                                if (hasOverlays) ...<Widget>[
                                  _buildOverlayLane(project, innerWidth),
                                  const SizedBox(height: 8),
                                ],
                                _buildMainVideoLane(project, slots, innerWidth),
                                const SizedBox(height: 10),
                                if (hasAudio)
                                  _buildAudioLane(project, innerWidth)
                                else
                                  _buildAddAudioStrip(innerWidth),
                              ],
                            ),

                            // Crisp vertical white snap guide line across tracks
                            if (_activeSnapMs != null)
                              Positioned(
                                left: _msToPx(_activeSnapMs!) - 0.6,
                                top: _rulerHeight,
                                bottom: 6,
                                child: IgnorePointer(
                                  child: Container(
                                    width: 1.2,
                                    color: AppTheme.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Fixed center playhead line (pure white)
                Positioned(
                  left: halfPad - 4,
                  top: 4,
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
    final sel = widget.editorState.selection;
    final indexed = <({int index, VideoClipSlot slot})>[
      for (var i = 0; i < slots.length; i++) (index: i, slot: slots[i]),
    ];
    // Render selected / reordering clip LAST so outward 36px hit targets win.
    indexed.sort((a, b) {
      final aTop = a.slot.clip.id == _reorderingClipId ||
          (sel?.track == TrackKind.video && sel?.clipId == a.slot.clip.id);
      final bTop = b.slot.clip.id == _reorderingClipId ||
          (sel?.track == TrackKind.video && sel?.clipId == b.slot.clip.id);
      if (aTop == bTop) return a.index.compareTo(b.index);
      return aTop ? 1 : -1;
    });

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
            for (final entry in indexed)
              _buildVideoClip(
                project,
                entry.slot,
                entry.index,
                canReorder: slots.length > 1,
              ),
            if (!_isReorderingVideo)
              for (var i = 0; i < slots.length - 1; i++)
                _buildTransitionButton(slots[i], slots[i + 1]),
            if (_isReorderingVideo && _reorderSeamX != null)
              Positioned(
                left: _reorderSeamX! - 3,
                top: -5,
                bottom: -5,
                child: IgnorePointer(
                  child: Column(
                    children: <Widget>[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: AppTheme.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: Container(
                          width: 2.5,
                          color: AppTheme.accent,
                        ),
                      ),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: AppTheme.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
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

  Widget _buildVideoClip(
    CutkelProject project,
    VideoClipSlot slot,
    int slotIndex, {
    required bool canReorder,
  }) {
    final clip = slot.clip;
    final asset = project.assetById(clip.assetId);
    final ref = SelectedClipRef(track: TrackKind.video, clipId: clip.id);
    final selected = widget.editorState.selection == ref;
    final isReorderingThis =
        _isReorderingVideo && _reorderingClipId == clip.id;
    final outward = selected ? _trimOutward : 0.0;
    final left = _msToPx(slot.timelineStartMs) +
        (isReorderingThis ? _reorderDragOffsetPx : 0.0);
    final width = math.max(28.0, _msToPx(slot.timelineDurationMs));
    final thumbs = widget.editorState.thumbnailsByAssetId[clip.assetId] ??
        const <String>[];
    final isReversing =
        widget.editorState.reversingClipIds.contains(clip.id);

    return Positioned(
      left: left - outward,
      top: 0,
      width: width + outward * 2,
      height: _videoLaneHeight,
      child: _MobileClipFrame(
        selected: selected,
        elevated: isReorderingThis,
        outwardPad: outward,
        durationLabel: selected
            ? _formatDurationPill(slot.timelineDurationMs)
            : null,
        backgroundColor: AppTheme.clipVideoBg,
        borderColor: AppTheme.clipVideoBorder,
        onHandlePointerDown: () => _setTrimPointerLock(true),
        onHandlePointerUp: () {
          if (_activeTrimRef == null) _setTrimPointerLock(false);
        },
        onTrimLeftStart: () => _beginTrim(ref, isLeft: true),
        onTrimRightStart: () => _beginTrim(ref, isLeft: false),
        onTrimUpdate: _updateTrim,
        onTrimEnd: _endTrim,
        bodyWrapper: (body) => _ShortLongPressWrapper(
          enabled: canReorder,
          onTap: () => widget.controller.selectClip(selected ? null : ref),
          onLongPressStart: (d) =>
              _beginReorderVideo(clip.id, slotIndex, d.globalPosition.dx),
          onLongPressMoveUpdate: (d) {
            final dx = d.offsetFromOrigin.dx - _reorderLastLongPressOffsetX;
            _reorderLastLongPressOffsetX = d.offsetFromOrigin.dx;
            _updateReorderVideo(dx, d.globalPosition.dx);
          },
          onLongPressEnd: (_) => _endReorderVideo(),
          onLongPressCancel: () {
            if (_isReorderingVideo && _reorderingClipId == clip.id) {
              _endReorderVideo(cancelled: true);
            }
          },
          child: body,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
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

  Widget _buildSecondaryMovableClip({
    required SelectedClipRef ref,
    required int startMs,
    required int durationMs,
    required double height,
    required Color backgroundColor,
    required Color borderColor,
    required Widget child,
  }) {
    final selected = widget.editorState.selection == ref;
    final isDraggingThis = _isDraggingClip && _draggingClipRef == ref;
    final outward = selected ? _trimOutward : 0.0;
    final left = _msToPx(startMs);
    final width = math.max(28.0, _msToPx(durationMs));

    return Positioned(
      left: left - outward,
      top: 0,
      width: width + outward * 2,
      height: height,
      child: _MobileClipFrame(
        selected: selected,
        elevated: isDraggingThis,
        outwardPad: outward,
        durationLabel: selected ? _formatDurationPill(durationMs) : null,
        backgroundColor: backgroundColor,
        borderColor: borderColor,
        onHandlePointerDown: () => _setTrimPointerLock(true),
        onHandlePointerUp: () {
          if (_activeTrimRef == null) _setTrimPointerLock(false);
        },
        onTrimLeftStart: () => _beginTrim(ref, isLeft: true),
        onTrimRightStart: () => _beginTrim(ref, isLeft: false),
        onTrimUpdate: _updateTrim,
        onTrimEnd: _endTrim,
        // Center body supports:
        // 1) Short 160ms long-press drag (selected or unselected)
        // 2) Direct center-body horizontal drag when already selected
        bodyWrapper: (body) => Listener(
          onPointerDown: (_) {
            if (selected) {
              setState(() => _bodyPointerLock = true);
            }
          },
          onPointerUp: (_) {
            if (_bodyPointerLock && !_isDraggingClip) {
              setState(() => _bodyPointerLock = false);
            }
          },
          onPointerCancel: (_) {
            if (_bodyPointerLock && !_isDraggingClip) {
              setState(() => _bodyPointerLock = false);
            }
          },
          child: _ShortLongPressWrapper(
            enabled: true,
            enableDirectHorizontalDrag: selected,
            onTap: () => widget.controller.selectClip(selected ? null : ref),
            onHorizontalDragStart: (d) => _beginMoveSecondary(
              ref,
              originStartMs: startMs,
              durationMs: durationMs,
              globalX: d.globalPosition.dx,
            ),
            onHorizontalDragUpdate: (d) =>
                _updateMoveSecondary(d.delta.dx, d.globalPosition.dx),
            onHorizontalDragEnd: (_) => _endMoveSecondary(),
            onHorizontalDragCancel: _endMoveSecondary,
            onLongPressStart: (d) {
              _dragLastLongPressOffsetX = 0;
              _beginMoveSecondary(
                ref,
                originStartMs: startMs,
                durationMs: durationMs,
                globalX: d.globalPosition.dx,
              );
            },
            onLongPressMoveUpdate: (d) {
              final dx = d.offsetFromOrigin.dx - _dragLastLongPressOffsetX;
              _dragLastLongPressOffsetX = d.offsetFromOrigin.dx;
              _updateMoveSecondary(dx, d.globalPosition.dx);
            },
            onLongPressEnd: (_) => _endMoveSecondary(),
            onLongPressCancel: () {
              if (_isDraggingClip && _draggingClipRef == ref) {
                _endMoveSecondary();
              }
            },
            child: body,
          ),
        ),
        child: child,
      ),
    );
  }

  List<T> _sortSelectedLast<T>(
    List<T> items,
    TrackKind track,
    String Function(T) idOf,
  ) {
    final sel = widget.editorState.selection;
    final list = List<T>.from(items);
    list.sort((a, b) {
      final aTop = (sel?.track == track && sel?.clipId == idOf(a)) ||
          (_draggingClipRef?.track == track &&
              _draggingClipRef?.clipId == idOf(a));
      final bTop = (sel?.track == track && sel?.clipId == idOf(b)) ||
          (_draggingClipRef?.track == track &&
              _draggingClipRef?.clipId == idOf(b));
      if (aTop == bTop) return 0;
      return aTop ? 1 : -1;
    });
    return list;
  }

  Widget _buildAudioLane(CutkelProject project, double innerWidth) {
    final clips = _sortSelectedLast(
      project.audioClips,
      TrackKind.audio,
      (c) => c.id,
    );
    final laneH = _secondaryLaneHeight + 6;
    return SizedBox(
      height: laneH,
      width: innerWidth,
      child: Stack(
        clipBehavior: Clip.none,
        children: clips.map((clip) {
          final asset = project.assetById(clip.assetId);
          final peaks = widget.editorState.waveformsByAssetId[clip.assetId] ??
              const <double>[];
          final assetDur = math.max(1, asset?.durationMs ?? clip.sourceOutMs);
          final tlDur = math.max(1, clip.timelineDurationMs);
          final ref = SelectedClipRef(track: TrackKind.audio, clipId: clip.id);

          return _buildSecondaryMovableClip(
            ref: ref,
            startMs: clip.timelineStartMs,
            durationMs: clip.timelineDurationMs,
            height: laneH,
            backgroundColor: AppTheme.clipAudioBg,
            borderColor: AppTheme.clipAudioBorder,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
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
          );
        }).toList(),
      ),
    );
  }

  Widget _buildTextLane(CutkelProject project, double innerWidth) {
    final clips = _sortSelectedLast(
      project.textClips,
      TrackKind.text,
      (c) => c.id,
    );
    return SizedBox(
      height: _secondaryLaneHeight,
      width: innerWidth,
      child: Stack(
        clipBehavior: Clip.none,
        children: clips.map((clip) {
          final ref = SelectedClipRef(track: TrackKind.text, clipId: clip.id);
          final selected = widget.editorState.selection == ref;
          final isRtl = containsRtlCharacters(clip.text);

          return _buildSecondaryMovableClip(
            ref: ref,
            startMs: clip.timelineStartMs,
            durationMs: clip.durationMs,
            height: _secondaryLaneHeight,
            backgroundColor: AppTheme.clipTextBg,
            borderColor: AppTheme.clipTextBorder,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: selected ? 18 : 10),
              child: Align(
                alignment: isRtl ? Alignment.centerRight : Alignment.centerLeft,
                child: Text(
                  clip.text.isEmpty ? 'Text' : clip.text.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary,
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
    final subs = _sortSelectedLast(
      project.subtitles,
      TrackKind.subtitle,
      (s) => s.id,
    );
    final laneH = _secondaryLaneHeight - 4;
    return SizedBox(
      height: laneH,
      width: innerWidth,
      child: Stack(
        clipBehavior: Clip.none,
        children: subs.map((sub) {
          final ref =
              SelectedClipRef(track: TrackKind.subtitle, clipId: sub.id);
          final selected = widget.editorState.selection == ref;
          final isRtl = containsRtlCharacters(sub.text);

          return _buildSecondaryMovableClip(
            ref: ref,
            startMs: sub.startMs,
            durationMs: sub.durationMs,
            height: laneH,
            backgroundColor: AppTheme.clipTextBg,
            borderColor: AppTheme.clipTextBorder,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: selected ? 18 : 8),
              child: Align(
                alignment: isRtl ? Alignment.centerRight : Alignment.centerLeft,
                child: Text(
                  sub.text.replaceAll('\n', ' '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.textPrimary,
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
    final clips = _sortSelectedLast(
      project.overlayClips,
      TrackKind.overlay,
      (c) => c.id,
    );
    return SizedBox(
      height: _secondaryLaneHeight,
      width: innerWidth,
      child: Stack(
        clipBehavior: Clip.none,
        children: clips.map((clip) {
          final ref =
              SelectedClipRef(track: TrackKind.overlay, clipId: clip.id);
          final thumbs = widget.editorState.thumbnailsByAssetId[clip.assetId] ??
              const <String>[];

          return _buildSecondaryMovableClip(
            ref: ref,
            startMs: clip.timelineStartMs,
            durationMs: clip.timelineDurationMs,
            height: _secondaryLaneHeight,
            backgroundColor: AppTheme.clipOverlayBg,
            borderColor: AppTheme.clipOverlayBorder,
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

/// Gesture wrapper with a crisp ~160ms long-press threshold (much snappier than
/// Flutter's 500ms default) plus optional direct horizontal drag & tap.
class _ShortLongPressWrapper extends StatelessWidget {
  const _ShortLongPressWrapper({
    required this.enabled,
    this.enableDirectHorizontalDrag = false,
    required this.onTap,
    required this.onLongPressStart,
    required this.onLongPressMoveUpdate,
    required this.onLongPressEnd,
    required this.onLongPressCancel,
    this.onHorizontalDragStart,
    this.onHorizontalDragUpdate,
    this.onHorizontalDragEnd,
    this.onHorizontalDragCancel,
    required this.child,
  });

  final bool enabled;
  final bool enableDirectHorizontalDrag;
  final VoidCallback onTap;
  final GestureLongPressStartCallback onLongPressStart;
  final GestureLongPressMoveUpdateCallback onLongPressMoveUpdate;
  final GestureLongPressEndCallback onLongPressEnd;
  final VoidCallback onLongPressCancel;
  final GestureDragStartCallback? onHorizontalDragStart;
  final GestureDragUpdateCallback? onHorizontalDragUpdate;
  final GestureDragEndCallback? onHorizontalDragEnd;
  final VoidCallback? onHorizontalDragCancel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final gestures = <Type, GestureRecognizerFactory>{
      TapGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
        TapGestureRecognizer.new,
        (TapGestureRecognizer r) {
          r.onTap = onTap;
        },
      ),
    };

    if (enabled) {
      gestures[LongPressGestureRecognizer] =
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
        () => LongPressGestureRecognizer(
          duration: const Duration(milliseconds: 160),
        ),
        (LongPressGestureRecognizer r) {
          r.onLongPressStart = onLongPressStart;
          r.onLongPressMoveUpdate = onLongPressMoveUpdate;
          r.onLongPressEnd = onLongPressEnd;
          r.onLongPressCancel = onLongPressCancel;
        },
      );
    }

    if (enableDirectHorizontalDrag && onHorizontalDragStart != null) {
      gestures[HorizontalDragGestureRecognizer] =
          GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
        HorizontalDragGestureRecognizer.new,
        (HorizontalDragGestureRecognizer r) {
          r.onStart = onHorizontalDragStart;
          r.onUpdate = onHorizontalDragUpdate;
          r.onEnd = onHorizontalDragEnd;
          r.onCancel = onHorizontalDragCancel;
        },
      );
    }

    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: gestures,
      child: child,
    );
  }
}

class _MobileClipFrame extends StatelessWidget {
  const _MobileClipFrame({
    required this.selected,
    this.elevated = false,
    required this.outwardPad,
    this.durationLabel,
    required this.backgroundColor,
    required this.borderColor,
    required this.child,
    required this.onHandlePointerDown,
    required this.onHandlePointerUp,
    required this.onTrimLeftStart,
    required this.onTrimRightStart,
    required this.onTrimUpdate,
    required this.onTrimEnd,
    this.bodyWrapper,
  });

  final bool selected;
  final bool elevated;
  final double outwardPad;
  final String? durationLabel;
  final Color backgroundColor;
  final Color borderColor;
  final Widget child;
  final VoidCallback onHandlePointerDown;
  final VoidCallback onHandlePointerUp;
  final VoidCallback onTrimLeftStart;
  final VoidCallback onTrimRightStart;
  final ValueChanged<DragUpdateDetails> onTrimUpdate;
  final VoidCallback onTrimEnd;
  final Widget Function(Widget body)? bodyWrapper;

  @override
  Widget build(BuildContext context) {
    final clipBody = Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: (selected || elevated) ? AppTheme.accent : borderColor,
          width: (selected || elevated) ? 2.0 : 1.0,
        ),
        boxShadow: elevated
            ? const <BoxShadow>[
                BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          bodyWrapper != null ? bodyWrapper!(child) : child,
          if (selected) ...<Widget>[
            // Sleek visible 14px white left trim handle (non-interactive;
            // the 36px hit target sits cleanly on top in the outer Stack).
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: _MobileTimelineState._trimHandleWidth,
              child: IgnorePointer(
                child: _buildVisibleHandle(),
              ),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: _MobileTimelineState._trimHandleWidth,
              child: IgnorePointer(
                child: _buildVisibleHandle(),
              ),
            ),
          ],
        ],
      ),
    );

    final framed = Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.symmetric(horizontal: outwardPad),
          child: clipBody,
        ),

        // Compact floating duration pill at top-left when selected/trimming.
        if (durationLabel != null)
          Positioned(
            left: outwardPad + 2,
            top: -17,
            child: IgnorePointer(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: AppTheme.background.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: AppTheme.borderStrong, width: 0.8),
                ),
                child: Text(
                  durationLabel!,
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ),
          ),

        // 36px-wide invisible touch targets extending 22px outward past clip edges.
        if (selected) ...<Widget>[
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: _MobileTimelineState._trimHitWidth,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => onHandlePointerDown(),
              onPointerUp: (_) => onHandlePointerUp(),
              onPointerCancel: (_) => onHandlePointerUp(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => onTrimLeftStart(),
                onHorizontalDragUpdate: onTrimUpdate,
                onHorizontalDragEnd: (_) => onTrimEnd(),
                onHorizontalDragCancel: onTrimEnd,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: _MobileTimelineState._trimHitWidth,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => onHandlePointerDown(),
              onPointerUp: (_) => onHandlePointerUp(),
              onPointerCancel: (_) => onHandlePointerUp(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => onTrimRightStart(),
                onHorizontalDragUpdate: onTrimUpdate,
                onHorizontalDragEnd: (_) => onTrimEnd(),
                onHorizontalDragCancel: onTrimEnd,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
      ],
    );

    if (!elevated) return framed;
    return Transform.scale(scale: 1.03, child: framed);
  }

  Widget _buildVisibleHandle() {
    return Container(
      color: AppTheme.accent,
      alignment: Alignment.center,
      child: Container(
        width: 2,
        height: 16,
        decoration: BoxDecoration(
          color: AppTheme.onAccent,
          borderRadius: BorderRadius.circular(1),
        ),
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
