import 'dart:math' as math;

import '../../core/constants/editor_constants.dart';
import 'color_adjustments.dart';
import 'visual_effects.dart';

/// Evaluated deterministic camera shake sample for a single timeline timestamp.
class EvaluatedCameraShake {
  const EvaluatedCameraShake({
    this.offsetXNorm = 0.0,
    this.offsetYNorm = 0.0,
    this.rotationRad = 0.0,
    this.overscanScale = 1.0,
  });

  static const EvaluatedCameraShake none = EvaluatedCameraShake();

  /// Horizontal shift as a fraction of canvas width (positive = shift right).
  final double offsetXNorm;

  /// Vertical shift as a fraction of canvas height (positive = shift down).
  final double offsetYNorm;

  /// Clockwise rotation in radians.
  final double rotationRad;

  /// Overscan scale factor (`>= 1.0`) preventing black border exposure.
  final double overscanScale;

  bool get isIdentity =>
      offsetXNorm.abs() < 1e-5 &&
      offsetYNorm.abs() < 1e-5 &&
      rotationRad.abs() < 1e-5 &&
      (overscanScale - 1.0).abs() < 1e-4;
}

/// Non-destructive Adjustment Layer placed on the dedicated Desktop Pro
/// `Adjustment` track above Video & Overlays (below top-level Text & Subtitles).
///
/// Applies global color grading (including `.cube` LUT, temperature, vignette,
/// sharpen) and deterministic organic Camera Shake across all underlying clips
/// spanning `[timelineStartMs, timelineEndMs]`.
class AdjustmentClip {
  const AdjustmentClip({
    required this.id,
    required this.timelineStartMs,
    required this.durationMs,
    this.name = 'Adjustment Layer',
    this.opacity = 1.0,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.visualEffects = VisualEffects.none,
    this.shakeIntensity = 0.0,
    this.shakeFrequencyHz = 6.0,
    this.shakeRotationDeg = 0.0,
  });

  static const double minShakeIntensity = 0.0;
  static const double maxShakeIntensity = 1.0;
  static const double minShakeFrequencyHz = 1.0;
  static const double maxShakeFrequencyHz = 20.0;
  static const double minShakeRotationDeg = 0.0;
  static const double maxShakeRotationDeg = 5.0;

  /// Normalized translation amplitude per 1.0 shake intensity (`4.5%` of axis).
  static const double maxTranslationNorm = 0.045;

  final String id;
  final int timelineStartMs;
  final int durationMs;
  final String name;

  /// Overall strength/opacity (`0.0..1.0`).
  final double opacity;

  /// Full grading + `.cube` LUT + vignette + sharpen.
  final ColorAdjustments colorAdjustments;

  /// Visual effects (Gaussian Blur, Glow/Bloom, RGB Split).
  final VisualEffects visualEffects;

  /// Camera shake translation intensity (`0.0..1.0`).
  final double shakeIntensity;

  /// Camera shake oscillation frequency (`1.0..20.0 Hz`).
  final double shakeFrequencyHz;

  /// Camera shake rotational sway amplitude (`0.0..5.0°`).
  final double shakeRotationDeg;

  int get timelineEndMs => timelineStartMs + durationMs;

  bool get hasShake =>
      opacity > 0.001 &&
      (shakeIntensity > 0.001 || shakeRotationDeg > 0.01);

  bool get hasColorGrading =>
      opacity > 0.001 && !colorAdjustments.isNeutral;

  bool get hasVisualEffects =>
      opacity > 0.001 && visualEffects.hasAny;

  bool get hasEffects => hasColorGrading || hasVisualEffects || hasShake;

  VisualEffects get effectiveVisualEffects =>
      visualEffects.scaledBy(opacity);

  double get effectiveShakeIntensity =>
      (shakeIntensity * opacity).clamp(minShakeIntensity, maxShakeIntensity);

  double get effectiveShakeRotationDeg =>
      (shakeRotationDeg * opacity).clamp(minShakeRotationDeg, maxShakeRotationDeg);

  double get clampedFrequencyHz =>
      shakeFrequencyHz.clamp(minShakeFrequencyHz, maxShakeFrequencyHz);

  /// Auto-overscan factor ensuring rotated/translated edges never reveal
  /// black borders across 16:9, 9:16, 4:3, and 1:1 frames.
  double get overscanScale {
    if (!hasShake) return 1.0;
    return 1.0 +
        (2.0 * maxTranslationNorm * effectiveShakeIntensity) +
        (effectiveShakeRotationDeg * 0.036);
  }

