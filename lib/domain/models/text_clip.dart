import 'dart:math' as math;

import '../../core/constants/editor_constants.dart';
import 'transform_keyframe.dart';

enum OverlayTextAlign {
  left,
  center,
  right;

  static OverlayTextAlign fromName(String? value) {
    for (final align in values) {
      if (align.name == value) return align;
    }
    return OverlayTextAlign.center;
  }
}

/// Clean entrance / exit animations for text overlays.
enum TextAnimationType {
  none(label: 'None'),
  fade(label: 'Fade'),
  slideUp(label: 'Slide Up'),
  slideDown(label: 'Slide Down'),
  scalePop(label: 'Scale Pop');

  const TextAnimationType({required this.label});

  final String label;

  static TextAnimationType fromName(String? value) {
    for (final t in values) {
      if (t.name == value) return t;
    }
    return TextAnimationType.none;
  }
}

/// Evaluated text animation multipliers applied identically in preview & export.
class EvaluatedTextAnimation {
  const EvaluatedTextAnimation({
    this.opacity = 1.0,
    this.offsetYFraction = 0.0,
    this.scale = 1.0,
  });

  final double opacity;
  final double offsetYFraction;
  final double scale;
}

/// Detects RTL scripts (Kurdish Sorani, Arabic, Persian, Hebrew) accurately
/// from Unicode ranges so directionality works automatically offline.
bool containsRtlCharacters(String text) {
  return RegExp(r'[\u0591-\u07FF\uFB1D-\uFDFD\uFE70-\uFEFC]').hasMatch(text);
}

/// Overlay text clip placed freely on the Text track with full RTL/bidi
/// Kurdish Sorani, Arabic, Persian, and custom font support.
class TextClip {
  const TextClip({
    required this.id,
    required this.timelineStartMs,
    required this.durationMs,
    required this.text,
    this.fontFamily = 'Inter',
    this.fontSizeRatio = EditorConstants.defaultFontSizeRatio,
    this.textColorArgb = 0xFFFFFFFF,
    this.hasBackgroundBox = true,
    this.boxColorArgb = 0xFF09090B,
    this.boxOpacity = 0.72,
    this.strokeColorArgb = 0xFF000000,
    this.strokeWidthRatio = 0.0,
    this.hasShadow = true,
    this.shadowOpacity = 0.75,
    this.lineSpacing = 1.25,
    this.letterSpacing = 0.0,
    this.isRtl,
    this.positionX = 0.5,
    this.positionY = 0.82,
    this.rotationDeg = 0.0,
    this.alignment = OverlayTextAlign.center,
    this.bold = true,
    this.enterAnimation = TextAnimationType.none,
    this.exitAnimation = TextAnimationType.none,
    this.animationDurationMs = 400,
    this.keyframes = const <TransformKeyframe>[],
  });

  final String id;
  final int timelineStartMs;
  final int durationMs;
  final String text;
  final String fontFamily;
  final double fontSizeRatio;
  final int textColorArgb;
  final bool hasBackgroundBox;
  final int boxColorArgb;
  final double boxOpacity;
  final int strokeColorArgb;
  final double strokeWidthRatio;
  final bool hasShadow;
  final double shadowOpacity;
  final double lineSpacing;
  final double letterSpacing;

  /// `null` = auto-detect from text characters (Kurdish Sorani/Arabic/Persian).
  final bool? isRtl;

  final double positionX;
  final double positionY;
  final double rotationDeg;
  final OverlayTextAlign alignment;
  final bool bold;
  final TextAnimationType enterAnimation;
  final TextAnimationType exitAnimation;
  final int animationDurationMs;
  final List<TransformKeyframe> keyframes;

  int get timelineEndMs => timelineStartMs + durationMs;

  bool get effectiveIsRtl => isRtl ?? containsRtlCharacters(text);

  bool get hasAnimation =>
      enterAnimation != TextAnimationType.none ||
      exitAnimation != TextAnimationType.none;

