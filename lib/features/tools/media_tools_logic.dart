import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/utils/atempo_chain.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/canvas_background.dart';

/// Categories shown in the Offline Tools Hub (matching Scankel's 4-section capsule).
enum MediaToolCategory {
  compress('Compress', 'Compress'),
  quickEdit('Edit', 'Quick Edit'),
  audio('Audio', 'Audio'),
  convert('Convert', 'Convert');

  const MediaToolCategory(this.pillLabel, this.sectionTitle);
  final String pillLabel;
  final String sectionTitle;

  String get label => sectionTitle;
}

/// All 13 standalone offline media tools in Cutkel v1.6.0.
/// Note: Video-to-GIF intentionally stays inside the full Editor Export dialog
/// only and is NOT listed in the Tools Hub.
enum MediaToolKind {
  compressVideo(
    title: 'Compress Video',
    shortLabel: 'Compress Video',
    description: '4 quality tiers or exact target MB size with H.264/AAC.',
    category: MediaToolCategory.compress,
  ),
  compressImage(
    title: 'Compress Image',
    shortLabel: 'Compress Image',
    description: 'Single or batch JPG/WebP compression with compare preview.',
    category: MediaToolCategory.compress,
  ),
  quickTrim(
    title: 'Quick Trim',
    shortLabel: 'Quick Trim',
    description: 'Instant lossless cut or frame-exact re-encode with range slider.',
    category: MediaToolCategory.quickEdit,
  ),
  mergeVideos(
    title: 'Merge Videos',
    shortLabel: 'Merge Videos',
    description: 'Combine & reorder 2+ clips into one normalized MP4.',
    category: MediaToolCategory.quickEdit,
  ),
  speedReverse(
    title: 'Speed & Reverse',
    shortLabel: 'Speed & Reverse',
    description: 'Change clip speed (0.25x–4x) and/or reverse video & audio.',
    category: MediaToolCategory.quickEdit,
  ),
  resizeRatio(
    title: 'Resize / Ratio',
    shortLabel: 'Resize',
    description: 'Reframe to 16:9, 9:16, 1:1, 4:5, 21:9 or custom with blur fill.',
    category: MediaToolCategory.quickEdit,
  ),
  extractFrame(
    title: 'Extract Frame',
    shortLabel: 'Extract Frame',
    description: 'Scrub & step through any video and export a lossless PNG.',
    category: MediaToolCategory.quickEdit,
  ),
  burnSubtitles(
    title: 'Burn Subtitles',
    shortLabel: 'Burn Subtitles',
    description: 'Hardcode UTF-8 .srt captions with Kurdish/Arabic RTL shaping.',
    category: MediaToolCategory.quickEdit,
  ),
  videoToAudio(
    title: 'Video to Audio',
    shortLabel: 'Video to Audio',
    description: 'Extract clean MP3 (128–320 kbps) or lossless 48 kHz WAV.',
    category: MediaToolCategory.audio,
  ),
  textToSpeech(
    title: 'Text to Speech',
    shortLabel: 'Text to Speech',
    description: '100% offline male Piper voices with on-demand voice packs.',
    category: MediaToolCategory.audio,
  ),
  muteVideo(
    title: 'Mute Video',
    shortLabel: 'Mute Video',
    description: 'Strip audio track losslessly in under a second.',
    category: MediaToolCategory.audio,
  ),
  removeSilence(
    title: 'Remove Silence',
    shortLabel: 'Remove Silence',
    description: 'Detect and jump-cut dead air cleanly via offline DSP.',
    category: MediaToolCategory.audio,
  ),
  formatConverter(
    title: 'Format Converter',
    shortLabel: 'Format Converter',
    description: 'Convert MKV, MOV, WEBM, AVI, FLV, or TS into universal MP4.',
    category: MediaToolCategory.convert,
  );

  const MediaToolKind({
    required this.title,
    required this.shortLabel,
    required this.description,
    required this.category,
  });

  final String title;
  final String shortLabel;
  final String description;
  final MediaToolCategory category;
}

/// Output format options for the flagship Image Compressor.
enum ImageOutputFormat {
  jpg(label: 'JPG', extension: 'jpg', mimeType: 'image/jpeg'),
  webp(label: 'WebP', extension: 'webp', mimeType: 'image/webp');

  const ImageOutputFormat({
    required this.label,
    required this.extension,
    required this.mimeType,
  });

