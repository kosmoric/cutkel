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
  final Map<String, ({int major, int minor})> _versionCache =
      <String, ({int major, int minor})>{};

  /// Parses the FFmpeg `(major, minor)` version integers from `ffmpeg -version`.
  /// Returns `null` for git-hash/unrecognized builds.
  static ({int major, int minor})? parseFfmpegVersion(String versionOutput) {
    final firstLine = versionOutput.split(RegExp(r'\r?\n')).first;
    final match = RegExp(
      r'ffmpeg\s+version\s+[nN]?(\d+)\.(\d+)',
      caseSensitive: false,
    ).firstMatch(firstLine);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    if (major == null || minor == null) return null;
    return (major: major, minor: minor);
  }

  /// Parses the FFmpeg major version integer from `ffmpeg -version` stdout.
  /// Returns `null` for git-hash/unrecognized builds.
  static int? parseFfmpegMajorVersion(String versionOutput) =>
      parseFfmpegVersion(versionOutput)?.major;

  Future<({int major, int minor})?> _detectFfmpegVersion(
    String ffmpegPath,
  ) async {
    final cached = _versionCache[ffmpegPath];
    if (cached != null) return cached;
    try {
      final res = await Process.run(
        ffmpegPath,
        const <String>['-version'],
        runInShell: false,
      );
      final parsed = parseFfmpegVersion(res.stdout.toString());
      if (parsed != null) {
        _versionCache[ffmpegPath] = parsed;
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }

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
  Future<void> extractFullFramePng({
    required String sourcePath,
    required String outputPath,
    required bool isImage,
    int seekMs = 0,
    String? vfFilter,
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
      if (vfFilter != null && vfFilter.trim().isNotEmpty) ...<String>[
        '-vf',
        vfFilter,
      ],
      '-frames:v',
      '1',
      outputPath,
    ];

    final res = await Process.run(paths.ffmpegPath, args, runInShell: false);
    if (res.exitCode != 0) {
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
        details: res.stderr.toString().trim(),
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

    final paths = await _requirePaths();
    await outFile.parent.create(recursive: true);
    final partPath = '$outputPath.part.mp4';
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.delete();
    }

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
      '-nostats',
      '-progress',
      'pipe:1',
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

    final process = await Process.start(
      paths.ffmpegPath,
      args,
      runInShell: false,
    );

    var cancelled = false;
    cancelToken?.onCancel(() {
      cancelled = true;
      process.kill();
    });

    final parser = FfmpegProgressParser(
      totalDurationMs: durMs,
      activeStage: 'Reversing clip...',
      finalizingStage: 'Saving reversed cache...',
    );
    final stderrLines = <String>[];

    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final update = parser.parseLine(line);
      if (update != null) onProgress?.call(update);
    });

    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      if (stderrLines.length >= 40) stderrLines.removeAt(0);
      stderrLines.add(line);
    });

    final exitCode = await process.exitCode;
    await stdoutSub.cancel();
    await stderrSub.cancel();

    if (cancelled || (cancelToken?.isCancelled ?? false)) {
      if (await partFile.exists()) await partFile.delete();
      throw const CutkelException(
        CutkelErrorCode.ffmpegCancelled,
        'Reverse cancelled.',
      );
    }

    if (exitCode != 0) {
      if (await partFile.exists()) await partFile.delete();
      throw CutkelException(
        CutkelErrorCode.ffmpegFailed,
        'Failed to reverse clip (exit code $exitCode).',
        details: stderrLines.takeLast(10).join('\n'),
      );
    }

    if (await outFile.exists()) await outFile.delete();
    await partFile.rename(outputPath);
    return outputPath;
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
    List<RasterizedOverlayMask> overlayMasks = const <RasterizedOverlayMask>[],
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final paths = await _requirePaths();
    await Directory(tempWorkDir).create(recursive: true);

    final version = await _detectFfmpegVersion(paths.ffmpegPath);
    // Safely default unrecognized/git builds to `-filter_complex_script` unless
    // FFmpeg >= 7.0 is positively detected.
    final useLegacyFilterScript = version == null || version.major < 7;
    final useScaleRef =
        version != null && (version.major > 7 || (version.major == 7 && version.minor >= 1));

    final plan = FfmpegFiltergraphBuilder.build(
      project: project,
      settings: settings,
      textOverlays: textOverlays,
      overlayMasks: overlayMasks,
      useScaleRef: useScaleRef,
    );

    final filterScriptPath = p.join(tempWorkDir, 'filtergraph.txt');
    await File(filterScriptPath)
        .writeAsString(plan.filterComplexScript, flush: true);

    final outputFile = File(outputPath);
    await outputFile.parent.create(recursive: true);
    final partPath = '$outputPath.part.${settings.format.extension}';
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final cliArgs = plan.buildCliArgs(
      filterScriptPath: filterScriptPath,
      tempOutputPath: partPath,
      useLegacyFilterScript: useLegacyFilterScript,
    );

    _logger.info(
      'Export',
      'Starting FFmpeg ${settings.format.label} export (${plan.outputWidth}x${plan.outputHeight}@${plan.fps}fps, ${plan.totalDurationMs}ms)',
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

    final stageLabel = switch (settings.format) {
      ExportFormat.mp4 => 'Encoding MP4...',
      ExportFormat.gif => 'Generating optimized GIF...',
      ExportFormat.mp3 => 'Exporting MP3 audio...',
      ExportFormat.wav => 'Exporting WAV audio...',
    };
    final doneLabel = 'Finalizing ${settings.format.label}...';

    final parser = FfmpegProgressParser(
      totalDurationMs: plan.totalDurationMs,
      activeStage: stageLabel,
      finalizingStage: doneLabel,
    );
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
    final paths = await _requirePaths();
    final outputFile = File(outputPath);
    await outputFile.parent.create(recursive: true);

    final ext = p.extension(outputPath);
    final partPath = '$outputPath.part${ext.isEmpty ? '.tmp' : ext}';
    final partFile = File(partPath);
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final cliArgs = <String>[
      '-y',
      '-hide_banner',
      '-nostats',
      '-progress',
      'pipe:1',
      ...argsBeforeOutput,
      partPath,
    ];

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

    final parser = FfmpegProgressParser(
      totalDurationMs: expectedDurationMs,
      activeStage: activeStage,
      finalizingStage: finalizingStage,
    );
    final stderrLines = <String>[];

    final stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final update = parser.parseLine(line);
      if (update != null) onProgress?.call(update);
    });

    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      if (stderrLines.length >= 60) stderrLines.removeAt(0);
      stderrLines.add(line);
    });

    final exitCode = await process.exitCode;
    await stdoutSub.cancel();
    await stderrSub.cancel();
    stopwatch.stop();

    if (cancelled || (cancelToken?.isCancelled ?? false)) {
      if (await partFile.exists()) await partFile.delete();
      throw const CutkelException(
        CutkelErrorCode.ffmpegCancelled,
        'Operation cancelled.',
      );
    }

    if (exitCode != 0) {
      if (await partFile.exists()) await partFile.delete();
      final tail = stderrLines.takeLast(12).join('\n');
      _logger.error('Tools', 'FFmpeg failed ($exitCode): $tail');
      throw CutkelException(
        CutkelErrorCode.ffmpegFailed,
        'FFmpeg processing failed (exit code $exitCode).',
        details: tail,
      );
    }

    if (await outputFile.exists()) {
      await outputFile.delete();
    }
    await partFile.rename(outputPath);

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
      final paths = await _requirePaths();
      final res = await Process.run(
        paths.ffprobePath,
        <String>[
          '-v',
          'error',
          '-print_format',
          'json',
          '-show_streams',
          filePath,
        ],
        runInShell: false,
      );
      if (res.exitCode != 0) {
        return (videoCodec: null, audioCodec: null);
      }
      final decoded = jsonDecode(res.stdout.toString()) as Map<String, dynamic>;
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
    final paths = await _requirePaths();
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

    final process = await Process.start(
      paths.ffmpegPath,
      args,
      runInShell: false,
    );

    var cancelled = false;
    cancelToken?.onCancel(() {
      cancelled = true;
      process.kill();
    });

    final buf = StringBuffer();
    final stdoutSub = process.stdout.drain<void>();
    final stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(buf.writeln);

    final exitCode = await process.exitCode;
    await stdoutSub;
    await stderrSub.cancel();

    if (cancelled || (cancelToken?.isCancelled ?? false)) {
      throw const CutkelException(
        CutkelErrorCode.ffmpegCancelled,
        'Audio analysis cancelled.',
      );
    }
    if (exitCode != 0) {
      throw CutkelException(
        CutkelErrorCode.ffmpegFailed,
        'Audio analysis failed (exit code $exitCode).',
        details: buf.toString().trim(),
      );
    }
    return buf.toString();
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
