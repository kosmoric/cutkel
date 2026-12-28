import '../../domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/project.dart';

class FfmpegCancelToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  bool get isCancelled => _isCancelled;

  void onCancel(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    for (final listener in List<void Function()>.from(_listeners)) {
      listener();
    }
    _listeners.clear();
  }
}

/// Platform-agnostic FFmpeg interface.
/// - Windows & Linux: `CliFfmpegExecutor` (`Process.start` with bundled/system CLI)
/// - Android & iOS: `FfmpegKitExecutor` (`ffmpeg_kit_flutter_new`)
abstract class FfmpegExecutor {
  Future<MediaAsset> probeAsset({
    required String assetId,
    required String filePath,
  });

  Future<List<String>> extractThumbnails({
    required String sourcePath,
    required String outputDir,
    required int durationMs,
    int maxFrames = 12,
    int height = 72,
  });

  Future<void> extractCoverFrame({
    required String sourcePath,
    required String outputPath,
    required bool isImage,
    int seekMs = 500,
  });

  /// Extracts a high-resolution lossless PNG frame at [seekMs] (used for
  /// Freeze Frame and Save Snapshot / Thumbnail actions).
  Future<void> extractFullFramePng({
    required String sourcePath,
    required String outputPath,
    required bool isImage,
    int seekMs = 0,
    String? vfFilter,
  });

  /// Generates a cached reversed MP4 (video + optional audio) for the trimmed
  /// range `[sourceInMs, sourceOutMs]` so reversed playback stays smooth.
  Future<String> renderReversedClip({
    required String sourcePath,
    required String outputPath,
    required int sourceInMs,
    required int sourceOutMs,
    required bool hasAudio,
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  });

  Future<List<double>> extractWaveformPeaks({
    required String sourcePath,
    int bucketCount = 160,
  });

  Future<ExportResult> exportProject({
    required CutkelProject project,
    required ExportSettings settings,
    required String outputPath,
    required String tempWorkDir,
    required List<RasterizedTextOverlay> textOverlays,
    List<RasterizedOverlayMask> overlayMasks = const <RasterizedOverlayMask>[],
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  });

  /// Runs a standalone FFmpeg command writing atomically to [outputPath] with
  /// live progress, ETA, and cancellation (used by Offline Media Tools).
  ///
  /// [argsBeforeOutput] must omit `-y`, `-hide_banner`, `-nostats`,
  /// `-progress pipe:1`, and the trailing output path.
  Future<ExportResult> runCustomFfmpeg({
    required List<String> argsBeforeOutput,
    required String outputPath,
    required int expectedDurationMs,
    String activeStage = 'Processing...',
    String finalizingStage = 'Finalizing...',
    void Function(ExportProgress progress)? onProgress,
    FfmpegCancelToken? cancelToken,
  });

  /// Probes primary video and audio codec names (lowercase) for a local media
  /// file so Format Converter can fast-remux H.264/AAC inputs without quality loss.
  Future<({String? videoCodec, String? audioCodec})> probeCodecs(
    String filePath,
  );

  /// Runs an audio-only FFmpeg filtergraph (e.g. `silencedetect`) over
  /// `[sourceInMs, sourceOutMs]` writing to `-f null -` and returns the
  /// diagnostic log output for pure offline DSP parsing.
  Future<String> runAudioFilterLog({
    required String sourcePath,
    required String audioFilter,
    int? sourceInMs,
    int? sourceOutMs,
    FfmpegCancelToken? cancelToken,
  });
}
