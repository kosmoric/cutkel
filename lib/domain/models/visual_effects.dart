/// Per-clip or Adjustment Layer visual effects (Gaussian Blur, Cinematic Glow /
/// Bloom, and RGB Split chromatic aberration).
///
/// Defaults cleanly to [VisualEffects.none] (all `0.0`) for 100% backward
/// compatibility with older `project.json` files.
class VisualEffects {
  const VisualEffects({
    this.blurAmount = 0.0,
    this.glowIntensity = 0.0,
    this.glowRadius = defaultGlowRadius,
    this.rgbSplit = 0.0,
  });

  static const double defaultGlowRadius = 0.45;
  static const double maxBlurSigma = 24.0;
  static const double maxRgbShiftPx1080 = 24.0;

  static const VisualEffects none = VisualEffects();

  /// Gaussian blur strength (`0.0..1.0` -> FFmpeg `gblur` sigma `0..24`).
  final double blurAmount;

  /// Cinematic highlight bloom intensity (`0.0..1.0`).
  final double glowIntensity;

  /// Highlight bloom spread radius (`0.0..1.0` -> sigma `4..32` at 1080p).
  final double glowRadius;

  /// Chromatic aberration horizontal shift (`0.0..1.0` -> `0..24px` at 1080p).
  final double rgbSplit;

  bool get hasBlur => blurAmount > 0.001;
  bool get hasGlow => glowIntensity > 0.001;
  bool get hasRgbSplit => rgbSplit > 0.001;
  bool get isNone => !hasBlur && !hasGlow && !hasRgbSplit;
  bool get hasAny => !isNone;

  /// Gaussian blur sigma scaled relative to target video height (`1080p` baseline).
  double blurSigmaForHeight(double heightPx) {
    if (!hasBlur) return 0.0;
    final scale = (heightPx / 1080.0).clamp(0.25, 2.5);
    return (blurAmount.clamp(0.0, 1.0) * maxBlurSigma * scale).clamp(0.1, 60.0);
  }

  /// Highlight bloom blur sigma scaled relative to target height (`1080p` baseline).
  double glowSigmaForHeight(double heightPx) {
    if (!hasGlow) return 0.0;
    final scale = (heightPx / 1080.0).clamp(0.25, 2.5);
    final baseSigma = 4.0 + glowRadius.clamp(0.0, 1.0) * 28.0;
    return (baseSigma * scale).clamp(1.0, 72.0);
  }

  /// Chromatic aberration horizontal pixel offset scaled relative to width/height.
  double rgbShiftPxForHeight(double heightPx) {
    if (!hasRgbSplit) return 0.0;
    final scale = (heightPx / 1080.0).clamp(0.25, 2.5);
    return (rgbSplit.clamp(0.0, 1.0) * maxRgbShiftPx1080 * scale)
        .clamp(0.5, 64.0);
  }

  /// Scales effect strengths cleanly by an Adjustment Layer's [opacity] (`0..1`).
  VisualEffects scaledBy(double opacity) {
    final k = opacity.clamp(0.0, 1.0);
    if (k >= 0.999) return this;
    if (k <= 0.001) return none;
    return VisualEffects(
      blurAmount: blurAmount * k,
      glowIntensity: glowIntensity * k,
      glowRadius: glowRadius,
      rgbSplit: rgbSplit * k,
    );
  }

  VisualEffects copyWith({
    double? blurAmount,
    double? glowIntensity,
    double? glowRadius,
    double? rgbSplit,
  }) {
    double safe(double v, double fallback) => v.isFinite ? v : fallback;
    return VisualEffects(
      blurAmount: safe(blurAmount ?? this.blurAmount, this.blurAmount).clamp(0.0, 1.0),
      glowIntensity:
          safe(glowIntensity ?? this.glowIntensity, this.glowIntensity).clamp(0.0, 1.0),
      glowRadius: safe(glowRadius ?? this.glowRadius, this.glowRadius).clamp(0.0, 1.0),
      rgbSplit: safe(rgbSplit ?? this.rgbSplit, this.rgbSplit).clamp(0.0, 1.0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'blurAmount': blurAmount,
        'glowIntensity': glowIntensity,
        'glowRadius': glowRadius,
        'rgbSplit': rgbSplit,
      };

  factory VisualEffects.fromJson(Map<String, dynamic>? json) {
    if (json == null) return VisualEffects.none;
    return VisualEffects(
      blurAmount: ((json['blurAmount'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      glowIntensity:
          ((json['glowIntensity'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      glowRadius: ((json['glowRadius'] as num?)?.toDouble() ?? defaultGlowRadius)
          .clamp(0.0, 1.0),
      rgbSplit: ((json['rgbSplit'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VisualEffects &&
      (other.blurAmount - blurAmount).abs() < 1e-4 &&
      (other.glowIntensity - glowIntensity).abs() < 1e-4 &&
      (other.glowRadius - glowRadius).abs() < 1e-4 &&
      (other.rgbSplit - rgbSplit).abs() < 1e-4;

  @override
  int get hashCode => Object.hash(
        (blurAmount * 1000).round(),
        (glowIntensity * 1000).round(),
        (glowRadius * 1000).round(),
        (rgbSplit * 1000).round(),
      );
}