  bool get needsAnimatedExport => keyframes.isNotEmpty || hasAnimation;

  /// Evaluates entrance/exit animation state at [localMs] within clip.
  EvaluatedTextAnimation evaluateAnimation(int localMs) {
    if (!hasAnimation || durationMs <= 0) {
      return const EvaluatedTextAnimation();
    }
    final animDur = math.min(
      animationDurationMs.clamp(200, 1500),
      durationMs ~/ 2,
    );
    if (animDur <= 0) return const EvaluatedTextAnimation();

    var opacity = 1.0;
    var offsetY = 0.0;
    var scale = 1.0;

    if (enterAnimation != TextAnimationType.none && localMs < animDur) {
      final raw = (localMs / animDur).clamp(0.0, 1.0);
      final ease = 1.0 - math.pow(1.0 - raw, 3).toDouble();
      switch (enterAnimation) {
        case TextAnimationType.none:
          break;
        case TextAnimationType.fade:
          opacity *= ease;
        case TextAnimationType.slideUp:
          opacity *= ease;
          offsetY += (1.0 - ease) * 0.08;
        case TextAnimationType.slideDown:
          opacity *= ease;
          offsetY -= (1.0 - ease) * 0.08;
        case TextAnimationType.scalePop:
          opacity *= (raw * 1.4).clamp(0.0, 1.0);
          scale *= 0.65 + (0.35 * ease);
      }
    }

    if (exitAnimation != TextAnimationType.none &&
        localMs > durationMs - animDur) {
      final raw = ((durationMs - localMs) / animDur).clamp(0.0, 1.0);
      final ease = 1.0 - math.pow(1.0 - raw, 3).toDouble();
      switch (exitAnimation) {
        case TextAnimationType.none:
          break;
        case TextAnimationType.fade:
          opacity *= ease;
        case TextAnimationType.slideUp:
          opacity *= ease;
          offsetY -= (1.0 - ease) * 0.08;
        case TextAnimationType.slideDown:
          opacity *= ease;
          offsetY += (1.0 - ease) * 0.08;
        case TextAnimationType.scalePop:
          opacity *= (raw * 1.4).clamp(0.0, 1.0);
          scale *= 0.65 + (0.35 * ease);
      }
    }

    return EvaluatedTextAnimation(
      opacity: opacity.clamp(0.0, 1.0),
      offsetYFraction: offsetY,
      scale: scale.clamp(0.1, 3.0),
    );
  }

  /// Converts entrance/exit + keyframes into sampled keyframes for exact
  /// FFmpeg export parity.
  List<TransformKeyframe> toExportKeyframes() {
    if (keyframes.isNotEmpty) return keyframes;
    if (!hasAnimation || durationMs <= 0) return const <TransformKeyframe>[];

    final animDur = math.min(
      animationDurationMs.clamp(200, 1500),
      durationMs ~/ 2,
    );
    if (animDur <= 0) return const <TransformKeyframe>[];

    final points = <TransformKeyframe>[];
    // Start of enter
    final startAnim = evaluateAnimation(0);
    points.add(
      TransformKeyframe(
        id: 'ae0',
        timeOffsetMs: 0,
        scale: startAnim.scale,
        positionX: positionX,
        positionY: (positionY + startAnim.offsetYFraction).clamp(0.0, 1.0),
        rotationDeg: rotationDeg,
        opacity: startAnim.opacity,
        easing: KeyframeEasing.easeInOut,
      ),
    );
    if (enterAnimation != TextAnimationType.none) {
      points.add(
        TransformKeyframe(
          id: 'ae1',
          timeOffsetMs: animDur,
          scale: 1.0,
          positionX: positionX,
          positionY: positionY,
          rotationDeg: rotationDeg,
          opacity: 1.0,
        ),
      );
    }
    if (exitAnimation != TextAnimationType.none) {
      points.add(
        TransformKeyframe(
          id: 'ax0',
          timeOffsetMs: (durationMs - animDur).clamp(animDur, durationMs),
          scale: 1.0,
          positionX: positionX,
          positionY: positionY,
          rotationDeg: rotationDeg,
          opacity: 1.0,
          easing: KeyframeEasing.easeInOut,
        ),
      );
    }
    final endAnim = evaluateAnimation(durationMs);
    points.add(
      TransformKeyframe(
        id: 'ax1',
        timeOffsetMs: durationMs,
        scale: endAnim.scale,
        positionX: positionX,
        positionY: (positionY + endAnim.offsetYFraction).clamp(0.0, 1.0),
        rotationDeg: rotationDeg,
        opacity: endAnim.opacity,
      ),
    );
    return points;
  }

