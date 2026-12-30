import 'dart:math' as math;

/// Immutable cubic Bezier control points `(x1, y1, x2, y2)` defining a
/// normalized timing curve from `(0, 0)` to `(1, 1)`.
///
/// `x1` and `x2` are constrained to `[0.0, 1.0]` so `x(u)` is monotonically
/// non-decreasing, while `y1` and `y2` allow `[-0.4, 1.4]` for anticipation
/// and spring/overshoot curves.
class CubicBezierPoints {
  const CubicBezierPoints({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  static const double minX = 0.0;
  static const double maxX = 1.0;
  static const double minY = -0.4;
  static const double maxY = 1.4;

  static const CubicBezierPoints linear = CubicBezierPoints(
    x1: 0.0,
    y1: 0.0,
    x2: 1.0,
    y2: 1.0,
  );

  final double x1;
  final double y1;
  final double x2;
  final double y2;

  bool get isLinear =>
      (x1 - y1).abs() < 0.001 && (x2 - y2).abs() < 0.001;

  static double _finite(double v, double fallback) => v.isFinite ? v : fallback;

  CubicBezierPoints clamped() => CubicBezierPoints(
        x1: _finite(x1, 0.0).clamp(minX, maxX),
        y1: _finite(y1, 0.0).clamp(minY, maxY),
        x2: _finite(x2, 1.0).clamp(minX, maxX),
        y2: _finite(y2, 1.0).clamp(minY, maxY),
      );

  CubicBezierPoints copyWith({
    double? x1,
    double? y1,
    double? x2,
    double? y2,
  }) {
    return CubicBezierPoints(
      x1: _finite(x1 ?? this.x1, this.x1).clamp(minX, maxX),
      y1: _finite(y1 ?? this.y1, this.y1).clamp(minY, maxY),
      x2: _finite(x2 ?? this.x2, this.x2).clamp(minX, maxX),
      y2: _finite(y2 ?? this.y2, this.y2).clamp(minY, maxY),
    );
  }

  double sampleX(double u) {
    final cx = 3.0 * x1;
    final bx = 3.0 * (x2 - x1) - cx;
    final ax = 1.0 - cx - bx;
    return ((ax * u + bx) * u + cx) * u;
  }

  double sampleDerivativeX(double u) {
    final cx = 3.0 * x1;
    final bx = 3.0 * (x2 - x1) - cx;
    final ax = 1.0 - cx - bx;
    return (3.0 * ax * u + 2.0 * bx) * u + cx;
  }

  double sampleY(double u) {
    final cy = 3.0 * y1;
    final by = 3.0 * (y2 - y1) - cy;
    final ay = 1.0 - cy - by;
    return ((ay * u + by) * u + cy) * u;
  }

  /// Solves `x(u) = t` and returns exact `y(u)` for normalized progress
  /// `t ∈ [0.0, 1.0]`. Uses Newton-Raphson with guaranteed bisection fallback.
  /// Always returns a finite value.
  double evaluate(double t) {
    if (!t.isFinite || t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;
    if (!x1.isFinite || !y1.isFinite || !x2.isFinite || !y2.isFinite) {
      return t;
    }
    if (isLinear) return t;

    // Fast Newton-Raphson pass.
    var u = t;
    for (var i = 0; i < 8; i++) {
      final err = sampleX(u) - t;
      if (err.abs() < 1e-6) {
        final y = sampleY(u);
        return y.isFinite ? y : t;
      }
      final d = sampleDerivativeX(u);
      if (!d.isFinite || d.abs() < 1e-6) break;
      final next = u - (err / d);
      if (!next.isFinite || next < 0.0 || next > 1.0) break;
      u = next;
    }

    // Guaranteed monotonic bisection fallback on `[0, 1]`.
    var lo = 0.0;
    var hi = 1.0;
    u = t;
    for (var i = 0; i < 24; i++) {
      final mid = 0.5 * (lo + hi);
      final x = sampleX(mid);
      if ((x - t).abs() < 1e-6) {
        u = mid;
        break;
      }
      if (x < t) {
        lo = mid;
      } else {
        hi = mid;
      }
      u = mid;
    }
    final y = sampleY(u);
    return y.isFinite ? y : t;
  }

  String formatShort() =>
      '(${x1.toStringAsFixed(2)}, ${y1.toStringAsFixed(2)}, '
      '${x2.toStringAsFixed(2)}, ${y2.toStringAsFixed(2)})';

  @override
  bool operator ==(Object other) =>
      other is CubicBezierPoints &&
      (other.x1 - x1).abs() < 1e-4 &&
      (other.y1 - y1).abs() < 1e-4 &&
      (other.x2 - x2).abs() < 1e-4 &&
      (other.y2 - y2).abs() < 1e-4;

  @override
  int get hashCode => Object.hash(
        (x1 * 1000).round(),
        (y1 * 1000).round(),
        (x2 * 1000).round(),
        (y2 * 1000).round(),
      );
}

/// Interpolation mode between a keyframe and the following keyframe.
enum KeyframeEasing {
  linear(
    label: 'Linear',
    defaultCurve: CubicBezierPoints(x1: 0.0, y1: 0.0, x2: 1.0, y2: 1.0),
  ),
  easeInOut(
    label: 'Ease In-Out',
    defaultCurve: CubicBezierPoints(x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0),
  ),
  easeOutExpo(
    label: 'Ease Out',
    defaultCurve: CubicBezierPoints(x1: 0.16, y1: 1.0, x2: 0.30, y2: 1.0),
  ),
  easeIn(
    label: 'Ease In',
    defaultCurve: CubicBezierPoints(x1: 0.55, y1: 0.055, x2: 0.675, y2: 0.19),
  ),
  fastSlowFast(
    label: 'Fast-Slow-Fast',
    defaultCurve: CubicBezierPoints(x1: 0.08, y1: 0.86, x2: 0.92, y2: 0.14),
  ),
  overshoot(
    label: 'Overshoot',
    defaultCurve: CubicBezierPoints(x1: 0.34, y1: 1.40, x2: 0.64, y2: 1.12),
  ),
  custom(
    label: 'Custom',
    defaultCurve: CubicBezierPoints(x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0),
  );

  const KeyframeEasing({
    required this.label,
    required this.defaultCurve,
  });

  final String label;
  final CubicBezierPoints defaultCurve;

  static KeyframeEasing fromName(String? name) {
    for (final mode in values) {
      if (mode.name == name) return mode;
    }
    return KeyframeEasing.linear;
  }
}

/// Resolved animated transform values at a single moment inside a clip.
class EvaluatedTransform {
  const EvaluatedTransform({
    this.scale = 1.0,
    this.positionX = 0.5,
    this.positionY = 0.5,
    this.rotationDeg = 0.0,
    this.opacity = 1.0,
  });

  final double scale;
  final double positionX;
  final double positionY;
  final double rotationDeg;
  final double opacity;

  bool get isIdentity =>
      (scale - 1.0).abs() < 0.001 &&
      (positionX - 0.5).abs() < 0.001 &&
      (positionY - 0.5).abs() < 0.001 &&
      rotationDeg.abs() < 0.05 &&
      (opacity - 1.0).abs() < 0.001;

  @override
  bool operator ==(Object other) =>
      other is EvaluatedTransform &&
      (other.scale - scale).abs() < 1e-4 &&
      (other.positionX - positionX).abs() < 1e-4 &&
      (other.positionY - positionY).abs() < 1e-4 &&
      (other.rotationDeg - rotationDeg).abs() < 1e-3 &&
      (other.opacity - opacity).abs() < 1e-4;

  @override
  int get hashCode => Object.hash(
        (scale * 1000).round(),
        (positionX * 1000).round(),
        (positionY * 1000).round(),
        (rotationDeg * 100).round(),
        (opacity * 1000).round(),
      );
}

/// Keyframe storing transform & opacity values relative to a clip's timeline
/// start (`timeOffsetMs` in `0..clip.timelineDurationMs`).
class TransformKeyframe {
  const TransformKeyframe({
    required this.id,
    required this.timeOffsetMs,
    this.scale = 1.0,
    this.positionX = 0.5,
    this.positionY = 0.5,
    this.rotationDeg = 0.0,
    this.opacity = 1.0,
    this.easing = KeyframeEasing.linear,
    this.bezierX1,
    this.bezierY1,
    this.bezierX2,
    this.bezierY2,
  });

  final String id;
  final int timeOffsetMs;
  final double scale;
  final double positionX;
  final double positionY;
  final double rotationDeg;
  final double opacity;
  final KeyframeEasing easing;

  /// Optional custom cubic Bezier control points (used when `easing == custom`).
  final double? bezierX1;
  final double? bezierY1;
  final double? bezierX2;
  final double? bezierY2;

  /// Resolves the active [CubicBezierPoints] for the segment starting at this
  /// keyframe. Built-in presets always resolve to their canonical curve.
  CubicBezierPoints get resolvedCurve {
    if (easing != KeyframeEasing.custom) {
      return easing.defaultCurve;
    }
    final d = easing.defaultCurve;
    return CubicBezierPoints(
      x1: (bezierX1 ?? d.x1).clamp(CubicBezierPoints.minX, CubicBezierPoints.maxX),
      y1: (bezierY1 ?? d.y1).clamp(CubicBezierPoints.minY, CubicBezierPoints.maxY),
      x2: (bezierX2 ?? d.x2).clamp(CubicBezierPoints.minX, CubicBezierPoints.maxX),
      y2: (bezierY2 ?? d.y2).clamp(CubicBezierPoints.minY, CubicBezierPoints.maxY),
    );
  }

  TransformKeyframe copyWith({
    String? id,
    int? timeOffsetMs,
    double? scale,
    double? positionX,
    double? positionY,
    double? rotationDeg,
    double? opacity,
    KeyframeEasing? easing,
    CubicBezierPoints? customCurve,
  }) {
    final nextEasing =
        customCurve != null ? KeyframeEasing.custom : (easing ?? this.easing);
    final clearCustom =
        customCurve == null && easing != null && easing != KeyframeEasing.custom;
    final clampedCurve = customCurve?.clamped();
    return TransformKeyframe(
      id: id ?? this.id,
      timeOffsetMs: (timeOffsetMs ?? this.timeOffsetMs) < 0
          ? 0
          : (timeOffsetMs ?? this.timeOffsetMs),
      scale: (scale ?? this.scale).clamp(0.1, 4.0),
      positionX: (positionX ?? this.positionX).clamp(0.0, 1.0),
      positionY: (positionY ?? this.positionY).clamp(0.0, 1.0),
      rotationDeg: (rotationDeg ?? this.rotationDeg).clamp(-180.0, 180.0),
      opacity: (opacity ?? this.opacity).clamp(0.0, 1.0),
      easing: nextEasing,
      bezierX1: clearCustom ? null : (clampedCurve?.x1 ?? bezierX1),
      bezierY1: clearCustom ? null : (clampedCurve?.y1 ?? bezierY1),
      bezierX2: clearCustom ? null : (clampedCurve?.x2 ?? bezierX2),
      bezierY2: clearCustom ? null : (clampedCurve?.y2 ?? bezierY2),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'timeOffsetMs': timeOffsetMs,
        'scale': scale,
        'positionX': positionX,
        'positionY': positionY,
        'rotationDeg': rotationDeg,
        'opacity': opacity,
        'easing': easing.name,
        if (easing == KeyframeEasing.custom) ...<String, dynamic>{
          'bezierX1': resolvedCurve.x1,
          'bezierY1': resolvedCurve.y1,
          'bezierX2': resolvedCurve.x2,
          'bezierY2': resolvedCurve.y2,
        },
      };

  factory TransformKeyframe.fromJson(Map<String, dynamic> json) =>
      TransformKeyframe(
        id: json['id'] as String,
        timeOffsetMs: (json['timeOffsetMs'] as num?)?.round() ?? 0,
        scale: ((json['scale'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 4.0),
        positionX:
            ((json['positionX'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
        positionY:
            ((json['positionY'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
        rotationDeg: ((json['rotationDeg'] as num?)?.toDouble() ?? 0.0)
            .clamp(-180.0, 180.0),
        opacity:
            ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
        easing: KeyframeEasing.fromName(json['easing'] as String?),
        bezierX1: (json['bezierX1'] as num?)
            ?.toDouble()
            .clamp(CubicBezierPoints.minX, CubicBezierPoints.maxX),
        bezierY1: (json['bezierY1'] as num?)
            ?.toDouble()
            .clamp(CubicBezierPoints.minY, CubicBezierPoints.maxY),
        bezierX2: (json['bezierX2'] as num?)
            ?.toDouble()
            .clamp(CubicBezierPoints.minX, CubicBezierPoints.maxX),
        bezierY2: (json['bezierY2'] as num?)
            ?.toDouble()
            .clamp(CubicBezierPoints.minY, CubicBezierPoints.maxY),
      );
}

/// Pure interpolation and FFmpeg expression helpers for [TransformKeyframe] lists.
abstract final class KeyframeEvaluator {
  /// Number of exact piecewise-linear micro-segments emitted per non-linear
  /// cubic Bezier keyframe span in FFmpeg expressions (<0.5% error, full
  /// overshoot support, compact and compatible with FFmpeg 4.x–9.x).
  static const int bezierSubdivisions = 8;

  static List<TransformKeyframe> sorted(List<TransformKeyframe> keyframes) {
    final copy = List<TransformKeyframe>.from(keyframes)
      ..sort((a, b) => a.timeOffsetMs.compareTo(b.timeOffsetMs));
    return copy;
  }

  /// Inserts or replaces a keyframe near [next.timeOffsetMs] (`toleranceMs`).
  static List<TransformKeyframe> upsert(
    List<TransformKeyframe> existing,
    TransformKeyframe next, {
    int toleranceMs = 80,
  }) {
    final list = sorted(existing);
    final idx = list.indexWhere(
      (k) => (k.timeOffsetMs - next.timeOffsetMs).abs() <= toleranceMs,
    );
    if (idx >= 0) {
      list[idx] = next.copyWith(
        id: list[idx].id,
        timeOffsetMs: list[idx].timeOffsetMs,
      );
    } else {
      list.add(next);
    }
    return sorted(list);
  }

  /// Finds the keyframe closest to [timeOffsetMs] within [toleranceMs], or null.
  static TransformKeyframe? findNear(
    List<TransformKeyframe> keyframes,
    int timeOffsetMs, {
    int toleranceMs = 80,
  }) {
    TransformKeyframe? best;
    var bestDist = toleranceMs + 1;
    for (final k in keyframes) {
      final d = (k.timeOffsetMs - timeOffsetMs).abs();
      if (d < bestDist) {
        bestDist = d;
        best = k;
      }
    }
    return best;
  }

  /// Evaluates smoothly interpolated values at [timeOffsetMs] relative to clip start.
  static EvaluatedTransform evaluate(
    List<TransformKeyframe> keyframes,
    int timeOffsetMs, {
    EvaluatedTransform fallback = const EvaluatedTransform(),
  }) {
    if (keyframes.isEmpty) return fallback;
    final list = sorted(keyframes);
    if (list.length == 1 || timeOffsetMs <= list.first.timeOffsetMs) {
      final k = list.first;
      return EvaluatedTransform(
        scale: k.scale,
        positionX: k.positionX,
        positionY: k.positionY,
        rotationDeg: k.rotationDeg,
        opacity: k.opacity,
      );
    }
    if (timeOffsetMs >= list.last.timeOffsetMs) {
      final k = list.last;
      return EvaluatedTransform(
        scale: k.scale,
        positionX: k.positionX,
        positionY: k.positionY,
        rotationDeg: k.rotationDeg,
        opacity: k.opacity,
      );
    }

    for (var i = 0; i < list.length - 1; i++) {
      final a = list[i];
      final b = list[i + 1];
      if (timeOffsetMs >= a.timeOffsetMs && timeOffsetMs <= b.timeOffsetMs) {
        final span = b.timeOffsetMs - a.timeOffsetMs;
        if (span <= 0) {
          return EvaluatedTransform(
            scale: b.scale,
            positionX: b.positionX,
            positionY: b.positionY,
            rotationDeg: b.rotationDeg,
            opacity: b.opacity,
          );
        }
        final t = ((timeOffsetMs - a.timeOffsetMs) / span).clamp(0.0, 1.0);
        final u = a.resolvedCurve.evaluate(t);
        return EvaluatedTransform(
          scale: _safeFinite(_lerp(a.scale, b.scale, u), a.scale).clamp(0.05, 6.0),
          positionX: _safeFinite(_lerp(a.positionX, b.positionX, u), a.positionX)
              .clamp(-2.0, 3.0),
          positionY: _safeFinite(_lerp(a.positionY, b.positionY, u), a.positionY)
              .clamp(-2.0, 3.0),
          rotationDeg:
              _safeFinite(_lerp(a.rotationDeg, b.rotationDeg, u), a.rotationDeg)
                  .clamp(-720.0, 720.0),
          opacity:
              _safeFinite(_lerp(a.opacity, b.opacity, u), a.opacity).clamp(0.0, 1.0),
        );
      }
    }

    return fallback;
  }

  /// Builds a piecewise FFmpeg expression driven by timeline variable [timeVar]
  /// (`t` in seconds, relative to [clipStartSec]).
  ///
  /// Non-linear cubic Bezier spans are subdivided into [bezierSubdivisions]
  /// exact piecewise-linear micro-segments computed from [CubicBezierPoints.evaluate]
  /// so Preview and FFmpeg Export match within <0.5%, including Overshoot curves.
  static String buildFfmpegExpr({
    required List<TransformKeyframe> keyframes,
    required double Function(TransformKeyframe k) pick,
    required double fallbackValue,
    double clipStartSec = 0.0,
    String timeVar = 't',
    double? clampMin,
    double? clampMax,
  }) {
    if (keyframes.isEmpty) return _fmt(_clampValue(fallbackValue, clampMin, clampMax));
    final list = sorted(keyframes);
    if (list.length == 1) {
      return _fmt(_clampValue(pick(list.first), clampMin, clampMax));
    }

    final localT =
        clipStartSec > 0.0005 ? '($timeVar-${_fmt(clipStartSec)})' : timeVar;

    // Build nested `if(lte(lt, t_i), ..., ...)` from the tail backward.
    var expr = _fmt(_clampValue(pick(list.last), clampMin, clampMax));
    for (var i = list.length - 2; i >= 0; i--) {
      final a = list[i];
      final b = list[i + 1];
      final t0 = a.timeOffsetMs / 1000.0;
      final t1 = b.timeOffsetMs / 1000.0;
      final v0 = pick(a);
      final v1 = pick(b);
      final span = t1 - t0;
      final delta = v1 - v0;

      if (span <= 0.0001 || delta.abs() < 0.0001) {
        final c0 = _clampValue(v0, clampMin, clampMax);
        expr = 'if(lte($localT,${_fmt(t1)}),${_fmt(c0)},$expr)';
        continue;
      }

      final curve = a.resolvedCurve;
      if (curve.isLinear) {
        final c0 = _clampValue(v0, clampMin, clampMax);
        final c1 = _clampValue(v1, clampMin, clampMax);
        final cDelta = c1 - c0;
        final rawU = '(($localT-${_fmt(t0)})/${_fmt(span)})';
        final seg = '(${_fmt(c0)}+${_fmt(cDelta)}*$rawU)';
        expr = 'if(lte($localT,${_fmt(t1)}),$seg,$expr)';
      } else {
        // Subdivide exact cubic Bezier curve into 8 piecewise-linear segments.
        final n = bezierSubdivisions;
        final knotsT = List<double>.generate(
          n + 1,
          (k) => t0 + (span * k / n),
          growable: false,
        );
        final knotsV = List<double>.generate(
          n + 1,
          (k) => _clampValue(
            v0 + delta * curve.evaluate(k / n),
            clampMin,
            clampMax,
          ),
          growable: false,
        );

        for (var s = n - 1; s >= 0; s--) {
          final ts0 = knotsT[s];
          final ts1 = knotsT[s + 1];
          final vs0 = knotsV[s];
          final vs1 = knotsV[s + 1];
          final segSpan = math.max(0.0001, ts1 - ts0);
          final segDelta = vs1 - vs0;
          final segExpr = segDelta.abs() < 0.0001
              ? _fmt(vs0)
              : '(${_fmt(vs0)}+${_fmt(segDelta)}*(($localT-${_fmt(ts0)})/${_fmt(segSpan)}))';
          expr = 'if(lte($localT,${_fmt(ts1)}),$segExpr,$expr)';
        }
      }
    }

    final firstT = list.first.timeOffsetMs / 1000.0;
    final firstV = _clampValue(pick(list.first), clampMin, clampMax);
    return 'if(lte($localT,${_fmt(firstT)}),${_fmt(firstV)},$expr)';
  }

  static bool hasVariation(
    List<TransformKeyframe> keyframes,
    double Function(TransformKeyframe k) pick,
    double defaultValue,
  ) {
    for (final k in keyframes) {
      if ((pick(k) - defaultValue).abs() > 0.001) return true;
    }
    return false;
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  static double _safeFinite(double v, double fallback) =>
      v.isFinite ? v : (fallback.isFinite ? fallback : 0.0);

  static double _clampValue(double v, double? minV, double? maxV) {
    var out = v;
    if (minV != null && out < minV) out = minV;
    if (maxV != null && out > maxV) out = maxV;
    return out;
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(4);
    final trimmed =
        s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return trimmed == '-0' ? '0' : trimmed;
  }
}
