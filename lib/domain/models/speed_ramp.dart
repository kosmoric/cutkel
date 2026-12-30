import 'dart:math' as math;

import '../../core/constants/editor_constants.dart';

/// A single control point along a [SpeedRampCurve].
///
/// [position] is normalized source-clip progress (`0.0` = `sourceInMs`,
/// `1.0` = `sourceOutMs`) and [speed] is the playback speed multiplier
/// (`0.25x..8.0x`).
class SpeedPoint {
  const SpeedPoint({
    required this.position,
    required this.speed,
  });

  static const double minSpeed = 0.25;
  static const double maxSpeed = 8.0;

  final double position;
  final double speed;

  static double _finite(double v, double fallback) => v.isFinite ? v : fallback;

  SpeedPoint clamped() => SpeedPoint(
        position: _finite(position, 0.0).clamp(0.0, 1.0),
        speed: _finite(speed, 1.0).clamp(minSpeed, maxSpeed),
      );

  SpeedPoint copyWith({double? position, double? speed}) => SpeedPoint(
        position: _finite(position ?? this.position, this.position).clamp(0.0, 1.0),
        speed: _finite(speed ?? this.speed, this.speed).clamp(minSpeed, maxSpeed),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'position': position,
        'speed': speed,
      };

  factory SpeedPoint.fromJson(Map<String, dynamic> json) => SpeedPoint(
        position: ((json['position'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
        speed: ((json['speed'] as num?)?.toDouble() ?? 1.0)
            .clamp(minSpeed, maxSpeed),
      );

  @override
  bool operator ==(Object other) =>
      other is SpeedPoint &&
      (other.position - position).abs() < 1e-4 &&
      (other.speed - speed).abs() < 1e-4;

  @override
  int get hashCode => Object.hash(
        (position * 10000).round(),
        (speed * 1000).round(),
      );
}

/// A piecewise-constant micro-segment emitted for rock-solid FFmpeg speed-ramp
/// export (`trim` + `setpts=(PTS-STARTPTS)/speed` + chained `atempo` + `concat`).
class SpeedRampExportSegment {
  const SpeedRampExportSegment({
    required this.sourceStartMs,
    required this.sourceEndMs,
    required this.speed,
    required this.timelineDurationMs,
  });

  final int sourceStartMs;
  final int sourceEndMs;
  final double speed;
  final int timelineDurationMs;

  int get sourceDurationMs => sourceEndMs - sourceStartMs;
}

/// Curated monochrome Desktop Pro velocity curve presets.
enum SpeedRampPreset {
  none(label: 'None (Constant)'),
  montage(label: 'Montage'),
  hero(label: 'Hero'),
  bullet(label: 'Bullet'),
  jumpCut(label: 'Jump Cut'),
  flashIn(label: 'Flash In'),
  flashOut(label: 'Flash Out'),
  custom(label: 'Custom');

  const SpeedRampPreset({required this.label});

  final String label;

  List<SpeedPoint> get defaultPoints => switch (this) {
        SpeedRampPreset.none => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 1.0),
            SpeedPoint(position: 1.0, speed: 1.0),
          ],
        // Fast -> slow-mo hold -> fast exit
        SpeedRampPreset.montage => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 2.5),
            SpeedPoint(position: 0.30, speed: 0.50),
            SpeedPoint(position: 0.70, speed: 0.50),
            SpeedPoint(position: 1.0, speed: 2.5),
          ],
        // Normal -> dramatic slow-mo drop -> fast whip exit
        SpeedRampPreset.hero => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 1.0),
            SpeedPoint(position: 0.25, speed: 1.0),
            SpeedPoint(position: 0.45, speed: 0.35),
            SpeedPoint(position: 0.72, speed: 0.35),
            SpeedPoint(position: 0.90, speed: 2.8),
            SpeedPoint(position: 1.0, speed: 2.2),
          ],
        // Rhythmic fast -> slow -> fast -> slow
        SpeedRampPreset.bullet => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 2.6),
            SpeedPoint(position: 0.25, speed: 0.45),
            SpeedPoint(position: 0.50, speed: 2.6),
            SpeedPoint(position: 0.75, speed: 0.45),
            SpeedPoint(position: 1.0, speed: 1.2),
          ],
        // Normal -> sudden 4x burst -> normal
        SpeedRampPreset.jumpCut => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 1.0),
            SpeedPoint(position: 0.30, speed: 1.0),
            SpeedPoint(position: 0.38, speed: 4.0),
            SpeedPoint(position: 0.62, speed: 4.0),
            SpeedPoint(position: 0.70, speed: 1.0),
            SpeedPoint(position: 1.0, speed: 1.0),
          ],
        // Fast entry -> normal settle
        SpeedRampPreset.flashIn => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 3.5),
            SpeedPoint(position: 0.35, speed: 1.0),
            SpeedPoint(position: 1.0, speed: 1.0),
          ],
        // Normal -> fast burst exit
        SpeedRampPreset.flashOut => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 1.0),
            SpeedPoint(position: 0.65, speed: 1.0),
            SpeedPoint(position: 1.0, speed: 3.5),
          ],
        SpeedRampPreset.custom => const <SpeedPoint>[
            SpeedPoint(position: 0.0, speed: 1.0),
            SpeedPoint(position: 0.5, speed: 0.5),
            SpeedPoint(position: 1.0, speed: 2.0),
          ],
      };

  static SpeedRampPreset fromName(String? name) {
    for (final p in values) {
      if (p.name == name) return p;
    }
    return SpeedRampPreset.none;
  }
}

