import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/errors/cutkel_exception.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/canvas_background.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/project.dart';
import '../../domain/models/subtitle_entry.dart';
import '../../domain/models/video_clip.dart';
import '../../services/audio/silence_detector.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/ffmpeg/text_overlay_rasterizer.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/providers.dart';
import '../../services/storage/cache_manager.dart';
import '../../services/storage/project_repository.dart';
import 'media_tools_logic.dart';

class ImageCompressionItemResult {
  const ImageCompressionItemResult({
    required this.sourcePath,
    required this.outputPath,
    required this.originalBytes,
    required this.compressedBytes,
    required this.usedQuality,
    this.usedMaxEdgePx,
  });

  final String sourcePath;
  final String outputPath;
  final int originalBytes;
  final int compressedBytes;
  final int usedQuality;
  final int? usedMaxEdgePx;
}

class ToolOutputResult {
  const ToolOutputResult({
    required this.outputPath,
    required this.fileName,
    required this.mimeType,
    required this.outputBytes,
    this.originalBytes,
    this.durationMs,
    this.elapsed,
    this.summaryNote,
  });

  final String outputPath;
  final String fileName;
  final String mimeType;
  final int outputBytes;
  final int? originalBytes;
  final int? durationMs;
  final Duration? elapsed;
  final String? summaryNote;
}

final mediaToolsServiceProvider = Provider<MediaToolsService>((ref) {
  return MediaToolsService(
    ffmpeg: ref.watch(ffmpegExecutorProvider),
    picker: ref.watch(mediaPickerProvider),
    cache: ref.watch(cacheManagerProvider),
    repo: ref.watch(projectRepositoryProvider),
    rasterizer: ref.watch(textOverlayRasterizerProvider),
  );
});

/// 100% offline orchestration service for Cutkel's standalone Media Tools Hub.
/// All temporary outputs stage under `<projectsRoot>/_tools_cache/` so Settings
/// -> Clear Cache cleans them automatically.
class MediaToolsService {
  MediaToolsService({
    required this.ffmpeg,
    required this.picker,
    required this.cache,
    required this.repo,
    required this.rasterizer,
  });

  final FfmpegExecutor ffmpeg;
  final MediaPickerService picker;
  final CacheManager cache;
  final ProjectRepository repo;
  final TextOverlayRasterizer rasterizer;
  final Uuid _uuid = const Uuid();
  int _stageSeq = 0;

