import '../../core/constants/editor_constants.dart';
import 'clip_transform.dart';
import 'color_adjustments.dart';
import 'transform_keyframe.dart';
import 'visual_effects.dart';

/// Real-time & FFmpeg compositing blend modes for Picture-in-Picture overlays.
enum OverlayBlendMode {
  normal(label: 'Normal', ffmpegMode: null),
  screen(label: 'Screen', ffmpegMode: 'screen'),
  add(label: 'Add', ffmpegMode: 'addition'),
  multiply(label: 'Multiply', ffmpegMode: 'multiply'),
  overlay(label: 'Overlay', ffmpegMode: 'overlay'),
  lighten(label: 'Lighten', ffmpegMode: 'lighten'),
  darken(label: 'Darken', ffmpegMode: 'darken');

  const OverlayBlendMode({
    required this.label,
    required this.ffmpegMode,
  });

  final String label;
  final String? ffmpegMode;

  static OverlayBlendMode fromName(String? name) {
    for (final mode in values) {
      if (mode.name == name) return mode;
    }
    return OverlayBlendMode.normal;
  }
}

/// Secondary Picture-in-Picture video or image overlay clip placed freely
/// above the main Video track (below Text overlays).
class OverlayClip {
  const OverlayClip({
    required this.id,
    required this.assetId,
    required this.timelineStartMs,
    required this.sourceInMs,
    required this.sourceOutMs,
    this.speed = EditorConstants.defaultSpeed,
    this.positionX = 0.78,
    this.positionY = 0.24,
    this.scale = 0.34,
    this.opacity = 1.0,
    this.blendMode = OverlayBlendMode.normal,
    this.chromaKeyEnabled = false,
    this.chromaKeyColorArgb = 0xFF00FF00,
    this.chromaKeySimilarity = 0.18,
    this.chromaKeyBlend = 0.08,
    this.cornerRadiusRatio = 0.0,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.visualEffects = VisualEffects.none,
    this.transform = ClipTransform.none,
    this.keyframes = const <TransformKeyframe>[],
  });

  final String id;
  final String assetId;
  final int timelineStartMs;
  final int sourceInMs;
  final int sourceOutMs;
  final double speed;

  /// Normalized center position (`0..1`) relative to the canvas dimensions.
  final double positionX;
  final double positionY;

  /// Width ratio (`0.1..1.0`) relative to the canvas width.
  final double scale;

  /// Opacity (`0.0..1.0`).
  final double opacity;

  /// Compositing blend mode (`normal`, `screen`, `add`, `multiply`, etc.).
  final OverlayBlendMode blendMode;

  /// Offline Chroma Key color-removal settings (Green / Blue / Black / custom).
  final bool chromaKeyEnabled;
  final int chromaKeyColorArgb;

  /// Color match radius (`0.05..0.50`, default `0.18`).
  final double chromaKeySimilarity;

  /// Edge softness blend (`0.0..0.30`, default `0.08`).
  final double chromaKeyBlend;

  /// Corner radius ratio (`0.0` sharp rectangle .. `0.5` full circle/oval mask).
  final double cornerRadiusRatio;

  final ColorAdjustments colorAdjustments;
  final VisualEffects visualEffects;
  final ClipTransform transform;
  final List<TransformKeyframe> keyframes;

  bool get hasCornerMask => cornerRadiusRatio > 0.001;

  /// Formats [chromaKeyColorArgb] as FFmpeg `0xRRGGBB` hex string.
  String get chromaKeyHexRgb {
    final rgb = chromaKeyColorArgb & 0x00FFFFFF;
    return '0x${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  int get sourceDurationMs {
    final diff = sourceOutMs - sourceInMs;
    return diff > 0 ? diff : 0;
  }

