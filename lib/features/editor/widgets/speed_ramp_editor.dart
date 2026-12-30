import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/speed_ramp.dart';

/// Interactive monochrome Velocity Curve Editor for Cutkel Desktop Pro.
///
/// Plots normalized clip progress `[0, 1]` along X and playback speed
/// `[0.25x, 8.0x]` along a logarithmic Y axis (so slow-motion `0.25x–1.0x`
/// has the same generous drag precision as `1.0x–8.0x` fast-motion) on
/// `#09090B` with `#27272A` grid lines, a `1.0x` baseline, and draggable
/// circular control points.
///
/// - Drag any control point to adjust time & speed (endpoints move vertically).
/// - Tap anywhere on the curve to add a new control point.
/// - Right-click an interior control point (or tap Delete Point) to remove it.
class SpeedRampCurveEditor extends StatefulWidget {
  const SpeedRampCurveEditor({
    super.key,
    required this.curve,
    required this.onChanged,
    this.playheadSourceFrac,
    this.onDragStart,
    this.onDragEnd,
    this.height = 176,
  });

  final SpeedRampCurve curve;
  final ValueChanged<SpeedRampCurve> onChanged;

  /// Optional normalized source position (`0..1`) showing the current playhead.
  final double? playheadSourceFrac;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;
  final double height;

  @override
  State<SpeedRampCurveEditor> createState() => _SpeedRampCurveEditorState();
}

class _SpeedRampCurveEditorState extends State<SpeedRampCurveEditor> {
  static const double _padLeft = 34;
  static const double _padRight = 14;
  static const double _padTop = 16;
  static const double _padBottom = 18;
  static const double _minLog = -2.0; // log2(0.25) = -2
  static const double _maxLog = 3.0; // log2(8.0) = +3

  int? _selectedIdx;
  int? _draggingIdx;
  Size _lastSize = const Size(240, 176);