  Future<String> stagePath(String baseName, String extension) async {
    final root = await repo.projectsRootPath();
    final dir = Directory(cache.toolsStagingDir(root));
    await dir.create(recursive: true);
    final cleanBase = baseName
        .replaceAll(RegExp(r'[<>:"/\\|?*\s]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .trim();
    final safeBase = cleanBase.isEmpty ? 'cutkel_tool' : cleanBase;
    final ts = DateTime.now().millisecondsSinceEpoch;
    final cleanExt = extension.replaceFirst('.', '').toLowerCase();
    return p.join(dir.path, '${safeBase}_${ts}_${_stageSeq++}.$cleanExt');
  }

  Future<String> stageWorkDir(String prefix) async {
    final root = await repo.projectsRootPath();
    final dir = Directory(
      p.join(
        cache.toolsStagingDir(root),
        '${prefix}_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );
    await dir.create(recursive: true);
    return dir.path;
  }

  Future<MediaAsset> probeFile(String path) {
    return ffmpeg.probeAsset(assetId: _uuid.v4(), filePath: path);
  }

  // ---------------------------------------------------------------------------
  // A) Flagship Image Compressor (Single + Batch + Optional Target Size KB)
  // ---------------------------------------------------------------------------

  Future<ImageCompressionItemResult> compressImage({
    required String sourcePath,
    required ImageCompressionTier tier,
    required ImageOutputFormat format,
    int? targetSizeKb,
    FfmpegCancelToken? cancelToken,
  }) async {
    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) {
      throw const CutkelException(
        CutkelErrorCode.mediaMissing,
        'Selected image file does not exist.',
      );
    }
    final originalBytes = await srcFile.length();
    final baseName = '${p.basenameWithoutExtension(sourcePath)}_compressed';

    if (targetSizeKb == null || targetSizeKb <= 0) {
      final quality = tier.qualityFor(format);
      final res = await _runVerifiedImageEncode(
        sourcePath: sourcePath,
        format: format,
        qualityPercent: quality,
        maxLongEdgePx: tier.maxLongEdgePx,
        baseName: baseName,
        activeStage: 'Compressing image...',
        cancelToken: cancelToken,
      );
      return ImageCompressionItemResult(
        sourcePath: sourcePath,
        outputPath: res.outputPath,
        originalBytes: originalBytes,
        compressedBytes: res.fileSizeBytes,
        usedQuality: quality,
        usedMaxEdgePx: tier.maxLongEdgePx,
      );
    }

    // Target Size (KB) mode: iteratively find highest quality <= targetBytes.
    final outPath = await stagePath(baseName, format.extension);
    final targetBytes = targetSizeKb * 1024;
    final edgeCandidates = <int?>[
      tier.maxLongEdgePx,
      if (tier.maxLongEdgePx == null || tier.maxLongEdgePx! > 1600) 1600,
      if (tier.maxLongEdgePx == null || tier.maxLongEdgePx! > 1200) 1200,
      800,
      560,
    ];

    ImageCompressionItemResult? bestFitting;
    ImageCompressionItemResult? smallestOverall;

    for (final edgeCap in edgeCandidates) {
      if (cancelToken?.isCancelled ?? false) {
        throw const CutkelException(
          CutkelErrorCode.ffmpegCancelled,
          'Image compression cancelled.',
        );
      }

      var lo = 12;
      var hi = 92;
      for (var iter = 0; iter < 5 && lo <= hi; iter++) {
        final mid = iter == 0 ? 82 : ((lo + hi) ~/ 2);
        final res = await _runVerifiedImageEncode(
          sourcePath: sourcePath,
          format: format,
          qualityPercent: mid,
          maxLongEdgePx: edgeCap,
          baseName: '${baseName}_try_$iter',
          activeStage: 'Optimizing for $targetSizeKb KB...',
          cancelToken: cancelToken,
        );
        final candidate = ImageCompressionItemResult(
          sourcePath: sourcePath,
          outputPath: res.outputPath,
          originalBytes: originalBytes,
          compressedBytes: res.fileSizeBytes,
          usedQuality: mid,
          usedMaxEdgePx: edgeCap,
        );

        if (smallestOverall == null ||
            candidate.compressedBytes < smallestOverall.compressedBytes) {
          if (smallestOverall != null &&
              smallestOverall.outputPath != bestFitting?.outputPath) {
            await _safeDelete(smallestOverall.outputPath);
          }
          smallestOverall = candidate;
        }

        if (candidate.compressedBytes <= targetBytes) {
          if (bestFitting != null &&
              bestFitting.outputPath != smallestOverall.outputPath) {
            await _safeDelete(bestFitting.outputPath);
          }
          bestFitting = candidate;
          lo = mid + 4; // Try higher quality while staying under target.
        } else {
          if (candidate.outputPath != smallestOverall.outputPath) {
            await _safeDelete(candidate.outputPath);
          }
          hi = mid - 4;
        }
      }

      if (bestFitting != null) break;
    }

    final chosen = bestFitting ?? smallestOverall!;
    if (chosen.outputPath != outPath) {
      final targetFile = File(outPath);
      if (await targetFile.exists()) await targetFile.delete();
      await File(chosen.outputPath).rename(outPath);
    }
    if (smallestOverall != null &&
        smallestOverall.outputPath != chosen.outputPath &&
        smallestOverall.outputPath != outPath) {
      await _safeDelete(smallestOverall.outputPath);
    }

    return ImageCompressionItemResult(
      sourcePath: sourcePath,
      outputPath: outPath,
      originalBytes: originalBytes,
      compressedBytes: chosen.compressedBytes,
      usedQuality: chosen.usedQuality,
      usedMaxEdgePx: chosen.usedMaxEdgePx,
    );
  }

  // ---------------------------------------------------------------------------
  // B) Flagship Video Compressor (4 Tiers + Target Size MB)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> compressVideo({
    required MediaAsset asset,
    required VideoCompressionTier tier,
    double? targetSizeMb,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final originalBytes = await File(asset.path).length();
    final targetPlan = targetSizeMb != null && targetSizeMb > 0
        ? VideoTargetBitratePlan.calculate(
            targetMb: targetSizeMb,
            durationMs: asset.durationMs,
            hasAudio: asset.hasAudio,
          )
        : null;

    final baseName = '${p.basenameWithoutExtension(asset.path)}_compressed';
    final outPath = await stagePath(baseName, 'mp4');
    final args = MediaToolsLogic.buildVideoCompressArgs(
      inputPath: asset.path,
      tier: tier,
      hasAudio: asset.hasAudio,
      targetPlan: targetPlan,
      sourceWidth: asset.width,
      sourceHeight: asset.height,
    );

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: asset.durationMs,
      activeStage: targetPlan != null
          ? 'Compressing to ~${targetSizeMb!.toStringAsFixed(1)} MB...'
          : 'Compressing video (${tier.label})...',
      finalizingStage: 'Finalizing MP4...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.mp4',
      mimeType: 'video/mp4',
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: asset.durationMs,
      elapsed: res.elapsed,
    );
  }

  static String _videoMimeForExt(String ext) => switch (ext.toLowerCase()) {
        'mov' => 'video/quicktime',
        'mkv' => 'video/x-matroska',
        'webm' => 'video/webm',
        'avi' => 'video/x-msvideo',
        _ => 'video/mp4',
      };

  // ---------------------------------------------------------------------------
  // C1) Quick Trim (Fast Lossless `-c copy` OR Frame-Exact Re-encode)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> quickTrim({
    required MediaAsset asset,
    required int startMs,
    required int endMs,
    required bool fastLossless,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final safeStart =
        startMs.clamp(0, math.max(0, asset.durationMs - 100)).toInt();
    final safeEnd = endMs.clamp(safeStart + 100, asset.durationMs).toInt();
    final spanMs = safeEnd - safeStart;
    final originalBytes = await File(asset.path).length();
    final baseName = '${p.basenameWithoutExtension(asset.path)}_trimmed';
    final ext = fastLossless
        ? p.extension(asset.path).replaceFirst('.', '').toLowerCase()
        : 'mp4';
    final safeExt = ext.isEmpty ? 'mp4' : ext;
    final outPath = await stagePath(baseName, safeExt);

    final startSec = (safeStart / 1000.0).toStringAsFixed(3);
    final durSec = (spanMs / 1000.0).toStringAsFixed(3);

    final args = fastLossless
        ? <String>[
            '-ss',
            startSec,
            '-i',
            asset.path,
            '-t',
            durSec,
            '-c',
            'copy',
            '-avoid_negative_ts',
            'make_zero',
            if (safeExt == 'mp4' || safeExt == 'mov') ...<String>[
              '-movflags',
              '+faststart',
            ],
          ]
        : <String>[
            '-ss',
            startSec,
            '-i',
            asset.path,
            '-t',
            durSec,
            '-c:v',
            'libx264',
            '-preset',
            'veryfast',
            '-crf',
            '19',
            '-pix_fmt',
            'yuv420p',
            if (asset.hasAudio) ...<String>['-c:a', 'aac', '-b:a', '192k'] else '-an',
            '-movflags',
            '+faststart',
          ];

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: spanMs,
      activeStage: fastLossless
          ? 'Trimming losslessly...'
          : 'Trimming (frame-exact)...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.$safeExt',
      mimeType: _videoMimeForExt(safeExt),
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: spanMs,
      elapsed: res.elapsed,
      summaryNote: fastLossless ? 'Fast Lossless (-c copy)' : 'Frame-Exact H.264',
    );
  }

  // ---------------------------------------------------------------------------
  // C2) Video to Audio (MP3 128/192/320k or WAV 48kHz stereo)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> extractAudio({
    required MediaAsset asset,
    required bool isWav,
    int mp3BitrateKbps = 192,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    if (!asset.hasAudio) {
      throw const CutkelException(
        CutkelErrorCode.unsupportedMedia,
        'Selected video does not contain an audio stream.',
      );
    }
    final originalBytes = await File(asset.path).length();
    final baseName = '${p.basenameWithoutExtension(asset.path)}_audio';
    final ext = isWav ? 'wav' : 'mp3';
    final outPath = await stagePath(baseName, ext);

    final args = <String>[
      '-i',
      asset.path,
      '-vn',
      '-ar',
      '48000',
      '-ac',
      '2',
      if (isWav) ...<String>[
        '-c:a',
        'pcm_s16le',
      ] else ...<String>[
        '-c:a',
        'libmp3lame',
        '-b:a',
        '${mp3BitrateKbps}k',
      ],
    ];

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: asset.durationMs,
      activeStage: isWav ? 'Extracting WAV audio...' : 'Extracting MP3 audio...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.$ext',
      mimeType: isWav ? 'audio/wav' : 'audio/mpeg',
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: asset.durationMs,
      elapsed: res.elapsed,
      summaryNote: isWav ? '48 kHz Stereo WAV' : '$mp3BitrateKbps kbps MP3',
    );
  }

  // ---------------------------------------------------------------------------
  // C3) Mute Video (Lossless `-c:v copy -an`)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> muteVideo({
    required MediaAsset asset,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final originalBytes = await File(asset.path).length();
    final baseName = '${p.basenameWithoutExtension(asset.path)}_muted';
    final rawExt = p.extension(asset.path).replaceFirst('.', '').toLowerCase();
    final ext = rawExt == 'mov' || rawExt == 'mkv' || rawExt == 'webm'
        ? rawExt
        : 'mp4';
    final outPath = await stagePath(baseName, ext);

    final args = <String>[
      '-i',
      asset.path,
      '-c:v',
      'copy',
      '-an',
      if (ext == 'mp4' || ext == 'mov') ...<String>['-movflags', '+faststart'],
    ];

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: asset.durationMs,
      activeStage: 'Removing audio track...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.$ext',
      mimeType: _videoMimeForExt(ext),
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: asset.durationMs,
      elapsed: res.elapsed,
      summaryNote: 'Lossless video copy (-c:v copy -an)',
    );
  }

  // ---------------------------------------------------------------------------
  // C4) Merge Videos (2+ clips normalized cleanly into one MP4)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> mergeVideos({
    required List<MediaAsset> assets,
    int? targetHeightCap,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    if (assets.length < 2) {
      throw const CutkelException(
        CutkelErrorCode.exportInvalidTimeline,
        'Select at least 2 videos to merge.',
      );
    }

    final first = assets.first;
    var w = first.width ?? 1920;
    var h = first.height ?? 1080;
    if (targetHeightCap != null && math.max(w, h) > targetHeightCap) {
      if (w >= h) {
        final scale = targetHeightCap / h;
        h = targetHeightCap;
        w = (w * scale).round();
      } else {
        final scale = targetHeightCap / w;
        w = targetHeightCap;
        h = (h * scale).round();
      }
    }
    w = math.max(2, (w ~/ 2) * 2);
    h = math.max(2, (h ~/ 2) * 2);

    var totalMs = 0;
    var totalOrigBytes = 0;
    final inputArgs = <String>[];
    final filters = <String>[];
    final concatInputs = StringBuffer();

    for (var i = 0; i < assets.length; i++) {
      final a = assets[i];
      totalMs += a.durationMs;
      totalOrigBytes += await File(a.path).length();
      inputArgs.addAll(<String>['-i', a.path]);

      filters.add(
        '[$i:v]scale=$w:$h:force_original_aspect_ratio=decrease,'
        'pad=$w:$h:(ow-iw)/2:(oh-ih)/2:color=black,'
        'fps=30,setsar=1,format=yuv420p[v$i]',
      );

      final durSec = math.max(0.1, a.durationMs / 1000.0).toStringAsFixed(3);
      if (a.hasAudio) {
        filters.add(
          '[$i:a]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,'
          'asetpts=PTS-STARTPTS[a$i]',
        );
      } else {
        filters.add(
          'anullsrc=r=48000:cl=stereo:d=$durSec[a$i]',
        );
      }
      concatInputs.write('[v$i][a$i]');
    }

    filters.add(
      '${concatInputs}concat=n=${assets.length}:v=1:a=1[vout][aout]',
    );

    final outPath = await stagePath('merged_${assets.length}_clips', 'mp4');
    final args = <String>[
      ...inputArgs,
      '-filter_complex',
      filters.join(';'),
      '-map',
      '[vout]',
      '-map',
      '[aout]',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-movflags',
      '+faststart',
    ];

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: totalMs,
      activeStage: 'Merging ${assets.length} videos...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: 'merged_${assets.length}_clips.mp4',
      mimeType: 'video/mp4',
      outputBytes: res.fileSizeBytes,
      originalBytes: totalOrigBytes,
      durationMs: totalMs,
      elapsed: res.elapsed,
      summaryNote: '${assets.length} clips · $w×$h',
    );
  }

  // ---------------------------------------------------------------------------
  // C5) Speed & Reverse
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> speedAndReverse({
    required MediaAsset asset,
    required double speed,
    required bool reverse,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final originalBytes = await File(asset.path).length();
    final expectedMs =
        math.max(100, (asset.durationMs / speed.clamp(0.25, 4.0)).round());
    final tag = [
      if ((speed - 1.0).abs() > 0.01) '${speed.toStringAsFixed(2)}x',
      if (reverse) 'rev',
    ].join('_');
    final baseName =
        '${p.basenameWithoutExtension(asset.path)}_${tag.isEmpty ? 'edited' : tag}';
    final outPath = await stagePath(baseName, 'mp4');

    final args = MediaToolsLogic.buildSpeedReverseArgs(
      inputPath: asset.path,
      speed: speed,
      reverse: reverse,
      hasAudio: asset.hasAudio,
    );

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: expectedMs,
      activeStage: reverse
          ? 'Reversing & adjusting speed...'
          : 'Applying ${speed.toStringAsFixed(2)}x speed...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.mp4',
      mimeType: 'video/mp4',
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: expectedMs,
      elapsed: res.elapsed,
      summaryNote: '${speed.toStringAsFixed(2)}x${reverse ? ' · Reversed' : ''}',
    );
  }

  // ---------------------------------------------------------------------------
  // C6) Resize / Aspect Ratio
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> resizeAspectRatio({
    required MediaAsset asset,
    required AspectRatioPreset preset,
    required CanvasBackgroundMode backgroundMode,
    required int targetHeight,
    int? customWidth,
    int? customHeight,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final originalBytes = await File(asset.path).length();
    final dims = preset.exportDimensions(
      targetHeight,
      customWidth: customWidth,
      customHeight: customHeight,
    );
    final label = preset.resolveLabel(
      customWidth: customWidth,
      customHeight: customHeight,
    );
    final baseName =
        '${p.basenameWithoutExtension(asset.path)}_${label.replaceAll(':', 'x')}';
    final outPath = await stagePath(baseName, 'mp4');

    final args = MediaToolsLogic.buildResizeAspectArgs(
      inputPath: asset.path,
      preset: preset,
      backgroundMode: backgroundMode,
      targetHeight: targetHeight,
      hasAudio: asset.hasAudio,
      customWidth: customWidth,
      customHeight: customHeight,
    );

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: asset.durationMs,
      activeStage: 'Reframing to $label (${dims.width}×${dims.height})...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.mp4',
      mimeType: 'video/mp4',
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: asset.durationMs,
      elapsed: res.elapsed,
      summaryNote: '$label · ${dims.width}×${dims.height} · ${backgroundMode.label}',
    );
  }

  // ---------------------------------------------------------------------------
  // C7) Format Converter (MKV/MOV/WEBM/AVI/FLV/TS -> Universal MP4)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> convertToMp4({
    required MediaAsset asset,
    required bool fastRemux,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final originalBytes = await File(asset.path).length();
    final baseName = '${p.basenameWithoutExtension(asset.path)}_converted';
    final outPath = await stagePath(baseName, 'mp4');

    final args = fastRemux
        ? <String>[
            '-i',
            asset.path,
            '-c',
            'copy',
            '-movflags',
            '+faststart',
          ]
        : <String>[
            '-i',
            asset.path,
            '-c:v',
            'libx264',
            '-preset',
            'veryfast',
            '-crf',
            '20',
            '-pix_fmt',
            'yuv420p',
            if (asset.hasAudio) ...<String>['-c:a', 'aac', '-b:a', '192k'] else '-an',
            '-movflags',
            '+faststart',
          ];

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: asset.durationMs,
      activeStage: fastRemux
          ? 'Fast remuxing into MP4...'
          : 'Converting to H.264 / AAC MP4...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.mp4',
      mimeType: 'video/mp4',
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: asset.durationMs,
      elapsed: res.elapsed,
      summaryNote: fastRemux ? 'Lossless Fast Remux' : 'H.264 + AAC Transcode',
    );
  }

  // ---------------------------------------------------------------------------
  // C8) Extract Frame (Lossless PNG at exact timestamp)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> extractFramePng({
    required MediaAsset asset,
    required int seekMs,
  }) async {
    final baseName =
        '${p.basenameWithoutExtension(asset.path)}_frame_${seekMs}ms';
    final outPath = await stagePath(baseName, 'png');
    await ffmpeg.extractFullFramePng(
      sourcePath: asset.path,
      outputPath: outPath,
      isImage: false,
      seekMs: seekMs,
    );
    final size = await File(outPath).length();
    return ToolOutputResult(
      outputPath: outPath,
      fileName: '$baseName.png',
      mimeType: 'image/png',
      outputBytes: size,
      summaryNote: 'Lossless PNG frame',
    );
  }

  // ---------------------------------------------------------------------------
  // C9) Burn Subtitles (.srt with Kurdish/Arabic RTL HarfBuzz PNGs)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> burnSubtitles({
    required MediaAsset asset,
    required List<SubtitleEntry> subtitles,
    required SubtitleStyle style,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    if (subtitles.isEmpty) {
      throw const CutkelException(
        CutkelErrorCode.invalidProjectData,
        'The selected .srt file has no subtitle entries.',
      );
    }
    final originalBytes = await File(asset.path).length();
    final workDir = await stageWorkDir('burn_srt');
    final baseName = '${p.basenameWithoutExtension(asset.path)}_subtitled';
    final outPath = await stagePath(baseName, 'mp4');

    final w = asset.width ?? 1920;
    final h = asset.height ?? 1080;
    final preset = AspectRatioPreset.custom;

    final tempProject = CutkelProject(
      id: 'tool_srt_${DateTime.now().millisecondsSinceEpoch}',
      name: baseName,
      createdAtMs: 0,
      updatedAtMs: 0,
      aspectRatio: preset,
      customAspectWidth: w,
      customAspectHeight: h,
      assets: <MediaAsset>[asset],
      videoClips: <VideoClip>[
        VideoClip(
          id: 'vc_main',
          assetId: asset.id,
          sourceInMs: 0,
          sourceOutMs: asset.durationMs,
        ),
      ],
      subtitles: subtitles,
      subtitleStyle: style,
    );

    final settings = ExportSettings(
      format: ExportFormat.mp4,
      resolution: math.min(w, h) >= 1080
          ? ExportResolution.fhd1080
          : ExportResolution.hd720,
      fps: (asset.fps ?? 30).round().clamp(24, 60),
      quality: ExportQuality.balanced,
    );
    final dims = settings.dimensionsFor(
      preset,
      customWidth: w,
      customHeight: h,
    );

    onProgress?.call(
      ExportProgress(
        fraction: 0.04,
        processedMs: 0,
        totalMs: asset.durationMs,
        stage: 'Rendering ${subtitles.length} RTL/UTF-8 captions...',
      ),
    );

    final overlays = await rasterizer.rasterizeAll(
      clips: const [],
      subtitles: subtitles,
      subtitleStyle: style,
      canvasWidth: dims.width,
      canvasHeight: dims.height,
      outputDir: p.join(workDir, 'pngs'),
    );

    try {
      final res = await ffmpeg.exportProject(
        project: tempProject,
        settings: settings,
        outputPath: outPath,
        tempWorkDir: workDir,
        textOverlays: overlays,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
      return ToolOutputResult(
        outputPath: res.outputPath,
        fileName: '$baseName.mp4',
        mimeType: 'video/mp4',
        outputBytes: res.fileSizeBytes,
        originalBytes: originalBytes,
        durationMs: asset.durationMs,
        elapsed: res.elapsed,
        summaryNote: '${subtitles.length} subtitles burned · ${dims.width}×${dims.height}',
      );
    } finally {
      await cache.cleanupDirectory(workDir);
    }
  }

  /// Opens the containing folder on desktop (Windows/Linux).
  Future<void> openContainingFolder(String filePath) async {
    final folder = p.dirname(filePath);
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', <String>[folder]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', <String>[folder]);
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // C10) Auto Silence Remover (Offline DSP Jump-Cut Export)
  // ---------------------------------------------------------------------------

  Future<ToolOutputResult> removeSilenceJumpCut({
    required MediaAsset asset,
    required List<TimeIntervalMs> keptSegments,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    if (keptSegments.isEmpty) {
      throw const CutkelException(
        CutkelErrorCode.exportInvalidTimeline,
        'No audible segments remaining to export.',
      );
    }

    final isVideo = asset.type == MediaAssetType.video;
    final originalBytes = await File(asset.path).length();
    final baseName = '${p.basenameWithoutExtension(asset.path)}_nosilence';
    final srcExt = p.extension(asset.path).replaceFirst('.', '').toLowerCase();
    final outExt = isVideo ? 'mp4' : (srcExt == 'wav' ? 'wav' : 'mp3');
    final outPath = await stagePath(baseName, outExt);

    final keptDurationMs =
        keptSegments.fold<int>(0, (sum, seg) => sum + seg.durationMs);
    final filterComplex = SilenceDetector.buildJumpCutFiltergraph(
      keptSegments: keptSegments,
      hasVideo: isVideo,
      hasAudio: true,
    );

    final args = <String>[
      '-i',
      asset.path,
      '-filter_complex',
      filterComplex,
      if (isVideo) ...<String>[
        '-map',
        '[vout]',
        '-map',
        '[aout]',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '19',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
      ] else ...<String>[
        '-map',
        '[aout]',
        if (outExt == 'wav') ...<String>[
          '-c:a',
          'pcm_s16le',
        ] else ...<String>[
          '-c:a',
          'libmp3lame',
          '-b:a',
          '192k',
        ],
      ],
    ];

    final res = await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: math.max(500, keptDurationMs),
      activeStage: 'Cutting silent gaps...',
      finalizingStage: 'Finalizing ${outExt.toUpperCase()}...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    final mime = switch (outExt) {
      'wav' => 'audio/wav',
      'mp3' => 'audio/mpeg',
      _ => 'video/mp4',
    };

    return ToolOutputResult(
      outputPath: res.outputPath,
      fileName: '$baseName.$outExt',
      mimeType: mime,
      outputBytes: res.fileSizeBytes,
      originalBytes: originalBytes,
      durationMs: keptDurationMs,
      elapsed: res.elapsed,
      summaryNote: '${keptSegments.length} speech segments joined',
    );
  }

  Future<ExportResult> _runVerifiedImageEncode({
    required String sourcePath,
    required ImageOutputFormat format,
    required int qualityPercent,
    required int? maxLongEdgePx,
    required String baseName,
    required String activeStage,
    FfmpegCancelToken? cancelToken,
  }) async {
    Future<ExportResult> attempt({required bool forceRgbRoundtrip}) async {
      final outPath = await stagePath(baseName, format.extension);
      final args = MediaToolsLogic.buildImageCompressArgs(
        inputPath: sourcePath,
        format: format,
        qualityPercent: qualityPercent,
        maxLongEdgePx: maxLongEdgePx,
        forceRgbRoundtrip: forceRgbRoundtrip,
      );
      return ffmpeg.runCustomFfmpeg(
        argsBeforeOutput: args,
        outputPath: outPath,
        expectedDurationMs: 1000,
        activeStage: activeStage,
        cancelToken: cancelToken,
      );
    }

    var res = await attempt(forceRgbRoundtrip: false);
    if (format == ImageOutputFormat.jpg &&
        !await _hasValidJpegMarkers(res.outputPath)) {
      await _safeDelete(res.outputPath);
      res = await attempt(forceRgbRoundtrip: true);
      if (!await _hasValidJpegMarkers(res.outputPath)) {
        await _safeDelete(res.outputPath);
        throw const CutkelException(
          CutkelErrorCode.ffmpegFailed,
          'Compressed JPEG failed integrity check (missing SOI/EOI markers).',
        );
      }
    }
    return res;
  }

  Future<bool> _hasValidJpegMarkers(String path) async {
    final file = File(path);
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length < 4) return false;
    final raf = await file.open();
    try {
      final head = await raf.read(2);
      await raf.setPosition(length - 2);
      final tail = await raf.read(2);
      if (head.length < 2 || tail.length < 2) return false;
      return head[0] == 0xFF &&
          head[1] == 0xD8 &&
          tail[0] == 0xFF &&
          tail[1] == 0xD9;
    } finally {
      await raf.close();
    }
  }

  Future<void> _safeDelete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
