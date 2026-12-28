import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/transform_keyframe.dart';

/// Interactive monochrome Cubic Bezier Graph Editor for the Desktop Inspector.
///
/// Renders the normalized `[0, 1]` X domain and `[-0.4, 1.4]` Y domain (so
/// anticipation & overshoot curves stay completely visible inside the frame)
/// on `#09090B` with subtle `#27272A` grid lines, pure white `#FFFFFF` curve,
/// tangent arms, and two draggable circular `P1`/`P2` handles.
class CubicBezierGraphEditor extends StatefulWidget {
  const CubicBezierGraphEditor({
    super.key,
    required this.curve,
    required this.onChanged,
    this.onDragStart,
    this.onDragEnd,
    this.height = 176,
  });

  final CubicBezierPoints curve;
  final ValueChanged<CubicBezierPoints> onChanged;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;
  final double height;

  @override
  State<CubicBezierGraphEditor> createState() => _CubicBezierGraphEditorState();
}

enum _DragHandle { none, p1, p2 }

class _CubicBezierGraphEditorState extends State<CubicBezierGraphEditor> {
  static const double _padLeft = 18;
  static const double _padRight = 18;
  static const double _padTop = 18;
  static const double _padBottom = 18;
  static const double _yRangeMin = CubicBezierPoints.minY; // -0.4
  static const double _yRangeMax = CubicBezierPoints.maxY; // 1.4

  _DragHandle _activeHandle = _DragHandle.none;
  Size _lastSize = const Size(220, 176);

  Rect _plotRect(Size size) {
    return Rect.fromLTRB(
      _padLeft,
      _padTop,
      math.max(_padLeft + 10, size.width - _padRight),
      math.max(_padTop + 10, size.height - _padBottom),
    );
  }

  Offset _toCanvas(double x, double y, Rect plot) {
    final px = plot.left + x * plot.width;
    final normY = (y - _yRangeMin) / (_yRangeMax - _yRangeMin);
    final py = plot.bottom - normY * plot.height;
    return Offset(px, py);
  }

  ({double x, double y}) _fromCanvas(Offset pos, Rect plot) {
    final x = ((pos.dx - plot.left) / plot.width)
        .clamp(CubicBezierPoints.minX, CubicBezierPoints.maxX);
    final normY = (plot.bottom - pos.dy) / plot.height;
    final y = (_yRangeMin + normY * (_yRangeMax - _yRangeMin))
        .clamp(CubicBezierPoints.minY, CubicBezierPoints.maxY);
    return (x: x, y: y);
  }