  final String label;
  final String extension;
  final String mimeType;
}

/// Four graduated compression tiers for Cutkel's flagship Image Compressor.
enum ImageCompressionTier {
  light(
    label: 'Light',
    subtitle: 'Barely noticeable',
    detail: 'Original dimensions · strips metadata · ~40–60% smaller',
    maxLongEdgePx: null,
    jpgQuality: 88,
    webpQuality: 86,
  ),
  balanced(
    label: 'Balanced',
    subtitle: 'Recommended',
    detail: 'Caps at 2400px long edge · sharp detail · ~65–80% smaller',
    maxLongEdgePx: 2400,
    jpgQuality: 76,
    webpQuality: 74,
  ),
  high(
    label: 'High',
    subtitle: 'Small file',
    detail: 'Caps at 1600px long edge · fast sharing & tight storage',
    maxLongEdgePx: 1600,
    jpgQuality: 60,
    webpQuality: 58,
  ),
  maximum(
    label: 'Maximum',
    subtitle: 'Smallest size',
    detail: 'Caps at 1080px long edge · maximum space savings',
    maxLongEdgePx: 1080,
    jpgQuality: 42,
    webpQuality: 40,
  );

  const ImageCompressionTier({
    required this.label,
    required this.subtitle,
    required this.detail,
    required this.maxLongEdgePx,
    required this.jpgQuality,
    required this.webpQuality,
  });

  final String label;
  final String subtitle;
  final String detail;
  final int? maxLongEdgePx;
  final int jpgQuality;
  final int webpQuality;

  int qualityFor(ImageOutputFormat format) =>
      format == ImageOutputFormat.jpg ? jpgQuality : webpQuality;
}

/// Four graduated compression tiers for Cutkel's flagship Video Compressor.
enum VideoCompressionTier {
  light(
    label: 'Light',
    subtitle: 'Barely noticeable',
    detail: 'Original resolution & FPS · CRF 21 · AAC 192k',
    maxHeight: null,
    maxFps: null,
    crf: 21,
    audioBitrateKbps: 192,
    estimatedVideoKbps: 5500,
  ),
  balanced(
    label: 'Balanced',
    subtitle: 'Recommended',
    detail: 'Caps at 1080p · CRF 25 · AAC 128k',
    maxHeight: 1080,
    maxFps: null,
    crf: 25,
    audioBitrateKbps: 128,
    estimatedVideoKbps: 3000,
  ),
  high(
    label: 'High',
    subtitle: 'Small file',
    detail: 'Caps at 720p · CRF 29 · AAC 96k',
    maxHeight: 720,
    maxFps: null,
    crf: 29,
    audioBitrateKbps: 96,
    estimatedVideoKbps: 1400,
  ),
  maximum(
    label: 'Maximum',
    subtitle: 'Smallest size',
    detail: 'Caps at 480p / 30fps · CRF 34 · AAC 64k',
    maxHeight: 480,
    maxFps: 30,
    crf: 34,
    audioBitrateKbps: 64,
    estimatedVideoKbps: 650,
  );

  const VideoCompressionTier({
    required this.label,
    required this.subtitle,
    required this.detail,
    required this.maxHeight,
    required this.maxFps,
    required this.crf,
    required this.audioBitrateKbps,
    required this.estimatedVideoKbps,
  });

  final String label;
  final String subtitle;
  final String detail;
  final int? maxHeight;
  final int? maxFps;
  final int crf;
  final int audioBitrateKbps;
  final int estimatedVideoKbps;
}

/// Calculated bitrate plan for Video Compressor's Target Size (MB) mode.
class VideoTargetBitratePlan {
  const VideoTargetBitratePlan({
    required this.videoBitrateKbps,
    required this.audioBitrateKbps,
    required this.estimatedBytes,
    required this.wasClampedToMinimum,
  });

  final int videoBitrateKbps;
  final int audioBitrateKbps;
  final int estimatedBytes;
  final bool wasClampedToMinimum;

  static const int minVideoBitrateKbps = 120;
  static const int maxVideoBitrateKbps = 50000;

