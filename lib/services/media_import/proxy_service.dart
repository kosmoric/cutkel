import 'dart:io';
import 'dart:math' as math;

import '../../core/logging/local_logger.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../ffmpeg/ffmpeg_executor.dart';
import '../storage/cache_manager.dart';

/// Offline 4K / High-Resolution **Proxy Editing Service**.
///
/// Generates lightweight `<=540p` intra-rich H.264 editing proxies inside
/// `<projectDir>/cache/proxies/<assetId>_proxy.mp4` for butter-smooth timeline
/// scrubbing on mobile & laptops while keeping original full-resolution assets
/// untouched for Export, Freeze Frame, and PNG Snapshots.
class ProxyService {
  ProxyService({
    required this.ffmpeg,
    required this.cache,
    LocalLogger? logger,
  }) : _logger = logger ?? LocalLogger();

  final FfmpegExecutor ffmpeg;
  final CacheManager cache;
  final LocalLogger _logger;

  final Map<String, Future<String>> _inFlight = <String, Future<String>>{};

  /// Maximum vertical resolution for generated editing proxies.
  static const int maxProxyHeight = 540;

  /// Returns `true` for high-resolution video assets (`> 1080p`, e.g. 2K/4K).
  static bool isHighResolutionVideo(MediaAsset asset) {
    if (asset.type != MediaAssetType.video) return false;
    final w = asset.width ?? 0;
    final h = asset.height ?? 0;
    return h > 1080 || w > 1920;
  }

  /// Builds fast-scrubbing proxy FFmpeg encoding arguments:
  /// - Scales down to max 540p even dimensions (`trunc(min(540,ih)/2)*2`)
  /// - `libx264 -preset ultrafast -crf 26 -g 15 -bf 0` (frequent keyframes,
  ///   zero B-frames for instant frame-accurate seeking)
  /// - Preserves exact source duration, FPS sync, and optional `AAC 96k` audio.
  static List<String> buildProxyEncodeArgs({
    required String sourcePath,
    required bool hasAudio,
  }) {
    return <String>[
      '-i',
      sourcePath,
      '-map',
      '0:v:0',
      if (hasAudio) ...<String>['-map', '0:a:0?'],
      '-vf',
      "scale=-2:'trunc(min($maxProxyHeight,ih)/2)*2'",
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-crf',
      '26',
      '-g',
      '15',
      '-bf',
      '0',
      '-pix_fmt',
      'yuv420p',
      if (hasAudio) ...<String>['-c:a', 'aac', '-b:a', '96k'] else '-an',
      '-movflags',
      '+faststart',
    ];
  }

  /// Deterministic cache location for [assetId]'s proxy inside [projectDir].
  String proxyPathFor(String projectDir, String assetId) =>
      cache.proxyVideoPath(projectDir, assetId);

  /// Returns `true` when a valid, non-empty proxy file already exists on disk.
  Future<bool> hasReadyProxy(String projectDir, String assetId) async {
    final file = File(proxyPathFor(projectDir, assetId));
    if (!await file.exists()) return false;
    return await file.length() > 1024;
  }

  /// Scans `<projectDir>/cache/proxies/` and returns ready proxy paths mapped
  /// by `asset.id` for all video assets in [assets].
  Future<Map<String, String>> listReadyProxies(
    String projectDir,
    Iterable<MediaAsset> assets,
  ) async {
    final ready = <String, String>{};
    for (final asset in assets) {
      if (asset.type != MediaAssetType.video || asset.isMissing) continue;
      if (await hasReadyProxy(projectDir, asset.id)) {
        ready[asset.id] = proxyPathFor(projectDir, asset.id);
      }
    }
    return ready;
  }

  /// Generates (or returns existing cached) 540p editing proxy for [asset].
  /// Deduplicates concurrent calls for the same asset cleanly.
  Future<String> generateProxy({
    required String projectDir,
    required MediaAsset asset,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    final outPath = proxyPathFor(projectDir, asset.id);
    if (await hasReadyProxy(projectDir, asset.id)) {
      return outPath;
    }

    final existing = _inFlight[outPath];
    if (existing != null) return existing;

    final future = _encodeProxy(
      asset: asset,
      outPath: outPath,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    _inFlight[outPath] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(outPath);
    }
  }

  Future<String> _encodeProxy({
    required MediaAsset asset,
    required String outPath,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  }) async {
    await Directory(File(outPath).parent.path).create(recursive: true);
    final args = buildProxyEncodeArgs(
      sourcePath: asset.path,
      hasAudio: asset.hasAudio,
    );
    _logger.info(
      'Proxy',
      'Generating 540p editing proxy for ${asset.displayName} (${asset.width ?? '?'}x${asset.height ?? '?'})',
    );
    await ffmpeg.runCustomFfmpeg(
      argsBeforeOutput: args,
      outputPath: outPath,
      expectedDurationMs: math.max(500, asset.durationMs),
      activeStage: 'Generating proxy...',
      finalizingStage: 'Finalizing proxy...',
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    return outPath;
  }
}