  void _handlePanStart(DragStartDetails details) {
    final plot = _plotRect(_lastSize);
    final p1 = _toCanvas(widget.curve.x1, widget.curve.y1, plot);
    final p2 = _toCanvas(widget.curve.x2, widget.curve.y2, plot);
    final d1 = (details.localPosition - p1).distance;
    final d2 = (details.localPosition - p2).distance;

    const hitRadius = 26.0;
    if (d1 <= d2 && d1 <= hitRadius) {
      _activeHandle = _DragHandle.p1;
    } else if (d2 <= hitRadius) {
      _activeHandle = _DragHandle.p2;
    } else {
      // Allow clicking near either side to grab the closer handle cleanly.
      _activeHandle = d1 <= d2 ? _DragHandle.p1 : _DragHandle.p2;
    }
    widget.onDragStart?.call();
    _updateFromPosition(details.localPosition);
    setState(() {});
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_activeHandle == _DragHandle.none) return;
    _updateFromPosition(details.localPosition);
  }

  void _handlePanEnd() {
    if (_activeHandle != _DragHandle.none) {
      widget.onDragEnd?.call();
      setState(() => _activeHandle = _DragHandle.none);
    }
  }

  void _updateFromPosition(Offset localPos) {
    final plot = _plotRect(_lastSize);
    final pt = _fromCanvas(localPos, plot);
    final next = _activeHandle == _DragHandle.p1
        ? widget.curve.copyWith(x1: pt.x, y1: pt.y)
        : widget.curve.copyWith(x2: pt.x, y2: pt.y);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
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
                cursor: _activeHandle != _DragHandle.none
                    ? SystemMouseCursors.grabbing
                    : SystemMouseCursors.grab,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: _handlePanStart,
                  onPanUpdate: _handlePanUpdate,
                  onPanEnd: (_) => _handlePanEnd(),
                  onPanCancel: _handlePanEnd,
                  child: CustomPaint(
                    size: _lastSize,
                    painter: _CubicBezierGraphPainter(
                      curve: widget.curve,
                      activeHandle: _activeHandle,
                      plotRect: _plotRect(_lastSize),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 2,
          alignment: WrapAlignment.spaceBetween,
          children: <Widget>[
            Text(
              'P1 (${widget.curve.x1.toStringAsFixed(2)}, ${widget.curve.y1.toStringAsFixed(2)})',
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: _activeHandle == _DragHandle.p1
                    ? AppTheme.textPrimary
                    : AppTheme.textSecondary,
              ),
            ),
            Text(
              'P2 (${widget.curve.x2.toStringAsFixed(2)}, ${widget.curve.y2.toStringAsFixed(2)})',
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: _activeHandle == _DragHandle.p2
                    ? AppTheme.textPrimary
                    : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CubicBezierGraphPainter extends CustomPainter {
  const _CubicBezierGraphPainter({
    required this.curve,
    required this.activeHandle,
    required this.plotRect,
  });

  final CubicBezierPoints curve;
  final _DragHandle activeHandle;
  final Rect plotRect;

  static const double _yMin = CubicBezierPoints.minY;
  static const double _yMax = CubicBezierPoints.maxY;

  Offset _pt(double x, double y) {
    final px = plotRect.left + x * plotRect.width;
    final normY = (y - _yMin) / (_yMax - _yMin);
    final py = plotRect.bottom - normY * plotRect.height;
    return Offset(px, py);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Subtle monochrome grid inside normalized [0, 1] x [0, 1] box + overshoot zones.
    final gridPaint = Paint()
      ..color = AppTheme.border.withValues(alpha: 0.7)
      ..strokeWidth = 1.0;

    final boxTopLeft = _pt(0.0, 1.0);
    final boxBottomRight = _pt(1.0, 0.0);
    final unitRect = Rect.fromPoints(boxTopLeft, boxBottomRight);

    // Overshoot band tint outside [0, 1] Y.
    final bandPaint = Paint()
      ..color = AppTheme.surface.withValues(alpha: 0.65);
    canvas.drawRect(
      Rect.fromLTRB(plotRect.left, plotRect.top, plotRect.right, unitRect.top),
      bandPaint,
    );
    canvas.drawRect(
      Rect.fromLTRB(
        plotRect.left,
        unitRect.bottom,
        plotRect.right,
        plotRect.bottom,
      ),
      bandPaint,
    );

    // 4x4 grid subdivisions inside the unit square.
    for (var i = 1; i <= 3; i++) {
      final frac = i / 4.0;
      final vx = _pt(frac, 0.0).dx;
      canvas.drawLine(
        Offset(vx, plotRect.top),
        Offset(vx, plotRect.bottom),
        gridPaint,
      );
      final hy = _pt(0.0, frac).dy;
      canvas.drawLine(
        Offset(plotRect.left, hy),
        Offset(plotRect.right, hy),
        gridPaint,
      );
    }

    // Crisp unit square outline (`0..1` X and `0..1` Y).
    final unitBorderPaint = Paint()
      ..color = AppTheme.borderStrong
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(unitRect, unitBorderPaint);

    // Faint linear diagonal reference.
    final diagPaint = Paint()
      ..color = AppTheme.borderStrong.withValues(alpha: 0.55)
      ..strokeWidth = 1.0;
    canvas.drawLine(_pt(0.0, 0.0), _pt(1.0, 1.0), diagPaint);

    // 2. Tangent handle arms: (0,0)->P1 and (1,1)->P2.
    final p0 = _pt(0.0, 0.0);
    final p1 = _pt(curve.x1, curve.y1);
    final p2 = _pt(curve.x2, curve.y2);
    final p3 = _pt(1.0, 1.0);

    final armPaint = Paint()
      ..color = AppTheme.textSecondary.withValues(alpha: 0.75)
      ..strokeWidth = 1.15;
    canvas.drawLine(p0, p1, armPaint);
    canvas.drawLine(p3, p2, armPaint);

    // 3. Exact cubic Bezier curve sampled smoothly in pure white.
    final curvePath = Path()..moveTo(p0.dx, p0.dy);
    const steps = 64;
    for (var i = 1; i <= steps; i++) {
      final u = i / steps;
      final sx = curve.sampleX(u);
      final sy = curve.sampleY(u);
      final pt = _pt(sx, sy);
      curvePath.lineTo(pt.dx, pt.dy);
    }
    final curvePaint = Paint()
      ..color = AppTheme.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(curvePath, curvePaint);

    // 4. Fixed endpoint anchors at (0,0) and (1,1).
    final anchorFill = Paint()..color = AppTheme.textSecondary;
    canvas.drawCircle(p0, 3.0, anchorFill);
    canvas.drawCircle(p3, 3.0, anchorFill);

    // 5. Draggable circular P1 & P2 handles.
    _drawHandle(canvas, p1, active: activeHandle == _DragHandle.p1);
    _drawHandle(canvas, p2, active: activeHandle == _DragHandle.p2);
  }

  void _drawHandle(Canvas canvas, Offset center, {required bool active}) {
    if (active) {
      canvas.drawCircle(
        center,
        10.5,
        Paint()..color = AppTheme.accent.withValues(alpha: 0.18),
      );
    }
    canvas.drawCircle(
      center,
      active ? 6.5 : 5.5,
      Paint()..color = active ? AppTheme.accent : AppTheme.background,
    );
    canvas.drawCircle(
      center,
      active ? 6.5 : 5.5,
      Paint()
        ..color = AppTheme.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _CubicBezierGraphPainter oldDelegate) =>
      oldDelegate.curve != curve ||
      oldDelegate.activeHandle != activeHandle ||
      oldDelegate.plotRect != plotRect;
}
