import 'dart:math' as math;

import 'aspect_ratio_preset.dart';

enum ExportFormat {
  mp4(label: 'MP4', subtitle: 'H.264 + AAC', extension: 'mp4'),
  gif(label: 'GIF', subtitle: 'Animated', extension: 'gif'),
  mp3(label: 'MP3', subtitle: 'Audio only', extension: 'mp3'),
  wav(label: 'WAV', subtitle: 'Lossless audio', extension: 'wav');

  const ExportFormat({
    required this.label,
    required this.subtitle,
    required this.extension,
  });

  final String label;
  final String subtitle;
  final String extension;

  bool get isAudioOnly => this == mp3 || this == wav;
  bool get isVideo => this == mp4;
}

enum ExportResolution {
  hd720(label: '720p', subtitle: 'HD', tier: 720),
  fhd1080(label: '1080p', subtitle: 'Full HD', tier: 1080),
  qhd1440(label: '1440p', subtitle: '2K QHD', tier: 1440),
  uhd2160(label: '2160p', subtitle: '4K UHD', tier: 2160);

  const ExportResolution({
    required this.label,
    required this.subtitle,
    required this.tier,
  });

  final String label;
  final String subtitle;
  final int tier;
}

enum ExportQuality {
  low(label: 'Low'),
  balanced(label: 'Balanced'),
  high(label: 'High'),
  custom(label: 'Custom');

  const ExportQuality({required this.label});

  final String label;
}

class ExportSettings {
  const ExportSettings({
    this.format = ExportFormat.mp4,
    this.resolution = ExportResolution.fhd1080,
    this.fps = 30,
    this.gifFps = 15,
    this.quality = ExportQuality.balanced,
    this.customBitrateMbps = 10.0,
  });

  final ExportFormat format;
  final ExportResolution resolution;
  final int fps;
  final int gifFps;
  final ExportQuality quality;
  final double customBitrateMbps;

  ({int width, int height}) dimensionsFor(
    AspectRatioPreset preset, {
    int? customWidth,
    int? customHeight,
  }) {
    final base = preset.exportDimensions(
      resolution.tier,
      customWidth: customWidth,
      customHeight: customHeight,
    );
    if (format != ExportFormat.gif) return base;
    // Cap GIF long side to 800px so palette generation stays safe across
    // desktop and mobile devices without running out of memory.
    final maxLong = math.max(base.width, base.height);
    if (maxLong <= 800) return base;
    final scale = 800.0 / maxLong;
    final w = math.max(160, ((base.width * scale) / 2).round() * 2);
    final h = math.max(160, ((base.height * scale) / 2).round() * 2);
    return (width: w, height: h);
  }

  /// Target H.264 video bitrate in kbps for the selected resolution, FPS, and quality.
  int get videoBitrateKbps {
    if (quality == ExportQuality.custom) {
      return (customBitrateMbps.clamp(1.0, 80.0) * 1000).round();
    }
    final base30 = switch (resolution) {
      ExportResolution.hd720 => 4000,
      ExportResolution.fhd1080 => 8000,
      ExportResolution.qhd1440 => 16000,
      ExportResolution.uhd2160 => 35000,
    };
    final fpsMul = fps >= 60 ? 1.4 : (fps <= 24 ? 0.9 : 1.0);
    final qualityMul = switch (quality) {
      ExportQuality.low => 0.45,
      ExportQuality.balanced => 1.0,
      ExportQuality.high => 1.75,
      ExportQuality.custom => 1.0,
    };
    return math.max(600, (base30 * fpsMul * qualityMul).round());
  }

  /// Target audio bitrate in kbps for MP4 (AAC) or MP3 export.
  int get audioBitrateKbps => switch (quality) {
        ExportQuality.low => 128,
        ExportQuality.balanced => 192,
        ExportQuality.high => 256,
        ExportQuality.custom => 192,
      };

  /// Approximate output size in bytes for UI readout before encoding starts.
  int estimateFileSizeBytes({
    required int durationMs,
    required AspectRatioPreset aspectRatio,
    int? customWidth,
    int? customHeight,
  }) {
    final sec = math.max(0.1, durationMs / 1000.0);
    switch (format) {
      case ExportFormat.mp4:
        final totalKbps = videoBitrateKbps + audioBitrateKbps;
        return ((totalKbps * 1000.0 / 8.0) * sec).round();
      case ExportFormat.mp3:
        return ((audioBitrateKbps * 1000.0 / 8.0) * sec).round();
      case ExportFormat.wav:
        // 48 kHz * 16-bit (2 bytes) * 2 channels.
        return (48000 * 2 * 2 * sec).round();
      case ExportFormat.gif:
        final dims = dimensionsFor(
          aspectRatio,
          customWidth: customWidth,
          customHeight: customHeight,
        );
        // Empirical palette-optimized bayer GIF ratio (~0.05 bytes/px/frame).
        return (dims.width * dims.height * gifFps * sec * 0.05).round();
    }
  }

  String formatEstimatedSize({
    required int durationMs,
    required AspectRatioPreset aspectRatio,
    int? customWidth,
    int? customHeight,
  }) {
    final bytes = estimateFileSizeBytes(
      durationMs: durationMs,
      aspectRatio: aspectRatio,
      customWidth: customWidth,
      customHeight: customHeight,
    );
    if (bytes < 1024 * 1024) {
      return '~${(bytes / 1024).toStringAsFixed(0)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '~${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '~${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  ExportSettings copyWith({
    ExportFormat? format,
    ExportResolution? resolution,
    int? fps,
    int? gifFps,
    ExportQuality? quality,
    double? customBitrateMbps,
  }) {
    return ExportSettings(
      format: format ?? this.format,
      resolution: resolution ?? this.resolution,
      fps: fps ?? this.fps,
      gifFps: gifFps ?? this.gifFps,
      quality: quality ?? this.quality,
      customBitrateMbps:
          (customBitrateMbps ?? this.customBitrateMbps).clamp(1.0, 80.0),
    );
  }
}

class ExportProgress {
  const ExportProgress({
    required this.fraction,
    required this.processedMs,
    required this.totalMs,
    this.fps,
    this.speedLabel,
    this.eta,
    this.stage = 'Rendering...',
  });

  final double fraction;
  final int processedMs;
  final int totalMs;
  final double? fps;
  final String? speedLabel;
  final Duration? eta;
  final String stage;

  int get percent => (fraction.clamp(0.0, 1.0) * 100).round();
}

class ExportResult {
  const ExportResult({
    required this.outputPath,
    required this.durationMs,
    required this.fileSizeBytes,
    required this.elapsed,
  });

  final String outputPath;
  final int durationMs;
  final int fileSizeBytes;
  final Duration elapsed;
}