  TextClip copyWith({
    String? id,
    int? timelineStartMs,
    int? durationMs,
    String? text,
    String? fontFamily,
    double? fontSizeRatio,
    int? textColorArgb,
    bool? hasBackgroundBox,
    int? boxColorArgb,
    double? boxOpacity,
    int? strokeColorArgb,
    double? strokeWidthRatio,
    bool? hasShadow,
    double? shadowOpacity,
    double? lineSpacing,
    double? letterSpacing,
    bool? isRtl,
    bool clearIsRtl = false,
    double? positionX,
    double? positionY,
    double? rotationDeg,
    OverlayTextAlign? alignment,
    bool? bold,
    TextAnimationType? enterAnimation,
    TextAnimationType? exitAnimation,
    int? animationDurationMs,
    List<TransformKeyframe>? keyframes,
  }) {
    return TextClip(
      id: id ?? this.id,
      timelineStartMs: timelineStartMs ?? this.timelineStartMs,
      durationMs: durationMs ?? this.durationMs,
      text: text ?? this.text,
      fontFamily: fontFamily ?? this.fontFamily,
      fontSizeRatio: (fontSizeRatio ?? this.fontSizeRatio).clamp(
        EditorConstants.minFontSizeRatio,
        EditorConstants.maxFontSizeRatio,
      ),
      textColorArgb: textColorArgb ?? this.textColorArgb,
      hasBackgroundBox: hasBackgroundBox ?? this.hasBackgroundBox,
      boxColorArgb: boxColorArgb ?? this.boxColorArgb,
      boxOpacity: (boxOpacity ?? this.boxOpacity).clamp(0.0, 1.0),
      strokeColorArgb: strokeColorArgb ?? this.strokeColorArgb,
      strokeWidthRatio:
          (strokeWidthRatio ?? this.strokeWidthRatio).clamp(0.0, 0.15),
      hasShadow: hasShadow ?? this.hasShadow,
      shadowOpacity: (shadowOpacity ?? this.shadowOpacity).clamp(0.0, 1.0),
      lineSpacing: (lineSpacing ?? this.lineSpacing).clamp(0.8, 2.5),
      letterSpacing: (letterSpacing ?? this.letterSpacing).clamp(-2.0, 12.0),
      isRtl: clearIsRtl ? null : (isRtl ?? this.isRtl),
      positionX: (positionX ?? this.positionX).clamp(0.05, 0.95),
      positionY: (positionY ?? this.positionY).clamp(0.05, 0.95),
      rotationDeg: rotationDeg != null
          ? _normalizeAngleDeg(rotationDeg)
          : this.rotationDeg,
      alignment: alignment ?? this.alignment,
      bold: bold ?? this.bold,
      enterAnimation: enterAnimation ?? this.enterAnimation,
      exitAnimation: exitAnimation ?? this.exitAnimation,
      animationDurationMs:
          (animationDurationMs ?? this.animationDurationMs).clamp(200, 1500),
      keyframes: keyframes ?? this.keyframes,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'timelineStartMs': timelineStartMs,
        'durationMs': durationMs,
        'text': text,
        'fontFamily': fontFamily,
        'fontSizeRatio': fontSizeRatio,
        'textColorArgb': textColorArgb,
        'hasBackgroundBox': hasBackgroundBox,
        'boxColorArgb': boxColorArgb,
        'boxOpacity': boxOpacity,
        'strokeColorArgb': strokeColorArgb,
        'strokeWidthRatio': strokeWidthRatio,
        'hasShadow': hasShadow,
        'shadowOpacity': shadowOpacity,
        'lineSpacing': lineSpacing,
        'letterSpacing': letterSpacing,
        'isRtl': isRtl,
        'positionX': positionX,
        'positionY': positionY,
        'rotationDeg': rotationDeg,
        'alignment': alignment.name,
        'bold': bold,
        'enterAnimation': enterAnimation.name,
        'exitAnimation': exitAnimation.name,
        'animationDurationMs': animationDurationMs,
        'keyframes': keyframes.map((k) => k.toJson()).toList(),
      };

  factory TextClip.fromJson(Map<String, dynamic> json) => TextClip(
        id: json['id'] as String,
        timelineStartMs: (json['timelineStartMs'] as num?)?.round() ?? 0,
        durationMs: (json['durationMs'] as num?)?.round() ??
            EditorConstants.defaultTextDurationMs,
        text: json['text'] as String? ?? 'Text',
        fontFamily: json['fontFamily'] as String? ?? 'Inter',
        fontSizeRatio: ((json['fontSizeRatio'] as num?)?.toDouble() ??
                EditorConstants.defaultFontSizeRatio)
            .clamp(
          EditorConstants.minFontSizeRatio,
          EditorConstants.maxFontSizeRatio,
        ),
        textColorArgb: (json['textColorArgb'] as num?)?.round() ?? 0xFFFFFFFF,
        hasBackgroundBox: json['hasBackgroundBox'] as bool? ?? true,
        boxColorArgb: (json['boxColorArgb'] as num?)?.round() ?? 0xFF09090B,
        boxOpacity:
            ((json['boxOpacity'] as num?)?.toDouble() ?? 0.72).clamp(0.0, 1.0),
        strokeColorArgb: (json['strokeColorArgb'] as num?)?.round() ?? 0xFF000000,
        strokeWidthRatio: ((json['strokeWidthRatio'] as num?)?.toDouble() ?? 0.0)
            .clamp(0.0, 0.15),
        hasShadow: json['hasShadow'] as bool? ?? true,
        shadowOpacity: ((json['shadowOpacity'] as num?)?.toDouble() ?? 0.75)
            .clamp(0.0, 1.0),
        lineSpacing:
            ((json['lineSpacing'] as num?)?.toDouble() ?? 1.25).clamp(0.8, 2.5),
        letterSpacing: ((json['letterSpacing'] as num?)?.toDouble() ?? 0.0)
            .clamp(-2.0, 12.0),
        isRtl: json['isRtl'] as bool?,
        positionX:
            ((json['positionX'] as num?)?.toDouble() ?? 0.5).clamp(0.05, 0.95),
        positionY:
            ((json['positionY'] as num?)?.toDouble() ?? 0.82).clamp(0.05, 0.95),
        rotationDeg: _normalizeAngleDeg(
          (json['rotationDeg'] as num?)?.toDouble() ?? 0.0,
        ),
        alignment: OverlayTextAlign.fromName(json['alignment'] as String?),
        bold: json['bold'] as bool? ?? true,
        enterAnimation:
            TextAnimationType.fromName(json['enterAnimation'] as String?),
        exitAnimation:
            TextAnimationType.fromName(json['exitAnimation'] as String?),
        animationDurationMs:
            ((json['animationDurationMs'] as num?)?.round() ?? 400)
                .clamp(200, 1500),
        keyframes: (json['keyframes'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>()
            .map(TransformKeyframe.fromJson)
            .toList(),
      );

  static double _normalizeAngleDeg(double deg) {
    var a = deg % 360.0;
    if (a > 180.0) a -= 360.0;
    if (a <= -180.0) a += 360.0;
    return a.abs() < 0.0001 ? 0.0 : a;
  }
}
