import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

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
import 'ffmpeg_locator.dart';
import 'ffmpeg_progress_parser.dart';

/// Desktop (Windows & Linux) FFmpeg backend running bundled or system CLI
/// binaries directly with `Process.start(..., runInShell: false)`.
class CliFfmpegExecutor implements FfmpegExecutor {
  CliFfmpegExecutor({
    required this._locator,
    required this._settingsReader,
    LocalLogger? logger,
  }) : _logger = logger ?? LocalLogger();

  final FfmpegLocator _locator;
  final CutkelSettings Function() _settingsReader;
  final LocalLogger _logger;

  Future<ResolvedFfmpegPaths> _requirePaths() async {
    final resolved = await _locator.locate(settings: _settingsReader());
    if (resolved == null) {
      throw const CutkelException(
        CutkelErrorCode.ffmpegNotFound,
        'FFmpeg and FFprobe were not found. Open Settings to configure a local FFmpeg path.',
      );
    }
    return resolved;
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
    final paths = await _requirePaths();

    final result = await Process.run(
      paths.ffprobePath,
      <String>[
        '-v',
        'error',
        '-print_format',
        'json',
        '-show_format',
        '-show_streams',
        filePath,
      ],
      runInShell: false,
    );

    if (result.exitCode != 0) {
      throw CutkelException(
        CutkelErrorCode.mediaProbeFailed,
        'Could not inspect media metadata with FFprobe.',
        details: result.stderr.toString().trim(),
      );
    }

    try {
      final decoded = jsonDecode(result.stdout.toString()) as Map<String, dynamic>;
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
          if (sd != null && sd > 0) {
            durationSec ??= sd;
          }
        } else if (codecType == 'audio') {
          hasAudio = true;
          final sd = double.tryParse('${stream['duration'] ?? ''}');
          if (sd != null && sd > 0) {
            durationSec ??= sd;
          }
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
        'FFprobe',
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
    final paths = await _requirePaths();
    final dir = Directory(outputDir);
    await dir.create(recursive: true);

    final safeDurationSec = math.max(0.5, durationMs / 1000.0);
    final frameCount = math.max(1, math.min(maxFrames, safeDurationSec.ceil()));
    final fps = (frameCount / safeDurationSec).clamp(0.05, 4.0);
    final pattern = p.join(outputDir, 'thumb_%03d.jpg');

    final res = await Process.run(
      paths.ffmpegPath,
      <String>[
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
      ],
      runInShell: false,
    );

    if (res.exitCode != 0) {
      _logger.warn(
        'FFmpeg',
        'Thumbnail extraction warning for ${p.basename(sourcePath)}: ${res.stderr}',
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
    final paths = await _requirePaths();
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

    final res = await Process.run(paths.ffmpegPath, args, runInShell: false);
    if (res.exitCode != 0 && !isImage && seekMs > 0) {
      // Retry from frame 0 if seek timestamp exceeded clip length.
      await extractCoverFrame(
        sourcePath: sourcePath,
        outputPath: outputPath,
        isImage: true,
        seekMs: 0,
      );
    }
  }

  @override
  Future<List<double>> extractWaveformPeaks({
    required String sourcePath,
    int bucketCount = 160,
  }) async {
    final paths = await _requirePaths();
    final process = await Process.start(
      paths.ffmpegPath,
      <String>[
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
        'pipe:1',
      ],
      runInShell: false,
    );

    final builder = BytesBuilder(copy: false);
    final stdoutDone = process.stdout.listen(builder.add).asFuture<void>();
    await process.stderr.drain<void>();
    await stdoutDone;
    final exitCode = await process.exitCode;

    if (exitCode != 0) {
      _logger.warn('FFmpeg', 'Waveform extraction failed for ${p.basename(sourcePath)}');
      return const <double>[];
    }

    final bytes = builder.takeBytes();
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
  }

  @override
  Future<ExportResult> exportProject({
    required CutkelProject project,
    required ExportSettings settings,
    required String outputPath,
    required String tempWorkDir,
    required List<RasterizedTextOverlay> textOverlays,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final paths = await _requirePaths();
    await Directory(tempWorkDir).create(recursive: true);

    final plan = FfmpegFiltergraphBuilder.build(
      project: project,
      settings: settings,
      textOverlays: textOverlays,
    );

    final filterScriptPath = p.join(tempWorkDir, 'filtergraph.txt');
    await File(filterScriptPath)
        .writeAsString(plan.filterComplexScript, flush: true);

    final outputFile = File(outputPath);
    await outputFile.parent.create(recursive: true);
    final partPath = '$outputPath.part.mp4';
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final cliArgs = plan.buildCliArgs(
      filterScriptPath: filterScriptPath,
      tempOutputPath: partPath,
    );

    _logger.info(
      'Export',
      'Starting FFmpeg export (${plan.outputWidth}x${plan.outputHeight}@${plan.fps}fps, ${plan.totalDurationMs}ms)',
    );

    final stopwatch = Stopwatch()..start();
    final process = await Process.start(
      paths.ffmpegPath,
      cliArgs,
      runInShell: false,
    );

    var cancelled = false;
    cancelToken?.onCancel(() {
      cancelled = true;
      process.kill();
    });

    final parser = FfmpegProgressParser(totalDurationMs: plan.totalDurationMs);
    final stderrLines = <String>[];

    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final update = parser.parseLine(line);
      if (update != null) {
        onProgress?.call(update);
      }
    });

    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      if (stderrLines.length >= 60) {
        stderrLines.removeAt(0);
      }
      stderrLines.add(line);
    });

    final exitCode = await process.exitCode;
    await stdoutSub.cancel();
    await stderrSub.cancel();
    stopwatch.stop();

    if (cancelled || (cancelToken?.isCancelled ?? false)) {
      if (await partFile.exists()) {
        await partFile.delete();
      }
      throw const CutkelException(
        CutkelErrorCode.ffmpegCancelled,
        'Export cancelled.',
      );
    }

    if (exitCode != 0) {
      if (await partFile.exists()) {
        await partFile.delete();
      }
      final tail = stderrLines.takeLast(12).join('\n');
      _logger.error('Export', 'FFmpeg failed ($exitCode): $tail');
      throw CutkelException(
        CutkelErrorCode.ffmpegFailed,
        'FFmpeg export failed (exit code $exitCode).',
        details: tail,
      );
    }

    // Atomic replacement of final MP4 path.
    if (await outputFile.exists()) {
      await outputFile.delete();
    }
    await partFile.rename(outputPath);

    final sizeBytes = await File(outputPath).length();
    _logger.info(
      'Export',
      'Export finished in ${stopwatch.elapsed.inSeconds}s (${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB)',
    );

    return ExportResult(
      outputPath: outputPath,
      durationMs: plan.totalDurationMs,
      fileSizeBytes: sizeBytes,
      elapsed: stopwatch.elapsed,
    );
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

extension _ListTail<T> on List<T> {
  Iterable<T> takeLast(int count) {
    if (length <= count) return this;
    return sublist(length - count);
  }
}