/// Variable-speed velocity curve attached to a [VideoClip].
///
/// Uses smooth C1 cosine interpolation between control points and exact
/// 64-bucket midpoint numerical integration `T(s) = ∫₀ˢ (1 / speed(u)) du` so
/// timeline duration, live playhead-to-source mapping, clip splitting, and
/// piecewise FFmpeg export stay strictly monotonic and matched within `<60ms`.
class SpeedRampCurve {
  SpeedRampCurve({
    required this.preset,
    required List<SpeedPoint> points,
  }) : points = _normalizePoints(points);

  factory SpeedRampCurve.fromPreset(SpeedRampPreset preset) {
    return SpeedRampCurve(
      preset: preset,
      points: preset.defaultPoints,
    );
  }

  static const int _integrationSteps = 64;

  final SpeedRampPreset preset;
  final List<SpeedPoint> points;

  /// True when this curve actively varies or overrides constant clip speed.
  bool get isActive => preset != SpeedRampPreset.none && points.length >= 2;

  /// Lazily cached cumulative normalized timeline time at `s_k = k / 64`.
  late final List<double> _cumTime = _buildCumulativeTable();

  /// Total timeline duration multiplier relative to `sourceDurationMs`
  /// (`∫₀¹ 1 / speed(u) du`).
  double get totalTimelineFactor => _cumTime.last;

  static List<SpeedPoint> _normalizePoints(List<SpeedPoint> raw) {
    if (raw.isEmpty) {
      return const <SpeedPoint>[
        SpeedPoint(position: 0.0, speed: 1.0),
        SpeedPoint(position: 1.0, speed: 1.0),
      ];
    }
    final sorted = raw.map((p) => p.clamped()).toList()
      ..sort((a, b) => a.position.compareTo(b.position));

    // Deduplicate nearly-identical positions while preserving endpoints.
    final dedup = <SpeedPoint>[];
    for (final pt in sorted) {
      if (dedup.isNotEmpty && (pt.position - dedup.last.position).abs() < 0.005) {
        dedup[dedup.length - 1] = pt;
      } else {
        dedup.add(pt);
      }
    }

    if (dedup.first.position > 0.001) {
      dedup.insert(0, SpeedPoint(position: 0.0, speed: dedup.first.speed));
    } else {
      dedup[0] = dedup.first.copyWith(position: 0.0);
    }

    if (dedup.last.position < 0.999) {
      dedup.add(SpeedPoint(position: 1.0, speed: dedup.last.speed));
    } else {
      dedup[dedup.length - 1] = dedup.last.copyWith(position: 1.0);
    }

    return List<SpeedPoint>.unmodifiable(dedup);
  }

