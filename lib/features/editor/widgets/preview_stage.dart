import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/editor_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/adjustment_clip.dart';
import '../../../domain/models/clip_transform.dart';
import '../../../domain/models/media_asset.dart';
import '../../../domain/models/overlay_clip.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/models/transform_keyframe.dart';
import '../../../domain/timeline/timeline_ops.dart';
import '../../../services/ffmpeg/text_overlay_rasterizer.dart';
import '../../../services/preview/preview_engine.dart';
import '../../../services/preview/visual_effects_layer.dart';
import '../../shared/glass_widgets.dart';
import '../editor_controller.dart';

class PreviewStage extends StatefulWidget {
  const PreviewStage({
    super.key,
    required this.previewEngine,
    required this.controller,
    required this.editorState,
    this.compact = false,
    this.frameless = false,
    this.hideTransport = false,
    this.onEditText,
  });

  final PreviewEngine previewEngine;
  final EditorSessionController controller;
  final EditorState editorState;
  final bool compact;
  final bool frameless;
  final bool hideTransport;
  final VoidCallback? onEditText;

  @override
  State<PreviewStage> createState() => _PreviewStageState();
}

class _PreviewStageState extends State<PreviewStage> {
  static ui.FragmentProgram? _chromaProgram;
  static bool _chromaProgramAttempted = false;

  @override
  void initState() {
    super.initState();
    _ensureChromaShaderLoaded();
  }

  void _ensureChromaShaderLoaded() {
    if (_chromaProgramAttempted) return;
    _chromaProgramAttempted = true;
    unawaited(
      VisualEffectsPreviewComposer.ensureLoaded().then((prog) {
        if (prog != null && mounted) setState(() {});
      }),
    );
    unawaited(
      ui.FragmentProgram.fromAsset('shaders/chroma_key.frag').then((prog) {
        _chromaProgram = prog;
        if (mounted) setState(() {});
      }).catchError((_) {
        // Graceful fallback on platforms/GPUs without runtime shader support.
      }),
    );
  }

  static const double _centerSnapThreshold = 0.025;
  static const double _angleSnapThresholdDeg = 4.5;
  static const List<double> _cardinalAngles = <double>[
    -180.0,
    -90.0,
    0.0,
    90.0,
    180.0,
  ];

  final GlobalKey _canvasKey = GlobalKey();
  final BackdropKey _videoBackdropKey = BackdropKey();
  static final ui.ImageFilter _identityImageFilter = ui.ImageFilter.matrix(
    Float64List.fromList(<double>[
      1, 0, 0, 0,
      0, 1, 0, 0,
      0, 0, 1, 0,
      0, 0, 0, 1,
    ]),
  );

  // Live visual guide / pill feedback.
  bool _snapCenterX = false;
  bool _snapCenterY = false;
  double? _activeAngleDeg;
  bool _angleSnapped = false;

  // Multi-touch full-canvas gesture baseline.
  bool _pointerStartedOnSelectedClip = false;
  bool _scaleGestureCommitted = false;
  SelectedClipRef? _scaleTarget;
  double _rawPosX = 0.5;
  double _rawPosY = 0.5;
  double _baseFontSizeRatio = EditorConstants.defaultFontSizeRatio;
  double _basePipScale = 0.45;
  double _baseKfScale = 1.0;
  double _baseRotDeg = 0.0;
  bool _didMultiTouch = false;

  // Single-finger bottom-right (scale + rotate) handle baseline.
  Offset _handleCenterLocal = Offset.zero;
  double _handleStartRadius = 32.0;
  double _handleStartAngleRad = 0.0;

  double _lastCanvasW = 320;
  double _lastCanvasH = 180;

  double _normalizeDeg(double deg) {
    var a = deg % 360.0;
    if (a > 180.0) a -= 360.0;
    if (a <= -180.0) a += 360.0;
    if (a.abs() < 0.05) return 0.0;
    return a;
  }

  ({double angle, bool snapped}) _snapAngle(double rawDeg) {
    final norm = _normalizeDeg(rawDeg);
    for (final target in _cardinalAngles) {
      if ((norm - target).abs() <= _angleSnapThresholdDeg) {
        final canonical = target == -180.0 ? 180.0 : target;
        return (angle: canonical, snapped: true);
      }
    }
    return (angle: norm, snapped: false);
  }

  ({int steps90, double fineDeg}) _decomposeClipAngle(double totalDeg) {
    final norm360 = ((totalDeg % 360.0) + 360.0) % 360.0;
    final steps = (((norm360 + 45.0) ~/ 90) % 4);
    var fine = norm360 - (steps * 90.0);
    if (fine > 180.0) fine -= 360.0;
    fine = fine.clamp(-45.0, 45.0);
    if (fine.abs() < 0.05) fine = 0.0;
    return (steps90: steps, fineDeg: fine);
  }

  SelectedClipRef? _activeSelectedInteractiveClip() {
    final sel = widget.editorState.selection;
    if (sel == null) return null;
    if (sel.track != TrackKind.text && sel.track != TrackKind.overlay) {
      return null;
    }
    final ms = widget.previewEngine.playheadMs.value;
    final frame = TimelineOps.resolveAt(widget.editorState.project, ms);
    if (sel.track == TrackKind.text &&
        frame.activeTexts.any((c) => c.id == sel.clipId)) {
      return sel;
    }
    if (sel.track == TrackKind.overlay &&
        frame.activeOverlays.any((o) => o.clip.id == sel.clipId)) {
      return sel;
    }
    return null;
  }

  void _updateCenterGuides(bool cx, bool cy) {
    if ((cx && !_snapCenterX) || (cy && !_snapCenterY)) {
      HapticFeedback.selectionClick();
    }
    if (_snapCenterX != cx || _snapCenterY != cy) {
      setState(() {
        _snapCenterX = cx;
        _snapCenterY = cy;
      });
    }
  }

  void _updateAnglePill(double? deg, {bool snapped = false}) {
    if (snapped && !_angleSnapped) {
      HapticFeedback.selectionClick();
    }
    if (_activeAngleDeg != deg || _angleSnapped != snapped) {
      setState(() {
        _activeAngleDeg = deg;
        _angleSnapped = snapped;
      });
    }
  }

  void _clearGuides() {
    if (_snapCenterX || _snapCenterY || _activeAngleDeg != null) {
      setState(() {
        _snapCenterX = false;
        _snapCenterY = false;
        _activeAngleDeg = null;
        _angleSnapped = false;
      });
    }
  }

  ({double x, double y}) _applyPositionWithCenterSnap(
    double nextRawX,
    double nextRawY, {
    required double minBound,
    required double maxBound,
  }) {
    var x = nextRawX.clamp(minBound, maxBound);
    var y = nextRawY.clamp(minBound, maxBound);
    final cx = (x - 0.5).abs() <= _centerSnapThreshold;
    final cy = (y - 0.5).abs() <= _centerSnapThreshold;
    if (cx) x = 0.5;
    if (cy) y = 0.5;
    _updateCenterGuides(cx, cy);
    return (x: x, y: y);
  }

  void _handleBackgroundTap() {
    if (widget.editorState.selection != null) {
      widget.controller.selectClip(null);
    }
  }

