import '../../core/constants/editor_constants.dart';
import 'clip_transition.dart';
import 'color_adjustments.dart';

/// Clip residing on the sequential magnetic Video track (video or image asset).
class VideoClip {
  const VideoClip({
    required this.id,
    required this.assetId,
    required this.sourceInMs,
    required this.sourceOutMs,
    this.speed = EditorConstants.defaultSpeed,
    this.volume = EditorConstants.defaultVolume,
    this.isMuted = false,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.transitionOut = ClipTransition.none,
  });

  final String id;
  final String assetId;
  final int sourceInMs;
  final int sourceOutMs;
  final double speed;
  final double volume;
  final bool isMuted;
  final ColorAdjustments colorAdjustments;

  /// Outgoing transition blending into the next adjacent clip on the timeline.
  final ClipTransition transitionOut;

  int get sourceDurationMs {
    final diff = sourceOutMs - sourceInMs;
    return diff > 0 ? diff : 0;
  }

  double get clampedSpeed =>
      speed.clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed);

  double get effectiveVolume => isMuted
      ? 0.0
      : volume.clamp(EditorConstants.minVolume, EditorConstants.maxVolume);

  /// Exact timeline duration derived from trimmed source duration and speed.
  int get timelineDurationMs => (sourceDurationMs / clampedSpeed).round();

  VideoClip copyWith({
    String? id,
    String? assetId,
    int? sourceInMs,
    int? sourceOutMs,
    double? speed,
    double? volume,
    bool? isMuted,
    ColorAdjustments? colorAdjustments,
    ClipTransition? transitionOut,
  }) {
    return VideoClip(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      sourceInMs: sourceInMs ?? this.sourceInMs,
      sourceOutMs: sourceOutMs ?? this.sourceOutMs,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      colorAdjustments: colorAdjustments ?? this.colorAdjustments,
      transitionOut: transitionOut ?? this.transitionOut,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'assetId': assetId,
        'sourceInMs': sourceInMs,
        'sourceOutMs': sourceOutMs,
        'speed': speed,
        'volume': volume,
        'isMuted': isMuted,
        'colorAdjustments': colorAdjustments.toJson(),
        'transitionOut': transitionOut.toJson(),
      };

  factory VideoClip.fromJson(Map<String, dynamic> json) => VideoClip(
        id: json['id'] as String,
        assetId: json['assetId'] as String,
        sourceInMs: (json['sourceInMs'] as num?)?.round() ?? 0,
        sourceOutMs: (json['sourceOutMs'] as num?)?.round() ??
            EditorConstants.defaultImageDurationMs,
        speed: ((json['speed'] as num?)?.toDouble() ?? 1.0)
            .clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed),
        volume: ((json['volume'] as num?)?.toDouble() ?? 1.0)
            .clamp(EditorConstants.minVolume, EditorConstants.maxVolume),
        isMuted: json['isMuted'] as bool? ?? false,
        colorAdjustments: ColorAdjustments.fromJson(
          json['colorAdjustments'] as Map<String, dynamic>?,
        ),
        transitionOut: ClipTransition.fromJson(
          json['transitionOut'] as Map<String, dynamic>?,
        ),
      );
}
