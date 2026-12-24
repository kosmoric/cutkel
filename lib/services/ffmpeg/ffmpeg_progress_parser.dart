import '../../domain/models/export_settings.dart';

/// Incremental parser for FFmpeg's `-progress pipe:1` key=value stream.
class FfmpegProgressParser {
  FfmpegProgressParser({
    required this.totalDurationMs,
    this.activeStage = 'Encoding...',
    this.finalizingStage = 'Finalizing...',
  }) : _startedAt = DateTime.now();

  final int totalDurationMs;
  final String activeStage;
  final String finalizingStage;
  final DateTime _startedAt;

  int _processedMs = 0;
  double? _fps;
  String? _speedLabel;

  /// Feeds a single stdout line and returns an updated [ExportProgress] when
  /// a progress frame completes (`progress=continue` or `progress=end`).
  ExportProgress? parseLine(String line) {
    final trimmed = line.trim();
    final eqIdx = trimmed.indexOf('=');
    if (eqIdx <= 0) return null;

    final key = trimmed.substring(0, eqIdx).trim();
    final value = trimmed.substring(eqIdx + 1).trim();

    switch (key) {
      case 'out_time_us':
      case 'out_time_ms':
        final parsed = int.tryParse(value);
        if (parsed != null && parsed >= 0) {
          // FFmpeg emits microseconds for both keys in modern builds.
          _processedMs = parsed ~/ 1000;
        }
      case 'out_time':
        final ms = _parseClock(value);
        if (ms != null) _processedMs = ms;
      case 'fps':
        final fps = double.tryParse(value);
        if (fps != null && fps > 0) _fps = fps;
      case 'speed':
        if (value.isNotEmpty && value != 'N/A') {
          _speedLabel = value;
        }
      case 'progress':
        final isEnd = value == 'end';
        final safeTotal = totalDurationMs <= 0 ? 1 : totalDurationMs;
        final fraction = isEnd
            ? 1.0
            : (_processedMs / safeTotal).clamp(0.0, 0.995);

        Duration? eta;
        if (!isEnd && fraction > 0.02) {
          final elapsedMs = DateTime.now().difference(_startedAt).inMilliseconds;
          if (elapsedMs > 400) {
            final totalEstMs = elapsedMs / fraction;
            final remainMs = (totalEstMs - elapsedMs).round();
            eta = Duration(milliseconds: remainMs > 0 ? remainMs : 0);
          }
        } else if (isEnd) {
          eta = Duration.zero;
        }

        return ExportProgress(
          fraction: fraction,
          processedMs: isEnd ? totalDurationMs : _processedMs,
          totalMs: totalDurationMs,
          fps: _fps,
          speedLabel: _speedLabel,
          eta: eta,
          stage: isEnd ? finalizingStage : activeStage,
        );
    }

    return null;
  }

  static int? _parseClock(String value) {
    final parts = value.split(':');
    if (parts.length != 3) return null;
    final hours = int.tryParse(parts[0]);
    final minutes = int.tryParse(parts[1]);
    final seconds = double.tryParse(parts[2]);
    if (hours == null || minutes == null || seconds == null) return null;
    if (seconds.isNaN || seconds < 0) return null;
    return ((hours * 3600 + minutes * 60 + seconds) * 1000).round();
  }
}
