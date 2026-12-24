import '../../core/constants/editor_constants.dart';
import 'clip_transform.dart';
import 'color_adjustments.dart';
import 'transform_keyframe.dart';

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
    this.colorAdjustments = ColorAdjustments.neutral,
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

  final ColorAdjustments colorAdjustments;
  final ClipTransform transform;
  final List<TransformKeyframe> keyframes;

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
    ColorAdjustments? colorAdjustments,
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
      colorAdjustments: colorAdjustments ?? this.colorAdjustments,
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
        'colorAdjustments': colorAdjustments.toJson(),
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
        colorAdjustments: ColorAdjustments.fromJson(
          json['colorAdjustments'] as Map<String, dynamic>?,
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
