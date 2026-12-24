import 'dart:math' as math;

/// Basic per-clip color grading adjustments applied deterministically in both
/// real-time Flutter preview (`ColorFiltered`) and FFmpeg export (`eq`/`exposure`).
class ColorAdjustments {
  const ColorAdjustments({
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.exposure = 0.0,
  });

  /// Additive brightness shift (`-1.0` to `1.0`, default `0.0`).
  final double brightness;

  /// Contrast multiplier (`0.2` to `2.0`, default `1.0`).
  final double contrast;

  /// Saturation multiplier (`0.0` = grayscale to `3.0`, default `1.0`).
  final double saturation;

  /// Exposure shift in EV stops (`-2.0` to `2.0`, default `0.0`).
  final double exposure;

  static const ColorAdjustments neutral = ColorAdjustments();

  bool get isNeutral =>
      brightness.abs() < 0.001 &&
      (contrast - 1.0).abs() < 0.001 &&
      (saturation - 1.0).abs() < 0.001 &&
      exposure.abs() < 0.001;

  ColorAdjustments copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? exposure,
  }) {
    return ColorAdjustments(
      brightness: (brightness ?? this.brightness).clamp(-1.0, 1.0),
      contrast: (contrast ?? this.contrast).clamp(0.2, 2.0),
      saturation: (saturation ?? this.saturation).clamp(0.0, 3.0),
      exposure: (exposure ?? this.exposure).clamp(-2.0, 2.0),
    );
  }

  /// Generates a 4×5 RGBA `ColorFilter.matrix` matching FFmpeg's `exposure` +
  /// `eq` filters closely for 60 fps live preview.
  List<double> toColorMatrix() {
    final expGain = math.pow(2.0, exposure.clamp(-2.0, 2.0)).toDouble();
    final c = contrast.clamp(0.2, 2.0) * expGain;
    final bOffset = brightness.clamp(-1.0, 1.0) * 255.0;
    final t = (1.0 - contrast.clamp(0.2, 2.0)) * 127.5 + bOffset;
    final s = saturation.clamp(0.0, 3.0);

    // Rec.709 luminance weights for natural saturation scaling.
    const rw = 0.2126;
    const gw = 0.7152;
    const bw = 0.0722;
    final invS = 1.0 - s;

    return <double>[
      c * (invS * rw + s), c * (invS * gw), c * (invS * bw), 0, t,
      c * (invS * rw), c * (invS * gw + s), c * (invS * bw), 0, t,
      c * (invS * rw), c * (invS * gw), c * (invS * bw + s), 0, t,
      0, 0, 0, 1, 0,
    ];
  }

  /// Builds the FFmpeg filter fragment (or empty string when neutral).
  String toFfmpegFilter() {
    if (isNeutral) return '';
    final parts = <String>[];
    if (brightness.abs() >= 0.001 ||
        (contrast - 1.0).abs() >= 0.001 ||
        (saturation - 1.0).abs() >= 0.001) {
      parts.add(
        'eq=brightness=${_fmt(brightness)}:contrast=${_fmt(contrast)}:saturation=${_fmt(saturation)}',
      );
    }
    if (exposure.abs() >= 0.001) {
      parts.add('exposure=exposure=${_fmt(exposure)}');
    }
    return parts.join(',');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'exposure': exposure,
      };

  factory ColorAdjustments.fromJson(Map<String, dynamic>? json) {
    if (json == null) return neutral;
    return ColorAdjustments(
      brightness: ((json['brightness'] as num?)?.toDouble() ?? 0.0)
          .clamp(-1.0, 1.0),
      contrast:
          ((json['contrast'] as num?)?.toDouble() ?? 1.0).clamp(0.2, 2.0),
      saturation:
          ((json['saturation'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 3.0),
      exposure:
          ((json['exposure'] as num?)?.toDouble() ?? 0.0).clamp(-2.0, 2.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ColorAdjustments &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.exposure == exposure;

  @override
  int get hashCode => Object.hash(brightness, contrast, saturation, exposure);

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
}