  static double _speedToNormY(double speed) {
    final safe = speed.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed);
    final log2V = math.log(safe) / math.ln2;
    return ((log2V - _minLog) / (_maxLog - _minLog)).clamp(0.0, 1.0);
  }

  static double _normYToSpeed(double normY) {
    final log2V = _minLog + normY.clamp(0.0, 1.0) * (_maxLog - _minLog);
    final raw = math.pow(2.0, log2V).toDouble();
    // Gentle magnetic snap to exact 1.0x when close.
    if ((raw - 1.0).abs() < 0.045) return 1.0;
    return double.parse(
      raw.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed).toStringAsFixed(2),
    );
  }

  Rect _plotRect(Size size) {
    return Rect.fromLTRB(
      _padLeft,
      _padTop,
      math.max(_padLeft + 10, size.width - _padRight),
      math.max(_padTop + 10, size.height - _padBottom),
    );
  }

  Offset _toCanvas(SpeedPoint pt, Rect plot) {
    final px = plot.left + pt.position.clamp(0.0, 1.0) * plot.width;
    final py = plot.bottom - _speedToNormY(pt.speed) * plot.height;
    return Offset(px, py);
  }

  SpeedPoint _fromCanvas(Offset pos, Rect plot) {
    final x = ((pos.dx - plot.left) / plot.width).clamp(0.0, 1.0);
    final normY = ((plot.bottom - pos.dy) / plot.height).clamp(0.0, 1.0);
    return SpeedPoint(position: x, speed: _normYToSpeed(normY));
  }

  int? _hitTestPoint(Offset localPos, Rect plot) {
    const hitRadius = 18.0;
    int? bestIdx;
    var bestDist = hitRadius + 1.0;
    final pts = widget.curve.points;
    for (var i = 0; i < pts.length; i++) {
      final d = (localPos - _toCanvas(pts[i], plot)).distance;
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  void _removePointAt(int index) {
    final pts = widget.curve.points;
    if (index <= 0 || index >= pts.length - 1 || pts.length <= 2) return;
    final nextPts = List<SpeedPoint>.from(pts)..removeAt(index);
    setState(() {
      _selectedIdx = null;
      _draggingIdx = null;
    });
    widget.onDragStart?.call();
    widget.onChanged(
      SpeedRampCurve(preset: SpeedRampPreset.custom, points: nextPts),
    );
    widget.onDragEnd?.call();
  }

  void _handleTapDown(TapDownDetails details) {
    final plot = _plotRect(_lastSize);
    final hit = _hitTestPoint(details.localPosition, plot);
    if (hit != null) {
      setState(() => _selectedIdx = hit);
      return;
    }

    // Add a new control point where the user clicked on the graph.
    if (widget.curve.points.length >= 12) return;
    final clicked = _fromCanvas(details.localPosition, plot);
    if (clicked.position <= 0.03 || clicked.position >= 0.97) return;

    final nextPts = <SpeedPoint>[...widget.curve.points, clicked]
      ..sort((a, b) => a.position.compareTo(b.position));
    final insertedIdx = nextPts.indexOf(clicked);
    setState(() => _selectedIdx = insertedIdx >= 0 ? insertedIdx : null);
    widget.onDragStart?.call();
    widget.onChanged(
      SpeedRampCurve(preset: SpeedRampPreset.custom, points: nextPts),
    );
    widget.onDragEnd?.call();
  }

  void _handleSecondaryTapDown(TapDownDetails details) {
    final plot = _plotRect(_lastSize);
    final hit = _hitTestPoint(details.localPosition, plot);
    if (hit != null && hit > 0 && hit < widget.curve.points.length - 1) {
      _removePointAt(hit);
    }
  }

  void _handlePanStart(DragStartDetails details) {
    final plot = _plotRect(_lastSize);
    final hit = _hitTestPoint(details.localPosition, plot);
    if (hit == null) return;
    setState(() {
      _selectedIdx = hit;
      _draggingIdx = hit;
    });
    widget.onDragStart?.call();
    _updateDraggedPoint(details.localPosition);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_draggingIdx == null) return;
    _updateDraggedPoint(details.localPosition);
  }

  void _handlePanEnd() {
    if (_draggingIdx != null) {
      widget.onDragEnd?.call();
      setState(() => _draggingIdx = null);
    }
  }

  void _updateDraggedPoint(Offset localPos) {
    final idx = _draggingIdx;
    final pts = widget.curve.points;
    if (idx == null || idx < 0 || idx >= pts.length) return;

    final plot = _plotRect(_lastSize);
    final raw = _fromCanvas(localPos, plot);

    double nextPos;
    if (idx == 0) {
      nextPos = 0.0;
    } else if (idx == pts.length - 1) {
      nextPos = 1.0;
    } else {
      final minPos = pts[idx - 1].position + 0.025;
      final maxPos = pts[idx + 1].position - 0.025;
      nextPos = raw.position.clamp(minPos, math.max(minPos, maxPos));
    }

    final nextPts = List<SpeedPoint>.from(pts);
    nextPts[idx] = SpeedPoint(position: nextPos, speed: raw.speed);
    widget.onChanged(
      SpeedRampCurve(preset: SpeedRampPreset.custom, points: nextPts),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pts = widget.curve.points;
    final sel = _selectedIdx != null && _selectedIdx! < pts.length
        ? _selectedIdx
        : null;
    final canDeleteSel = sel != null && sel > 0 && sel < pts.length - 1;
    final selectedPt = sel != null ? pts[sel] : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          height: widget.height,
          decoration: BoxDecoration(
            color: AppTheme.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppTheme.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              _lastSize = Size(constraints.maxWidth, constraints.maxHeight);
              return MouseRegion(
                cursor: _draggingIdx != null
                    ? SystemMouseCursors.grabbing
                    : SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: _handleTapDown,
                  onSecondaryTapDown: _handleSecondaryTapDown,
                  onPanStart: _handlePanStart,
                  onPanUpdate: _handlePanUpdate,
                  onPanEnd: (_) => _handlePanEnd(),
                  onPanCancel: _handlePanEnd,
                  child: CustomPaint(
                    size: _lastSize,
                    painter: _SpeedRampGraphPainter(
                      curve: widget.curve,
                      selectedIdx: sel,
                      draggingIdx: _draggingIdx,
                      playheadSourceFrac: widget.playheadSourceFrac,
                      plotRect: _plotRect(_lastSize),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                selectedPt != null
                    ? 'Point ${(sel! + 1)} · ${(selectedPt.position * 100).round()}% · ${selectedPt.speed.toStringAsFixed(2)}x'
                    : 'Click curve to add · Drag to shape · Right-click to remove',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            if (canDeleteSel) ...<Widget>[
              const SizedBox(width: 6),
              InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => _removePointAt(sel),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.elevated,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: AppTheme.borderStrong),
                  ),
                  child: const Text(
                    'Delete pt',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _SpeedRampGraphPainter extends CustomPainter {
  const _SpeedRampGraphPainter({
    required this.curve,
    required this.selectedIdx,
    required this.draggingIdx,
    required this.playheadSourceFrac,
    required this.plotRect,
  });

  final SpeedRampCurve curve;
  final int? selectedIdx;
  final int? draggingIdx;
  final double? playheadSourceFrac;
  final Rect plotRect;

  static const double _minLog = -2.0;
  static const double _maxLog = 3.0;

  Offset _pt(double x, double speed) {
    final px = plotRect.left + x.clamp(0.0, 1.0) * plotRect.width;
    final log2V =
        math.log(speed.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed)) /
            math.ln2;
    final normY = ((log2V - _minLog) / (_maxLog - _minLog)).clamp(0.0, 1.0);
    final py = plotRect.bottom - normY * plotRect.height;
    return Offset(px, py);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.7)
      ..strokeWidth = 1.0;

    // Horizontal log-speed grid ticks (0.25x, 0.5x, 1x, 2x, 4x, 8x).
    const speedTicks = <(double, String)>[
      (8.0, '8x'),
      (4.0, '4x'),
      (2.0, '2x'),
      (1.0, '1x'),
      (0.5, '.5x'),
      (0.25, '.25'),
    ];

    for (final tick in speedTicks) {
      final y = _pt(0.0, tick.$1).dy;
      final isUnity = (tick.$1 - 1.0).abs() < 0.01;
      if (isUnity) {
        // Prominent 1.0x reference line.
        final refPaint = Paint()
          ..color = AppTheme.borderStrong
          ..strokeWidth = 1.25;
        canvas.drawLine(
          Offset(plotRect.left, y),
          Offset(plotRect.right, y),
          refPaint,
        );
      } else {
        canvas.drawLine(
          Offset(plotRect.left, y),
          Offset(plotRect.right, y),
          gridPaint,
        );
      }

      final tp = TextPainter(
        text: TextSpan(
          text: tick.$2,
          style: AppTheme.monoStyle.copyWith(
            fontSize: 8.5,
            color: isUnity ? AppTheme.textPrimary : AppTheme.textMuted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(plotRect.left - tp.width - 5, y - tp.height / 2));
    }

    // Vertical quarter subdivisions.
    for (var i = 1; i <= 3; i++) {
      final vx = plotRect.left + (i / 4.0) * plotRect.width;
      canvas.drawLine(
        Offset(vx, plotRect.top),
        Offset(vx, plotRect.bottom),
        gridPaint,
      );
    }

    // Plot border.
    canvas.drawRect(
      plotRect,
      Paint()
        ..color = AppTheme.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // Sample smooth velocity curve + subtle monochrome fill.
    const steps = 80;
    final curvePath = Path();
    final fillPath = Path();
    final baselineY = _pt(0.0, 1.0).dy;

    for (var i = 0; i <= steps; i++) {
      final s = i / steps;
      final p = _pt(s, curve.speedAtSourceFrac(s));
      if (i == 0) {
        curvePath.moveTo(p.dx, p.dy);
        fillPath.moveTo(p.dx, baselineY);
        fillPath.lineTo(p.dx, p.dy);
      } else {
        curvePath.lineTo(p.dx, p.dy);
        fillPath.lineTo(p.dx, p.dy);
      }
    }
    fillPath
      ..lineTo(plotRect.right, baselineY)
      ..close();

    canvas.drawPath(
      fillPath,
      Paint()..color = AppTheme.accent.withValues(alpha: 0.08),
    );
    canvas.drawPath(
      curvePath,
      Paint()
        ..color = AppTheme.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Optional live playhead indicator inside the clip.
    if (playheadSourceFrac != null &&
        playheadSourceFrac! >= 0.0 &&
        playheadSourceFrac! <= 1.0) {
      final px = plotRect.left + playheadSourceFrac! * plotRect.width;
      canvas.drawLine(
        Offset(px, plotRect.top),
        Offset(px, plotRect.bottom),
        Paint()
          ..color = AppTheme.accent.withValues(alpha: 0.45)
          ..strokeWidth = 1.0,
      );
    }

    // Draggable control points.
    final pts = curve.points;
    for (var i = 0; i < pts.length; i++) {
      final center = _pt(pts[i].position, pts[i].speed);
      final isDrag = draggingIdx == i;
      final isSel = selectedIdx == i;
      if (isDrag || isSel) {
        canvas.drawCircle(
          center,
          9.5,
          Paint()..color = AppTheme.accent.withValues(alpha: 0.2),
        );
      }
      canvas.drawCircle(
        center,
        isDrag ? 6.0 : (isSel ? 5.5 : 4.5),
        Paint()..color = (isDrag || isSel) ? AppTheme.accent : AppTheme.background,
      );
      canvas.drawCircle(
        center,
        isDrag ? 6.0 : (isSel ? 5.5 : 4.5),
        Paint()
          ..color = AppTheme.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedRampGraphPainter oldDelegate) =>
      oldDelegate.curve != curve ||
      oldDelegate.selectedIdx != selectedIdx ||
      oldDelegate.draggingIdx != draggingIdx ||
      oldDelegate.playheadSourceFrac != playheadSourceFrac ||
      oldDelegate.plotRect != plotRect;
}