  /// Evaluates smooth speed multiplier (`0.25..8.0`) at normalized source
  /// fraction [sourceFrac] in `[0.0, 1.0]`. Always finite and bounded strictly
  /// inside `[SpeedPoint.minSpeed, SpeedPoint.maxSpeed]`.
  double speedAtSourceFrac(double sourceFrac) {
    if (points.isEmpty) return 1.0;
    if (!sourceFrac.isFinite || sourceFrac <= 0.0) return points.first.speed;
    if (sourceFrac >= 1.0) return points.last.speed;

    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (sourceFrac >= a.position && sourceFrac <= b.position) {
        final span = b.position - a.position;
        if (span <= 1e-6) return b.speed;
        final t = ((sourceFrac - a.position) / span).clamp(0.0, 1.0);
        // C1 cosine smoothstep: smooth acceleration/deceleration, zero overshoot.
        final ease = 0.5 - 0.5 * math.cos(math.pi * t);
        final v = a.speed + (b.speed - a.speed) * ease;
        return v.isFinite
            ? v.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed)
            : 1.0;
      }
    }
    return points.last.speed;
  }

  List<double> _buildCumulativeTable() {
    const n = _integrationSteps;
    const ds = 1.0 / n;
    final table = List<double>.filled(n + 1, 0.0);
    var acc = 0.0;
    for (var i = 0; i < n; i++) {
      final midS = (i + 0.5) * ds;
      final v = speedAtSourceFrac(midS);
      acc += ds / v;
      table[i + 1] = acc;
    }
    return table;
  }

  /// Computes the integrated effective timeline duration for a clip whose
  /// trimmed source length is [sourceDurationMs].
  int timelineDurationMs(int sourceDurationMs) {
    if (sourceDurationMs <= 0) return 0;
    final raw = (sourceDurationMs * totalTimelineFactor).round();
    return math.max(EditorConstants.minClipDurationMs, raw);
  }

  /// Strictly monotonic inverse mapping: given local timeline offset
  /// [localTimelineMs] in `0..timelineDurationMs`, returns exact normalized
  /// source fraction `s ∈ [0.0, 1.0]`.
  double sourceFracAtTimelineMs(int localTimelineMs, int sourceDurationMs) {
    if (sourceDurationMs <= 0 || localTimelineMs <= 0) return 0.0;
    final totalDur = timelineDurationMs(sourceDurationMs);
    if (totalDur <= 0 || localTimelineMs >= totalDur) return 1.0;

    final targetNormT = (localTimelineMs / totalDur) * totalTimelineFactor;
    final table = _cumTime;
    var lo = 0;
    var hi = _integrationSteps;
    while (lo + 1 < hi) {
      final mid = (lo + hi) >> 1;
      if (table[mid] <= targetNormT) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final t0 = table[lo];
    final t1 = table[lo + 1];
    final frac = (t1 - t0) > 1e-9
        ? ((targetNormT - t0) / (t1 - t0)).clamp(0.0, 1.0)
        : 0.0;
    return ((lo + frac) / _integrationSteps).clamp(0.0, 1.0);
  }

  /// Maps local timeline offset [localTimelineMs] to exact source offset
  /// `0..sourceDurationMs`.
  int sourceOffsetMsAtTimelineMs(int localTimelineMs, int sourceDurationMs) {
    if (sourceDurationMs <= 0) return 0;
    final s = sourceFracAtTimelineMs(localTimelineMs, sourceDurationMs);
    return (s * sourceDurationMs).round().clamp(0, sourceDurationMs);
  }

  /// Returns the instantaneous playback speed at [localTimelineMs].
  double speedAtTimelineMs(int localTimelineMs, int sourceDurationMs) {
    final s = sourceFracAtTimelineMs(localTimelineMs, sourceDurationMs);
    return speedAtSourceFrac(s);
  }

  /// Slices this curve into two sub-curves at normalized source fraction
  /// [splitSourceFrac] (`0..1`), rescaled cleanly back onto `[0.0, 1.0]`.
  ({SpeedRampCurve first, SpeedRampCurve second}) splitAtSourceFrac(
    double splitSourceFrac,
  ) {
    final split = splitSourceFrac.clamp(0.01, 0.99);
    final splitSpeed = speedAtSourceFrac(split);

    final leftPts = <SpeedPoint>[];
    for (final pt in points) {
      if (pt.position < split - 0.005) {
        leftPts.add(SpeedPoint(position: pt.position / split, speed: pt.speed));
      }
    }
    leftPts.add(SpeedPoint(position: 1.0, speed: splitSpeed));

    final rightPts = <SpeedPoint>[SpeedPoint(position: 0.0, speed: splitSpeed)];
    final rightSpan = 1.0 - split;
    for (final pt in points) {
      if (pt.position > split + 0.005) {
        rightPts.add(
          SpeedPoint(
            position: (pt.position - split) / rightSpan,
            speed: pt.speed,
          ),
        );
      }
    }

    return (
      first: SpeedRampCurve(preset: SpeedRampPreset.custom, points: leftPts),
      second: SpeedRampCurve(preset: SpeedRampPreset.custom, points: rightPts),
    );
  }

  /// Subdivides `[0, sourceDurationMs]` into smooth micro-segments for
  /// rock-solid FFmpeg `trim` + `setpts` + `atempo` + `concat` export.
  ///
  /// Guarantees every segment has non-empty source & timeline duration so
  /// FFmpeg never drops a segment or freezes frames, and the sum of segment
  /// durations matches [timelineDurationMs] within `< 2` frames.
  List<SpeedRampExportSegment> toExportSegments(
    int sourceDurationMs, {
    int maxSegments = 24,
  }) {
    if (sourceDurationMs <= 0) return const <SpeedRampExportSegment>[];
    final targetTotalTimelineMs = timelineDurationMs(sourceDurationMs);

    // Ensure every segment spans at least ~80ms on the timeline and >= 40ms of source.
    final byTimeline = math.max(1, targetTotalTimelineMs ~/ 80);
    final bySource = math.max(1, sourceDurationMs ~/ 40);
    final segCount = math.min(maxSegments, math.min(byTimeline, bySource));

    if (segCount <= 1) {
      final effSpeed = (sourceDurationMs / math.max(1, targetTotalTimelineMs))
          .clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed);
      return <SpeedRampExportSegment>[
        SpeedRampExportSegment(
          sourceStartMs: 0,
          sourceEndMs: sourceDurationMs,
          speed: effSpeed,
          timelineDurationMs: targetTotalTimelineMs,
        ),
      ];
    }

    final segments = <SpeedRampExportSegment>[];
    var prevSrcMs = 0;
    var prevTimelineMs = 0;
    for (var i = 0; i < segCount; i++) {
      final isLast = i == segCount - 1;
      final nextTimelineMs = isLast
          ? targetTotalTimelineMs
          : ((targetTotalTimelineMs * (i + 1)) / segCount).round();
      final nextSrcMs = isLast
          ? sourceDurationMs
          : sourceOffsetMsAtTimelineMs(nextTimelineMs, sourceDurationMs);

      final srcDelta = nextSrcMs - prevSrcMs;
      final tlDelta = nextTimelineMs - prevTimelineMs;
      if (srcDelta <= 0 || tlDelta <= 0) continue;

      final segSpeed = (srcDelta / tlDelta)
          .clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed);
      segments.add(
        SpeedRampExportSegment(
          sourceStartMs: prevSrcMs,
          sourceEndMs: nextSrcMs,
          speed: segSpeed,
          timelineDurationMs: tlDelta,
        ),
      );
      prevSrcMs = nextSrcMs;
      prevTimelineMs = nextTimelineMs;
    }

    if (segments.isEmpty) {
      return <SpeedRampExportSegment>[
        SpeedRampExportSegment(
          sourceStartMs: 0,
          sourceEndMs: sourceDurationMs,
          speed: 1.0,
          timelineDurationMs: sourceDurationMs,
        ),
      ];
    }
    return segments;
  }

  SpeedRampCurve copyWith({
    SpeedRampPreset? preset,
    List<SpeedPoint>? points,
  }) =>
      SpeedRampCurve(
        preset: preset ?? this.preset,
        points: points ?? this.points,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'preset': preset.name,
        'points': points.map((p) => p.toJson()).toList(),
      };

  static SpeedRampCurve? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final preset = SpeedRampPreset.fromName(json['preset'] as String?);
    if (preset == SpeedRampPreset.none) return null;
    final rawPts = (json['points'] as List<dynamic>? ?? const <dynamic>[])
        .cast<Map<String, dynamic>>()
        .map(SpeedPoint.fromJson)
        .toList();
    return SpeedRampCurve(
      preset: preset,
      points: rawPts.isEmpty ? preset.defaultPoints : rawPts,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! SpeedRampCurve || other.preset != preset) return false;
    if (other.points.length != points.length) return false;
    for (var i = 0; i < points.length; i++) {
      if (other.points[i] != points[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(preset, Object.hashAll(points));
}
