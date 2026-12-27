import 'dart:io';
import 'dart:math' as math;

/// Per-clip color grading adjustments applied deterministically in both
/// real-time Flutter preview (`ColorFiltered` + radial vignette + LUT preview)
/// and FFmpeg export (`eq`, `exposure`, `colorbalance`, `unsharp`, `vignette`,
/// and `lut3d`).
class ColorAdjustments {
  const ColorAdjustments({
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.exposure = 0.0,
    this.temperature = 0.0,
    this.vignette = 0.0,
    this.sharpen = 0.0,
    this.lutPath,
  });

  /// Additive brightness shift (`-1.0` to `1.0`, default `0.0`).
  final double brightness;

  /// Contrast multiplier (`0.2` to `2.0`, default `1.0`).
  final double contrast;

  /// Saturation multiplier (`0.0` = grayscale to `3.0`, default `1.0`).
  final double saturation;

  /// Exposure shift in EV stops (`-2.0` to `2.0`, default `0.0`).
  final double exposure;

  /// Color temperature shift (`-1.0` cool blue to `+1.0` warm amber, default `0.0`).
  final double temperature;

  /// Edge vignette strength (`0.0` off to `1.0` strong, default `0.0`).
  final double vignette;

  /// Unsharp-mask sharpen strength (`0.0` off to `1.0` crisp, default `0.0`).
  final double sharpen;

  /// Optional local `.cube` 3D LUT file path stored inside `<projectDir>/luts/`.
  final String? lutPath;

  static const ColorAdjustments neutral = ColorAdjustments();

  bool get hasLut => lutPath != null && lutPath!.trim().isNotEmpty;

  bool get isNeutral =>
      brightness.abs() < 0.001 &&
      (contrast - 1.0).abs() < 0.001 &&
      (saturation - 1.0).abs() < 0.001 &&
      exposure.abs() < 0.001 &&
      temperature.abs() < 0.001 &&
      vignette < 0.001 &&
      sharpen < 0.001 &&
      !hasLut;

  bool get hasColorMatrixAdjustments =>
      brightness.abs() >= 0.001 ||
      (contrast - 1.0).abs() >= 0.001 ||
      (saturation - 1.0).abs() >= 0.001 ||
      exposure.abs() >= 0.001 ||
      temperature.abs() >= 0.001 ||
      sharpen >= 0.001 ||
      hasLut;

