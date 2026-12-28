/// Basic transitions available between adjacent clips on the Video track.
enum TransitionType {
  none(label: 'None', ffmpegName: null),
  crossfade(label: 'Crossfade', ffmpegName: 'fade'),
  fadeToBlack(label: 'Fade to Black', ffmpegName: 'fadeblack'),
  fadeToWhite(label: 'Fade to White', ffmpegName: 'fadewhite'),
  slideLeft(label: 'Slide Left', ffmpegName: 'slideleft'),
  slideRight(label: 'Slide Right', ffmpegName: 'slideright');

  const TransitionType({
    required this.label,
    required this.ffmpegName,
  });

  final String label;
  final String? ffmpegName;

  static TransitionType fromName(String? value) {
    for (final t in values) {
      if (t.name == value) return t;
    }
    return TransitionType.none;
  }
}

/// Outgoing transition placed between a video clip and the next adjacent clip.
class ClipTransition {
  const ClipTransition({
    this.type = TransitionType.none,
    this.durationMs = 500,
  });

  static const int minDurationMs = 200; // 0.2s
  static const int maxDurationMs = 2000; // 2.0s
  static const ClipTransition none = ClipTransition();

  final TransitionType type;
  final int durationMs;

  bool get isActive => type != TransitionType.none && durationMs >= minDurationMs;

  int get clampedDurationMs => durationMs.clamp(minDurationMs, maxDurationMs);

  ClipTransition copyWith({
    TransitionType? type,
    int? durationMs,
  }) {
    return ClipTransition(
      type: type ?? this.type,
      durationMs: (durationMs ?? this.durationMs)
          .clamp(minDurationMs, maxDurationMs),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type.name,
        'durationMs': clampedDurationMs,
      };

  factory ClipTransition.fromJson(Map<String, dynamic>? json) {
    if (json == null) return none;
    return ClipTransition(
      type: TransitionType.fromName(json['type'] as String?),
      durationMs: ((json['durationMs'] as num?)?.round() ?? 500)
          .clamp(minDurationMs, maxDurationMs),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ClipTransition &&
      other.type == type &&
      other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(type, durationMs);
}
