import 'dart:async';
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

  /// Cached lightweight LUT preview parameters derived asynchronously from a
  /// local `.cube` file (never blocking the UI thread with sync disk reads).
  static final Map<
      String,
      ({
        double rGain,
        double gGain,
        double bGain,
        double contrast,
        double saturation,
      })> _lutPreviewCache = <String,
      ({
        double rGain,
        double gGain,
        double bGain,
        double contrast,
        double saturation,
      })>{};
  static final Set<String> _loadingLutPaths = <String>{};
  static final List<void Function()> _lutCacheListeners = <void Function()>[];

  static void addLutCacheListener(void Function() listener) {
    if (!_lutCacheListeners.contains(listener)) {
      _lutCacheListeners.add(listener);
    }
  }

  static void removeLutCacheListener(void Function() listener) {
    _lutCacheListeners.remove(listener);
  }

  static void _notifyLutCacheListeners() {
    for (final listener in List<void Function()>.from(_lutCacheListeners)) {
      listener();
    }
  }

  /// Parses a `.cube` file's 3D neutral gray diagonal `(i, i, i)` and primary
  /// RGB corners `(N-1,0,0)`, `(0,N-1,0)`, `(0,0,N-1)` so preview accurately
  /// reflects tonal contrast, white-balance tint, and monochrome/desaturated
  /// LUTs (falling back cleanly for 1D LUTs).
  static ({
    double rGain,
    double gGain,
    double bGain,
    double contrast,
    double saturation,
  })? parseCubeLutLines(List<String> lines) {
    int? lut3dSize;
    int? lut1dSize;
    final samples = <List<double>>[];

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('LUT_3D_SIZE')) {
        final parts = line.split(RegExp(r'\s+'));
        if (parts.length >= 2) lut3dSize = int.tryParse(parts[1]);
        continue;
      }
      if (line.startsWith('LUT_1D_SIZE')) {
        final parts = line.split(RegExp(r'\s+'));
        if (parts.length >= 2) lut1dSize = int.tryParse(parts[1]);
        continue;
      }
      if (line.startsWith('TITLE') || line.startsWith('DOMAIN_')) {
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

    if (samples.length < 2) return null;

    // Infer 3D cube size if header omitted it.
    if (lut3dSize == null && lut1dSize == null) {
      final cube = math.pow(samples.length, 1 / 3).round();
      if (cube >= 2 && cube * cube * cube == samples.length) {
        lut3dSize = cube;
      }
    }

    if (lut3dSize != null &&
        lut3dSize >= 2 &&
        samples.length >= lut3dSize * lut3dSize * lut3dSize) {
      final n = lut3dSize;
      List<double> at3d(int r, int g, int b) => samples[r + g * n + b * n * n];

      // Neutral diagonal (i, i, i) from shadows -> midtones -> highlights.
      final midIdx = (n - 1) ~/ 2;
      final mid = (n.isOdd)
          ? at3d(midIdx, midIdx, midIdx)
          : <double>[
              (at3d(midIdx, midIdx, midIdx)[0] +
                      at3d(midIdx + 1, midIdx + 1, midIdx + 1)[0]) *
                  0.5,
              (at3d(midIdx, midIdx, midIdx)[1] +
                      at3d(midIdx + 1, midIdx + 1, midIdx + 1)[1]) *
                  0.5,
              (at3d(midIdx, midIdx, midIdx)[2] +
                      at3d(midIdx + 1, midIdx + 1, midIdx + 1)[2]) *
                  0.5,
            ];
      final loIdx = ((n - 1) * 0.15).round().clamp(0, n - 1);
      final hiIdx = ((n - 1) * 0.85).round().clamp(0, n - 1);
      final lo = at3d(loIdx, loIdx, loIdx);
      final hi = at3d(hiIdx, hiIdx, hiIdx);
      final expectedSpan = math.max(0.05, (hiIdx - loIdx) / (n - 1));
      final actualSpan =
          (((hi[0] + hi[1] + hi[2]) - (lo[0] + lo[1] + lo[2])) / 3.0)
              .clamp(0.05, 1.5);

      // Measure saturation retention from the 3 RGB cube primaries.
      final redCorner = at3d(n - 1, 0, 0);
      final greenCorner = at3d(0, n - 1, 0);
      final blueCorner = at3d(0, 0, n - 1);
      double chroma(List<double> rgb) {
        final mx = math.max(rgb[0], math.max(rgb[1], rgb[2]));
        final mn = math.min(rgb[0], math.min(rgb[1], rgb[2]));
        return (mx - mn).clamp(0.0, 1.5);
      }

      final avgChroma =
          (chroma(redCorner) + chroma(greenCorner) + chroma(blueCorner)) / 3.0;

      return (
        rGain: (mid[0] / 0.5).clamp(0.55, 1.55),
        gGain: (mid[1] / 0.5).clamp(0.55, 1.55),
        bGain: (mid[2] / 0.5).clamp(0.55, 1.55),
        contrast: (actualSpan / expectedSpan).clamp(0.75, 1.35),
        saturation: avgChroma.clamp(0.0, 1.6),
      );
    }

    // 1D LUT fallback along index ramp.
    final mid = samples[samples.length ~/ 2];
    final lo = samples[((samples.length - 1) * 0.15).round()];
    final hi = samples[((samples.length - 1) * 0.85).round()];
    final span = (((hi[0] + hi[1] + hi[2]) - (lo[0] + lo[1] + lo[2])) / 3.0)
        .clamp(0.05, 1.5);
    return (
      rGain: (mid[0] / 0.5).clamp(0.55, 1.55),
      gGain: (mid[1] / 0.5).clamp(0.55, 1.55),
      bGain: (mid[2] / 0.5).clamp(0.55, 1.55),
      contrast: (span / 0.7).clamp(0.75, 1.35),
      saturation: 1.0,
    );
  }

  /// Asynchronously parses and caches a `.cube` LUT's preview approximation
  /// without ever blocking the Flutter UI thread.
  static Future<void> preloadLutPreview(String? path) async {
    final trimmed = path?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    if (_lutPreviewCache.containsKey(trimmed) ||
        _loadingLutPaths.contains(trimmed)) {
      return;
    }
    _loadingLutPaths.add(trimmed);
    try {
      final file = File(trimmed);
      if (!await file.exists()) return;
      final lines = await file.readAsLines();
      final parsed = parseCubeLutLines(lines);
      if (parsed != null) {
        _lutPreviewCache[trimmed] = parsed;
        _notifyLutCacheListeners();
      }
    } catch (_) {
      // Ignore unreadable or malformed LUT files for preview; FFmpeg reports errors on export.
    } finally {
      _loadingLutPaths.remove(trimmed);
    }
  }

  static ({
    double rGain,
    double gGain,
    double bGain,
    double contrast,
    double saturation,
  })? _getCachedLutPreviewApproximation(String? path) {
    final trimmed = path?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final cached = _lutPreviewCache[trimmed];
    if (cached != null) return cached;
    // Trigger background load without blocking the UI frame.
    unawaited(preloadLutPreview(trimmed));
    return null;
  }

  /// Generates a 4×5 RGBA `ColorFilter.matrix` matching FFmpeg's `exposure`,
  /// `eq`, `colorbalance` (temperature), subtle `unsharp` clarity, and `.cube`
  /// LUT preview approximation closely for 60 fps live preview.
  List<double> toColorMatrix() {
    final lutApprox = _getCachedLutPreviewApproximation(lutPath);
    final expGain = math.pow(2.0, exposure.clamp(-2.0, 2.0)).toDouble();
    final sharpBoost = 1.0 + (sharpen.clamp(0.0, 1.0) * 0.08);
    final baseContrast =
        contrast.clamp(0.2, 2.0) * sharpBoost * (lutApprox?.contrast ?? 1.0);
    final c = baseContrast * expGain;
    final bOffset = brightness.clamp(-1.0, 1.0) * 255.0;
    final t = (1.0 - baseContrast) * 127.5 + bOffset;
    final s =
        (saturation.clamp(0.0, 3.0) * (lutApprox?.saturation ?? 1.0)).clamp(0.0, 3.0);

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
  ///
  /// FFmpeg parses filtergraph strings in two `av_get_token` levels (filterchain
  /// level then option-value level). Inside single quotes `file='...'`, a single
  /// apostrophe must be encoded as `'\\\''` so level 1 produces `\'` and level 2
  /// decodes a literal `'`, while `:` is escaped as `\:` for level 2.
  static String escapeFfmpegFilterPath(String rawPath) {
    return rawPath
        .replaceAll('\\', '/')
        .replaceAll(':', r'\:')
        .replaceAll("'", r"'\\\''");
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