  /// Deterministic multi-harmonic camera shake at global timeline timestamp
  /// [timelineMs]. Uses the exact same formula emitted to FFmpeg Export.
  EvaluatedCameraShake evaluateShakeAtTimelineMs(int timelineMs) {
    if (!hasShake) return EvaluatedCameraShake.none;
    final t = (timelineMs < 0 ? 0 : timelineMs) / 1000.0;
    final f = clampedFrequencyHz;
    final amp = maxTranslationNorm * effectiveShakeIntensity;
    final dxRaw = amp *
        (0.65 * math.sin(2.0 * math.pi * f * t) +
            0.35 * math.sin(2.0 * math.pi * f * 1.73 * t + 1.1));
    final dyRaw = amp *
        (0.65 * math.cos(2.0 * math.pi * f * 1.19 * t + 0.5) +
            0.35 * math.sin(2.0 * math.pi * f * 2.11 * t + 2.3));
    final rotRaw = (effectiveShakeRotationDeg * math.pi / 180.0) *
        (0.70 * math.sin(2.0 * math.pi * f * 0.83 * t + 0.7) +
            0.30 * math.cos(2.0 * math.pi * f * 1.61 * t));
    final safeOverscan = overscanScale.isFinite ? overscanScale.clamp(1.0, 2.0) : 1.0;
    return EvaluatedCameraShake(
      offsetXNorm: dxRaw.isFinite ? dxRaw.clamp(-0.25, 0.25) : 0.0,
      offsetYNorm: dyRaw.isFinite ? dyRaw.clamp(-0.25, 0.25) : 0.0,
      rotationRad: rotRaw.isFinite ? rotRaw.clamp(-0.5, 0.5) : 0.0,
      overscanScale: safeOverscan,
    );
  }

  /// Scales [colorAdjustments] linearly by [opacity] for smooth live preview
  /// blending on top of underlying clips.
  ColorAdjustments get effectivePreviewColorAdjustments {
    if (opacity >= 0.999) return colorAdjustments;
    if (opacity <= 0.001) return ColorAdjustments.neutral;
    final k = opacity.clamp(0.0, 1.0);
    return ColorAdjustments(
      brightness: colorAdjustments.brightness * k,
      contrast: 1.0 + (colorAdjustments.contrast - 1.0) * k,
      saturation: 1.0 + (colorAdjustments.saturation - 1.0) * k,
      exposure: colorAdjustments.exposure * k,
      temperature: colorAdjustments.temperature * k,
      vignette: colorAdjustments.vignette * k,
      sharpen: colorAdjustments.sharpen * k,
      lutPath: colorAdjustments.lutPath,
    );
  }

  AdjustmentClip copyWith({
    String? id,
    int? timelineStartMs,
    int? durationMs,
    String? name,
    double? opacity,
    ColorAdjustments? colorAdjustments,
    VisualEffects? visualEffects,
    double? shakeIntensity,
    double? shakeFrequencyHz,
    double? shakeRotationDeg,
  }) {
    final safeStart = (timelineStartMs ?? this.timelineStartMs) < 0
        ? 0
        : (timelineStartMs ?? this.timelineStartMs);
    final safeDur = (durationMs ?? this.durationMs)
        .clamp(EditorConstants.minClipDurationMs, 3600000);
    return AdjustmentClip(
      id: id ?? this.id,
      timelineStartMs: safeStart,
      durationMs: safeDur,
      name: name ?? this.name,
      opacity: (opacity ?? this.opacity).clamp(0.0, 1.0),
      colorAdjustments: colorAdjustments ?? this.colorAdjustments,
      visualEffects: visualEffects ?? this.visualEffects,
      shakeIntensity: (shakeIntensity ?? this.shakeIntensity)
          .clamp(minShakeIntensity, maxShakeIntensity),
      shakeFrequencyHz: (shakeFrequencyHz ?? this.shakeFrequencyHz)
          .clamp(minShakeFrequencyHz, maxShakeFrequencyHz),
      shakeRotationDeg: (shakeRotationDeg ?? this.shakeRotationDeg)
          .clamp(minShakeRotationDeg, maxShakeRotationDeg),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'timelineStartMs': timelineStartMs,
        'durationMs': durationMs,
        'name': name,
        'opacity': opacity,
        'colorAdjustments': colorAdjustments.toJson(),
        if (visualEffects.hasAny) 'visualEffects': visualEffects.toJson(),
        'shakeIntensity': shakeIntensity,
        'shakeFrequencyHz': shakeFrequencyHz,
        'shakeRotationDeg': shakeRotationDeg,
      };

  factory AdjustmentClip.fromJson(Map<String, dynamic> json) {
    final startMs = (json['timelineStartMs'] as num?)?.round() ?? 0;
    final rawDuration = (json['durationMs'] as num?)?.round();
    final rawEnd = (json['timelineEndMs'] as num?)?.round();
    final resolvedDuration = rawDuration ??
        (rawEnd != null ? (rawEnd - startMs) : EditorConstants.defaultTextDurationMs);
    return AdjustmentClip(
      id: json['id'] as String,
      timelineStartMs: startMs < 0 ? 0 : startMs,
      durationMs:
          resolvedDuration.clamp(EditorConstants.minClipDurationMs, 3600000),
      name: json['name'] as String? ?? 'Adjustment Layer',
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
      colorAdjustments: ColorAdjustments.fromJson(
        json['colorAdjustments'] as Map<String, dynamic>?,
      ),
      visualEffects: VisualEffects.fromJson(
        json['visualEffects'] as Map<String, dynamic>?,
      ),
      shakeIntensity: ((json['shakeIntensity'] as num?)?.toDouble() ?? 0.0)
          .clamp(minShakeIntensity, maxShakeIntensity),
      shakeFrequencyHz:
          ((json['shakeFrequencyHz'] as num?)?.toDouble() ?? 6.0)
              .clamp(minShakeFrequencyHz, maxShakeFrequencyHz),
      shakeRotationDeg:
          ((json['shakeRotationDeg'] as num?)?.toDouble() ?? 0.0)
              .clamp(minShakeRotationDeg, maxShakeRotationDeg),
    );
  }
}
