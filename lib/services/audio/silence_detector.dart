import 'dart:math' as math;

import '../../core/constants/editor_constants.dart';
import '../../core/utils/timecode_formatter.dart';
import '../ffmpeg/ffmpeg_executor.dart';

/// Pure closed-open millisecond interval `[startMs, endMs)`.
class TimeIntervalMs {
  const TimeIntervalMs({
    required this.startMs,
    required this.endMs,
  });

  final int startMs;
  final int endMs;

  int get durationMs => math.max(0, endMs - startMs);

  @override
  bool operator ==(Object other) =>
      other is TimeIntervalMs &&
      other.startMs == startMs &&
      other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);

  @override
  String toString() => 'TimeIntervalMs($startMs..$endMs)';
}

/// Configurable non-AI classic DSP silence detection parameters.
class SilenceDetectionConfig {
  const SilenceDetectionConfig({
    this.thresholdDb = -32.0,
    this.minSilenceDurationMs = 450,
    this.speechPaddingMs = 80,
  });

  /// Audio floor threshold in dB (`-45.0` quiet room .. `-15.0` loud floor).
  final double thresholdDb;

  /// Minimum contiguous quiet span before classifying as silence (`200..2000ms`).
  final int minSilenceDurationMs;

  /// Speech breathing padding retained on both sides of speech (`0..300ms`).
  final int speechPaddingMs;

  double get clampedThresholdDb => thresholdDb.clamp(-45.0, -15.0);
  int get clampedMinSilenceMs => minSilenceDurationMs.clamp(200, 2000);
  int get clampedPaddingMs => speechPaddingMs.clamp(0, 300);

  SilenceDetectionConfig copyWith({
    double? thresholdDb,
    int? minSilenceDurationMs,
    int? speechPaddingMs,
  }) {
    return SilenceDetectionConfig(
      thresholdDb: (thresholdDb ?? this.thresholdDb).clamp(-45.0, -15.0),
      minSilenceDurationMs:
          (minSilenceDurationMs ?? this.minSilenceDurationMs).clamp(200, 2000),
      speechPaddingMs:
          (speechPaddingMs ?? this.speechPaddingMs).clamp(0, 300),
    );
  }
}

/// Result of offline DSP silence detection over a source range `[rangeStartMs, rangeEndMs]`.
class SilenceAnalysisResult {
  const SilenceAnalysisResult({
    required this.rangeStartMs,
    required this.rangeEndMs,
    required this.silentGaps,
    required this.keptSegments,
  });

  final int rangeStartMs;
  final int rangeEndMs;

  /// Removed silent spans in absolute source milliseconds (after padding/merge).
  final List<TimeIntervalMs> silentGaps;

  /// Kept audible speech segments in absolute source milliseconds.
  final List<TimeIntervalMs> keptSegments;

  int get originalDurationMs => math.max(0, rangeEndMs - rangeStartMs);

  int get keptDurationMs =>
      keptSegments.fold<int>(0, (sum, seg) => sum + seg.durationMs);

  int get removedDurationMs =>
      math.max(0, originalDurationMs - keptDurationMs);

  bool get hasRemovableSilence =>
      silentGaps.isNotEmpty &&
      keptSegments.isNotEmpty &&
      removedDurationMs >= 100;

  /// Formats removed duration cleanly (e.g. `18.4s` or `1m 12s`).
  String formatRemovedDuration() {
    if (removedDurationMs < 60000) {
      return '${(removedDurationMs / 1000.0).toStringAsFixed(1)}s';
    }
    final totalSec = (removedDurationMs / 1000.0).round();
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '${mins}m ${secs}s';
  }
}

/// 100% offline classic DSP silence detector built on FFmpeg's `silencedetect`
/// RMS/dB envelope filter (zero AI, zero cloud, deterministic & unit-testable).
class SilenceDetector {
  const SilenceDetector({required this.ffmpeg});

  final FfmpegExecutor ffmpeg;

  static final RegExp _startPattern =
      RegExp(r'silence_start:\s*([-+]?\d+(?:\.\d+)?)');
  static final RegExp _endPattern =
      RegExp(r'silence_end:\s*([-+]?\d+(?:\.\d+)?)');

  /// Builds the FFmpeg `-af` filter string for `silencedetect`.
  static String buildSilenceDetectFilter(SilenceDetectionConfig config) {
    final db = config.clampedThresholdDb.toStringAsFixed(1);
    final minSec = (config.clampedMinSilenceMs / 1000.0).toStringAsFixed(3);
    return 'silencedetect=noise=${db}dB:d=$minSec';
  }

