import 'aspect_ratio_preset.dart';

enum ExportResolution {
  hd720(label: '720p', tier: 720),
  fhd1080(label: '1080p', tier: 1080);

  const ExportResolution({
    required this.label,
    required this.tier,
  });

  final String label;
  final int tier;
}

class ExportSettings {
  const ExportSettings({
    this.resolution = ExportResolution.fhd1080,
    this.fps = 30,
  });

  final ExportResolution resolution;
  final int fps;

  ({int width, int height}) dimensionsFor(AspectRatioPreset preset) =>
      preset.exportDimensions(resolution.tier);

  ExportSettings copyWith({
    ExportResolution? resolution,
    int? fps,
  }) {
    return ExportSettings(
      resolution: resolution ?? this.resolution,
      fps: fps ?? this.fps,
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
    this.stage = 'Rendering MP4...',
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