  void _upsertTextKeyframe(
    TextClip clip, {
    double? positionX,
    double? positionY,
    double? scale,
    double? rotationDeg,
  }) {
    final playhead = widget.previewEngine.playheadMs.value;
    final localMs = (playhead - clip.timelineStartMs).clamp(0, clip.durationMs);
    final ev = KeyframeEvaluator.evaluate(
      clip.keyframes,
      localMs,
      fallback: EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: clip.rotationDeg,
        opacity: 1.0,
      ),
    );
    TransformKeyframe? near;
    for (final k in clip.keyframes) {
      if ((k.timeOffsetMs - localMs).abs() <= 60) {
        near = k;
        break;
      }
    }
    final nextKf = near != null
        ? near.copyWith(
            scale: (scale ?? ev.scale).clamp(0.1, 4.0),
            positionX: (positionX ?? ev.positionX).clamp(0.05, 0.95),
            positionY: (positionY ?? ev.positionY).clamp(0.05, 0.95),
            rotationDeg: rotationDeg ?? ev.rotationDeg,
            opacity: ev.opacity,
          )
        : TransformKeyframe(
            id: 'tkf_${localMs}_${clip.keyframes.length}',
            timeOffsetMs: localMs,
            scale: (scale ?? ev.scale).clamp(0.1, 4.0),
            positionX: (positionX ?? ev.positionX).clamp(0.05, 0.95),
            positionY: (positionY ?? ev.positionY).clamp(0.05, 0.95),
            rotationDeg: rotationDeg ?? ev.rotationDeg,
            opacity: ev.opacity,
            easing: KeyframeEasing.linear,
          );
    final nextKfs = KeyframeEvaluator.upsert(clip.keyframes, nextKf);
    widget.controller.updateTextClip(
      clip.id,
      keyframes: nextKfs,
      recordUndo: false,
    );
  }

  void _upsertOverlayKeyframe(
    OverlayClip clip, {
    double? positionX,
    double? positionY,
    double? scale,
    double? totalRotationDeg,
  }) {
    final playhead = widget.previewEngine.playheadMs.value;
    final localMs =
        (playhead - clip.timelineStartMs).clamp(0, clip.timelineDurationMs);
    final ev = KeyframeEvaluator.evaluate(
      clip.keyframes,
      localMs,
      fallback: EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: 0.0,
        opacity: clip.opacity,
      ),
    );
    TransformKeyframe? near;
    for (final k in clip.keyframes) {
      if ((k.timeOffsetMs - localMs).abs() <= 60) {
        near = k;
        break;
      }
    }
    final nextRot = totalRotationDeg != null
        ? _normalizeDeg(totalRotationDeg - clip.transform.totalRotationDeg)
        : ev.rotationDeg;
    final nextKf = near != null
        ? near.copyWith(
            scale: (scale ?? ev.scale).clamp(0.1, 4.0),
            positionX: (positionX ?? ev.positionX).clamp(0.0, 1.0),
            positionY: (positionY ?? ev.positionY).clamp(0.0, 1.0),
            rotationDeg: nextRot,
            opacity: ev.opacity,
          )
        : TransformKeyframe(
            id: 'okf_${localMs}_${clip.keyframes.length}',
            timeOffsetMs: localMs,
            scale: (scale ?? ev.scale).clamp(0.1, 4.0),
            positionX: (positionX ?? ev.positionX).clamp(0.0, 1.0),
            positionY: (positionY ?? ev.positionY).clamp(0.0, 1.0),
            rotationDeg: nextRot,
            opacity: ev.opacity,
            easing: KeyframeEasing.linear,
          );
    final nextKfs = KeyframeEvaluator.upsert(clip.keyframes, nextKf);
    widget.controller.updateOverlayClip(
      clip.id,
      keyframes: nextKfs,
      recordUndo: false,
    );
  }

  void _snapshotScaleBaseline(SelectedClipRef target) {
    final project = widget.editorState.project;
    final playhead = widget.previewEngine.playheadMs.value;
    if (target.track == TrackKind.text) {
      final clip = project.textClipById(target.clipId);
      if (clip == null) {
        _scaleTarget = null;
        return;
      }
      if (clip.keyframes.isNotEmpty) {
        final localMs =
            (playhead - clip.timelineStartMs).clamp(0, clip.durationMs);
        final ev = KeyframeEvaluator.evaluate(
          clip.keyframes,
          localMs,
          fallback: EvaluatedTransform(
            scale: 1.0,
            positionX: clip.positionX,
            positionY: clip.positionY,
            rotationDeg: clip.rotationDeg,
            opacity: 1.0,
          ),
        );
        _rawPosX = ev.positionX;
        _rawPosY = ev.positionY;
        _baseKfScale = ev.scale;
        _baseRotDeg = _normalizeDeg(ev.rotationDeg);
      } else {
        _rawPosX = clip.positionX;
        _rawPosY = clip.positionY;
        _baseFontSizeRatio = clip.fontSizeRatio;
        _baseKfScale = 1.0;
        _baseRotDeg = clip.rotationDeg;
      }
    } else if (target.track == TrackKind.overlay) {
      final clip = project.overlayClipById(target.clipId);
      if (clip == null) {
        _scaleTarget = null;
        return;
      }
      if (clip.keyframes.isNotEmpty) {
        final localMs = (playhead - clip.timelineStartMs)
            .clamp(0, clip.timelineDurationMs);
        final ev = KeyframeEvaluator.evaluate(
          clip.keyframes,
          localMs,
          fallback: EvaluatedTransform(
            scale: 1.0,
            positionX: clip.positionX,
            positionY: clip.positionY,
            rotationDeg: 0.0,
            opacity: clip.opacity,
          ),
        );
        _rawPosX = ev.positionX;
        _rawPosY = ev.positionY;
        _baseKfScale = ev.scale;
        _baseRotDeg = _normalizeDeg(
          clip.transform.totalRotationDeg + ev.rotationDeg,
        );
      } else {
        _rawPosX = clip.positionX;
        _rawPosY = clip.positionY;
        _basePipScale = clip.scale;
        _baseKfScale = 1.0;
        _baseRotDeg = _normalizeDeg(clip.transform.totalRotationDeg);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Full-Canvas Multi-Touch Pinch + Rotate + 1-Finger Selected Clip Move
  // ---------------------------------------------------------------------------

  void _onCanvasScaleStart(ScaleStartDetails details) {
    final target = _activeSelectedInteractiveClip();
    _scaleTarget = target;
    _scaleGestureCommitted = false;
    _didMultiTouch = details.pointerCount >= 2;

    if (target == null) return;
    _snapshotScaleBaseline(target);
    if (_scaleTarget == null) return;

    if (_didMultiTouch || _pointerStartedOnSelectedClip) {
      widget.controller.beginGesture();
      _scaleGestureCommitted = true;
    }
  }

  void _onCanvasScaleUpdate(ScaleUpdateDetails details) {
    final target = _scaleTarget;
    if (target == null) return;

    final isMulti = details.pointerCount >= 2;
    if (isMulti && !_didMultiTouch) {
      _didMultiTouch = true;
      if (!_scaleGestureCommitted) {
        widget.controller.beginGesture();
        _scaleGestureCommitted = true;
      }
      // Snapshot latest baseline at the moment the 2nd finger lands.
      _snapshotScaleBaseline(target);
    }

    if (!isMulti && !_pointerStartedOnSelectedClip) return;

    if (!_scaleGestureCommitted) {
      widget.controller.beginGesture();
      _scaleGestureCommitted = true;
    }

    final dxNorm = details.focalPointDelta.dx / math.max(1.0, _lastCanvasW);
    final dyNorm = details.focalPointDelta.dy / math.max(1.0, _lastCanvasH);
    _rawPosX += dxNorm;
    _rawPosY += dyNorm;

    if (target.track == TrackKind.text) {
      final cur = widget.editorState.project.textClipById(target.clipId);
      if (cur == null) return;
      final pos = _applyPositionWithCenterSnap(
        _rawPosX,
        _rawPosY,
        minBound: 0.05,
        maxBound: 0.95,
      );
      double? nextRotDeg;
      if (isMulti) {
        final rotDeltaDeg = details.rotation * 180.0 / math.pi;
        if (rotDeltaDeg.abs() > 1.2 || _activeAngleDeg != null) {
          final snapped = _snapAngle(_baseRotDeg + rotDeltaDeg);
          nextRotDeg = snapped.angle;
          _updateAnglePill(snapped.angle, snapped: snapped.snapped);
        }
      }
      if (cur.keyframes.isNotEmpty) {
        _upsertTextKeyframe(
          cur,
          positionX: pos.x,
          positionY: pos.y,
          scale: isMulti ? (_baseKfScale * details.scale).clamp(0.1, 4.0) : null,
          rotationDeg: nextRotDeg,
        );
      } else {
        final nextFontSize = isMulti
            ? (_baseFontSizeRatio * details.scale).clamp(
                EditorConstants.minFontSizeRatio,
                EditorConstants.maxFontSizeRatio,
              )
            : null;
        widget.controller.updateTextClip(
          target.clipId,
          positionX: pos.x,
          positionY: pos.y,
          fontSizeRatio: nextFontSize,
          rotationDeg: nextRotDeg,
          recordUndo: false,
        );
      }
    } else if (target.track == TrackKind.overlay) {
      final cur = widget.editorState.project.overlayClipById(target.clipId);
      if (cur == null) return;
      final pos = _applyPositionWithCenterSnap(
        _rawPosX,
        _rawPosY,
        minBound: 0.0,
        maxBound: 1.0,
      );
      double? snappedAngle;
      if (isMulti) {
        final rotDeltaDeg = details.rotation * 180.0 / math.pi;
        if (rotDeltaDeg.abs() > 1.2 || _activeAngleDeg != null) {
          final snapped = _snapAngle(_baseRotDeg + rotDeltaDeg);
          snappedAngle = snapped.angle;
          _updateAnglePill(snapped.angle, snapped: snapped.snapped);
        }
      }
      if (cur.keyframes.isNotEmpty) {
        _upsertOverlayKeyframe(
          cur,
          positionX: pos.x,
          positionY: pos.y,
          scale: isMulti ? (_baseKfScale * details.scale).clamp(0.1, 4.0) : null,
          totalRotationDeg: snappedAngle,
        );
      } else {
        final nextScale =
            isMulti ? (_basePipScale * details.scale).clamp(0.1, 1.0) : null;
        ClipTransform? nextTransform;
        if (snappedAngle != null) {
          final decomp = _decomposeClipAngle(snappedAngle);
          nextTransform = cur.transform.copyWith(
            rotationSteps90: decomp.steps90,
            fineRotationDeg: decomp.fineDeg,
          );
        }
        widget.controller.updateOverlayClip(
          target.clipId,
          positionX: pos.x,
          positionY: pos.y,
          scale: nextScale,
          transform: nextTransform,
          recordUndo: false,
        );
      }
    }
  }

  void _onCanvasScaleEnd(ScaleEndDetails details) {
    if (_scaleGestureCommitted) {
      widget.controller.endGesture();
    }
    _scaleGestureCommitted = false;
    _scaleTarget = null;
    _didMultiTouch = false;
    _pointerStartedOnSelectedClip = false;
    _clearGuides();
  }

  // ---------------------------------------------------------------------------
  // Single-Finger Bottom-Right Corner Handle (Simultaneous Scale + Rotate)
  // ---------------------------------------------------------------------------

  void _beginCornerScaleRotate(
    SelectedClipRef ref,
    DragStartDetails details, {
    required double posX,
    required double posY,
    required double baseScaleOrFont,
    required double baseRotDeg,
    required bool hasKeyframes,
  }) {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final center = Offset(posX * box.size.width, posY * box.size.height);
    final startPt = box.globalToLocal(details.globalPosition);
    final vec = startPt - center;

    _scaleTarget = ref;
    _handleCenterLocal = center;
    _handleStartRadius = math.max(16.0, vec.distance);
    _handleStartAngleRad = math.atan2(vec.dy, vec.dx);
    if (hasKeyframes) {
      _baseKfScale = baseScaleOrFont;
    } else if (ref.track == TrackKind.text) {
      _baseFontSizeRatio = baseScaleOrFont;
    } else {
      _basePipScale = baseScaleOrFont;
    }
    _baseRotDeg = _normalizeDeg(baseRotDeg);

    widget.controller.beginGesture();
    HapticFeedback.selectionClick();
    _updateAnglePill(_baseRotDeg, snapped: false);
  }

  void _updateCornerScaleRotate(
    SelectedClipRef ref,
    DragUpdateDetails details,
  ) {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final curPt = box.globalToLocal(details.globalPosition);
    final vec = curPt - _handleCenterLocal;
    final scaleFactor = (vec.distance / _handleStartRadius).clamp(0.2, 5.0);
    final angleDeltaDeg =
        (math.atan2(vec.dy, vec.dx) - _handleStartAngleRad) * 180.0 / math.pi;
    final snapped = _snapAngle(_baseRotDeg + angleDeltaDeg);
    _updateAnglePill(snapped.angle, snapped: snapped.snapped);

    if (ref.track == TrackKind.text) {
      final cur = widget.editorState.project.textClipById(ref.clipId);
      if (cur == null) return;
      if (cur.keyframes.isNotEmpty) {
        _upsertTextKeyframe(
          cur,
          scale: (_baseKfScale * scaleFactor).clamp(0.1, 4.0),
          rotationDeg: snapped.angle,
        );
      } else {
        final nextFont = (_baseFontSizeRatio * scaleFactor).clamp(
          EditorConstants.minFontSizeRatio,
          EditorConstants.maxFontSizeRatio,
        );
        widget.controller.updateTextClip(
          ref.clipId,
          fontSizeRatio: nextFont,
          rotationDeg: snapped.angle,
          recordUndo: false,
        );
      }
    } else if (ref.track == TrackKind.overlay) {
      final cur = widget.editorState.project.overlayClipById(ref.clipId);
      if (cur == null) return;
      if (cur.keyframes.isNotEmpty) {
        _upsertOverlayKeyframe(
          cur,
          scale: (_baseKfScale * scaleFactor).clamp(0.1, 4.0),
          totalRotationDeg: snapped.angle,
        );
      } else {
        final decomp = _decomposeClipAngle(snapped.angle);
        widget.controller.updateOverlayClip(
          ref.clipId,
          scale: (_basePipScale * scaleFactor).clamp(0.1, 1.0),
          transform: cur.transform.copyWith(
            rotationSteps90: decomp.steps90,
            fineRotationDeg: decomp.fineDeg,
          ),
          recordUndo: false,
        );
      }
    }
  }

  void _endCornerScaleRotate() {
    widget.controller.endGesture();
    _scaleTarget = null;
    _clearGuides();
  }

  // Unselected quick-drag move (preserves desktop & mobile 1-step drag).
  void _onQuickMoveStart(SelectedClipRef ref, double startX, double startY) {
    widget.controller.selectClip(ref);
    widget.controller.beginGesture();
    _rawPosX = startX;
    _rawPosY = startY;
  }

  void _onQuickMoveDelta(
    SelectedClipRef ref,
    double dx,
    double dy,
    double canvasW,
    double canvasH,
  ) {
    _rawPosX += dx / math.max(1.0, canvasW);
    _rawPosY += dy / math.max(1.0, canvasH);
    if (ref.track == TrackKind.text) {
      final cur = widget.editorState.project.textClipById(ref.clipId);
      if (cur == null) return;
      final pos = _applyPositionWithCenterSnap(
        _rawPosX,
        _rawPosY,
        minBound: 0.05,
        maxBound: 0.95,
      );
      if (cur.keyframes.isNotEmpty) {
        _upsertTextKeyframe(cur, positionX: pos.x, positionY: pos.y);
      } else {
        widget.controller.updateTextClip(
          ref.clipId,
          positionX: pos.x,
          positionY: pos.y,
          recordUndo: false,
        );
      }
    } else if (ref.track == TrackKind.overlay) {
      final cur = widget.editorState.project.overlayClipById(ref.clipId);
      if (cur == null) return;
      final pos = _applyPositionWithCenterSnap(
        _rawPosX,
        _rawPosY,
        minBound: 0.0,
        maxBound: 1.0,
      );
      if (cur.keyframes.isNotEmpty) {
        _upsertOverlayKeyframe(cur, positionX: pos.x, positionY: pos.y);
      } else {
        widget.controller.updateOverlayClip(
          ref.clipId,
          positionX: pos.x,
          positionY: pos.y,
          recordUndo: false,
        );
      }
    }
  }

  void _onQuickMoveEnd() {
    widget.controller.endGesture();
    _clearGuides();
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.editorState.project;
    final ratio = project.canvasRatio;

    return Container(
      color: AppTheme.background,
      child: Column(
        children: <Widget>[
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _handleBackgroundTap,
              onScaleStart: _onCanvasScaleStart,
              onScaleUpdate: _onCanvasScaleUpdate,
              onScaleEnd: _onCanvasScaleEnd,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Padding(
                    padding: EdgeInsets.all(
                      widget.frameless ? 0 : (widget.compact ? 14 : 22),
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final maxW = constraints.maxWidth;
                        final maxH = constraints.maxHeight;
                        double canvasW = maxW;
                        double canvasH = maxW / ratio;
                        if (canvasH > maxH) {
                          canvasH = maxH;
                          canvasW = maxH * ratio;
                        }
                        if (canvasW < 40) canvasW = 40;
                        if (canvasH < 40) canvasH = 40;
                        _lastCanvasW = canvasW;
                        _lastCanvasH = canvasH;

                        return Center(
                          child: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Container(
                              key: _canvasKey,
                              width: canvasW,
                              height: canvasH,
                            decoration: BoxDecoration(
                              color: AppTheme.canvasBlack,
                              borderRadius: BorderRadius.circular(
                                widget.frameless ? 0 : 3,
                              ),
                              border: widget.frameless
                                  ? null
                                  : Border.all(
                                      color: AppTheme.border,
                                      width: 1,
                                    ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: <Widget>[
                                // Video + Overlays stack wrapped by any active
                                // Adjustment Layers (Color Grading / Vignette /
                                // Deterministic Camera Shake) strictly below
                                // top-level Text & Subtitles.
                                // Pass buildVideoSurface() via `child` so 60fps
                                // playhead ticks NEVER recreate the Video widget!
                                ValueListenableBuilder<int>(
                                  valueListenable:
                                      widget.previewEngine.playheadMs,
                                  child: widget.previewEngine.buildVideoSurface(
                                    fit: BoxFit.contain,
                                  ),
                                  builder: (context, ms, videoSurface) {
                                    final frame =
                                        TimelineOps.resolveAt(project, ms);
                                    final needsVideoBackdropCapture =
                                        frame.activeOverlays.any((o) {
                                      if (o.clip.blendMode ==
                                          OverlayBlendMode.normal) {
                                        return false;
                                      }
                                      return project
                                              .assetById(o.clip.assetId)
                                              ?.type ==
                                          MediaAssetType.video;
                                    });

                                    Widget compositedScene = BackdropGroup(
                                      backdropKey: _videoBackdropKey,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: <Widget>[
                                          videoSurface!,
                                          if (needsVideoBackdropCapture)
                                            Positioned.fill(
                                              child: IgnorePointer(
                                                child: BackdropFilter(
                                                  backdropGroupKey:
                                                      _videoBackdropKey,
                                                  filter: _identityImageFilter,
                                                  blendMode: BlendMode.srcOver,
                                                  child:
                                                      const SizedBox.expand(),
                                                ),
                                              ),
                                            ),
                                          Stack(
                                            clipBehavior: Clip.none,
                                            children: frame.activeOverlays
                                                .map((activeOv) {
                                              final clip = activeOv.clip;
                                              final asset = project
                                                  .assetById(clip.assetId);
                                              if (asset == null) {
                                                return const SizedBox.shrink();
                                              }
                                              final ref = SelectedClipRef(
                                                track: TrackKind.overlay,
                                                clipId: clip.id,
                                              );
                                              final selected =
                                                  widget.editorState.selection ==
                                                      ref;
                                              final localOvMs =
                                                  (ms - clip.timelineStartMs)
                                                      .clamp(
                                                0,
                                                clip.timelineDurationMs,
                                              );
                                              final ovEv = clip
                                                      .keyframes.isNotEmpty
                                                  ? KeyframeEvaluator.evaluate(
                                                      clip.keyframes,
                                                      localOvMs,
                                                      fallback:
                                                          EvaluatedTransform(
                                                        scale: 1.0,
                                                        positionX:
                                                            clip.positionX,
                                                        positionY:
                                                            clip.positionY,
                                                        rotationDeg: 0.0,
                                                        opacity: clip.opacity,
                                                      ),
                                                    )
                                                  : null;
                                              return _InteractivePipOverlay(
                                                clip: clip,
                                                asset: asset,
                                                playheadMs: ms,
                                                previewEngine:
                                                    widget.previewEngine,
                                                chromaProgram: _chromaProgram,
                                                backdropKey: _videoBackdropKey,
                                                identityFilter:
                                                    _identityImageFilter,
                                                canvasWidth: canvasW,
                                                canvasHeight: canvasH,
                                                selected: selected,
                                                onTap: () => widget.controller
                                                    .selectClip(ref),
                                                onSelectedPointerDown: () {
                                                  _pointerStartedOnSelectedClip =
                                                      true;
                                                },
                                                onQuickMoveStart: () =>
                                                    _onQuickMoveStart(
                                                  ref,
                                                  ovEv?.positionX ??
                                                      clip.positionX,
                                                  ovEv?.positionY ??
                                                      clip.positionY,
                                                ),
                                                onQuickMoveDelta: (dx, dy) =>
                                                    _onQuickMoveDelta(
                                                  ref,
                                                  dx,
                                                  dy,
                                                  canvasW,
                                                  canvasH,
                                                ),
                                                onQuickMoveEnd: _onQuickMoveEnd,
                                                onDelete: () {
                                                  HapticFeedback.mediumImpact();
                                                  widget.controller
                                                      .deleteSelected();
                                                },
                                                onCornerHandleStart: (d) =>
                                                    _beginCornerScaleRotate(
                                                  ref,
                                                  d,
                                                  posX: ovEv?.positionX ??
                                                      clip.positionX,
                                                  posY: ovEv?.positionY ??
                                                      clip.positionY,
                                                  baseScaleOrFont:
                                                      ovEv?.scale ?? clip.scale,
                                                  baseRotDeg: clip.transform
                                                          .totalRotationDeg +
                                                      (ovEv?.rotationDeg ??
                                                          0.0),
                                                  hasKeyframes:
                                                      clip.keyframes.isNotEmpty,
                                                ),
                                                onCornerHandleUpdate: (d) =>
                                                    _updateCornerScaleRotate(
                                                  ref,
                                                  d,
                                                ),
                                                onCornerHandleEnd:
                                                    _endCornerScaleRotate,
                                              );
                                            }).toList(),
                                          ),
                                        ],
                                      ),
                                    );

                                    for (final adj in frame.activeAdjustments) {
                                      if (!adj.hasEffects) continue;
                                      compositedScene =
                                          _applyAdjustmentLayerPreview(
                                        child: compositedScene,
                                        clip: adj,
                                        playheadMs: ms,
                                        canvasW: canvasW,
                                        canvasH: canvasH,
                                      );
                                    }

                                    return compositedScene;
                                  },
                                ),

                                // Empty or missing-media indicator
                                ValueListenableBuilder<PreviewVisualState>(
                                  valueListenable:
                                      widget.previewEngine.visualState,
                                  builder: (context, visual, _) {
                                    if (visual.isMissingMedia) {
                                      return const Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              Icons.broken_image_outlined,
                                              color: AppTheme.textPrimary,
                                              size: 34,
                                            ),
                                            SizedBox(height: 8),
                                            Text(
                                              'Media file missing on disk',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: AppTheme.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }
                                    if (!visual.hasContent &&
                                        project.videoClips.isEmpty) {
                                      return const Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              Icons.video_library_outlined,
                                              color: AppTheme.borderStrong,
                                              size: 36,
                                            ),
                                            SizedBox(height: 8),
                                            Text(
                                              'Preview Canvas',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w500,
                                                color: AppTheme.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),

                                // Live interactive Text & Subtitle overlays
                                ValueListenableBuilder<int>(
                                  valueListenable:
                                      widget.previewEngine.playheadMs,
                                  builder: (context, ms, _) {
                                    final frame =
                                        TimelineOps.resolveAt(project, ms);
                                    return Stack(
                                      clipBehavior: Clip.none,
                                      children: <Widget>[
                                        ...frame.activeSubtitles.map((sub) {
                                          final asText = project.subtitleStyle
                                              .toTextClip(sub);
                                          final ref = SelectedClipRef(
                                            track: TrackKind.subtitle,
                                            clipId: sub.id,
                                          );
                                          final selected =
                                              widget.editorState.selection ==
                                                  ref;
                                          return _InteractiveTextOverlay(
                                            clip: asText,
                                            playheadMs: ms,
                                            canvasWidth: canvasW,
                                            canvasHeight: canvasH,
                                            selected: selected,
                                            isSubtitle: true,
                                            onTap: () => widget.controller
                                                .selectClip(ref),
                                            onSelectedPointerDown: () {},
                                            onQuickMoveStart: () {},
                                            onQuickMoveDelta: (_, _) {},
                                            onQuickMoveEnd: () {},
                                            onDelete: () {
                                              HapticFeedback.mediumImpact();
                                              widget.controller
                                                  .deleteSelected();
                                            },
                                            onEditText: widget.onEditText,
                                            onCornerHandleStart: (_) {},
                                            onCornerHandleUpdate: (_) {},
                                            onCornerHandleEnd: () {},
                                          );
                                        }),
                                        ...frame.activeTexts.map((clip) {
                                          final ref = SelectedClipRef(
                                            track: TrackKind.text,
                                            clipId: clip.id,
                                          );
                                          final selected =
                                              widget.editorState.selection ==
                                                  ref;
                                          final localTxtMs =
                                              (ms - clip.timelineStartMs)
                                                  .clamp(0, clip.durationMs);
                                          final txtEv =
                                              clip.keyframes.isNotEmpty
                                                  ? KeyframeEvaluator.evaluate(
                                                      clip.keyframes,
                                                      localTxtMs,
                                                      fallback:
                                                          EvaluatedTransform(
                                                        scale: 1.0,
                                                        positionX:
                                                            clip.positionX,
                                                        positionY:
                                                            clip.positionY,
                                                        rotationDeg:
                                                            clip.rotationDeg,
                                                        opacity: 1.0,
                                                      ),
                                                    )
                                                  : null;
                                          return _InteractiveTextOverlay(
                                            clip: clip,
                                            playheadMs: ms,
                                            canvasWidth: canvasW,
                                            canvasHeight: canvasH,
                                            selected: selected,
                                            isSubtitle: false,
                                            onTap: () => widget.controller
                                                .selectClip(ref),
                                            onSelectedPointerDown: () {
                                              _pointerStartedOnSelectedClip =
                                                  true;
                                            },
                                            onQuickMoveStart: () =>
                                                _onQuickMoveStart(
                                              ref,
                                              txtEv?.positionX ??
                                                  clip.positionX,
                                              txtEv?.positionY ??
                                                  clip.positionY,
                                            ),
                                            onQuickMoveDelta: (dx, dy) =>
                                                _onQuickMoveDelta(
                                              ref,
                                              dx,
                                              dy,
                                              canvasW,
                                              canvasH,
                                            ),
                                            onQuickMoveEnd: _onQuickMoveEnd,
                                            onDelete: () {
                                              HapticFeedback.mediumImpact();
                                              widget.controller
                                                  .deleteSelected();
                                            },
                                            onEditText: widget.onEditText,
                                            onCornerHandleStart: (d) =>
                                                _beginCornerScaleRotate(
                                              ref,
                                              d,
                                              posX: txtEv?.positionX ??
                                                  clip.positionX,
                                              posY: txtEv?.positionY ??
                                                  clip.positionY,
                                              baseScaleOrFont: txtEv?.scale ??
                                                  clip.fontSizeRatio,
                                              baseRotDeg: txtEv?.rotationDeg ??
                                                  clip.rotationDeg,
                                              hasKeyframes:
                                                  clip.keyframes.isNotEmpty,
                                            ),
                                            onCornerHandleUpdate: (d) =>
                                                _updateCornerScaleRotate(
                                              ref,
                                              d,
                                            ),
                                            onCornerHandleEnd:
                                                _endCornerScaleRotate,
                                          );
                                        }),
                                      ],
                                    );
                                  },
                                ),

                                // Center-alignment snap guides (crisp thin white)
                                if (_snapCenterX)
                                  Positioned(
                                    left: (canvasW / 2) - 0.5,
                                    top: 0,
                                    bottom: 0,
                                    child: IgnorePointer(
                                      child: Container(
                                        width: 1,
                                        color: AppTheme.accent
                                            .withValues(alpha: 0.85),
                                      ),
                                    ),
                                  ),
                                if (_snapCenterY)
                                  Positioned(
                                    top: (canvasH / 2) - 0.5,
                                    left: 0,
                                    right: 0,
                                    child: IgnorePointer(
                                      child: Container(
                                        height: 1,
                                        color: AppTheme.accent
                                            .withValues(alpha: 0.85),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          ),
                        );
                      },
                    ),
                  ),

                  // Floating smoked-glass angle pill while rotating (`0°`, `30°`)
                  Positioned(
                    top: 10,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: _activeAngleDeg != null
                              ? KosmoricGlass(
                                  key: const ValueKey<String>('angle_pill'),
                                  borderRadius: BorderRadius.circular(14),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 4.5,
                                  ),
                                  sigma: 12,
                                  tint: AppTheme.glassSurface,
                                  topBorderColor: _angleSnapped
                                      ? AppTheme.accent
                                      : AppTheme.glassBorderTop,
                                  bottomBorderColor: _angleSnapped
                                      ? AppTheme.accent
                                      : AppTheme.glassBorderBottom,
                                  child: Text(
                                    '${_activeAngleDeg!.round()}°',
                                    style: AppTheme.monoStyle.copyWith(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!widget.hideTransport) _buildTransportBar(project),
        ],
      ),
    );
  }

  Widget _applyAdjustmentLayerPreview({
    required Widget child,
    required AdjustmentClip clip,
    required int playheadMs,
    required double canvasW,
    required double canvasH,
  }) {
    var out = child;
    final adj = clip.effectivePreviewColorAdjustments;
    if (adj.hasColorMatrixAdjustments) {
      out = ColorFiltered(
        colorFilter: ColorFilter.matrix(adj.toColorMatrix()),
        child: out,
      );
    }
    if (adj.vignette >= 0.001) {
      final vigAlpha = (adj.vignette * 0.78).clamp(0.0, 0.85);
      out = Stack(
        fit: StackFit.expand,
        children: <Widget>[
          out,
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 0.85,
                  stops: const <double>[0.42, 1.0],
                  colors: <Color>[
                    const Color(0x00000000),
                    Color.fromRGBO(0, 0, 0, vigAlpha),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (clip.hasVisualEffects) {
      out = VisualEffectsPreviewComposer.wrap(
        child: out,
        effects: clip.effectiveVisualEffects,
        referenceHeightPx: canvasH,
      );
    }
    if (clip.hasShake) {
      final shake = clip.evaluateShakeAtTimelineMs(playheadMs);
      if (!shake.isIdentity) {
        final dx = (shake.offsetXNorm * canvasW);
        final dy = (shake.offsetYNorm * canvasH);
        final safeDx = dx.isFinite ? dx : 0.0;
        final safeDy = dy.isFinite ? dy : 0.0;
        final safeRot = shake.rotationRad.isFinite ? shake.rotationRad : 0.0;
        final safeScale = shake.overscanScale.isFinite
            ? shake.overscanScale.clamp(1.0, 2.0)
            : 1.0;
        out = ClipRect(
          child: Transform.translate(
            offset: Offset(safeDx, safeDy),
            child: Transform.rotate(
              angle: safeRot,
              child: Transform.scale(
                scale: safeScale,
                child: out,
              ),
            ),
          ),
        );
      }
    }
    return out;
  }

  Widget _buildTransportBar(CutkelProject project) {
    final totalMs = project.videoDurationMs;
    if (widget.compact) {
      return Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: const BoxDecoration(
          color: AppTheme.background,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: ValueListenableBuilder<int>(
                valueListenable: widget.previewEngine.playheadMs,
                builder: (context, ms, _) {
                  return Text(
                    '${TimecodeFormatter.formatCompact(ms)} / ${TimecodeFormatter.formatCompact(totalMs)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  );
                },
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: widget.previewEngine.isPlaying,
              builder: (context, playing, _) {
                return IconButton.filled(
                  tooltip: playing ? 'Pause' : 'Play',
                  style: IconButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                    foregroundColor: AppTheme.onAccent,
                    minimumSize: const Size(34, 34),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: widget.previewEngine.togglePlayPause,
                  icon: Icon(
                    playing ? Icons.pause : Icons.play_arrow,
                    size: 19,
                  ),
                );
              },
            ),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  IconButton(
                    tooltip: 'Save snapshot PNG',
                    visualDensity: VisualDensity.compact,
                    onPressed: project.videoClips.isEmpty
                        ? null
                        : () => widget.controller.saveSnapshotAtPlayhead(
                              widget.previewEngine.playheadMs.value,
                            ),
                    icon: const Icon(
                      Icons.camera_alt_outlined,
                      size: 18,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  _PreviewMuteButton(previewEngine: widget.previewEngine),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: <Widget>[
          ValueListenableBuilder<int>(
            valueListenable: widget.previewEngine.playheadMs,
            builder: (context, ms, _) {
              return Text(
                '${TimecodeFormatter.formatTimecode(ms)} / ${TimecodeFormatter.formatTimecode(totalMs)}',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              );
            },
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Jump to start',
            visualDensity: VisualDensity.compact,
            onPressed: () => widget.previewEngine.seekTo(0, exact: true),
            icon: const Icon(
              Icons.skip_previous_outlined,
              size: 20,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(width: 6),
          ValueListenableBuilder<bool>(
            valueListenable: widget.previewEngine.isPlaying,
            builder: (context, playing, _) {
              return IconButton.filled(
                tooltip: playing ? 'Pause (Space)' : 'Play (Space)',
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.accent,
                  foregroundColor: AppTheme.onAccent,
                  minimumSize: const Size(34, 34),
                  padding: EdgeInsets.zero,
                ),
                onPressed: widget.previewEngine.togglePlayPause,
                icon: Icon(
                  playing ? Icons.pause : Icons.play_arrow,
                  size: 19,
                ),
              );
            },
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Jump to end',
            visualDensity: VisualDensity.compact,
            onPressed: () => widget.previewEngine.seekTo(totalMs, exact: true),
            icon: const Icon(
              Icons.skip_next_outlined,
              size: 20,
              color: AppTheme.textPrimary,
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Save snapshot PNG',
            visualDensity: VisualDensity.compact,
            onPressed: project.videoClips.isEmpty
                ? null
                : () => widget.controller.saveSnapshotAtPlayhead(
                      widget.previewEngine.playheadMs.value,
                    ),
            icon: const Icon(
              Icons.camera_alt_outlined,
              size: 18,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(width: 4),
          _PreviewMuteButton(previewEngine: widget.previewEngine),
        ],
      ),
    );
  }
}

class _PreviewCornerHandle extends StatelessWidget {
  const _PreviewCornerHandle({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final VoidCallback? onPanEnd;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onPanStart: onPanStart,
        onPanUpdate: onPanUpdate,
        onPanEnd: onPanEnd != null ? (_) => onPanEnd!() : null,
        onPanCancel: onPanEnd,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: AppTheme.surface,
            shape: BoxShape.circle,
            border: Border.all(color: AppTheme.accent, width: 1),
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x88000000),
                blurRadius: 4,
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 14,
            color: AppTheme.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _PreviewMuteButton extends StatefulWidget {
  const _PreviewMuteButton({required this.previewEngine});

  final PreviewEngine previewEngine;

  @override
  State<_PreviewMuteButton> createState() => _PreviewMuteButtonState();
}

class _PreviewMuteButtonState extends State<_PreviewMuteButton> {
  @override
  Widget build(BuildContext context) {
    final muted = widget.previewEngine.previewMuted;
    return IconButton(
      tooltip: muted ? 'Unmute preview output' : 'Mute preview output',
      visualDensity: VisualDensity.compact,
      onPressed: () {
        setState(() {
          widget.previewEngine.setPreviewMuted(!muted);
        });
      },
      icon: Icon(
        muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
        size: 18,
        color: muted ? AppTheme.textPrimary : AppTheme.textSecondary,
      ),
    );
  }
}

class _NormalizedCropClipper extends CustomClipper<Rect> {
  const _NormalizedCropClipper(this.transform);
  final ClipTransform transform;

  @override
  Rect getClip(Size size) {
    final l = size.width * transform.cropLeft;
    final t = size.height * transform.cropTop;
    final r = size.width * (1.0 - transform.cropRight);
    final b = size.height * (1.0 - transform.cropBottom);
    return Rect.fromLTRB(l, t, r > l ? r : l + 1, b > t ? b : t + 1);
  }

  @override
  bool shouldReclip(covariant _NormalizedCropClipper oldClipper) =>
      oldClipper.transform != transform;
}

/// Lightweight GPU/Skia render-object layer applying true [BlendMode]
/// compositing (`saveLayer`) to a Picture-in-Picture overlay widget.
class BlendModeLayer extends SingleChildRenderObjectWidget {
  const BlendModeLayer({
    super.key,
    required this.blendMode,
    this.opacity = 1.0,
    super.child,
  });

  final BlendMode blendMode;
  final double opacity;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return RenderBlendModeLayer(blendMode, opacity);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderBlendModeLayer renderObject,
  ) {
    renderObject
      ..blendMode = blendMode
      ..opacity = opacity;
  }
}

class RenderBlendModeLayer extends RenderProxyBox {
  RenderBlendModeLayer(this._blendMode, this._opacity);

  BlendMode _blendMode;
  double _opacity;

  set blendMode(BlendMode value) {
    if (_blendMode == value) return;
    _blendMode = value;
    markNeedsPaint();
  }

  set opacity(double value) {
    if (_opacity == value) return;
    _opacity = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || _opacity <= 0.0) return;
    final paint = Paint()
      ..blendMode = _blendMode
      ..color = Color.fromRGBO(255, 255, 255, _opacity.clamp(0.0, 1.0));
    context.canvas.saveLayer(offset & size, paint);
    context.paintChild(child!, offset);
    context.canvas.restore();
  }
}

BlendMode? _overlayToFlutterBlendMode(OverlayBlendMode mode) {
  return switch (mode) {
    OverlayBlendMode.normal => null,
    OverlayBlendMode.screen => BlendMode.screen,
    OverlayBlendMode.add => BlendMode.plus,
    OverlayBlendMode.multiply => BlendMode.multiply,
    OverlayBlendMode.overlay => BlendMode.overlay,
    OverlayBlendMode.lighten => BlendMode.lighten,
    OverlayBlendMode.darken => BlendMode.darken,
  };
}

/// Dual blend mode when blending the cached video backdrop (`src`) over a
/// composited [TextureLayer] overlay video (`dst`) via [BackdropFilter].
BlendMode? _overlayToBackdropDualBlendMode(OverlayBlendMode mode) {
  return switch (mode) {
    OverlayBlendMode.normal => null,
    OverlayBlendMode.screen => BlendMode.screen,
    OverlayBlendMode.add => BlendMode.plus,
    OverlayBlendMode.multiply => BlendMode.multiply,
    OverlayBlendMode.overlay => BlendMode.hardLight,
    OverlayBlendMode.lighten => BlendMode.lighten,
    OverlayBlendMode.darken => BlendMode.darken,
  };
}

class _InteractivePipOverlay extends StatelessWidget {
  const _InteractivePipOverlay({
    required this.clip,
    required this.asset,
    required this.playheadMs,
    required this.previewEngine,
    required this.chromaProgram,
    required this.backdropKey,
    required this.identityFilter,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.selected,
    required this.onTap,
    required this.onSelectedPointerDown,
    required this.onQuickMoveStart,
    required this.onQuickMoveDelta,
    required this.onQuickMoveEnd,
    required this.onDelete,
    required this.onCornerHandleStart,
    required this.onCornerHandleUpdate,
    required this.onCornerHandleEnd,
  });

  static const double _handlePad = 14;

  final OverlayClip clip;
  final MediaAsset asset;
  final int playheadMs;
  final PreviewEngine previewEngine;
  final ui.FragmentProgram? chromaProgram;
  final BackdropKey backdropKey;
  final ui.ImageFilter identityFilter;
  final double canvasWidth;
  final double canvasHeight;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onSelectedPointerDown;
  final VoidCallback onQuickMoveStart;
  final void Function(double dx, double dy) onQuickMoveDelta;
  final VoidCallback onQuickMoveEnd;
  final VoidCallback onDelete;
  final GestureDragStartCallback onCornerHandleStart;
  final GestureDragUpdateCallback onCornerHandleUpdate;
  final VoidCallback onCornerHandleEnd;

  @override
  Widget build(BuildContext context) {
    final localMs =
        (playheadMs - clip.timelineStartMs).clamp(0, clip.timelineDurationMs);
    final kf = KeyframeEvaluator.evaluate(
      clip.keyframes,
      localMs,
      fallback: EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: 0.0,
        opacity: clip.opacity,
      ),
    );
    final effectivePosX =
        clip.keyframes.isNotEmpty ? kf.positionX : clip.positionX;
    final effectivePosY =
        clip.keyframes.isNotEmpty ? kf.positionY : clip.positionY;
    final effectiveScale =
        (clip.scale * (clip.keyframes.isNotEmpty ? kf.scale : 1.0))
            .clamp(0.08, 2.0);
    final effectiveOpacity =
        (clip.keyframes.isNotEmpty ? kf.opacity : clip.opacity).clamp(0.0, 1.0);
    final totalRotDeg = clip.transform.totalRotationDeg +
        (clip.keyframes.isNotEmpty ? kf.rotationDeg : 0.0);

    final pipW = (canvasWidth * effectiveScale).clamp(24.0, canvasWidth * 1.5);
    final aspect = (asset.width != null &&
            asset.height != null &&
            asset.height! > 0)
        ? asset.width! / asset.height!
        : (16 / 9);
    final pipH = (pipW / aspect).clamp(18.0, canvasHeight * 1.5);
    final pad = selected ? _handlePad : 0.0;
    final left = (effectivePosX * canvasWidth) - (pipW / 2) - pad;
    final top = (effectivePosY * canvasHeight) - (pipH / 2) - pad;

    Widget media = asset.type == MediaAssetType.image
        ? Image.file(
            File(asset.path),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : previewEngine.buildOverlayVideoSurface(clip.id, fit: BoxFit.contain);

    if (clip.transform.hasCrop) {
      media = ClipRect(
        clipper: _NormalizedCropClipper(clip.transform),
        child: media,
      );
    }
    if (clip.transform.flipHorizontal || clip.transform.flipVertical) {
      media = Transform.scale(
        scaleX: clip.transform.flipHorizontal ? -1.0 : 1.0,
        scaleY: clip.transform.flipVertical ? -1.0 : 1.0,
        child: media,
      );
    }
    if (clip.colorAdjustments.hasColorMatrixAdjustments) {
      media = ColorFiltered(
        colorFilter: ColorFilter.matrix(clip.colorAdjustments.toColorMatrix()),
        child: media,
      );
    }
    if (clip.colorAdjustments.vignette >= 0.001) {
      final vigAlpha =
          (clip.colorAdjustments.vignette * 0.78).clamp(0.0, 0.85);
      media = Stack(
        fit: StackFit.expand,
        children: <Widget>[
          media,
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 0.85,
                  stops: const <double>[0.42, 1.0],
                  colors: <Color>[
                    const Color(0x00000000),
                    Color.fromRGBO(0, 0, 0, vigAlpha),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (clip.chromaKeyEnabled &&
        chromaProgram != null &&
        ui.ImageFilter.isShaderFilterSupported) {
      try {
        final shader = chromaProgram!.fragmentShader();
        final argb = clip.chromaKeyColorArgb;
        final r = ((argb >> 16) & 0xFF) / 255.0;
        final g = ((argb >> 8) & 0xFF) / 255.0;
        final b = (argb & 0xFF) / 255.0;
        // Uniforms 0,1 = uSize (auto-set by engine); 2..4 = uKeyColor; 5 = uSimilarity; 6 = uBlend.
        shader.setFloat(2, r);
        shader.setFloat(3, g);
        shader.setFloat(4, b);
        shader.setFloat(5, clip.chromaKeySimilarity);
        shader.setFloat(6, clip.chromaKeyBlend);
        media = ImageFiltered(
          imageFilter: ui.ImageFilter.shader(shader),
          child: media,
        );
      } catch (_) {
        // Graceful fallback if shader invocation fails on an older GPU.
      }
    }
    if (clip.visualEffects.hasAny) {
      media = VisualEffectsPreviewComposer.wrap(
        child: media,
        effects: clip.visualEffects,
        referenceHeightPx: canvasHeight,
      );
    }
    final radiusPx =
        clip.hasCornerMask ? math.min(pipW, pipH) * clip.cornerRadiusRatio : 0.0;
    final flutterBlend = _overlayToFlutterBlendMode(clip.blendMode);

    Widget compositedMedia;
    if (flutterBlend != null && asset.type == MediaAssetType.video) {
      // Video overlays paint a composited TextureLayer, so blend the cached
      // underlying video backdrop over the clipped overlay surface via GPU
      // BackdropFilter using the exact dual blend mode.
      final dualMode = _overlayToBackdropDualBlendMode(clip.blendMode)!;
      Widget blendedStack = Stack(
        fit: StackFit.expand,
        children: <Widget>[
          media,
          Positioned.fill(
            child: IgnorePointer(
              child: BackdropFilter(
                backdropGroupKey: backdropKey,
                filter: identityFilter,
                blendMode: dualMode,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
      );
      blendedStack = radiusPx > 0
          ? ClipRRect(
              borderRadius: BorderRadius.circular(radiusPx),
              child: blendedStack,
            )
          : ClipRect(child: blendedStack);
      compositedMedia = Opacity(
        opacity: effectiveOpacity,
        child: blendedStack,
      );
    } else {
      if (radiusPx > 0) {
        media = ClipRRect(
          borderRadius: BorderRadius.circular(radiusPx),
          child: media,
        );
      }
      compositedMedia = flutterBlend != null
          ? BlendModeLayer(
              blendMode: flutterBlend,
              opacity: effectiveOpacity,
              child: media,
            )
          : Opacity(
              opacity: effectiveOpacity,
              child: media,
            );
    }

    final innerBox = Container(
      decoration: BoxDecoration(
        border: selected
            ? Border.all(color: AppTheme.accent, width: 1.5)
            : null,
      ),
      child: compositedMedia,
    );

    final interactiveInner = selected
        ? Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => onSelectedPointerDown(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: innerBox,
              ),
            ),
          )
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            onPanStart: (_) => onQuickMoveStart(),
            onPanUpdate: (d) => onQuickMoveDelta(d.delta.dx, d.delta.dy),
            onPanEnd: (_) => onQuickMoveEnd(),
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: innerBox,
            ),
          );

    return Positioned(
      left: left,
      top: top,
      width: pipW + pad * 2,
      height: pipH + pad * 2,
      child: Transform.rotate(
        angle: totalRotDeg * math.pi / 180.0,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            Positioned(
              left: pad,
              top: pad,
              width: pipW,
              height: pipH,
              child: interactiveInner,
            ),
            if (selected) ...<Widget>[
              Positioned(
                left: 0,
                top: 0,
                child: _PreviewCornerHandle(
                  icon: Icons.close,
                  tooltip: 'Delete overlay',
                  onTap: onDelete,
                ),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: _PreviewCornerHandle(
                  icon: Icons.open_in_full,
                  tooltip: 'Resize & rotate',
                  onPanStart: onCornerHandleStart,
                  onPanUpdate: onCornerHandleUpdate,
                  onPanEnd: onCornerHandleEnd,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InteractiveTextOverlay extends StatelessWidget {
  const _InteractiveTextOverlay({
    required this.clip,
    required this.playheadMs,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.selected,
    required this.isSubtitle,
    required this.onTap,
    required this.onSelectedPointerDown,
    required this.onQuickMoveStart,
    required this.onQuickMoveDelta,
    required this.onQuickMoveEnd,
    required this.onDelete,
    this.onEditText,
    required this.onCornerHandleStart,
    required this.onCornerHandleUpdate,
    required this.onCornerHandleEnd,
  });

  static const double _handlePad = 14;

  final TextClip clip;
  final int playheadMs;
  final double canvasWidth;
  final double canvasHeight;
  final bool selected;
  final bool isSubtitle;
  final VoidCallback onTap;
  final VoidCallback onSelectedPointerDown;
  final VoidCallback onQuickMoveStart;
  final void Function(double dx, double dy) onQuickMoveDelta;
  final VoidCallback onQuickMoveEnd;
  final VoidCallback onDelete;
  final VoidCallback? onEditText;
  final GestureDragStartCallback onCornerHandleStart;
  final GestureDragUpdateCallback onCornerHandleUpdate;
  final VoidCallback onCornerHandleEnd;

  @override
  Widget build(BuildContext context) {
    final localMs =
        (playheadMs - clip.timelineStartMs).clamp(0, clip.durationMs);
    final hasKfs = clip.keyframes.isNotEmpty;
    final kf = KeyframeEvaluator.evaluate(
      clip.keyframes,
      localMs,
      fallback: EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: clip.rotationDeg,
        opacity: 1.0,
      ),
    );

    final posX = hasKfs ? kf.positionX : clip.positionX;
    final anim = clip.evaluateAnimation(localMs);
    final posY = (hasKfs ? kf.positionY : clip.positionY) +
        (hasKfs ? 0.0 : anim.offsetYFraction);
    final scale = ((hasKfs ? kf.scale : 1.0) * (hasKfs ? 1.0 : anim.scale))
        .clamp(0.1, 4.0);
    final rotDeg = hasKfs ? kf.rotationDeg : clip.rotationDeg;
    final rotRad = rotDeg * math.pi / 180.0;
    final opacity =
        ((hasKfs ? kf.opacity : 1.0) * (hasKfs ? 1.0 : anim.opacity))
            .clamp(0.0, 1.0);

    final fontSize =
        TextOverlayStyleHelper.fontSizeForHeight(clip, canvasHeight);
    final padding = TextOverlayStyleHelper.boxPaddingForFont(fontSize);
    final radius = TextOverlayStyleHelper.boxRadiusForFont(fontSize);
    final align = TextOverlayStyleHelper.toTextAlign(clip.alignment);
    final direction = TextOverlayStyleHelper.toTextDirection(clip);
    final strokeW = TextOverlayStyleHelper.strokeWidthForFont(clip, fontSize);

    final textWidget = strokeW > 0.01
        ? Stack(
            children: <Widget>[
              Text(
                clip.text,
                textAlign: align,
                textDirection: direction,
                style: TextOverlayStyleHelper.buildStrokeStyle(clip, fontSize),
              ),
              Text(
                clip.text,
                textAlign: align,
                textDirection: direction,
                style: TextOverlayStyleHelper.buildFillStyle(clip, fontSize),
              ),
            ],
          )
        : Text(
            clip.text,
            textAlign: align,
            textDirection: direction,
            style: TextOverlayStyleHelper.buildFillStyle(clip, fontSize),
          );

    final styledBox = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: canvasWidth * 0.88),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: clip.hasBackgroundBox
              ? Color(clip.boxColorArgb).withValues(
                  alpha: clip.boxOpacity.clamp(0.0, 1.0),
                )
              : Colors.transparent,
          borderRadius: BorderRadius.circular(radius),
          border: selected
              ? Border.all(color: AppTheme.accent, width: 1.5)
              : null,
        ),
        child: textWidget,
      ),
    );

    final body = selected
        ? Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => onSelectedPointerDown(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: styledBox,
              ),
            ),
          )
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            onPanStart: isSubtitle ? null : (_) => onQuickMoveStart(),
            onPanUpdate: isSubtitle
                ? null
                : (d) => onQuickMoveDelta(d.delta.dx, d.delta.dy),
            onPanEnd: isSubtitle ? null : (_) => onQuickMoveEnd(),
            child: MouseRegion(
              cursor:
                  isSubtitle ? SystemMouseCursors.click : SystemMouseCursors.move,
              child: styledBox,
            ),
          );

    final content = selected
        ? Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(_handlePad),
                child: body,
              ),
              Positioned(
                left: 0,
                top: 0,
                child: _PreviewCornerHandle(
                  icon: Icons.close,
                  tooltip: 'Delete',
                  onTap: onDelete,
                ),
              ),
              if (!isSubtitle) ...<Widget>[
                Positioned(
                  right: 0,
                  top: 0,
                  child: _PreviewCornerHandle(
                    icon: Icons.edit_outlined,
                    tooltip: 'Edit text',
                    onTap: onEditText ?? onTap,
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: _PreviewCornerHandle(
                    icon: Icons.open_in_full,
                    tooltip: 'Resize & rotate',
                    onPanStart: onCornerHandleStart,
                    onPanUpdate: onCornerHandleUpdate,
                    onPanEnd: onCornerHandleEnd,
                  ),
                ),
              ],
            ],
          )
        : body;

    return CustomSingleChildLayout(
      delegate: _CenterAnchoredTextLayoutDelegate(
        posX: posX,
        posY: posY,
        handlePad: selected ? _handlePad : 0.0,
        clampToCanvas: !clip.needsAnimatedExport,
      ),
      child: Opacity(
        opacity: opacity,
        child: Transform.rotate(
          angle: rotRad,
          child: Transform.scale(
            scale: scale,
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Positions a text overlay box by its exact visual center `(posX * W, posY * H)`,
/// matching [TextOverlayRasterizer] and FFmpeg `overlay=x='W*px-w/2':y='H*py-h/2'`
/// pixel-for-pixel while compensating for [handlePad] so selection causes zero jump.
class _CenterAnchoredTextLayoutDelegate extends SingleChildLayoutDelegate {
  const _CenterAnchoredTextLayoutDelegate({
    required this.posX,
    required this.posY,
    required this.handlePad,
    required this.clampToCanvas,
  });

  final double posX;
  final double posY;
  final double handlePad;
  final bool clampToCanvas;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      const BoxConstraints();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final boxW = math.max(0.0, childSize.width - handlePad * 2);
    final boxH = math.max(0.0, childSize.height - handlePad * 2);
    var left = (posX * size.width) - (boxW / 2);
    var top = (posY * size.height) - (boxH / 2);
    if (clampToCanvas) {
      left = left.clamp(0.0, math.max(0.0, size.width - boxW));
      top = top.clamp(0.0, math.max(0.0, size.height - boxH));
    }
    return Offset(left - handlePad, top - handlePad);
  }

  @override
  bool shouldRelayout(covariant _CenterAnchoredTextLayoutDelegate old) =>
      old.posX != posX ||
      old.posY != posY ||
      old.handlePad != handlePad ||
      old.clampToCanvas != clampToCanvas;
}
