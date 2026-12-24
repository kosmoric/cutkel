import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';

/// Adaptive monochrome timeline ruler painting crisp major & minor ticks.
class TimelineRulerPainter extends CustomPainter {
  const TimelineRulerPainter({
    required this.pixelsPerSecond,
    required this.totalWidthPx,
  });

  final double pixelsPerSecond;
  final double totalWidthPx;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = AppTheme.surface;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final bottomLine = Paint()
      ..color = AppTheme.border
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      bottomLine,
    );

    final majorSec = _pickMajorIntervalSeconds(pixelsPerSecond);
    final minorCount = majorSec >= 10 ? 5 : (majorSec >= 1 ? 4 : 2);
    final minorSec = majorSec / minorCount;

    final majorPaint = Paint()
      ..color = AppTheme.borderStrong
      ..strokeWidth = 1;
    final minorPaint = Paint()
      ..color = AppTheme.border
      ..strokeWidth = 1;

    final maxSeconds = (totalWidthPx / pixelsPerSecond) + majorSec;
    var step = 0;
    while (step * minorSec <= maxSeconds) {
      final tSec = step * minorSec;
      final x = tSec * pixelsPerSecond;
      if (x > size.width + 4) break;

      final isMajor = step % minorCount == 0;
      final tickHeight = isMajor ? 10.0 : 5.0;
      canvas.drawLine(
        Offset(x, size.height - tickHeight),
        Offset(x, size.height),
        isMajor ? majorPaint : minorPaint,
      );

      if (isMajor) {
        final label = TimecodeFormatter.formatCompact((tSec * 1000).round());
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: AppTheme.monoStyle.copyWith(
              fontSize: 10,
              color: AppTheme.textMuted,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + 4, 4));
      }
      step++;
    }
  }

  static double _pickMajorIntervalSeconds(double pps) {
    const candidates = <double>[1, 2, 5, 10, 15, 30, 60, 120, 300];
    for (final c in candidates) {
      if (c * pps >= 72) return c;
    }
    return 300;
  }

  @override
  bool shouldRepaint(covariant TimelineRulerPainter oldDelegate) =>
      oldDelegate.pixelsPerSecond != pixelsPerSecond ||
      oldDelegate.totalWidthPx != totalWidthPx;
}

/// Renders crisp monochrome peak waveform bars for an Audio or Video clip,
/// including visual fade-in / fade-out tapering when configured.
class AudioWaveformPainter extends CustomPainter {
  const AudioWaveformPainter({
    required this.peaks,
    required this.color,
    this.inRatio = 0.0,
    this.outRatio = 1.0,
    this.volume = 1.0,
    this.isMuted = false,
    this.fadeInRatio = 0.0,
    this.fadeOutRatio = 0.0,
  });

  final List<double> peaks;
  final Color color;
  final double inRatio;
  final double outRatio;
  final double volume;
  final bool isMuted;
  final double fadeInRatio;
  final double fadeOutRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final baselinePaint = Paint()
      ..color = color.withValues(alpha: isMuted ? 0.14 : 0.25)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), baselinePaint);

    if (peaks.isEmpty || size.width < 4) return;

    final startIdx = (inRatio.clamp(0.0, 1.0) * (peaks.length - 1)).floor();
    final endIdx = math.max(
      startIdx + 1,
      (outRatio.clamp(0.0, 1.0) * peaks.length).ceil(),
    );
    final sliceLen = (endIdx - startIdx).clamp(1, peaks.length);

    final barStep = 3.5;
    final barCount = (size.width / barStep).floor().clamp(1, 500);
    final baseGain = isMuted ? 0.14 : volume.clamp(0.0, 2.0);
    final maxHalf = (size.height * 0.42).clamp(2.0, size.height);
    final fi = fadeInRatio.clamp(0.0, 0.9);
    final fo = fadeOutRatio.clamp(0.0, 0.9);

    final barPaint = Paint()
      ..color = isMuted
          ? AppTheme.textMuted.withValues(alpha: 0.35)
          : color.withValues(alpha: 0.85)
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < barCount; i++) {
      final frac = i / barCount;
      var fadeGain = 1.0;
      if (fi > 0 && frac < fi) {
        fadeGain *= (frac / fi).clamp(0.0, 1.0);
      }
      if (fo > 0 && frac > 1.0 - fo) {
        fadeGain *= ((1.0 - frac) / fo).clamp(0.0, 1.0);
      }
      final peakIdx = (startIdx + (frac * sliceLen).floor())
          .clamp(0, peaks.length - 1);
      final amp = (peaks[peakIdx] * baseGain * fadeGain).clamp(0.04, 1.0) * maxHalf;
      final x = i * barStep + 1.5;
      canvas.drawLine(Offset(x, midY - amp), Offset(x, midY + amp), barPaint);
    }

    if (fi > 0 || fo > 0) {
      final fadePaint = Paint()
        ..color = AppTheme.accent.withValues(alpha: 0.45)
        ..strokeWidth = 1.0;
      if (fi > 0) {
        canvas.drawLine(
          Offset(0, size.height - 1),
          Offset(size.width * fi, 1),
          fadePaint,
        );
      }
      if (fo > 0) {
        canvas.drawLine(
          Offset(size.width * (1.0 - fo), 1),
          Offset(size.width, size.height - 1),
          fadePaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant AudioWaveformPainter oldDelegate) =>
      oldDelegate.peaks != peaks ||
      oldDelegate.color != color ||
      oldDelegate.inRatio != inRatio ||
      oldDelegate.outRatio != outRatio ||
      oldDelegate.volume != volume ||
      oldDelegate.isMuted != isMuted ||
      oldDelegate.fadeInRatio != fadeInRatio ||
      oldDelegate.fadeOutRatio != fadeOutRatio;
}
