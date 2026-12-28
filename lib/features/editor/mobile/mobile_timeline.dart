import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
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
import '../../shared/glass_widgets.dart';
import '../../timeline/timeline_painters.dart';
import '../editor_controller.dart';

/// Modern mobile timeline with zero-fight raw pointer ergonomics:
/// - Fixed pure-white center playhead + 50% leading/trailing scroll padding
/// - Pinch-to-zoom and dynamic tracks only
/// - Never deselects when tapping an already-selected clip (tap empty area or `<` to deselect)
/// - Instant first-drag on selected Text/Subtitle/Overlay/Audio clips (frame-0 scroll lock)
/// - Fast 180ms hold-and-drag on unselected secondary clips in one continuous motion
/// - Outward-biased 36px trim hit zones (24px outside + up to 12px / 20% inside)
/// - Edge auto-scroll (48px edges), dynamic runway expansion, magnetic snap line, duration pill & haptics
/// - 220ms hold on Main Video clips enters Compact Square-Thumbnail Reorder Mode (56x56px tiles)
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
  static const double _trimMaxInward = 12;
  static const double _muteBoxWidth = 34;
  static const double _autoScrollEdgePx = 48;
  static const double _maxAutoScrollPxPerTick = 12;

  // Compact Reorder Mode tile geometry.
  static const double _compactTileSize = 56;
  static const double _compactTileGap = 6;
  static const double _compactStride = _compactTileSize + _compactTileGap;

  static const Duration _secondaryHoldDuration = Duration(milliseconds: 180);
  static const Duration _videoReorderHoldDuration = Duration(milliseconds: 220);
  static const double _holdSlopPx = 10.0;
  static const double _dragStartSlopPx = 3.0;

  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final GlobalKey _videoLaneKey = GlobalKey();

  bool _isUserScrolling = false;
  bool _syncingFromPlayhead = false;
  bool _autoScrollingNow = false;
  double _lastViewportWidth = 390;
  double _lockedScrollOffset = 0;

  // Raw pointer hit-routing guards.
  bool _pointerHitChild = false;
  int? _bgTapPointerId;
  Offset? _bgTapDownPos;

  // Active trim session (driven directly by pointer ID).
  bool _isTrimming = false;
  int? _trimPointerId;
  SelectedClipRef? _activeTrimRef;
  bool _trimIsLeft = false;
  double _trimAccumulatedPx = 0;
  int _trimBaseA = 0;
  int _trimBaseB = 0;
  double _trimBaseSpeed = 1.0;
  bool _trimHitBound = false;

  // Active secondary clip drag-to-move session (driven directly by pointer ID).
  bool _isDraggingClip = false;
  bool _moveHasMoved = false;
  int? _movePointerId;
  Offset? _moveDownGlobal;
  SelectedClipRef? _draggingClipRef;
  int _dragOriginStartMs = 0;
  int _dragClipDurationMs = 0;
  double _dragAccumulatedPx = 0;

  // Pending 180ms hold on unselected secondary clip.
  Timer? _secondaryHoldTimer;
  int? _pendingSecPointerId;
  Offset? _pendingSecDownGlobal;
  SelectedClipRef? _pendingSecRef;
  int _pendingSecStartMs = 0;
  int _pendingSecDurationMs = 0;

  // Pending 220ms hold on main-track video clip -> Compact Reorder Mode.
  Timer? _videoHoldTimer;
  int? _pendingVidPointerId;
  Offset? _pendingVidDownGlobal;
  String? _pendingVidClipId;
  int _pendingVidIndex = 0;

  // Active Compact Square-Thumbnail Reorder Mode state.
  bool _isReorderingVideo = false;
  int? _reorderPointerId;
  String? _reorderingClipId;
  int? _reorderSourceIndex;
  int? _reorderTargetIndex;
  double _reorderDraggedTileX = 0;
  double _compactStripScroll = 0;
  double _compactLaneTopInViewport = 60;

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
    _cancelPendingHolds();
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

  /// Computes outward-biased 36px trim hit zone: 24px outside + 12px inside,
  /// dynamically capped at 20% inward on short clips so the center move zone
  /// stays wide and unobstructed.
  ({double outward, double inward}) _trimHitSplit(double clipWidth) {
    final inward = math.min(_trimMaxInward, clipWidth * 0.20);
    final outward = _trimHitWidth - inward;
    return (outward: outward, inward: inward);
  }

  void _captureScrollLock() {
    _lockedScrollOffset = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
  }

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
    if (_syncingFromPlayhead || _autoScrollingNow || !_scrollCtrl.hasClients) {
      return;
    }
    // Frame-0 defense: if SingleChildScrollView nudges offset on the same frame
    // a trim/drag pointer touched down before physics rebuilt, pin it back.
    if (_isTrimming || _isDraggingClip || _isReorderingVideo) {
      final clamped = _lockedScrollOffset.clamp(
        0.0,
        _scrollCtrl.position.maxScrollExtent,
      );
      if ((_scrollCtrl.offset - clamped).abs() > 0.2) {
        _syncingFromPlayhead = true;
        _scrollCtrl.jumpTo(clamped);
        _syncingFromPlayhead = false;
      }
      return;
    }
    if (!_isUserScrolling) return;
    final project = widget.editorState.project;
    final maxMs = math.max(project.timelineExtentMs, 0);
    final rawMs = _pxToMs(_scrollCtrl.offset).clamp(0, maxMs);
    widget.onSeek(rawMs, exact: false);
  }

  void _cancelPendingHolds() {
    _secondaryHoldTimer?.cancel();
    _secondaryHoldTimer = null;
    _pendingSecPointerId = null;
    _pendingSecDownGlobal = null;
    _pendingSecRef = null;

    _videoHoldTimer?.cancel();
    _videoHoldTimer = null;
    _pendingVidPointerId = null;
    _pendingVidDownGlobal = null;
    _pendingVidClipId = null;
  }

  // ---------------------------------------------------------------------------
  // Top-Level Unified Raw Pointer Router (Zero Gesture-Arena Fighting!)
  // ---------------------------------------------------------------------------

  void _handleRootPointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    final hitChild = _pointerHitChild;
    _pointerHitChild = false;

    if (!hitChild && !_isTrimming && !_isDraggingClip && !_isReorderingVideo) {
      _bgTapPointerId = e.pointer;
      _bgTapDownPos = e.position;
    } else {
      _bgTapPointerId = null;
      _bgTapDownPos = null;
    }

    if (_pointers.length == 2) {
      _cancelPendingHolds();
      _bgTapPointerId = null;
      if (!_isTrimming && !_isDraggingClip && !_isReorderingVideo) {
        final pts = _pointers.values.toList();
        _pinchStartDist = (pts[0] - pts[1]).distance;
        _pinchStartPps = widget.editorState.pixelsPerSecond;
        setState(() {});
      }
    }
  }

  void _handleRootPointerMove(PointerMoveEvent e) {
    if (_pointers.containsKey(e.pointer)) {
      _pointers[e.pointer] = e.position;
    }

    // 1) Active Trim Handle Pointer
    if (e.pointer == _trimPointerId && _isTrimming) {
      _activeGlobalX = e.position.dx;
      _applyTrimDeltaPx(e.delta.dx);
      return;
    }

    // 2) Active Secondary Clip Drag-to-Move Pointer
    if (e.pointer == _movePointerId && _isDraggingClip) {
      _activeGlobalX = e.position.dx;
      if (!_moveHasMoved) {
        final down = _moveDownGlobal ?? e.position;
        if ((e.position.dx - down.dx).abs() >= _dragStartSlopPx) {
          _moveHasMoved = true;
          widget.controller.beginGesture();
          HapticFeedback.selectionClick();
          _startAutoScroll(
            (scrollDeltaPx) => _applyMoveSecondaryDelta(scrollDeltaPx),
          );
          _applyMoveSecondaryDelta(e.position.dx - down.dx);
          setState(() {});
        }
      } else {
        _applyMoveSecondaryDelta(e.delta.dx);
      }
      return;
    }

    // 3) Active Compact Video Reorder Pointer
    if (e.pointer == _reorderPointerId && _isReorderingVideo) {
      _activeGlobalX = e.position.dx;
      _updateCompactReorderFromGlobalX(e.position.dx);
      return;
    }

    // 4) Pending 180ms Hold on Unselected Secondary Clip (cancel if user scrolls)
    if (e.pointer == _pendingSecPointerId && _pendingSecDownGlobal != null) {
      if ((e.position - _pendingSecDownGlobal!).distance > _holdSlopPx) {
        _secondaryHoldTimer?.cancel();
        _secondaryHoldTimer = null;
        _pendingSecPointerId = null;
        _pendingSecDownGlobal = null;
        _pendingSecRef = null;
      }
    }

    // 5) Pending 220ms Hold on Main Video Clip (cancel if user scrolls)
    if (e.pointer == _pendingVidPointerId && _pendingVidDownGlobal != null) {
      if ((e.position - _pendingVidDownGlobal!).distance > _holdSlopPx) {
        _videoHoldTimer?.cancel();
        _videoHoldTimer = null;
        _pendingVidPointerId = null;
        _pendingVidDownGlobal = null;
        _pendingVidClipId = null;
      }
    }

    // 6) Cancel background tap if user scrolled
    if (e.pointer == _bgTapPointerId && _bgTapDownPos != null) {
      if ((e.position - _bgTapDownPos!).distance > _holdSlopPx) {
        _bgTapPointerId = null;
        _bgTapDownPos = null;
      }
    }

    // 7) Two-finger Pinch-to-Zoom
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

  void _handleRootPointerUpOrCancel(PointerEvent e, {required bool cancelled}) {
    final wasPinching = _pointers.length >= 2;
    _pointers.remove(e.pointer);
    if (_pointers.length < 2) {
      _pinchStartDist = null;
      _pinchStartPps = null;
      if (wasPinching && mounted) setState(() {});
    }

    // 1) Finish Trim
    if (e.pointer == _trimPointerId) {
      _endTrim();
      return;
    }

    // 2) Finish Selected/Held Secondary Clip Drag (or keep selected on clean tap)
    if (e.pointer == _movePointerId) {
      _endMoveSecondary();
      return;
    }

    // 3) Finish Compact Video Reorder
    if (e.pointer == _reorderPointerId) {
      _endCompactReorder(cancelled: cancelled);
      return;
    }

    // 4) Released Unselected Secondary Clip before 180ms -> Select it!
    if (e.pointer == _pendingSecPointerId) {
      final ref = _pendingSecRef;
      final down = _pendingSecDownGlobal;
      _secondaryHoldTimer?.cancel();
      _secondaryHoldTimer = null;
      _pendingSecPointerId = null;
      _pendingSecDownGlobal = null;
      _pendingSecRef = null;
      if (!cancelled &&
          ref != null &&
          down != null &&
          (e.position - down).distance <= _holdSlopPx) {
        widget.controller.selectClip(ref);
      }
      return;
    }

    // 5) Released Main Video Clip before 220ms -> Select (NEVER deselect!)
    if (e.pointer == _pendingVidPointerId) {
      final clipId = _pendingVidClipId;
      final down = _pendingVidDownGlobal;
      _videoHoldTimer?.cancel();
      _videoHoldTimer = null;
      _pendingVidPointerId = null;
      _pendingVidDownGlobal = null;
      _pendingVidClipId = null;
      if (!cancelled &&
          clipId != null &&
          down != null &&
          (e.position - down).distance <= _holdSlopPx) {
        widget.controller.selectClip(
          SelectedClipRef(track: TrackKind.video, clipId: clipId),
        );
      }
      return;
    }

    // 6) Clean Tap on Empty Timeline Background -> Deselect!
    if (e.pointer == _bgTapPointerId) {
      final down = _bgTapDownPos;
      _bgTapPointerId = null;
      _bgTapDownPos = null;
      if (!cancelled &&
          down != null &&
          (e.position - down).distance <= _holdSlopPx &&
          widget.editorState.selection != null) {
        widget.controller.selectClip(null);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Edge Auto-Scroll Engine (60 Hz, 48px Viewport Edges)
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
    if (!mounted || _activeGlobalX == null) return;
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

    if (_isReorderingVideo) {
      final count = widget.editorState.project.videoClips.length;
      final stripW = _compactStripWidth(count);
      final maxCompactScroll = math.max(0.0, stripW - (w - 32));
      if (maxCompactScroll <= 0) return;
      final next = (_compactStripScroll + step).clamp(0.0, maxCompactScroll);
      if ((next - _compactStripScroll).abs() < 0.1) return;
      setState(() => _compactStripScroll = next);
      _updateCompactReorderFromGlobalX(_activeGlobalX!);
      return;
    }

    if (!_scrollCtrl.hasClients) return;
    final cur = _scrollCtrl.offset;
    final maxExt = _scrollCtrl.position.maxScrollExtent;
    final next = (cur + step).clamp(0.0, maxExt);
    final actualDelta = next - cur;
    if (actualDelta.abs() < 0.1) return;

    _autoScrollingNow = true;
    _lockedScrollOffset = next;
    _scrollCtrl.jumpTo(next);
    _autoScrollingNow = false;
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
  // Raw-Pointer Trim Session (Instant Scroll Lock, Zero Arena Delay)
  // ---------------------------------------------------------------------------

  void _onTrimHandlePointerDown(
    PointerDownEvent e,
    SelectedClipRef ref, {
    required bool isLeft,
  }) {
    _pointerHitChild = true;
    _cancelPendingHolds();
    _captureScrollLock();

    final project = widget.editorState.project;
    widget.controller.beginGesture();
    HapticFeedback.selectionClick();

    _trimPointerId = e.pointer;
    _activeTrimRef = ref;
    _trimIsLeft = isLeft;
    _trimAccumulatedPx = 0;
    _trimHitBound = false;
    _activeGlobalX = e.position.dx;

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
      case TrackKind.adjustment:
        final c = project.adjustmentClipById(ref.clipId);
        if (c != null) {
          _trimBaseA = c.timelineStartMs;
          _trimBaseB = c.timelineEndMs;
          _trimBaseSpeed = 1.0;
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
          final clamped = desired.clamp(
            0,
            (_trimBaseB - minSourceSpan).clamp(0, maxSourceMs),
          );
          _triggerBoundHaptic(
            desired <= 0 || desired >= _trimBaseB - minSourceSpan,
          );
          widget.controller.trimVideoClip(ref.clipId, newSourceInMs: clamped);
        } else {
          final slots = TimelineOps.computeVideoSlots(project.videoClips);
          final slotIdx = slots.indexWhere((sl) => sl.clip.id == ref.clipId);
          var desiredSourceOut = _trimBaseB + sourceDelta;
          if (slotIdx >= 0 && widget.editorState.snapEnabled) {
            final baseTimelineDur =
                ((_trimBaseB - _trimBaseA) / _trimBaseSpeed).round();
            final candidateEndMs = slots[slotIdx].timelineStartMs +
                baseTimelineDur +
                totalTimelineDeltaMs;
            final snappedEnd =
                _applySnapEdge(candidateEndMs, excludeClipId: ref.clipId);
            if (snappedEnd != candidateEndMs) {
              final snappedDur = snappedEnd - slots[slotIdx].timelineStartMs;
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
            final after = widget.editorState.project.audioClipById(ref.clipId);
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
            final after = widget.editorState.project.audioClipById(ref.clipId);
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

      case TrackKind.adjustment:
        final cur = project.adjustmentClipById(ref.clipId);
        if (cur == null) return;
        if (_trimIsLeft) {
          final desired = _trimBaseA + totalTimelineDeltaMs;
          final clamped = desired.clamp(
            0,
            _trimBaseB - EditorConstants.minClipDurationMs,
          );
          final snapped = _applySnapEdge(clamped, excludeClipId: ref.clipId);
          widget.controller.trimAdjustmentClip(
            ref.clipId,
            newStartMs: snapped.clamp(
              0,
              _trimBaseB - EditorConstants.minClipDurationMs,
            ),
          );
        } else {
          final desired = _trimBaseB + totalTimelineDeltaMs;
          final minEnd = _trimBaseA + EditorConstants.minClipDurationMs;
          final snapped = _applySnapEdge(
            desired < minEnd ? minEnd : desired,
            excludeClipId: ref.clipId,
          );
          widget.controller.trimAdjustmentClip(
            ref.clipId,
            newEndMs: snapped < minEnd ? minEnd : snapped,
          );
        }
    }
  }

  void _endTrim() {
    if (_activeTrimRef != null) {
      widget.controller.endGesture();
    }
    _stopAutoScroll();
    _trimPointerId = null;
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
  // Secondary Clip Instant First-Drag (Selected) & 180ms Hold-Drag (Unselected)
  // ---------------------------------------------------------------------------

  void _onSecondaryBodyPointerDown(
    PointerDownEvent e, {
    required SelectedClipRef ref,
    required bool selected,
    required int startMs,
    required int durationMs,
  }) {
    _pointerHitChild = true;
    _cancelPendingHolds();

    if (selected) {
      // Selected clip: lock ScrollView IMMEDIATELY on pointer down so first
      // horizontal drag moves the clip instantaneously with zero delay!
      _captureScrollLock();
      _movePointerId = e.pointer;
      _moveDownGlobal = e.position;
      _moveHasMoved = false;
      _draggingClipRef = ref;
      _dragOriginStartMs = startMs;
      _dragClipDurationMs = durationMs;
      _dragAccumulatedPx = 0;
      _activeGlobalX = e.position.dx;
      setState(() => _isDraggingClip = true);
      return;
    }

    // Unselected clip: start fast 180ms hold timer; if held, auto-select,
    // lock ScrollView, elevate clip, and continue dragging in one gesture!
    _pendingSecPointerId = e.pointer;
    _pendingSecDownGlobal = e.position;
    _pendingSecRef = ref;
    _pendingSecStartMs = startMs;
    _pendingSecDurationMs = durationMs;
    _secondaryHoldTimer = Timer(_secondaryHoldDuration, () {
      if (!mounted || _pendingSecPointerId != e.pointer) return;
      final holdRef = _pendingSecRef;
      final holdPos = _pointers[e.pointer] ?? _pendingSecDownGlobal;
      if (holdRef == null || holdPos == null) return;

      _secondaryHoldTimer = null;
      _pendingSecPointerId = null;
      _pendingSecDownGlobal = null;
      _pendingSecRef = null;

      _captureScrollLock();
      widget.controller.selectClip(holdRef);
      widget.controller.beginGesture();
      HapticFeedback.mediumImpact();

      _movePointerId = e.pointer;
      _moveDownGlobal = holdPos;
      _moveHasMoved = true;
      _draggingClipRef = holdRef;
      _dragOriginStartMs = _pendingSecStartMs;
      _dragClipDurationMs = _pendingSecDurationMs;
      _dragAccumulatedPx = 0;
      _activeGlobalX = holdPos.dx;

      setState(() => _isDraggingClip = true);
      _startAutoScroll(
        (scrollDeltaPx) => _applyMoveSecondaryDelta(scrollDeltaPx),
      );
    });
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
      case TrackKind.adjustment:
        widget.controller.updateAdjustmentClip(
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
    if (_moveHasMoved) {
      widget.controller.endGesture();
    }
    _stopAutoScroll();
    _movePointerId = null;
    _moveDownGlobal = null;
    _moveHasMoved = false;
    _draggingClipRef = null;
    if (mounted) {
      setState(() {
        _isDraggingClip = false;
        _activeSnapMs = null;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Compact Square-Thumbnail Reorder Mode (Main Video Track, 220ms Hold)
  // ---------------------------------------------------------------------------

  double _compactStripWidth(int count) {
    if (count <= 0) return 0;
    return (count * _compactTileSize) + ((count - 1) * _compactTileGap);
  }

  double _compactStripOriginX(double viewportW, int count) {
    final stripW = _compactStripWidth(count);
    if (stripW <= viewportW - 32) {
      return (viewportW - stripW) / 2;
    }
    return 16.0 - _compactStripScroll;
  }

  void _onVideoBodyPointerDown(
    PointerDownEvent e, {
    required String clipId,
    required int slotIndex,
    required bool canReorder,
  }) {
    _pointerHitChild = true;
    _cancelPendingHolds();

    _pendingVidPointerId = e.pointer;
    _pendingVidDownGlobal = e.position;
    _pendingVidClipId = clipId;
    _pendingVidIndex = slotIndex;

    if (!canReorder) return;

    _videoHoldTimer = Timer(_videoReorderHoldDuration, () {
      if (!mounted || _pendingVidPointerId != e.pointer) return;
      final holdClipId = _pendingVidClipId;
      final holdPos = _pointers[e.pointer] ?? _pendingVidDownGlobal;
      if (holdClipId == null || holdPos == null) return;

      _videoHoldTimer = null;
      _pendingVidPointerId = null;
      _pendingVidDownGlobal = null;
      _pendingVidClipId = null;

      _enterCompactReorderMode(
        pointerId: e.pointer,
        clipId: holdClipId,
        slotIndex: _pendingVidIndex,
        globalPos: holdPos,
      );
    });
  }

  void _enterCompactReorderMode({
    required int pointerId,
    required String clipId,
    required int slotIndex,
    required Offset globalPos,
  }) {
    final clips = widget.editorState.project.videoClips;
    if (clips.length < 2 || slotIndex < 0 || slotIndex >= clips.length) return;

    _captureScrollLock();
    widget.controller.selectClip(
      SelectedClipRef(track: TrackKind.video, clipId: clipId),
    );
    HapticFeedback.mediumImpact();

    final vpBox = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    final laneBox =
        _videoLaneKey.currentContext?.findRenderObject() as RenderBox?;
    final vpW = vpBox?.size.width ?? _lastViewportWidth;
    final localX =
        vpBox != null ? vpBox.globalToLocal(globalPos).dx : (vpW / 2);

    double laneTop = (_lastViewportWidth > 0 ? 60.0 : 60.0);
    if (vpBox != null && laneBox != null && laneBox.hasSize) {
      laneTop = vpBox.globalToLocal(laneBox.localToGlobal(Offset.zero)).dy;
    }

    // Initialize compact strip scroll so the dragged tile starts near the finger
    // when there are too many tiles to fit in a single centered screen width.
    final stripW = _compactStripWidth(clips.length);
    final maxCompactScroll = math.max(0.0, stripW - (vpW - 32));
    double initialScroll = 0;
    if (maxCompactScroll > 0) {
      final tileCenterInStrip =
          (slotIndex * _compactStride) + (_compactTileSize / 2);
      initialScroll =
          (tileCenterInStrip + 16.0 - localX).clamp(0.0, maxCompactScroll);
    }

    _reorderPointerId = pointerId;
    _activeGlobalX = globalPos.dx;

    setState(() {
      _isReorderingVideo = true;
      _reorderingClipId = clipId;
      _reorderSourceIndex = slotIndex;
      _reorderTargetIndex = slotIndex;
      _compactStripScroll = initialScroll;
      _compactLaneTopInViewport = laneTop;
      _reorderDraggedTileX = (localX - (_compactTileSize / 2))
          .clamp(4.0, math.max(4.0, vpW - _compactTileSize - 4.0))
          .toDouble();
    });

    _startAutoScroll((_) {});
  }

  void _updateCompactReorderFromGlobalX(double globalX) {
    final srcIdx = _reorderSourceIndex;
    final clips = widget.editorState.project.videoClips;
    if (!_isReorderingVideo || srcIdx == null || clips.length < 2) return;

    final vpBox = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    final vpW = vpBox?.size.width ?? _lastViewportWidth;
    final localX = vpBox != null
        ? vpBox.globalToLocal(Offset(globalX, 0)).dx
        : (vpW / 2);

    final tileX = (localX - (_compactTileSize / 2))
        .clamp(4.0, math.max(4.0, vpW - _compactTileSize - 4.0))
        .toDouble();
    final originX = _compactStripOriginX(vpW, clips.length);
    final draggedCenterX = tileX + (_compactTileSize / 2);

    final relCenter = draggedCenterX - originX;
    final targetIdx = ((relCenter - (_compactTileSize / 2)) / _compactStride)
        .round()
        .clamp(0, clips.length - 1);

    if (targetIdx != _reorderTargetIndex) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _reorderDraggedTileX = tileX;
      _reorderTargetIndex = targetIdx;
    });
  }

  void _endCompactReorder({required bool cancelled}) {
    final srcIdx = _reorderSourceIndex;
    final dstIdx = _reorderTargetIndex;
    final movedClipId = _reorderingClipId;
    _stopAutoScroll();
    _reorderPointerId = null;

    final didMove =
        !cancelled && srcIdx != null && dstIdx != null && srcIdx != dstIdx;
    if (didMove) {
      widget.controller.reorderVideoClip(srcIdx, dstIdx);
      HapticFeedback.mediumImpact();
    }

    if (mounted) {
      setState(() {
        _isReorderingVideo = false;
        _reorderingClipId = null;
        _reorderSourceIndex = null;
        _reorderTargetIndex = null;
        _compactStripScroll = 0;
      });
    }

    if (didMove && movedClipId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final curProject =
            widget.controller.state?.project ?? widget.editorState.project;
        final updatedSlots = TimelineOps.computeVideoSlots(
          curProject.videoClips,
        );
        final slotIdx =
            updatedSlots.indexWhere((sl) => sl.clip.id == movedClipId);
        if (slotIdx >= 0) {
          final newStartMs = updatedSlots[slotIdx].timelineStartMs;
          if (_scrollCtrl.hasClients) {
            final targetPx = _msToPx(newStartMs)
                .clamp(0.0, _scrollCtrl.position.maxScrollExtent);
            _syncingFromPlayhead = true;
            _scrollCtrl.jumpTo(targetPx);
            _syncingFromPlayhead = false;
          }
          widget.onSeek(newStartMs, exact: true);
        }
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

    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: AppTheme.background,
      child: LayoutBuilder(
        key: _viewportKey,
        builder: (context, constraints) {
          final viewportW = constraints.maxWidth;
          _lastViewportWidth = viewportW;
          final halfPad = viewportW / 2;
          final baseExtentMs = math.max(project.timelineExtentMs, 4000);
          final extraRunwayMs =
              (_isTrimming || _isDraggingClip) ? 8000 : 0;
          final innerWidth =
              math.max(180.0, _msToPx(baseExtentMs + extraRunwayMs));

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handleRootPointerDown,
            onPointerMove: _handleRootPointerMove,
            onPointerUp: (e) =>
                _handleRootPointerUpOrCancel(e, cancelled: false),
            onPointerCancel: (e) =>
                _handleRootPointerUpOrCancel(e, cancelled: true),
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
                                AnimatedOpacity(
                                  duration: const Duration(milliseconds: 160),
                                  opacity: _isReorderingVideo ? 0.22 : 1.0,
                                  child: _buildRuler(innerWidth, pps),
                                ),
                                const SizedBox(height: 10),
                                if (hasText) ...<Widget>[
                                  AnimatedOpacity(
                                    duration: const Duration(milliseconds: 160),
                                    opacity: _isReorderingVideo ? 0.22 : 1.0,
                                    child: IgnorePointer(
                                      ignoring: _isReorderingVideo,
                                      child: _buildTextLane(project, innerWidth),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                if (hasSubs) ...<Widget>[
                                  AnimatedOpacity(
                                    duration: const Duration(milliseconds: 160),
                                    opacity: _isReorderingVideo ? 0.22 : 1.0,
                                    child: IgnorePointer(
                                      ignoring: _isReorderingVideo,
                                      child: _buildSubtitleLane(
                                        project,
                                        innerWidth,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                if (hasOverlays) ...<Widget>[
                                  AnimatedOpacity(
                                    duration: const Duration(milliseconds: 160),
                                    opacity: _isReorderingVideo ? 0.22 : 1.0,
                                    child: IgnorePointer(
                                      ignoring: _isReorderingVideo,
                                      child: _buildOverlayLane(
                                        project,
                                        innerWidth,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                SizedBox(
                                  key: _videoLaneKey,
                                  height: _videoLaneHeight,
                                  width: innerWidth + 72,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 140),
                                    opacity: _isReorderingVideo ? 0.0 : 1.0,
                                    child: IgnorePointer(
                                      ignoring: _isReorderingVideo,
                                      child: _buildMainVideoLane(
                                        project,
                                        slots,
                                        innerWidth,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                AnimatedOpacity(
                                  duration: const Duration(milliseconds: 160),
                                  opacity: _isReorderingVideo ? 0.22 : 1.0,
                                  child: IgnorePointer(
                                    ignoring: _isReorderingVideo,
                                    child: hasAudio
                                        ? _buildAudioLane(project, innerWidth)
                                        : _buildAddAudioStrip(innerWidth),
                                  ),
                                ),
                              ],
                            ),

                            // Crisp vertical white snap guide line across tracks
                            if (_activeSnapMs != null && !_isReorderingVideo)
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

                // Fixed center playhead line (hidden cleanly during compact reorder)
                if (!_isReorderingVideo)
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

                // Compact Square-Thumbnail Reorder Strip (56x56px tiles)
                if (_isReorderingVideo)
                  _buildCompactReorderOverlay(
                    project,
                    slots,
                    viewportW: viewportW,
                  ),
              ],
            ),
          );
        },
      ),
      ),
    );
  }

  Widget _buildCompactReorderOverlay(
    CutkelProject project,
    List<VideoClipSlot> slots, {
    required double viewportW,
  }) {
    final srcIdx = _reorderSourceIndex ?? 0;
    final dstIdx = _reorderTargetIndex ?? srcIdx;
    final originX = _compactStripOriginX(viewportW, slots.length);
    final insertionX = originX + (dstIdx * _compactStride) - (_compactTileGap / 2);

    return Positioned(
      left: 0,
      right: 0,
      top: math.max(24.0, _compactLaneTopInViewport),
      height: _compactTileSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          // Subtle smoked-glass mode badge above the compact strip
          Positioned(
            left: 0,
            right: 0,
            top: -25,
            child: IgnorePointer(
              child: Center(
                child: KosmoricGlass(
                  borderRadius: BorderRadius.circular(11),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 3.5,
                  ),
                  sigma: 12,
                  tint: AppTheme.glassSurface,
                  child: Text(
                    'Drag to reorder · ${dstIdx + 1} / ${slots.length}',
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Subtle landing pocket showing exact target slot
          Positioned(
            left: originX + (dstIdx * _compactStride),
            top: 0,
            width: _compactTileSize,
            height: _compactTileSize,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  color: AppTheme.surface.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.borderStrong, width: 1),
                ),
              ),
            ),
          ),

          // Non-dragged compact square tiles that glide smoothly apart
          for (var i = 0; i < slots.length; i++)
            if (i != srcIdx)
              AnimatedPositioned(
                key: ValueKey<String>('compact_${slots[i].clip.id}'),
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                left: originX +
                    (_shiftedCompactIndex(i, srcIdx, dstIdx) * _compactStride),
                top: 0,
                width: _compactTileSize,
                height: _compactTileSize,
                child: _buildCompactTile(
                  project,
                  slots[i],
                  isDragged: false,
                ),
              ),

          // Crisp 2.5px vertical white insertion seam indicator
          Positioned(
            left: insertionX - 3,
            top: -6,
            bottom: -6,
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

          // Lifted dragged square tile following the user's finger
          if (srcIdx >= 0 && srcIdx < slots.length)
            Positioned(
              left: _reorderDraggedTileX,
              top: 0,
              width: _compactTileSize,
              height: _compactTileSize,
              child: Transform.scale(
                scale: 1.08,
                child: _buildCompactTile(
                  project,
                  slots[srcIdx],
                  isDragged: true,
                ),
              ),
            ),
        ],
      ),
    );
  }

  int _shiftedCompactIndex(int originalIdx, int srcIdx, int dstIdx) {
    if (srcIdx < dstIdx && originalIdx > srcIdx && originalIdx <= dstIdx) {
      return originalIdx - 1;
    }
    if (srcIdx > dstIdx && originalIdx >= dstIdx && originalIdx < srcIdx) {
      return originalIdx + 1;
    }
    return originalIdx;
  }

  Widget _buildCompactTile(
    CutkelProject project,
    VideoClipSlot slot, {
    required bool isDragged,
  }) {
    final clip = slot.clip;
    final asset = project.assetById(clip.assetId);
    final thumbs = widget.editorState.thumbnailsByAssetId[clip.assetId] ??
        const <String>[];
    final coverPath = thumbs.isNotEmpty
        ? thumbs.first
        : (asset?.type == MediaAssetType.image ? asset?.path : null);
    final hasCover = coverPath != null && File(coverPath).existsSync();

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.clipVideoBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDragged ? AppTheme.accent : AppTheme.borderStrong,
          width: isDragged ? 2.0 : 1.0,
        ),
        boxShadow: isDragged
            ? const <BoxShadow>[
                BoxShadow(
                  color: Color(0xBB000000),
                  blurRadius: 14,
                  offset: Offset(0, 6),
                ),
              ]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (hasCover)
            Image.file(
              File(coverPath),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => _compactFallbackIcon(asset),
            )
          else
            _compactFallbackIcon(asset),
          Positioned(
            left: 3,
            bottom: 3,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: AppTheme.background.withValues(alpha: 0.86),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                _formatDurationPill(slot.timelineDurationMs),
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compactFallbackIcon(MediaAsset? asset) => Center(
        child: Icon(
          asset?.type == MediaAssetType.image
              ? Icons.image_outlined
              : Icons.videocam_outlined,
          size: 18,
          color: AppTheme.textMuted,
        ),
      );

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
    // Render selected clip LAST so outward 36px trim hit targets win.
    indexed.sort((a, b) {
      final aTop =
          sel?.track == TrackKind.video && sel?.clipId == a.slot.clip.id;
      final bTop =
          sel?.track == TrackKind.video && sel?.clipId == b.slot.clip.id;
      if (aTop == bTop) return a.index.compareTo(b.index);
      return aTop ? 1 : -1;
    });

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        // Tiny unobtrusive Mute button scrolling just left of clip 0.
        Positioned(
          left: -_muteBoxWidth - 8,
          top: (_videoLaneHeight - 30) / 2,
          child: Listener(
            onPointerDown: (_) => _pointerHitChild = true,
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
        ),

        if (slots.isEmpty)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Listener(
              onPointerDown: (_) => _pointerHitChild = true,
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
          for (var i = 0; i < slots.length - 1; i++)
            _buildTransitionButton(slots[i], slots[i + 1]),
          // Trailing crisp [+] add-media button at the end of the main track.
          Positioned(
            left: _msToPx(slots.last.timelineEndMs) + 10,
            top: (_videoLaneHeight - 36) / 2,
            child: Listener(
              onPointerDown: (_) => _pointerHitChild = true,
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
          ),
        ],
      ],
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
    final left = _msToPx(slot.timelineStartMs);
    final width = math.max(28.0, _msToPx(slot.timelineDurationMs));
    final split = _trimHitSplit(width);
    final outward = selected ? split.outward : 0.0;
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
        selected: selected && !_isReorderingVideo,
        elevated: false,
        outwardPad: outward,
        inwardHit: split.inward,
        clipWidth: width,
        durationLabel: (selected && !_isReorderingVideo)
            ? _formatDurationPill(slot.timelineDurationMs)
            : null,
        backgroundColor: AppTheme.clipVideoBg,
        borderColor: AppTheme.clipVideoBorder,
        onLeftHandleDown: (e) => _onTrimHandlePointerDown(e, ref, isLeft: true),
        onRightHandleDown: (e) =>
            _onTrimHandlePointerDown(e, ref, isLeft: false),
        onBodyPointerDown: (e) => _onVideoBodyPointerDown(
          e,
          clipId: clip.id,
          slotIndex: slotIndex,
          canReorder: canReorder,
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
      child: Listener(
        onPointerDown: (_) => _pointerHitChild = true,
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
      ),
    );
  }

  Widget _buildAddAudioStrip(double innerWidth) {
    return Listener(
      onPointerDown: (_) => _pointerHitChild = true,
      child: InkWell(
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
    final isDraggingThis =
        _isDraggingClip && _moveHasMoved && _draggingClipRef == ref;
    final left = _msToPx(startMs);
    final width = math.max(28.0, _msToPx(durationMs));
    final split = _trimHitSplit(width);
    final outward = selected ? split.outward : 0.0;

    return Positioned(
      left: left - outward,
      top: 0,
      width: width + outward * 2,
      height: height,
      child: _MobileClipFrame(
        selected: selected,
        elevated: isDraggingThis,
        outwardPad: outward,
        inwardHit: split.inward,
        clipWidth: width,
        durationLabel: selected ? _formatDurationPill(durationMs) : null,
        backgroundColor: backgroundColor,
        borderColor: borderColor,
        onLeftHandleDown: (e) => _onTrimHandlePointerDown(e, ref, isLeft: true),
        onRightHandleDown: (e) =>
            _onTrimHandlePointerDown(e, ref, isLeft: false),
        onBodyPointerDown: (e) => _onSecondaryBodyPointerDown(
          e,
          ref: ref,
          selected: selected,
          startMs: startMs,
          durationMs: durationMs,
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

class _MobileClipFrame extends StatelessWidget {
  const _MobileClipFrame({
    required this.selected,
    this.elevated = false,
    required this.outwardPad,
    required this.inwardHit,
    required this.clipWidth,
    this.durationLabel,
    required this.backgroundColor,
    required this.borderColor,
    required this.child,
    required this.onLeftHandleDown,
    required this.onRightHandleDown,
    required this.onBodyPointerDown,
  });

  final bool selected;
  final bool elevated;
  final double outwardPad;
  final double inwardHit;
  final double clipWidth;
  final String? durationLabel;
  final Color backgroundColor;
  final Color borderColor;
  final Widget child;
  final PointerDownEventListener onLeftHandleDown;
  final PointerDownEventListener onRightHandleDown;
  final PointerDownEventListener onBodyPointerDown;

  @override
  Widget build(BuildContext context) {
    final visibleHandleW = math.min(
      _MobileTimelineState._trimHandleWidth,
      math.max(6.0, clipWidth * 0.25),
    );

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
          child,
          if (selected) ...<Widget>[
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: visibleHandleW,
              child: IgnorePointer(child: _buildVisibleHandle()),
            ),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: visibleHandleW,
              child: IgnorePointer(child: _buildVisibleHandle()),
            ),
          ],
        ],
      ),
    );

    final centerInset = selected ? (outwardPad + inwardHit) : 0.0;

    final framed = Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.symmetric(horizontal: outwardPad),
          child: clipBody,
        ),

        // Unobstructed center-body touch zone (strictly outside trim handles).
        Positioned(
          left: centerInset,
          right: centerInset,
          top: 0,
          bottom: 0,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: onBodyPointerDown,
            child: const SizedBox.expand(),
          ),
        ),

        // Compact smoked-glass floating duration pill at top-left when selected/trimming.
        if (durationLabel != null)
          Positioned(
            left: outwardPad + 2,
            top: -18,
            child: IgnorePointer(
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                builder: (context, t, child) => Opacity(opacity: t, child: child),
                child: KosmoricGlass(
                  borderRadius: BorderRadius.circular(5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5.5,
                    vertical: 1.5,
                  ),
                  sigma: 10,
                  tint: AppTheme.glassSurface,
                  showShadow: false,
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
          ),

        // Outward-biased 36px invisible touch targets (24px outside + <=12px/20% inside).
        if (selected) ...<Widget>[
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: _MobileTimelineState._trimHitWidth,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: onLeftHandleDown,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: _MobileTimelineState._trimHitWidth,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: onRightHandleDown,
              child: const SizedBox.expand(),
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