  double get clampedSpeed =>
      speed.clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed);

  int get timelineDurationMs => (sourceDurationMs / clampedSpeed).round();

  int get timelineEndMs => timelineStartMs + timelineDurationMs;

  OverlayClip copyWith({
    String? id,
    String? assetId,
    int? timelineStartMs,
    int? sourceInMs,
    int? sourceOutMs,
    double? speed,
    double? positionX,
    double? positionY,
    double? scale,
    double? opacity,
    OverlayBlendMode? blendMode,
    bool? chromaKeyEnabled,
    int? chromaKeyColorArgb,
    double? chromaKeySimilarity,
    double? chromaKeyBlend,
    double? cornerRadiusRatio,
    ColorAdjustments? colorAdjustments,
    VisualEffects? visualEffects,
    ClipTransform? transform,
    List<TransformKeyframe>? keyframes,
  }) {
    return OverlayClip(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      timelineStartMs: timelineStartMs ?? this.timelineStartMs,
      sourceInMs: sourceInMs ?? this.sourceInMs,
      sourceOutMs: sourceOutMs ?? this.sourceOutMs,
      speed: speed ?? this.speed,
      positionX: (positionX ?? this.positionX).clamp(0.05, 0.95),
      positionY: (positionY ?? this.positionY).clamp(0.05, 0.95),
      scale: (scale ?? this.scale).clamp(0.1, 1.0),
      opacity: (opacity ?? this.opacity).clamp(0.0, 1.0),
      blendMode: blendMode ?? this.blendMode,
      chromaKeyEnabled: chromaKeyEnabled ?? this.chromaKeyEnabled,
      chromaKeyColorArgb: chromaKeyColorArgb ?? this.chromaKeyColorArgb,
      chromaKeySimilarity:
          (chromaKeySimilarity ?? this.chromaKeySimilarity).clamp(0.05, 0.50),
      chromaKeyBlend:
          (chromaKeyBlend ?? this.chromaKeyBlend).clamp(0.0, 0.30),
      cornerRadiusRatio:
          (cornerRadiusRatio ?? this.cornerRadiusRatio).clamp(0.0, 0.5),
      colorAdjustments: colorAdjustments ?? this.colorAdjustments,
      visualEffects: visualEffects ?? this.visualEffects,
      transform: transform ?? this.transform,
      keyframes: keyframes ?? this.keyframes,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'assetId': assetId,
        'timelineStartMs': timelineStartMs,
        'sourceInMs': sourceInMs,
        'sourceOutMs': sourceOutMs,
        'speed': speed,
        'positionX': positionX,
        'positionY': positionY,
        'scale': scale,
        'opacity': opacity,
        if (blendMode != OverlayBlendMode.normal) 'blendMode': blendMode.name,
        'chromaKeyEnabled': chromaKeyEnabled,
        'chromaKeyColorArgb': chromaKeyColorArgb,
        'chromaKeySimilarity': chromaKeySimilarity,
        'chromaKeyBlend': chromaKeyBlend,
        'cornerRadiusRatio': cornerRadiusRatio,
        'colorAdjustments': colorAdjustments.toJson(),
        if (visualEffects.hasAny) 'visualEffects': visualEffects.toJson(),
        'transform': transform.toJson(),
        'keyframes': keyframes.map((k) => k.toJson()).toList(),
      };

  factory OverlayClip.fromJson(Map<String, dynamic> json) => OverlayClip(
        id: json['id'] as String,
        assetId: json['assetId'] as String,
        timelineStartMs: (json['timelineStartMs'] as num?)?.round() ?? 0,
        sourceInMs: (json['sourceInMs'] as num?)?.round() ?? 0,
        sourceOutMs: (json['sourceOutMs'] as num?)?.round() ??
            EditorConstants.defaultImageDurationMs,
        speed: ((json['speed'] as num?)?.toDouble() ?? 1.0)
            .clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed),
        positionX:
            ((json['positionX'] as num?)?.toDouble() ?? 0.78).clamp(0.05, 0.95),
        positionY:
            ((json['positionY'] as num?)?.toDouble() ?? 0.24).clamp(0.05, 0.95),
        scale: ((json['scale'] as num?)?.toDouble() ?? 0.34).clamp(0.1, 1.0),
        opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
        blendMode: OverlayBlendMode.fromName(json['blendMode'] as String?),
        chromaKeyEnabled: json['chromaKeyEnabled'] as bool? ?? false,
        chromaKeyColorArgb:
            (json['chromaKeyColorArgb'] as num?)?.toInt() ?? 0xFF00FF00,
        chromaKeySimilarity:
            ((json['chromaKeySimilarity'] as num?)?.toDouble() ?? 0.18)
                .clamp(0.05, 0.50),
        chromaKeyBlend:
            ((json['chromaKeyBlend'] as num?)?.toDouble() ?? 0.08)
                .clamp(0.0, 0.30),
        cornerRadiusRatio:
            ((json['cornerRadiusRatio'] as num?)?.toDouble() ?? 0.0)
                .clamp(0.0, 0.5),
        colorAdjustments: ColorAdjustments.fromJson(
          json['colorAdjustments'] as Map<String, dynamic>?,
        ),
        visualEffects: VisualEffects.fromJson(
          json['visualEffects'] as Map<String, dynamic>?,
        ),
        transform: ClipTransform.fromJson(
          json['transform'] as Map<String, dynamic>?,
        ),
        keyframes: (json['keyframes'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>()
            .map(TransformKeyframe.fromJson)
            .toList(),
      );
}
