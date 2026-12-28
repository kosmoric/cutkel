import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path/path.dart' as p;

import '../../core/constants/editor_constants.dart';
import '../../core/errors/cutkel_exception.dart';
import '../../core/logging/local_logger.dart';
import '../../domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/project.dart';
import '../media_import/media_picker_service.dart';
import '../storage/settings_models.dart';
import 'ffmpeg_executor.dart';

/// Embedded FFmpeg / FFprobe backend powered by `ffmpeg_kit_flutter_new`
/// (Full GPL: `libx264`, `aac`, `libmp3lame`, `xfade`, `boxblur`, `palettegen`).
/// Used on Android and iOS where no system CLI binary is present.
class FfmpegKitExecutor implements FfmpegExecutor {
  FfmpegKitExecutor({LocalLogger? logger}) : _logger = logger ?? LocalLogger();

  final LocalLogger _logger;

  /// Inspects embedded FFmpeg capabilities for the Settings diagnostic card.
  Future<FfmpegToolStatus> inspect() async {
    try {
      final verSession = await FFmpegKit.executeWithArguments(
        const <String>['-version'],
      );
      final verOut = await verSession.getAllLogsAsString() ?? '';
      final firstLine = verOut
          .split(RegExp(r'\r?\n'))
          .firstWhere((l) => l.trim().isNotEmpty, orElse: () => 'FFmpegKit');

      final encSession = await FFmpegKit.executeWithArguments(
        const <String>['-hide_banner', '-encoders'],
      );
      final encText = await encSession.getAllLogsAsString() ?? '';
      final hasLibx264 = encText.contains('libx264');
      final hasAac = RegExp(r'\baac\b').hasMatch(encText);

      return FfmpegToolStatus(
        isAvailable: true,
        sourceLabel: 'Embedded FFmpegKit',
        versionLine: firstLine,
        hasLibx264: hasLibx264,
        hasAac: hasAac,
      );
    } catch (e) {
      return FfmpegToolStatus(
        isAvailable: false,
        sourceLabel: 'Embedded FFmpegKit',
        errorMessage: e.toString(),
      );
    }
  }

  @override
  Future<MediaAsset> probeAsset({
    required String assetId,
    required String filePath,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw CutkelException(
        CutkelErrorCode.mediaMissing,
        'Selected file does not exist.',
        details: filePath,
      );
    }

    final assetType = MediaPickerService.classifyExtension(filePath);
    if (assetType == null) {
      throw CutkelException(
        CutkelErrorCode.unsupportedMedia,
        'Unsupported media file type: ${p.extension(filePath)}',
        details: filePath,
      );
    }

    final stat = await file.stat();
    final session = await FFprobeKit.executeWithArguments(<String>[
      '-v',
      'error',
      '-print_format',
      'json',
      '-show_format',
      '-show_streams',
      filePath,
    ]);

    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      final logs = await session.getAllLogsAsString() ?? '';
      throw CutkelException(
        CutkelErrorCode.mediaProbeFailed,
        'Could not inspect media metadata with FFprobe.',
        details: logs.trim(),
      );
    }

    final rawJson = (await session.getOutput())?.trim() ?? '';
    if (rawJson.isEmpty) {
      throw const CutkelException(
        CutkelErrorCode.mediaProbeFailed,
        'FFprobe returned empty metadata.',
      );
    }