  /// Computes a safe target bitrate from [targetMb] and [durationMs], reserving
  /// 4% headroom for MP4 container/muxer overhead.
  static VideoTargetBitratePlan calculate({
    required double targetMb,
    required int durationMs,
    required bool hasAudio,
  }) {
    final safeMb = targetMb.clamp(0.5, 10000.0);
    final durationSec = math.max(0.5, durationMs / 1000.0);
    final targetBits = safeMb * 1024.0 * 1024.0 * 8.0 * 0.96;
    final totalKbps = targetBits / durationSec / 1000.0;

    final int audioKbps;
    if (!hasAudio) {
      audioKbps = 0;
    } else if (totalKbps < 320) {
      audioKbps = 48;
    } else if (totalKbps < 750) {
      audioKbps = 64;
    } else if (totalKbps < 1800) {
      audioKbps = 96;
    } else {
      audioKbps = 128;
    }

    final rawVideoKbps = (totalKbps - audioKbps).round();
    final wasClamped = rawVideoKbps < minVideoBitrateKbps;
    final videoKbps =
        rawVideoKbps.clamp(minVideoBitrateKbps, maxVideoBitrateKbps);
    final estBytes =
        ((((videoKbps + audioKbps) * 1000.0) / 8.0) * durationSec * 1.03)
            .round();

    return VideoTargetBitratePlan(
      videoBitrateKbps: videoKbps,
      audioBitrateKbps: audioKbps,
      estimatedBytes: estBytes,
      wasClampedToMinimum: wasClamped,
    );
  }
}

/// Pure helpers for building deterministic offline FFmpeg tool arguments and
/// computing clean before/after byte readouts.
abstract final class MediaToolsLogic {
  /// Maps intuitive percentage quality (`10..98`) to FFmpeg MJPEG `-q:v`
  /// (`2` = highest quality, `31` = lowest quality).
  static int jpgQscaleFromQuality(int qualityPercent) {
    final q = qualityPercent.clamp(10, 98);
    return ((100 - q) / 3.0).round().clamp(2, 31);
  }

  /// Returns true when [bytes] starts with JPEG SOI (`0xFF 0xD8`) and ends
  /// with JPEG EOI (`0xFF 0xD9`).
  static bool isValidJpegBytes(Uint8List bytes) {
    if (bytes.length < 4) return false;
    return bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[bytes.length - 2] == 0xFF &&
        bytes[bytes.length - 1] == 0xD9;
  }

  /// Builds FFmpeg CLI args (excluding `-y`, `-hide_banner`, and output path)
  /// to compress a single image cleanly while stripping metadata bloat.
  ///
  /// Safeguards against green bottom-edge MCU artifacts on Android camera
  /// JPEGs (including UltraHDR/MPF files & odd-dimension images):
  /// - `-map 0:v:0` selects only the primary image stream (ignoring gainmaps
  ///   and embedded EXIF thumbnails).
  /// - Explicit even-dimension Lanczos scaling (`trunc(.../2)*2`, minimum 2)
  ///   on every tier (even when `maxLongEdgePx == null` or the image is below
  ///   the cap) prevents odd-row YUV 4:2:0 chroma padding bars.
  /// - Explicit `-frames:v 1 -update 1 -threads 1` and full-range `yuvj420p`
  ///   (`-strict -1`) keep single-frame JPEG output deterministic across
  ///   desktop FFmpeg and Android FFmpegKit.
  static List<String> buildImageCompressArgs({
    required String inputPath,
    required ImageOutputFormat format,
    required int qualityPercent,
    int? maxLongEdgePx,
    bool forceRgbRoundtrip = false,
  }) {
    final String scaleExpr;
    if (maxLongEdgePx != null && maxLongEdgePx > 0) {
      final cap = math.max(2, (maxLongEdgePx ~/ 2) * 2);
      scaleExpr =
          "scale='max(2,if(gt(max(iw,ih),$cap),if(gte(iw,ih),$cap,trunc(iw*$cap/ih/2)*2),trunc(iw/2)*2))':"
          "'max(2,if(gt(max(iw,ih),$cap),if(gte(iw,ih),trunc(ih*$cap/iw/2)*2,$cap),trunc(ih/2)*2))':out_range=full:flags=lanczos";
    } else {
      scaleExpr =
          "scale='max(2,trunc(iw/2)*2)':'max(2,trunc(ih/2)*2)':out_range=full:flags=lanczos";
    }

    final args = <String>[
      '-i',
      inputPath,
      '-map',
      '0:v:0',
    ];

    switch (format) {
      case ImageOutputFormat.jpg:
        final vf = forceRgbRoundtrip
            ? '$scaleExpr,format=rgb24,format=yuvj420p'
            : '$scaleExpr,format=yuvj420p';
        args.addAll(<String>[
          '-vf',
          vf,
          '-frames:v',
          '1',
          '-update',
          '1',
          '-map_metadata',
          '-1',
          '-threads',
          '1',
          '-c:v',
          'mjpeg',
          '-pix_fmt',
          'yuvj420p',
          '-strict',
          '-1',
          '-q:v',
          '${jpgQscaleFromQuality(qualityPercent)}',
        ]);
      case ImageOutputFormat.webp:
        args.addAll(<String>[
          '-vf',
          '$scaleExpr,format=rgba',
          '-frames:v',
          '1',
          '-update',
          '1',
          '-map_metadata',
          '-1',
          '-threads',
          '1',
          '-c:v',
          'libwebp',
          '-quality',
          '${qualityPercent.clamp(10, 98)}',
          '-compression_level',
          '4',
        ]);
    }
    return args;
  }

