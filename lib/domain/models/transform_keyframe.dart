/// Interpolation mode between a keyframe and the following keyframe.
enum KeyframeEasing {
  linear(label: 'Linear'),
  easeInOut(label: 'Ease In-Out');

  const KeyframeEasing({required this.label});

  final String label;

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
  });

  final String id;
  final int timeOffsetMs;
  final double scale;
  final double positionX;
  final double positionY;
  final double rotationDeg;
  final double opacity;
  final KeyframeEasing easing;

  TransformKeyframe copyWith({
    String? id,
    int? timeOffsetMs,
    double? scale,
    double? positionX,
    double? positionY,
    double? rotationDeg,
    double? opacity,
    KeyframeEasing? easing,
  }) {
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
      easing: easing ?? this.easing,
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
      );
}

/// Pure interpolation and FFmpeg expression helpers for [TransformKeyframe] lists.
abstract final class KeyframeEvaluator {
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
      list[idx] = next.copyWith(id: list[idx].id);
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
        var u = ((timeOffsetMs - a.timeOffsetMs) / span).clamp(0.0, 1.0);
        if (a.easing == KeyframeEasing.easeInOut) {
          u = u * u * (3.0 - 2.0 * u);
        }
        return EvaluatedTransform(
          scale: _lerp(a.scale, b.scale, u),
          positionX: _lerp(a.positionX, b.positionX, u),
          positionY: _lerp(a.positionY, b.positionY, u),
          rotationDeg: _lerp(a.rotationDeg, b.rotationDeg, u),
          opacity: _lerp(a.opacity, b.opacity, u),
        );
      }
    }

    return fallback;
  }

  /// Builds a piecewise FFmpeg expression driven by timeline variable [timeVar]
  /// (`t` in seconds, relative to [clipStartSec]).
  static String buildFfmpegExpr({
    required List<TransformKeyframe> keyframes,
    required double Function(TransformKeyframe k) pick,
    required double fallbackValue,
    double clipStartSec = 0.0,
    String timeVar = 't',
  }) {
    if (keyframes.isEmpty) return _fmt(fallbackValue);
    final list = sorted(keyframes);
    if (list.length == 1) return _fmt(pick(list.first));

    final localT =
        clipStartSec > 0.0005 ? '($timeVar-${_fmt(clipStartSec)})' : timeVar;

    // Build nested `if(lte(lt, t_i), ..., ...)` from the tail backward.
    var expr = _fmt(pick(list.last));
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
        expr = 'if(lte($localT,${_fmt(t1)}),${_fmt(v0)},$expr)';
      } else {
        final rawU = '(($localT-${_fmt(t0)})/${_fmt(span)})';
        final u = a.easing == KeyframeEasing.easeInOut
            ? '(pow($rawU,2)*(3-2*$rawU))'
            : rawU;
        final seg = '(${_fmt(v0)}+${_fmt(delta)}*$u)';
        expr = 'if(lte($localT,${_fmt(t1)}),$seg,$expr)';
      }
    }

    final firstT = list.first.timeOffsetMs / 1000.0;
    final firstV = pick(list.first);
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

  static String _fmt(double v) {
    final s = v.toStringAsFixed(4);
    return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
}
