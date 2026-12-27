import '../../core/constants/editor_constants.dart';

/// Clip placed freely on the Audio track.
class AudioClip {
  const AudioClip({
    required this.id,
    required this.assetId,
    required this.timelineStartMs,
    required this.sourceInMs,
    required this.sourceOutMs,
    this.speed = EditorConstants.defaultSpeed,
    this.volume = EditorConstants.defaultVolume,
    this.isMuted = false,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.denoiseEnabled = false,
    this.normalizeAudio = false,
  });

  final String id;
  final String assetId;
  final int timelineStartMs;
  final int sourceInMs;
  final int sourceOutMs;
  final double speed;
  final double volume;
  final bool isMuted;

  /// Fade-in / fade-out durations (`0..5000 ms`).
  final int fadeInMs;
  final int fadeOutMs;

  /// Classic offline FFmpeg audio DSP filters (zero AI).
  final bool denoiseEnabled;
  final bool normalizeAudio;

  int get sourceDurationMs {
    final diff = sourceOutMs - sourceInMs;
    return diff > 0 ? diff : 0;
  }

  double get clampedSpeed =>
      speed.clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed);

  double get effectiveVolume => isMuted
      ? 0.0
      : volume.clamp(EditorConstants.minVolume, EditorConstants.maxVolume);

  int get timelineDurationMs => (sourceDurationMs / clampedSpeed).round();

  int get timelineEndMs => timelineStartMs + timelineDurationMs;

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

  AudioClip copyWith({
    String? id,
    String? assetId,
    int? timelineStartMs,
    int? sourceInMs,
    int? sourceOutMs,
    double? speed,
    double? volume,
    bool? isMuted,
    int? fadeInMs,
    int? fadeOutMs,
    bool? denoiseEnabled,
    bool? normalizeAudio,
  }) {
    return AudioClip(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      timelineStartMs: timelineStartMs ?? this.timelineStartMs,
      sourceInMs: sourceInMs ?? this.sourceInMs,
      sourceOutMs: sourceOutMs ?? this.sourceOutMs,
      speed: speed ?? this.speed,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      fadeInMs: (fadeInMs ?? this.fadeInMs).clamp(0, 5000),
      fadeOutMs: (fadeOutMs ?? this.fadeOutMs).clamp(0, 5000),
      denoiseEnabled: denoiseEnabled ?? this.denoiseEnabled,
      normalizeAudio: normalizeAudio ?? this.normalizeAudio,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'assetId': assetId,
        'timelineStartMs': timelineStartMs,
        'sourceInMs': sourceInMs,
        'sourceOutMs': sourceOutMs,
        'speed': speed,
        'volume': volume,
        'isMuted': isMuted,
        'fadeInMs': fadeInMs,
        'fadeOutMs': fadeOutMs,
        'denoiseEnabled': denoiseEnabled,
        'normalizeAudio': normalizeAudio,
      };

  factory AudioClip.fromJson(Map<String, dynamic> json) => AudioClip(
        id: json['id'] as String,
        assetId: json['assetId'] as String,
        timelineStartMs: (json['timelineStartMs'] as num?)?.round() ?? 0,
        sourceInMs: (json['sourceInMs'] as num?)?.round() ?? 0,
        sourceOutMs: (json['sourceOutMs'] as num?)?.round() ?? 0,
        speed: ((json['speed'] as num?)?.toDouble() ?? 1.0)
            .clamp(EditorConstants.minSpeed, EditorConstants.maxSpeed),
        volume: ((json['volume'] as num?)?.toDouble() ?? 1.0)
            .clamp(EditorConstants.minVolume, EditorConstants.maxVolume),
        isMuted: json['isMuted'] as bool? ?? false,
        fadeInMs: ((json['fadeInMs'] as num?)?.round() ?? 0).clamp(0, 5000),
        fadeOutMs: ((json['fadeOutMs'] as num?)?.round() ?? 0).clamp(0, 5000),
        denoiseEnabled: json['denoiseEnabled'] as bool? ?? false,
        normalizeAudio: json['normalizeAudio'] as bool? ?? false,
      );
}
