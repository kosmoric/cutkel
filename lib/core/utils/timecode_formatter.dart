/// Formats millisecond timestamps into crisp tabular timecodes.
abstract final class TimecodeFormatter {
  /// Formats [ms] as `MM:SS.cc` (centiseconds) or `HH:MM:SS.cc` if >= 1 hour.
  static String formatTimecode(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final totalSeconds = clamped ~/ 1000;
    final centis = (clamped % 1000) ~/ 10;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;

    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    final cc = centis.toString().padLeft(2, '0');
    if (hours > 0) {
      final hh = hours.toString().padLeft(2, '0');
      return '$hh:$mm:$ss.$cc';
    }
    return '$mm:$ss.$cc';
  }

  /// Formats [ms] as `MM:SS` or `HH:MM:SS` for cards and timeline rulers.
  static String formatCompact(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final totalSeconds = clamped ~/ 1000;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;

    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }

  /// Formats [ms] into seconds with 3 decimals for FFmpeg filter expressions.
  static String formatFfmpegSeconds(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    return (clamped / 1000.0).toStringAsFixed(3);
  }

  /// Formats remaining seconds into human-readable ETA text.
  static String formatEta(Duration? eta) {
    if (eta == null || eta.isNegative) return 'Calculating...';
    final totalSec = eta.inSeconds;
    if (totalSec < 60) return '${totalSec}s left';
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '${mins}m ${secs.toString().padLeft(2, '0')}s left';
  }
}