  /// Parses raw FFmpeg `silencedetect` log lines (in range-relative seconds)
  /// into padded, merged silent gaps and kept audible segments in absolute
  /// source milliseconds `[rangeStartMs, rangeEndMs]`.
  static SilenceAnalysisResult parseAndComputeSegments({
    required String ffmpegLog,
    required int rangeStartMs,
    required int rangeEndMs,
    required SilenceDetectionConfig config,
  }) {
    final safeStart = math.max(0, rangeStartMs);
    final safeEnd = math.max(safeStart, rangeEndMs);
    final rangeDurMs = safeEnd - safeStart;
    if (rangeDurMs <= EditorConstants.minClipDurationMs) {
      return SilenceAnalysisResult(
        rangeStartMs: safeStart,
        rangeEndMs: safeEnd,
        silentGaps: const <TimeIntervalMs>[],
        keptSegments: <TimeIntervalMs>[
          TimeIntervalMs(startMs: safeStart, endMs: safeEnd),
        ],
      );
    }

    // 1. Parse raw (startMs, endMs) pairs emitted by FFmpeg silencedetect.
    final rawSilences = <TimeIntervalMs>[];
    int? openStartMs;
    for (final line in ffmpegLog.split(RegExp(r'\r?\n'))) {
      final startMatch = _startPattern.firstMatch(line);
      if (startMatch != null) {
        final sec = double.tryParse(startMatch.group(1)!);
        if (sec != null) {
          openStartMs = (sec * 1000.0).round().clamp(0, rangeDurMs);
        }
        continue;
      }
      final endMatch = _endPattern.firstMatch(line);
      if (endMatch != null) {
        final sec = double.tryParse(endMatch.group(1)!);
        if (sec != null) {
          final endMs = (sec * 1000.0).round().clamp(0, rangeDurMs);
          final startMs = openStartMs ?? 0;
          if (endMs > startMs) {
            rawSilences.add(TimeIntervalMs(startMs: startMs, endMs: endMs));
          }
          openStartMs = null;
        }
      }
    }
    // Close trailing silence running all the way to EOF.
    if (openStartMs != null && rangeDurMs > openStartMs) {
      rawSilences.add(TimeIntervalMs(startMs: openStartMs, endMs: rangeDurMs));
    }

    if (rawSilences.isEmpty) {
      return SilenceAnalysisResult(
        rangeStartMs: safeStart,
        rangeEndMs: safeEnd,
        silentGaps: const <TimeIntervalMs>[],
        keptSegments: <TimeIntervalMs>[
          TimeIntervalMs(startMs: safeStart, endMs: safeEnd),
        ],
      );
    }

    // 2. Apply speech breathing padding around non-edge speech boundaries.
    final padMs = config.clampedPaddingMs;
    final paddedCuts = <TimeIntervalMs>[];
    for (final s in rawSilences) {
      final cutStart = s.startMs > 0 ? s.startMs + padMs : 0;
      final cutEnd = s.endMs < rangeDurMs ? s.endMs - padMs : rangeDurMs;
      if (cutEnd - cutStart >= 50) {
        paddedCuts.add(
          TimeIntervalMs(
            startMs: cutStart.clamp(0, rangeDurMs),
            endMs: cutEnd.clamp(0, rangeDurMs),
          ),
        );
      }
    }

    if (paddedCuts.isEmpty) {
      return SilenceAnalysisResult(
        rangeStartMs: safeStart,
        rangeEndMs: safeEnd,
        silentGaps: const <TimeIntervalMs>[],
        keptSegments: <TimeIntervalMs>[
          TimeIntervalMs(startMs: safeStart, endMs: safeEnd),
        ],
      );
    }

    // 3. Sort and merge overlapping / nearly-touching cut intervals.
    paddedCuts.sort((a, b) => a.startMs.compareTo(b.startMs));
    final mergedCuts = <TimeIntervalMs>[paddedCuts.first];
    for (var i = 1; i < paddedCuts.length; i++) {
      final cur = paddedCuts[i];
      final prev = mergedCuts.last;
      if (cur.startMs <= prev.endMs + 20) {
        mergedCuts[mergedCuts.length - 1] = TimeIntervalMs(
          startMs: prev.startMs,
          endMs: math.max(prev.endMs, cur.endMs),
        );
      } else {
        mergedCuts.add(cur);
      }
    }

    // 4. Invert cuts into kept speech segments (filtering microscopic <100ms specks).
    final rawKept = <TimeIntervalMs>[];
    var cursor = 0;
    for (final cut in mergedCuts) {
      if (cut.startMs > cursor) {
        rawKept.add(TimeIntervalMs(startMs: cursor, endMs: cut.startMs));
      }
      cursor = math.max(cursor, cut.endMs);
    }
    if (cursor < rangeDurMs) {
      rawKept.add(TimeIntervalMs(startMs: cursor, endMs: rangeDurMs));
    }

    final keptRelative = rawKept
        .where((seg) => seg.durationMs >= EditorConstants.minClipDurationMs)
        .toList();

    // Never wipe an entire clip if threshold was set higher than all audio.
    if (keptRelative.isEmpty) {
      return SilenceAnalysisResult(
        rangeStartMs: safeStart,
        rangeEndMs: safeEnd,
        silentGaps: const <TimeIntervalMs>[],
        keptSegments: <TimeIntervalMs>[
          TimeIntervalMs(startMs: safeStart, endMs: safeEnd),
        ],
      );
    }

    // Recompute exact removed gaps between/around final kept segments.
    final finalGaps = <TimeIntervalMs>[];
    var gapCursor = 0;
    for (final seg in keptRelative) {
      if (seg.startMs > gapCursor) {
        finalGaps.add(
          TimeIntervalMs(
            startMs: safeStart + gapCursor,
            endMs: safeStart + seg.startMs,
          ),
        );
      }
      gapCursor = seg.endMs;
    }
    if (gapCursor < rangeDurMs) {
      finalGaps.add(
        TimeIntervalMs(
          startMs: safeStart + gapCursor,
          endMs: safeStart + rangeDurMs,
        ),
      );
    }

    final keptAbsolute = keptRelative
        .map(
          (seg) => TimeIntervalMs(
            startMs: safeStart + seg.startMs,
            endMs: safeStart + seg.endMs,
          ),
        )
        .toList(growable: false);

    return SilenceAnalysisResult(
      rangeStartMs: safeStart,
      rangeEndMs: safeEnd,
      silentGaps: finalGaps,
      keptSegments: keptAbsolute,
    );
  }