  ColorAdjustments copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? exposure,
    double? temperature,
    double? vignette,
    double? sharpen,
    String? lutPath,
    bool clearLutPath = false,
  }) {
    return ColorAdjustments(
      brightness: (brightness ?? this.brightness).clamp(-1.0, 1.0),
      contrast: (contrast ?? this.contrast).clamp(0.2, 2.0),
      saturation: (saturation ?? this.saturation).clamp(0.0, 3.0),
      exposure: (exposure ?? this.exposure).clamp(-2.0, 2.0),
      temperature: (temperature ?? this.temperature).clamp(-1.0, 1.0),
      vignette: (vignette ?? this.vignette).clamp(0.0, 1.0),
      sharpen: (sharpen ?? this.sharpen).clamp(0.0, 1.0),
      lutPath: clearLutPath ? null : (lutPath ?? this.lutPath),
    );
  }

  /// Lightweight cached LUT preview tint derived from a local `.cube` file
  /// so importing a LUT gives immediate 60fps preview feedback while FFmpeg
  /// renders the exact trilinear `lut3d` on export.
  static final Map<String, ({double rGain, double gGain, double bGain, double contrast})>
      _lutPreviewCache =
      <String, ({double rGain, double gGain, double bGain, double contrast})>{};

  static ({double rGain, double gGain, double bGain, double contrast})?
      _readLutPreviewApproximation(String? path) {
    if (path == null || path.trim().isEmpty) return null;
    if (_lutPreviewCache.containsKey(path)) return _lutPreviewCache[path];
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      final lines = file.readAsLinesSync();
      final samples = <List<double>>[];
      for (final raw in lines) {
        final line = raw.trim();
        if (line.isEmpty ||
            line.startsWith('#') ||
            line.startsWith('TITLE') ||
            line.startsWith('LUT_') ||
            line.startsWith('DOMAIN_')) {
          continue;
        }
        final parts = line.split(RegExp(r'\s+'));
        if (parts.length < 3) continue;
        final r = double.tryParse(parts[0]);
        final g = double.tryParse(parts[1]);
        final b = double.tryParse(parts[2]);
        if (r != null && g != null && b != null) {
          samples.add(<double>[r, g, b]);
        }
      }
      if (samples.length < 8) return null;
      final mid = samples[samples.length ~/ 2];
      final rGain = (mid[0] / 0.5).clamp(0.65, 1.45);
      final gGain = (mid[1] / 0.5).clamp(0.65, 1.45);
      final bGain = (mid[2] / 0.5).clamp(0.65, 1.45);
      final hi = samples[(samples.length * 0.85).floor()];
      final lo = samples[(samples.length * 0.15).floor()];
      final span =
          (((hi[0] + hi[1] + hi[2]) - (lo[0] + lo[1] + lo[2])) / 3.0)
              .clamp(0.35, 1.2);
      final approx = (
        rGain: rGain,
        gGain: gGain,
        bGain: bGain,
        contrast: (span / 0.7).clamp(0.85, 1.25),
      );
      _lutPreviewCache[path] = approx;
      return approx;
    } catch (_) {
      return null;
    }
  }

  /// Generates a 4×5 RGBA `ColorFilter.matrix` matching FFmpeg's `exposure`,
  /// `eq`, `colorbalance` (temperature), subtle `unsharp` clarity, and `.cube`
  /// LUT preview approximation closely for 60 fps live preview.
  List<double> toColorMatrix() {
    final lutApprox = _readLutPreviewApproximation(lutPath);
    final expGain = math.pow(2.0, exposure.clamp(-2.0, 2.0)).toDouble();
    final sharpBoost = 1.0 + (sharpen.clamp(0.0, 1.0) * 0.08);
    final baseContrast =
        contrast.clamp(0.2, 2.0) * sharpBoost * (lutApprox?.contrast ?? 1.0);
    final c = baseContrast * expGain;
    final bOffset = brightness.clamp(-1.0, 1.0) * 255.0;
    final t = (1.0 - baseContrast) * 127.5 + bOffset;
    final s = saturation.clamp(0.0, 3.0);

    final temp = temperature.clamp(-1.0, 1.0);
    final rScale = (1.0 + temp * 0.16) * (lutApprox?.rGain ?? 1.0);
    final gScale = (1.0 + temp * 0.025) * (lutApprox?.gGain ?? 1.0);
    final bScale = (1.0 - temp * 0.16) * (lutApprox?.bGain ?? 1.0);

    // Rec.709 luminance weights for natural saturation scaling.
    const rw = 0.2126;
    const gw = 0.7152;
    const bw = 0.0722;
    final invS = 1.0 - s;

    return <double>[
      c * rScale * (invS * rw + s), c * rScale * (invS * gw), c * rScale * (invS * bw), 0, t,
      c * gScale * (invS * rw), c * gScale * (invS * gw + s), c * gScale * (invS * bw), 0, t,
      c * bScale * (invS * rw), c * bScale * (invS * gw), c * bScale * (invS * bw + s), 0, t,
      0, 0, 0, 1, 0,
    ];
  }

  /// Escapes a local file path safely for FFmpeg `lut3d=file='...'` syntax
  /// across Windows (`C:\...`), Linux, and Android.
  static String escapeFfmpegFilterPath(String rawPath) {
    return rawPath
        .replaceAll('\\', '/')
        .replaceAll("'", r"\'")
        .replaceAll(':', r'\:');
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
    if (temperature.abs() >= 0.001) {
      final temp = temperature.clamp(-1.0, 1.0);
      final rs = (temp * 0.25).clamp(-1.0, 1.0);
      final rm = (temp * 0.22).clamp(-1.0, 1.0);
      final bs = (-temp * 0.25).clamp(-1.0, 1.0);
      final bm = (-temp * 0.22).clamp(-1.0, 1.0);
      parts.add(
        'colorbalance=rs=${_fmt(rs)}:gs=0:bs=${_fmt(bs)}:rm=${_fmt(rm)}:gm=0:bm=${_fmt(bm)}',
      );
    }
    if (hasLut) {
      final escaped = escapeFfmpegFilterPath(lutPath!.trim());
      parts.add("lut3d=file='$escaped'");
    }
    if (sharpen >= 0.001) {
      final amt = (sharpen.clamp(0.0, 1.0) * 1.5);
      parts.add('unsharp=5:5:${_fmt(amt)}:5:5:0');
    }
    if (vignette >= 0.001) {
      final angle = 0.25 + (vignette.clamp(0.0, 1.0) * 1.15);
      parts.add('vignette=angle=${_fmt(angle)}');
    }
    return parts.join(',');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'exposure': exposure,
        'temperature': temperature,
        'vignette': vignette,
        'sharpen': sharpen,
        if (hasLut) 'lutPath': lutPath,
      };

  factory ColorAdjustments.fromJson(Map<String, dynamic>? json) {
    if (json == null) return neutral;
    final rawLut = json['lutPath'] as String?;
    return ColorAdjustments(
      brightness: ((json['brightness'] as num?)?.toDouble() ?? 0.0)
          .clamp(-1.0, 1.0),
      contrast:
          ((json['contrast'] as num?)?.toDouble() ?? 1.0).clamp(0.2, 2.0),
      saturation:
          ((json['saturation'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 3.0),
      exposure:
          ((json['exposure'] as num?)?.toDouble() ?? 0.0).clamp(-2.0, 2.0),
      temperature: ((json['temperature'] as num?)?.toDouble() ?? 0.0)
          .clamp(-1.0, 1.0),
      vignette:
          ((json['vignette'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      sharpen: ((json['sharpen'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      lutPath: (rawLut != null && rawLut.trim().isNotEmpty) ? rawLut : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ColorAdjustments &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.exposure == exposure &&
      other.temperature == temperature &&
      other.vignette == vignette &&
      other.sharpen == sharpen &&
      other.lutPath == lutPath;

  @override
  int get hashCode => Object.hash(
        brightness,
        contrast,
        saturation,
        exposure,
        temperature,
        vignette,
        sharpen,
        lutPath,
      );

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
}