  /// Builds FFmpeg CLI args for Video Compressor (tier CRF mode OR Target MB mode).
  static List<String> buildVideoCompressArgs({
    required String inputPath,
    required VideoCompressionTier tier,
    required bool hasAudio,
    VideoTargetBitratePlan? targetPlan,
    int? sourceWidth,
    int? sourceHeight,
  }) {
    final args = <String>['-i', inputPath];
    final filters = <String>[];

    final capH = tier.maxHeight;
    if (capH != null) {
      final isPortrait =
          sourceWidth != null && sourceHeight != null && sourceHeight > sourceWidth;
      if (isPortrait) {
        filters.add(
          "scale='min(iw,$capH)':-2",
        );
      } else {
        filters.add(
          "scale=-2:'min(ih,$capH)'",
        );
      }
    } else {
      // Ensure even dimensions required by yuv420p/libx264.
      filters.add('scale=trunc(iw/2)*2:trunc(ih/2)*2');
    }

    if (tier.maxFps != null) {
      filters.add('fps=${tier.maxFps}');
    }
    filters.add('format=yuv420p');

    args.addAll(<String>[
      '-vf',
      filters.join(','),
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-pix_fmt',
      'yuv420p',
    ]);

    if (targetPlan != null) {
      final v = targetPlan.videoBitrateKbps;
      args.addAll(<String>[
        '-b:v',
        '${v}k',
        '-maxrate',
        '${(v * 1.35).round()}k',
        '-bufsize',
        '${(v * 2).round()}k',
      ]);
      if (hasAudio && targetPlan.audioBitrateKbps > 0) {
        args.addAll(<String>[
          '-c:a',
          'aac',
          '-b:a',
          '${targetPlan.audioBitrateKbps}k',
        ]);
      } else {
        args.add('-an');
      }
    } else {
      args.addAll(<String>['-crf', '${tier.crf}']);
      if (hasAudio) {
        args.addAll(<String>[
          '-c:a',
          'aac',
          '-b:a',
          '${tier.audioBitrateKbps}k',
        ]);
      } else {
        args.add('-an');
      }
    }

    args.addAll(<String>['-movflags', '+faststart']);
    return args;
  }

  /// Estimates compressed size for a CRF tier before encoding starts.
  static int estimateTierVideoBytes({
    required VideoCompressionTier tier,
    required int durationMs,
    required int originalSizeBytes,
    required bool hasAudio,
  }) {
    final sec = math.max(0.5, durationMs / 1000.0);
    final totalKbps =
        tier.estimatedVideoKbps + (hasAudio ? tier.audioBitrateKbps : 0);
    final rough = ((totalKbps * 1000.0 / 8.0) * sec).round();
    if (originalSizeBytes <= 0) return rough;
    final capFactor = switch (tier) {
      VideoCompressionTier.light => 0.72,
      VideoCompressionTier.balanced => 0.48,
      VideoCompressionTier.high => 0.30,
      VideoCompressionTier.maximum => 0.18,
    };
    return math.min(rough, (originalSizeBytes * capFactor).round());
  }

