import '../../core/constants/editor_constants.dart';
import 'clip_transform.dart';
import 'clip_transition.dart';
import 'color_adjustments.dart';
import 'speed_ramp.dart';
import 'transform_keyframe.dart';
import 'visual_effects.dart';

/// Clip residing on the sequential magnetic Video track (video or image asset).
class VideoClip {
  const VideoClip({
    required this.id,
    required this.assetId,
    required this.sourceInMs,
    required this.sourceOutMs,
    this.speed = EditorConstants.defaultSpeed,
    this.speedRamp,
    this.volume = EditorConstants.defaultVolume,
    this.isMuted = false,
    this.isReversed = false,
    this.reversedCachePath,
    this.reversedInMs,
    this.reversedOutMs,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.denoiseEnabled = false,
    this.normalizeAudio = false,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.visualEffects = VisualEffects.none,
    this.transform = ClipTransform.none,
    this.keyframes = const <TransformKeyframe>[],
    this.transitionOut = ClipTransition.none,
  });

  final String id;
  final String assetId;
  final int sourceInMs;
  final int sourceOutMs;
  final double speed;

  /// Optional variable-speed velocity curve (Desktop Pro). When `null` or
  /// `SpeedRampPreset.none`, standard constant [speed] is used.
  final SpeedRampCurve? speedRamp;
  final double volume;
  final bool isMuted;

  /// When true, video and audio play backward. Uses [reversedCachePath] when
  /// matched against `[reversedInMs, reversedOutMs]` for smooth real-time playback.
  final bool isReversed;
  final String? reversedCachePath;
  final int? reversedInMs;
  final int? reversedOutMs;

  /// Audio fade-in / fade-out durations (`0..5000 ms`).
  final int fadeInMs;
  final int fadeOutMs;

  /// Classic local FFmpeg audio DSP filters (zero AI):
  /// - [denoiseEnabled]: `highpass=f=80,afftdn=nf=-25`
  /// - [normalizeAudio]: `dynaudnorm=f=150:g=15`
  final bool denoiseEnabled;
  final bool normalizeAudio;

  final ColorAdjustments colorAdjustments;
  final VisualEffects visualEffects;
  final ClipTransform transform;
  final List<TransformKeyframe> keyframes;

  /// Outgoing transition blending into the next adjacent clip on the timeline.
  final ClipTransition transitionOut;

  bool get hasSpeedRamp => speedRamp != null && speedRamp!.isActive;

  /// True when the cached reversed video matches the current trim range.
  bool get hasValidReversedCache =>
      isReversed &&
      reversedCachePath != null &&
      reversedInMs == sourceInMs &&
      reversedOutMs == sourceOutMs;

  int get sourceDurationMs {
    final diff = sourceOutMs - sourceInMs;
    return diff > 0 ? diff : 0;
  }

