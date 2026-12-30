import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../domain/models/visual_effects.dart';

/// Shared live-preview Visual Effects compositor for Cutkel (Gaussian Blur,
/// Cinematic Glow / Bloom, and RGB Split).
///
/// Works safely across **Windows Impeller, Windows Skia, Linux, and Android**
/// without EVER duplicating native `media_kit` `Video` widgets:
/// - **Gaussian Blur:** native GPU `ImageFiltered(ImageFilter.blur)`.
/// - **RGB Split & Glow on Impeller (`ImageFilter.isShaderFilterSupported`):**
///   single-pass GLSL fragment shader (`shaders/visual_effects.frag`) matching
///   FFmpeg `rgbashift` (`edge=smear`) and highlight `screen` bloom.
/// - **RGB Split & Glow on Skia fallback:** GPU `BackdropGroup` +
///   `BackdropFilter` layers (zero duplicated `Video` widgets, zero black frames).
class VisualEffectsPreviewComposer {
  VisualEffectsPreviewComposer._();

  static ui.FragmentProgram? _cachedProgram;
  static bool _loadStarted = false;

  static ui.FragmentProgram? get cachedProgram => _cachedProgram;

  /// Preloads `shaders/visual_effects.frag` once (no-op if unsupported or in
  /// headless unit tests).
  static Future<ui.FragmentProgram?> ensureLoaded() async {
    if (_cachedProgram != null) return _cachedProgram;
    if (_loadStarted) return _cachedProgram;
    _loadStarted = true;
    try {
      if (!ui.ImageFilter.isShaderFilterSupported) return null;
      _cachedProgram = await ui.FragmentProgram.fromAsset(
        'shaders/visual_effects.frag',
      );
      return _cachedProgram;
    } catch (_) {
      return null;
    }
  }

  /// Highlight threshold + intensity matrix matching FFmpeg
  /// `eq=brightness=-0.12:contrast=1.35` scaled by [intensity].
  static List<double> _bloomMatrix(double intensity) {
    final k = intensity.clamp(0.0, 1.0);
    final gain = 1.35 * k;
    // (c - 0.5)*1.35 + 0.5 - 0.12 = 1.35*c - 0.295 (in 0..1 -> -75.225 in 0..255)
    final offset = -75.225 * k;
    return <double>[
      gain, 0, 0, 0, offset,
      0, gain, 0, 0, offset,
      0, 0, gain, 0, offset,
      0, 0, 0, 1, 0,
    ];
  }

  static const List<double> _redOnlyMatrix = <double>[
    1, 0, 0, 0, 0,
    0, 0, 0, 0, 0,
    0, 0, 0, 0, 0,
    0, 0, 0, 1, 0,
  ];

  static const List<double> _greenOnlyMatrix = <double>[
    0, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 0, 0, 0,
    0, 0, 0, 1, 0,
  ];

  static const List<double> _blueOnlyMatrix = <double>[
    0, 0, 0, 0, 0,
    0, 0, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0,
  ];

  /// Wraps [child] with real-time [effects] scaled cleanly to
  /// [referenceHeightPx] (preview canvas height).
  static Widget wrap({
    required Widget child,
    required VisualEffects effects,
    double referenceHeightPx = 540.0,
    ui.FragmentProgram? shaderProgram,
  }) {
    if (effects.isNone) return child;
    final safeH = referenceHeightPx.isFinite && referenceHeightPx >= 40.0
        ? referenceHeightPx
        : 540.0;

    var out = child;

    // 1. Gaussian Blur (works identically on Impeller & Skia).
    if (effects.hasBlur) {
      final sigma = effects.blurSigmaForHeight(safeH);
      if (sigma.isFinite && sigma > 0.05) {
        out = ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
          child: out,
        );
      }
    }

    if (!effects.hasRgbSplit && !effects.hasGlow) return out;

    // 2. Impeller fast path: single-pass GLSL shader for RGB Split + Glow.
    final program = shaderProgram ?? _cachedProgram;
    if (program != null && ui.ImageFilter.isShaderFilterSupported) {
      try {
        final shader = program.fragmentShader();
        final rgbShiftPerH = effects.hasRgbSplit
            ? (effects.rgbSplit.clamp(0.0, 1.0) *
                (VisualEffects.maxRgbShiftPx1080 / 1080.0))
            : 0.0;
        final glowIntensity =
            effects.hasGlow ? effects.glowIntensity.clamp(0.0, 1.0) : 0.0;
        final glowRadiusPerH = effects.hasGlow
            ? ((4.0 + effects.glowRadius.clamp(0.0, 1.0) * 28.0) * 1.4 / 1080.0)
            : 0.0;
        // Uniforms 0,1 = uSize (auto-set by engine).
        shader.setFloat(2, rgbShiftPerH);
        shader.setFloat(3, glowIntensity);
        shader.setFloat(4, glowRadiusPerH);
        return ImageFiltered(
          imageFilter: ui.ImageFilter.shader(shader),
          child: out,
        );
      } catch (_) {
        // Fall through cleanly to universal BackdropFilter path below.
      }
    }

    // 3. Universal Skia / fallback path (zero duplicated Video widgets!).
    if (effects.hasRgbSplit) {
      final shiftPx = effects.rgbShiftPxForHeight(safeH);
      if (shiftPx.isFinite && shiftPx > 0.1) {
        final key = BackdropKey();
        out = ClipRect(
          child: BackdropGroup(
            backdropKey: key,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                out,
                Positioned.fill(
                  child: IgnorePointer(
                    child: BackdropFilter(
                      backdropGroupKey: key,
                      filter: const ColorFilter.matrix(_greenOnlyMatrix),
                      blendMode: BlendMode.src,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: BackdropFilter(
                      backdropGroupKey: key,
                      filter: ui.ImageFilter.compose(
                        outer: ui.ImageFilter.matrix(
                          Matrix4.translationValues(shiftPx, 0.0, 0.0).storage,
                          filterQuality: FilterQuality.low,
                        ),
                        inner: const ColorFilter.matrix(_redOnlyMatrix),
                      ),
                      blendMode: BlendMode.plus,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: BackdropFilter(
                      backdropGroupKey: key,
                      filter: ui.ImageFilter.compose(
                        outer: ui.ImageFilter.matrix(
                          Matrix4.translationValues(-shiftPx, 0.0, 0.0).storage,
                          filterQuality: FilterQuality.low,
                        ),
                        inner: const ColorFilter.matrix(_blueOnlyMatrix),
                      ),
                      blendMode: BlendMode.plus,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    if (effects.hasGlow) {
      final glowSigma = effects.glowSigmaForHeight(safeH);
      if (glowSigma.isFinite && glowSigma > 0.1) {
        final key = BackdropKey();
        out = ClipRect(
          child: BackdropGroup(
            backdropKey: key,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                out,
                Positioned.fill(
                  child: IgnorePointer(
                    child: BackdropFilter(
                      backdropGroupKey: key,
                      filter: ui.ImageFilter.compose(
                        outer: ui.ImageFilter.blur(
                          sigmaX: glowSigma,
                          sigmaY: glowSigma,
                          tileMode: TileMode.clamp,
                        ),
                        inner: ColorFilter.matrix(
                          _bloomMatrix(effects.glowIntensity),
                        ),
                      ),
                      blendMode: BlendMode.screen,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    return out;
  }
}