    try {
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final streams =
          (decoded['streams'] as List<dynamic>? ?? const <dynamic>[])
              .cast<Map<String, dynamic>>();
      final format = decoded['format'] as Map<String, dynamic>?;

      int? width;
      int? height;
      double? fps;
      var hasAudio = false;
      double? durationSec;

      for (final stream in streams) {
        final codecType = stream['codec_type'] as String?;
        if (codecType == 'video' && width == null) {
          width = (stream['width'] as num?)?.round();
          height = (stream['height'] as num?)?.round();
          fps = _parseFrameRate(stream['avg_frame_rate'] as String?) ??
              _parseFrameRate(stream['r_frame_rate'] as String?);
          final sd = double.tryParse('${stream['duration'] ?? ''}');
          if (sd != null && sd > 0) durationSec ??= sd;
        } else if (codecType == 'audio') {
          hasAudio = true;
          final sd = double.tryParse('${stream['duration'] ?? ''}');
          if (sd != null && sd > 0) durationSec ??= sd;
        }
      }

      final formatDuration = double.tryParse('${format?['duration'] ?? ''}');
      if (formatDuration != null && formatDuration > 0) {
        durationSec = formatDuration;
      }

      final durationMs = assetType == MediaAssetType.image
          ? EditorConstants.defaultImageDurationMs
          : math.max(
              EditorConstants.minClipDurationMs,
              ((durationSec ?? 0) * 1000).round(),
            );

      _logger.info(
        'FFmpegKitProbe',
        'Probed ${p.basename(filePath)} (${assetType.name}, ${durationMs}ms, ${width ?? '-'}x${height ?? '-'}, audio=$hasAudio)',
      );

      return MediaAsset(
        id: assetId,
        type: assetType,
        path: filePath,
        displayName: p.basename(filePath),
        durationMs: durationMs,
        width: width,
        height: height,
        fps: fps,
        hasAudio: assetType == MediaAssetType.image ? false : hasAudio,
        fileSizeBytes: stat.size,
        modifiedAtMs: stat.modified.millisecondsSinceEpoch,
      );
    } catch (e) {
      throw CutkelException(
        CutkelErrorCode.mediaProbeFailed,
        'Failed to parse FFprobe JSON output.',
        details: e.toString(),
      );
    }
  }

  @override
  Future<List<String>> extractThumbnails({
    required String sourcePath,
    required String outputDir,
    required int durationMs,
    int maxFrames = 12,
    int height = 72,
  }) async {
    final dir = Directory(outputDir);
    await dir.create(recursive: true);

    final safeDurationSec = math.max(0.5, durationMs / 1000.0);
    final frameCount = math.max(1, math.min(maxFrames, safeDurationSec.ceil()));
    final fps = (frameCount / safeDurationSec).clamp(0.05, 4.0);
    final pattern = p.join(outputDir, 'thumb_%03d.jpg');

    final session = await FFmpegKit.executeWithArguments(<String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-i',
      sourcePath,
      '-vf',
      'fps=${fps.toStringAsFixed(4)},scale=-2:$height',
      '-frames:v',
      '$frameCount',
      '-q:v',
      '6',
      pattern,
    ]);

    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      _logger.warn(
        'FFmpegKit',
        'Thumbnail warning for ${p.basename(sourcePath)}: ${await session.getAllLogsAsString()}',
      );
    }

    final files = await dir
        .list()
        .where((e) => e is File && e.path.toLowerCase().endsWith('.jpg'))
        .map((e) => e.path)
        .toList();
    files.sort();
    return files;
  }

  @override
  Future<void> extractCoverFrame({
    required String sourcePath,
    required String outputPath,
    required bool isImage,
    int seekMs = 500,
  }) async {
    await File(outputPath).parent.create(recursive: true);
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      if (!isImage && seekMs > 0) ...<String>[
        '-ss',
        (seekMs / 1000.0).toStringAsFixed(3),
      ],
      '-i',
      sourcePath,
      '-frames:v',
      '1',
      '-vf',
      'scale=480:-2',
      '-q:v',
      '4',
      outputPath,
    ];

    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc) && !isImage && seekMs > 0) {
      await extractCoverFrame(
        sourcePath: sourcePath,
        outputPath: outputPath,
        isImage: true,
        seekMs: 0,
      );
    }
  }

  @override
  Future<void> extractFullFramePng({
    required String sourcePath,
    required String outputPath,
    required bool isImage,
    int seekMs = 0,
    String? vfFilter,
  }) async {
    await File(outputPath).parent.create(recursive: true);
    final args = <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      if (!isImage && seekMs > 0) ...<String>[
        '-ss',
        (seekMs / 1000.0).toStringAsFixed(3),
      ],
      '-i',
      sourcePath,
      if (vfFilter != null && vfFilter.trim().isNotEmpty) ...<String>[
        '-vf',
        vfFilter,
      ],
      '-frames:v',
      '1',
      outputPath,
    ];

    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      if (!isImage && seekMs > 0) {
        await extractFullFramePng(
          sourcePath: sourcePath,
          outputPath: outputPath,
          isImage: true,
          seekMs: 0,
          vfFilter: vfFilter,
        );
        return;
      }
      throw CutkelException(
        CutkelErrorCode.ffmpegFailed,
        'Failed to capture frame PNG.',
        details: (await session.getAllLogsAsString() ?? '').trim(),
      );
    }
  }

  @override
  Future<String> renderReversedClip({
    required String sourcePath,
    required String outputPath,
    required int sourceInMs,
    required int sourceOutMs,
    required bool hasAudio,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final outFile = File(outputPath);
    if (await outFile.exists() && await outFile.length() > 1024) {
      return outputPath;
    }

    await outFile.parent.create(recursive: true);
    final partPath = '$outputPath.part.mp4';
    final partFile = File(partPath);
    if (await partFile.exists()) await partFile.delete();

    final durMs = math.max(100, sourceOutMs - sourceInMs);
    final inSec = (sourceInMs / 1000.0).toStringAsFixed(3);
    final outSec = (sourceOutMs / 1000.0).toStringAsFixed(3);

    final filter = hasAudio
        ? '[0:v]trim=start=$inSec:end=$outSec,setpts=PTS-STARTPTS,reverse[v];'
            '[0:a]atrim=start=$inSec:end=$outSec,asetpts=PTS-STARTPTS,areverse,'
            'aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a]'
        : '[0:v]trim=start=$inSec:end=$outSec,setpts=PTS-STARTPTS,reverse[v]';

    final args = <String>[
      '-y',
      '-hide_banner',
      '-i',
      sourcePath,
      '-filter_complex',
      filter,
      '-map',
      '[v]',
      if (hasAudio) ...<String>['-map', '[a]'],
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '18',
      '-pix_fmt',
      'yuv420p',
      if (hasAudio) ...<String>['-c:a', 'aac', '-b:a', '192k'],
      '-movflags',
      '+faststart',
      partPath,
    ];

    await _runTrackedSession(
      args: args,
      totalDurationMs: durMs,
      activeStage: 'Reversing clip...',
      finalizingStage: 'Saving reversed cache...',
      partFile: partFile,
      finalPath: outputPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    return outputPath;
  }

  @override
  Future<List<double>> extractWaveformPeaks({
    required String sourcePath,
    int bucketCount = 160,
  }) async {
    final tmpPath = p.join(
      Directory.systemTemp.path,
      'cutkel_wave_${DateTime.now().microsecondsSinceEpoch}.pcm',
    );
    final tmpFile = File(tmpPath);
    try {
      final session = await FFmpegKit.executeWithArguments(<String>[
        '-y',
        '-hide_banner',
        '-loglevel',
        'error',
        '-i',
        sourcePath,
        '-vn',
        '-ac',
        '1',
        '-ar',
        '4000',
        '-f',
        's16le',
        tmpPath,
      ]);

      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc) || !await tmpFile.exists()) {
        _logger.warn(
          'FFmpegKit',
          'Waveform extraction failed for ${p.basename(sourcePath)}',
        );
        return const <double>[];
      }

      final bytes = await tmpFile.readAsBytes();
      final sampleCount = bytes.length ~/ 2;
      if (sampleCount == 0) return const <double>[];

      final data = ByteData.sublistView(bytes);
      final actualBuckets = math.max(1, math.min(bucketCount, sampleCount));
      final samplesPerBucket = sampleCount / actualBuckets;
      final rawPeaks = List<double>.filled(actualBuckets, 0.0);
      var globalMax = 0.0001;

      for (var b = 0; b < actualBuckets; b++) {
        final start = (b * samplesPerBucket).floor();
        final end = math.min(sampleCount, ((b + 1) * samplesPerBucket).ceil());
        var peak = 0;
        for (var i = start; i < end; i++) {
          final sample = data.getInt16(i * 2, Endian.little).abs();
          if (sample > peak) peak = sample;
        }
        final norm = peak / 32768.0;
        rawPeaks[b] = norm;
        if (norm > globalMax) globalMax = norm;
      }

      return rawPeaks
          .map((v) => (v / globalMax).clamp(0.04, 1.0))
          .toList(growable: false);
    } finally {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Future<ExportResult> exportProject({
    required CutkelProject project,
    required ExportSettings settings,
    required String outputPath,
    required String tempWorkDir,
    required List<RasterizedTextOverlay> textOverlays,
    List<RasterizedOverlayMask> overlayMasks = const <RasterizedOverlayMask>[],
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    await Directory(tempWorkDir).create(recursive: true);

    final plan = FfmpegFiltergraphBuilder.build(
      project: project,
      settings: settings,
      textOverlays: textOverlays,
      overlayMasks: overlayMasks,
    );

    final outputFile = File(outputPath);
    await outputFile.parent.create(recursive: true);
    final partPath = '$outputPath.part.${settings.format.extension}';
    final partFile = File(partPath);
    if (await partFile.exists()) await partFile.delete();

    // Pass inline `-filter_complex` so the command works across all FFmpeg
    // versions (no `-filter_complex_script` vs `-/filter_complex` mismatch).
    final args = <String>[
      '-y',
      '-hide_banner',
      ...plan.inputArgs,
      '-filter_complex',
      plan.filterComplexScript,
      if (!plan.format.isAudioOnly) ...<String>['-map', '[vout]'],
      if (plan.format != ExportFormat.gif) ...<String>['-map', '[aout]'],
      ...plan.outputArgs,
      partPath,
    ];

    final stageLabel = switch (settings.format) {
      ExportFormat.mp4 => 'Encoding MP4...',
      ExportFormat.gif => 'Generating optimized GIF...',
      ExportFormat.mp3 => 'Exporting MP3 audio...',
      ExportFormat.wav => 'Exporting WAV audio...',
    };
    final doneLabel = 'Finalizing ${settings.format.label}...';

    final stopwatch = Stopwatch()..start();
    await _runTrackedSession(
      args: args,
      totalDurationMs: plan.totalDurationMs,
      activeStage: stageLabel,
      finalizingStage: doneLabel,
      partFile: partFile,
      finalPath: outputPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    stopwatch.stop();

    final sizeBytes = await File(outputPath).length();
    return ExportResult(
      outputPath: outputPath,
      durationMs: plan.totalDurationMs,
      fileSizeBytes: sizeBytes,
      elapsed: stopwatch.elapsed,
    );
  }

  @override
  Future<ExportResult> runCustomFfmpeg({
    required List<String> argsBeforeOutput,
    required String outputPath,
    required int expectedDurationMs,
    String activeStage = 'Processing...',
    String finalizingStage = 'Finalizing...',
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final outputFile = File(outputPath);
    await outputFile.parent.create(recursive: true);

    final ext = p.extension(outputPath);
    final partPath = '$outputPath.part${ext.isEmpty ? '.tmp' : ext}';
    final partFile = File(partPath);
    if (await partFile.exists()) await partFile.delete();

    final args = <String>[
      '-y',
      '-hide_banner',
      ...argsBeforeOutput,
      partPath,
    ];

    final stopwatch = Stopwatch()..start();
    await _runTrackedSession(
      args: args,
      totalDurationMs: expectedDurationMs,
      activeStage: activeStage,
      finalizingStage: finalizingStage,
      partFile: partFile,
      finalPath: outputPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    stopwatch.stop();

    final sizeBytes = await File(outputPath).length();
    return ExportResult(
      outputPath: outputPath,
      durationMs: expectedDurationMs,
      fileSizeBytes: sizeBytes,
      elapsed: stopwatch.elapsed,
    );
  }

  @override
  Future<({String? videoCodec, String? audioCodec})> probeCodecs(
    String filePath,
  ) async {
    try {
      final session = await FFprobeKit.executeWithArguments(<String>[
        '-v',
        'error',
        '-print_format',
        'json',
        '-show_streams',
        filePath,
      ]);
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc)) {
        return (videoCodec: null, audioCodec: null);
      }
      final rawJson = (await session.getOutput())?.trim() ?? '';
      if (rawJson.isEmpty) return (videoCodec: null, audioCodec: null);
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      final streams =
          (decoded['streams'] as List<dynamic>? ?? const <dynamic>[])
              .cast<Map<String, dynamic>>();
      String? vCodec;
      String? aCodec;
      for (final s in streams) {
        final type = s['codec_type'] as String?;
        final name = (s['codec_name'] as String?)?.toLowerCase();
        if (type == 'video' && vCodec == null) vCodec = name;
        if (type == 'audio' && aCodec == null) aCodec = name;
      }
      return (videoCodec: vCodec, audioCodec: aCodec);
    } catch (_) {
      return (videoCodec: null, audioCodec: null);
    }
  }

  @override
  Future<String> runAudioFilterLog({
    required String sourcePath,
    required String audioFilter,
    int? sourceInMs,
    int? sourceOutMs,
    FfmpegCancelToken? cancelToken,
  }) async {
    final args = <String>['-hide_banner', '-nostats'];
    final inMs = math.max(0, sourceInMs ?? 0);
    final hasRange = sourceOutMs != null && sourceOutMs > inMs;
    String effectiveAf = audioFilter;

    if (hasRange) {
      const seekMarginMs = 2000;
      final fastSeekMs = inMs > seekMarginMs ? inMs - seekMarginMs : 0;
      final localInMs = inMs - fastSeekMs;
      final localOutMs = sourceOutMs - fastSeekMs;
      if (fastSeekMs > 0) {
        args.addAll(<String>[
          '-ss',
          (fastSeekMs / 1000.0).toStringAsFixed(3),
        ]);
      }
      final inSec = (localInMs / 1000.0).toStringAsFixed(3);
      final outSec = (localOutMs / 1000.0).toStringAsFixed(3);
      effectiveAf = 'atrim=start=$inSec:end=$outSec,asetpts=PTS-STARTPTS,$audioFilter';
    }

    args.addAll(<String>[
      '-i',
      sourcePath,
      '-vn',
      '-af',
      effectiveAf,
      '-f',
      'null',
      '-',
    ]);

    final completer = Completer<String>();
    int? activeSessionId;
    cancelToken?.onCancel(() {
      final id = activeSessionId;
      if (id != null) {
        unawaited(FFmpegKit.cancel(id));
      } else {
        unawaited(FFmpegKit.cancel());
      }
    });

    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (completed) async {
        final rc = await completed.getReturnCode();
        if (ReturnCode.isCancel(rc) || (cancelToken?.isCancelled ?? false)) {
          if (!completer.isCompleted) {
            completer.completeError(
              const CutkelException(
                CutkelErrorCode.ffmpegCancelled,
                'Audio analysis cancelled.',
              ),
            );
          }
          return;
        }
        final logs = await completed.getAllLogsAsString() ?? '';
        if (!ReturnCode.isSuccess(rc)) {
          if (!completer.isCompleted) {
            completer.completeError(
              CutkelException(
                CutkelErrorCode.ffmpegFailed,
                'Audio analysis failed (code ${rc?.getValue()}).',
                details: logs.trim(),
              ),
            );
          }
          return;
        }
        if (!completer.isCompleted) completer.complete(logs);
      },
    );

    activeSessionId = session.getSessionId();
    if (cancelToken?.isCancelled ?? false) {
      await FFmpegKit.cancel(activeSessionId);
    }
    return completer.future;
  }

  Future<void> _runTrackedSession({
    required List<String> args,
    required int totalDurationMs,
    required String activeStage,
    required String finalizingStage,
    required File partFile,
    required String finalPath,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final completer = Completer<void>();
    final startedAt = DateTime.now();
    int? activeSessionId;

    cancelToken?.onCancel(() {
      final id = activeSessionId;
      if (id != null) {
        unawaited(FFmpegKit.cancel(id));
      } else {
        unawaited(FFmpegKit.cancel());
      }
    });

    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (completedSession) async {
        final rc = await completedSession.getReturnCode();
        if (ReturnCode.isCancel(rc) || (cancelToken?.isCancelled ?? false)) {
          if (await partFile.exists()) await partFile.delete();
          if (!completer.isCompleted) {
            completer.completeError(
              const CutkelException(
                CutkelErrorCode.ffmpegCancelled,
                'Export cancelled.',
              ),
            );
          }
          return;
        }
        if (!ReturnCode.isSuccess(rc)) {
          if (await partFile.exists()) await partFile.delete();
          final logs = (await completedSession.getAllLogsAsString() ?? '').trim();
          final tail = logs.split(RegExp(r'\r?\n')).reversed.take(12).toList().reversed.join('\n');
          if (!completer.isCompleted) {
            completer.completeError(
              CutkelException(
                CutkelErrorCode.ffmpegFailed,
                'FFmpeg export failed (code ${rc?.getValue()}).',
                details: tail,
              ),
            );
          }
          return;
        }

        try {
          final outputFile = File(finalPath);
          if (await outputFile.exists()) await outputFile.delete();
          await partFile.rename(finalPath);
          onProgress?.call(
            ExportProgress(
              fraction: 1.0,
              processedMs: totalDurationMs,
              totalMs: totalDurationMs,
              eta: Duration.zero,
              stage: finalizingStage,
            ),
          );
          if (!completer.isCompleted) completer.complete();
        } catch (e) {
          if (!completer.isCompleted) {
            completer.completeError(
              CutkelException(
                CutkelErrorCode.ffmpegFailed,
                'Failed to finalize output file.',
                details: e.toString(),
              ),
            );
          }
        }
      },
      null,
      (stats) {
        if (totalDurationMs <= 0) return;
        final processedMs = stats.getTime();
        final fraction = (processedMs / totalDurationMs).clamp(0.0, 0.995);
        Duration? eta;
        if (fraction > 0.02) {
          final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
          if (elapsedMs > 400) {
            final remainMs = ((elapsedMs / fraction) - elapsedMs).round();
            eta = Duration(milliseconds: remainMs > 0 ? remainMs : 0);
          }
        }
        final speed = stats.getSpeed();
        final fps = stats.getVideoFps();
        onProgress?.call(
          ExportProgress(
            fraction: fraction,
            processedMs: processedMs,
            totalMs: totalDurationMs,
            fps: fps > 0 ? fps : null,
            speedLabel: speed > 0 ? '${speed.toStringAsFixed(2)}x' : null,
            eta: eta,
            stage: activeStage,
          ),
        );
      },
    );

    activeSessionId = session.getSessionId();
    if (cancelToken?.isCancelled ?? false) {
      await FFmpegKit.cancel(activeSessionId);
    }
    return completer.future;
  }

  static double? _parseFrameRate(String? raw) {
    if (raw == null || raw.isEmpty || raw == '0/0') return null;
    if (raw.contains('/')) {
      final parts = raw.split('/');
      if (parts.length != 2) return null;
      final numVal = double.tryParse(parts[0]);
      final denVal = double.tryParse(parts[1]);
      if (numVal == null || denVal == null || denVal <= 0) return null;
      return numVal / denVal;
    }
    return double.tryParse(raw);
  }
}