  /// Runs FFmpeg `silencedetect` over `[sourceInMs, sourceOutMs]` of [sourcePath].
  Future<SilenceAnalysisResult> analyze({
    required String sourcePath,
    required int sourceInMs,
    required int sourceOutMs,
    SilenceDetectionConfig config = const SilenceDetectionConfig(),
    FfmpegCancelToken? cancelToken,
  }) async {
    final filter = buildSilenceDetectFilter(config);
    final log = await ffmpeg.runAudioFilterLog(
      sourcePath: sourcePath,
      audioFilter: filter,
      sourceInMs: sourceInMs,
      sourceOutMs: sourceOutMs,
      cancelToken: cancelToken,
    );
    return parseAndComputeSegments(
      ffmpegLog: log,
      rangeStartMs: sourceInMs,
      rangeEndMs: sourceOutMs,
      config: config,
    );
  }

  /// Builds an FFmpeg `filter_complex` string for standalone jump-cut export
  /// from [keptSegments] (`trim`/`atrim` + `concat`).
  static String buildJumpCutFiltergraph({
    required List<TimeIntervalMs> keptSegments,
    required bool hasVideo,
    required bool hasAudio,
  }) {
    final filters = <String>[];
    final concatInputs = StringBuffer();
    for (var i = 0; i < keptSegments.length; i++) {
      final seg = keptSegments[i];
      final startSec = TimecodeFormatter.formatFfmpegSeconds(seg.startMs);
      final endSec = TimecodeFormatter.formatFfmpegSeconds(seg.endMs);
      if (hasVideo) {
        filters.add(
          '[0:v]trim=start=$startSec:end=$endSec,setpts=PTS-STARTPTS[v$i]',
        );
        concatInputs.write('[v$i]');
      }
      if (hasAudio) {
        filters.add(
          '[0:a]atrim=start=$startSec:end=$endSec,asetpts=PTS-STARTPTS[a$i]',
        );
        concatInputs.write('[a$i]');
      }
    }
    final n = keptSegments.length;
    final vFlag = hasVideo ? 1 : 0;
    final aFlag = hasAudio ? 1 : 0;
    final outPads = '${hasVideo ? '[vout]' : ''}${hasAudio ? '[aout]' : ''}';
    filters.add('${concatInputs}concat=n=$n:v=$vFlag:a=$aFlag$outPads');
    return filters.join(';');
  }
}