  /// Builds FFmpeg CLI args for Speed & Reverse tool (using `buildAtempoChain`).
  static List<String> buildSpeedReverseArgs({
    required String inputPath,
    required double speed,
    required bool reverse,
    required bool hasAudio,
  }) {
    final safeSpeed = speed.clamp(0.25, 4.0);
    final speedChanged = (safeSpeed - 1.0).abs() > 0.005;
    final vParts = <String>[];
    if (speedChanged) {
      vParts.add('setpts=${(1.0 / safeSpeed).toStringAsFixed(5)}*PTS');
    }
    if (reverse) {
      vParts.add('reverse');
    }
    vParts.add('format=yuv420p');

    final filters = <String>['[0:v]${vParts.join(',')}[v]'];
    if (hasAudio) {
      final aParts = <String>[];
      if (speedChanged) aParts.add(buildAtempoChain(safeSpeed));
      if (reverse) aParts.add('areverse');
      aParts.add('aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo');
      filters.add('[0:a]${aParts.join(',')}[a]');
    }

    return <String>[
      '-i',
      inputPath,
      '-filter_complex',
      filters.join(';'),
      '-map',
      '[v]',
      if (hasAudio) ...<String>['-map', '[a]'] else '-an',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      if (hasAudio) ...<String>['-c:a', 'aac', '-b:a', '192k'],
      '-movflags',
      '+faststart',
    ];
  }

  /// Builds FFmpeg CLI args for Resize / Aspect Ratio with Black, White, or Blur fill.
  static List<String> buildResizeAspectArgs({
    required String inputPath,
    required AspectRatioPreset preset,
    required CanvasBackgroundMode backgroundMode,
    required int targetHeight,
    required bool hasAudio,
    int? customWidth,
    int? customHeight,
  }) {
    final dims = preset.exportDimensions(
      targetHeight,
      customWidth: customWidth,
      customHeight: customHeight,
    );
    final w = dims.width;
    final h = dims.height;

    final String filterComplex;
    switch (backgroundMode) {
      case CanvasBackgroundMode.solidBlack:
        filterComplex =
            '[0:v]scale=$w:$h:force_original_aspect_ratio=decrease,'
            'pad=$w:$h:(ow-iw)/2:(oh-ih)/2:color=black,format=yuv420p[v]';
      case CanvasBackgroundMode.solidWhite:
        filterComplex =
            '[0:v]scale=$w:$h:force_original_aspect_ratio=decrease,'
            'pad=$w:$h:(ow-iw)/2:(oh-ih)/2:color=white,format=yuv420p[v]';
      case CanvasBackgroundMode.blurredVideo:
        filterComplex =
            '[0:v]split[bg][fg];'
            '[bg]scale=$w:$h:force_original_aspect_ratio=increase,'
            'crop=$w:$h,boxblur=20:2[bgb];'
            '[fg]scale=$w:$h:force_original_aspect_ratio=decrease[fgs];'
            '[bgb][fgs]overlay=(W-w)/2:(H-h)/2,format=yuv420p[v]';
    }

    return <String>[
      '-i',
      inputPath,
      '-filter_complex',
      filterComplex,
      '-map',
      '[v]',
      if (hasAudio) ...<String>['-map', '0:a?', '-c:a', 'aac', '-b:a', '192k'] else '-an',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
    ];
  }

  /// Formats bytes cleanly (`842 KB`, `18.2 MB`, `1.24 GB`).
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// Formats percentage savings delta (`-84%`, `+3%`, `0%`).
  static String formatSavingsPercent(int beforeBytes, int afterBytes) {
    if (beforeBytes <= 0) return '0%';
    final delta = ((afterBytes - beforeBytes) / beforeBytes * 100.0).round();
    if (delta == 0) return '0%';
    return delta < 0 ? '$delta%' : '+$delta%';
  }

  /// Formats the combined `Before → After · -XX%` badge string.
  static String formatBeforeAfter(int beforeBytes, int afterBytes) {
    return '${formatBytes(beforeBytes)} → ${formatBytes(afterBytes)} · '
        '${formatSavingsPercent(beforeBytes, afterBytes)}';
  }

  /// Checks whether a container's probed codecs can be fast-remuxed into MP4.
  static bool canFastRemuxToMp4({String? videoCodec, String? audioCodec}) {
    final vOk = videoCodec == 'h264' || videoCodec == 'avc1';
    final aOk = audioCodec == null ||
        audioCodec.isEmpty ||
        audioCodec == 'aac' ||
        audioCodec == 'mp3';
    return vOk && aOk;
  }
}