  double get clampedSpeed =>
      speed.clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed);

  double get effectiveVolume => isMuted
      ? 0.0
      : volume.clamp(EditorConstants.minVolume, EditorConstants.maxVolume);

  /// Exact timeline duration derived from trimmed source duration and either
  /// the integrated [speedRamp] curve or constant [clampedSpeed].
  int get timelineDurationMs => hasSpeedRamp
      ? speedRamp!.timelineDurationMs(sourceDurationMs)
      : (sourceDurationMs / clampedSpeed).round();

  /// Maps a clip-local timeline timestamp [localMs] (`0..timelineDurationMs`)
  /// to the corresponding source timestamp (`sourceInMs..sourceOutMs`).
  int sourceTimeAtLocalMs(int localMs) {
    final clampedLocal = localMs.clamp(0, timelineDurationMs);
    if (hasSpeedRamp) {
      final offset =
          speedRamp!.sourceOffsetMsAtTimelineMs(clampedLocal, sourceDurationMs);
      return (sourceInMs + offset).clamp(sourceInMs, sourceOutMs);
    }
    return (sourceInMs + (clampedLocal * clampedSpeed).round())
        .clamp(sourceInMs, sourceOutMs);
  }

  /// Instantaneous playback speed multiplier at clip-local timeline timestamp
  /// [localMs].
  double instantSpeedAtLocalMs(int localMs) {
    if (hasSpeedRamp) {
      return speedRamp!.speedAtTimelineMs(
        localMs.clamp(0, timelineDurationMs),
        sourceDurationMs,
      );
    }
    return clampedSpeed;
  }

  /// Computes audio fade gain multiplier (`0..1`) at [localMs] inside clip.
  double fadeGainAt(int localMs) {
    final dur = timelineDurationMs;
    if (dur <= 0) return 1.0;
    var gain = 1.0;
    if (fadeInMs > 0 && localMs < fadeInMs) {
      gain *= (localMs / fadeInMs).clamp(0.0, 1.0);
    }
    if (fadeOutMs > 0 && localMs > dur - fadeOutMs) {
      gain *= ((dur - localMs) / fadeOutMs).clamp(0.0, 1.0);
    }
    return gain;
  }

  VideoClip copyWith({
    String? id,
    String? assetId,
    int? sourceInMs,
    int? sourceOutMs,
    double? speed,
    SpeedRampCurve? speedRamp,
    bool clearSpeedRamp = false,
    double? volume,
    bool? isMuted,
    bool? isReversed,
    String? reversedCachePath,
    int? reversedInMs,
    int? reversedOutMs,
    bool clearReversedCache = false,
    int? fadeInMs,
    int? fadeOutMs,
    bool? denoiseEnabled,
    bool? normalizeAudio,
    ColorAdjustments? colorAdjustments,
    VisualEffects? visualEffects,
    ClipTransform? transform,
    List<TransformKeyframe>? keyframes,
    ClipTransition? transitionOut,
  }) {
    return VideoClip(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      sourceInMs: sourceInMs ?? this.sourceInMs,
      sourceOutMs: sourceOutMs ?? this.sourceOutMs,
      speed: speed ?? this.speed,
      speedRamp: clearSpeedRamp ? null : (speedRamp ?? this.speedRamp),
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      isReversed: isReversed ?? this.isReversed,
      reversedCachePath: clearReversedCache
          ? null
          : (reversedCachePath ?? this.reversedCachePath),
      reversedInMs:
          clearReversedCache ? null : (reversedInMs ?? this.reversedInMs),
      reversedOutMs:
          clearReversedCache ? null : (reversedOutMs ?? this.reversedOutMs),
      fadeInMs: (fadeInMs ?? this.fadeInMs).clamp(0, 5000),
      fadeOutMs: (fadeOutMs ?? this.fadeOutMs).clamp(0, 5000),
      denoiseEnabled: denoiseEnabled ?? this.denoiseEnabled,
      normalizeAudio: normalizeAudio ?? this.normalizeAudio,
      colorAdjustments: colorAdjustments ?? this.colorAdjustments,
      visualEffects: visualEffects ?? this.visualEffects,
      transform: transform ?? this.transform,
      keyframes: keyframes ?? this.keyframes,
      transitionOut: transitionOut ?? this.transitionOut,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'assetId': assetId,
        'sourceInMs': sourceInMs,
        'sourceOutMs': sourceOutMs,
        'speed': speed,
        if (hasSpeedRamp) 'speedRamp': speedRamp!.toJson(),
        'volume': volume,
        'isMuted': isMuted,
        'isReversed': isReversed,
        if (reversedCachePath != null) 'reversedCachePath': reversedCachePath,
        if (reversedInMs != null) 'reversedInMs': reversedInMs,
        if (reversedOutMs != null) 'reversedOutMs': reversedOutMs,
        'fadeInMs': fadeInMs,
        'fadeOutMs': fadeOutMs,
        'denoiseEnabled': denoiseEnabled,
        'normalizeAudio': normalizeAudio,
        'colorAdjustments': colorAdjustments.toJson(),
        if (visualEffects.hasAny) 'visualEffects': visualEffects.toJson(),
        'transform': transform.toJson(),
        'keyframes': keyframes.map((k) => k.toJson()).toList(),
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
        speedRamp: SpeedRampCurve.fromJson(
          json['speedRamp'] as Map<String, dynamic>?,
        ),
        volume: ((json['volume'] as num?)?.toDouble() ?? 1.0)
            .clamp(EditorConstants.minVolume, EditorConstants.maxVolume),
        isMuted: json['isMuted'] as bool? ?? false,
        isReversed: json['isReversed'] as bool? ?? false,
        reversedCachePath: json['reversedCachePath'] as String?,
        reversedInMs: (json['reversedInMs'] as num?)?.round(),
        reversedOutMs: (json['reversedOutMs'] as num?)?.round(),
        fadeInMs: ((json['fadeInMs'] as num?)?.round() ?? 0).clamp(0, 5000),
        fadeOutMs: ((json['fadeOutMs'] as num?)?.round() ?? 0).clamp(0, 5000),
        denoiseEnabled: json['denoiseEnabled'] as bool? ?? false,
        normalizeAudio: json['normalizeAudio'] as bool? ?? false,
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
        transitionOut: ClipTransition.fromJson(
          json['transitionOut'] as Map<String, dynamic>?,
        ),
      );
}
