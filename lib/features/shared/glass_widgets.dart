import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Restrained, pro-grade "Subtle Smoked Liquid Glass" surface strictly inside
/// Kosmoric's monochrome black-and-white palette (`#141417` at `0.78–0.84` alpha
/// + `1px` top-to-bottom white `15% -> 5%` specular border + soft shadow).
///
/// Performance & color-accuracy rule:
/// Apply ONLY to floating pills/overlays, navigation rails/bars, tool sheets,
/// and dialogs. NEVER apply inside timeline clip tiles, thumbnail strips, the
/// video preview canvas, or scrolling project grid items.
class KosmoricGlass extends StatelessWidget {
  const KosmoricGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.constraints,
    this.sigma = 14.0,
    this.tint = AppTheme.glassSurface,
    this.topBorderColor = AppTheme.glassBorderTop,
    this.bottomBorderColor = AppTheme.glassBorderBottom,
    this.borderWidth = 1.0,
    this.topEdgeOnly = false,
    this.bottomEdgeOnly = false,
    this.showShadow = true,
    this.enableBlur = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final BoxConstraints? constraints;
  final double sigma;
  final Color tint;
  final Color topBorderColor;
  final Color bottomBorderColor;
  final double borderWidth;
  final bool topEdgeOnly;
  final bool bottomEdgeOnly;
  final bool showShadow;
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    Widget inner = CustomPaint(
      foregroundPainter: borderWidth > 0
          ? _SpecularGlassBorderPainter(
              borderRadius: borderRadius,
              topColor: topBorderColor,
              bottomColor: bottomBorderColor,
              strokeWidth: borderWidth,
              topEdgeOnly: topEdgeOnly,
              bottomEdgeOnly: bottomEdgeOnly,
            )
          : null,
      child: Container(
        padding: padding,
        color: tint,
        child: Material(
          type: MaterialType.transparency,
          child: child,
        ),
      ),
    );

    if (enableBlur && sigma > 0) {
      inner = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: inner,
      );
    }

    return Container(
      margin: margin,
      width: width,
      height: height,
      constraints: constraints,
      decoration: showShadow
          ? BoxDecoration(
              borderRadius: borderRadius,
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: AppTheme.glassShadow,
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
            )
          : null,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: inner,
      ),
    );
  }
}

/// Subtle smoked liquid-glass inner highlight pill with delicate vertical
/// top-to-bottom glass sheen (`9.5% -> 4.5% -> 2.5%` white) and crisp `1px`
/// specular gradient rim (`26% -> 10%` white) matching Scankel's liquid glass
/// ring in both the floating dock and top Tools category capsule.
class KosmoricFrostedPill extends StatelessWidget {
  const KosmoricFrostedPill({
    super.key,
    this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.padding,
    this.fillColor,
    this.useGradient = true,
  });

  final Widget? child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? fillColor;
  final bool useGradient;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: CustomPaint(
        foregroundPainter: _SpecularGlassBorderPainter(
          borderRadius: borderRadius,
          topColor: AppTheme.glassPillBorderTop,
          bottomColor: AppTheme.glassPillBorderBottom,
          strokeWidth: 1.0,
          topEdgeOnly: false,
          bottomEdgeOnly: false,
        ),
        child: Container(
          padding: padding,
          decoration: useGradient && fillColor == null
              ? const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: <double>[0.0, 0.48, 1.0],
                    colors: <Color>[
                      AppTheme.glassPillGradientTop,
                      AppTheme.glassPillGradientMid,
                      AppTheme.glassPillGradientBottom,
                    ],
                  ),
                )
              : BoxDecoration(
                  color: fillColor ?? AppTheme.glassPillFill,
                ),
          child: child,
        ),
      ),
    );
  }
}

class _SpecularGlassBorderPainter extends CustomPainter {
  const _SpecularGlassBorderPainter({
    required this.borderRadius,
    required this.topColor,
    required this.bottomColor,
    required this.strokeWidth,
    required this.topEdgeOnly,
    required this.bottomEdgeOnly,
  });

  final BorderRadius borderRadius;
  final Color topColor;
  final Color bottomColor;
  final double strokeWidth;
  final bool topEdgeOnly;
  final bool bottomEdgeOnly;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final half = strokeWidth / 2;

    if (topEdgeOnly) {
      final paint = Paint()
        ..color = topColor
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke;
      canvas.drawLine(Offset(0, half), Offset(size.width, half), paint);
      return;
    }

    if (bottomEdgeOnly) {
      final paint = Paint()
        ..color = topColor
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke;
      final y = size.height - half;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      return;
    }

    final rect = Offset.zero & size;
    final insetRect = rect.deflate(half);
    if (insetRect.width <= 0 || insetRect.height <= 0) return;

    final rrect = borderRadius.toRRect(rect).deflate(half);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[topColor, bottomColor],
      ).createShader(rect);

    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _SpecularGlassBorderPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.topColor != topColor ||
        oldDelegate.bottomColor != bottomColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.topEdgeOnly != topEdgeOnly ||
        oldDelegate.bottomEdgeOnly != bottomEdgeOnly;
  }
}

/// Non-intrusive `0.96` tactile press scale animation using raw [Listener]
/// events so it never competes with child buttons, [InkWell]s, menus, or
/// scrollable lists in the gesture arena.
class TactileScale extends StatefulWidget {
  const TactileScale({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
    this.enabled = true,
    this.hapticOnPress = false,
    this.duration = const Duration(milliseconds: 140),
  });

  final Widget child;
  final double pressedScale;
  final bool enabled;
  final bool hapticOnPress;
  final Duration duration;

  @override
  State<TactileScale> createState() => _TactileScaleState();
}

class _TactileScaleState extends State<TactileScale> {
  bool _pressed = false;
  Offset? _downPos;

  void _setPressed(bool next) {
    if (_pressed == next || !mounted) return;
    setState(() => _pressed = next);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        if (!widget.enabled) return;
        _downPos = e.position;
        if (widget.hapticOnPress) {
          HapticFeedback.selectionClick();
        }
        _setPressed(true);
      },
      onPointerMove: (e) {
        final start = _downPos;
        if (_pressed && start != null && (e.position - start).distance > 12) {
          _setPressed(false);
        }
      },
      onPointerUp: (_) {
        _downPos = null;
        _setPressed(false);
      },
      onPointerCancel: (_) {
        _downPos = null;
        _setPressed(false);
      },
      child: AnimatedScale(
        scale: (_pressed && widget.enabled) ? widget.pressedScale : 1.0,
        duration: widget.duration,
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Option descriptor for [GlidingGlassSegmentedControl].
class GlidingSegment<T> {
  const GlidingSegment({
    required this.value,
    required this.label,
    this.subtitle,
    this.trailingIcon,
    this.customWrapper,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? trailingIcon;

  /// Optional custom wrapper (for example, wrapping a `"More"` segment in a
  /// [PopupMenuButton] while keeping it inside the gliding track).
  final Widget Function(BuildContext context, bool selected, Widget child)?
      customWrapper;
}

/// Frosted smoked-glass segmented pill switcher where the active pure-white
/// monochrome thumb physically glides horizontally with damped spring physics
/// (`260ms`) and subtle liquid mid-travel stretch.
class GlidingGlassSegmentedControl<T> extends StatefulWidget {
  const GlidingGlassSegmentedControl({
    super.key,
    required this.segments,
    required this.selectedValue,
    required this.onSelected,
    this.expanded = true,
    this.segmentWidth,
    this.borderRadius = 8.0,
    this.padding = const EdgeInsets.all(3),
    this.segmentPadding =
        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    this.fontSize = 11.5,
    this.subtitleFontSize = 9.5,
    this.enableBlur = true,
    this.frostedThumb = false,
    this.proportionalWidths = false,
    this.height,
    this.sigma = 16.0,
    this.showShadow = false,
    this.trackTint,
    this.topBorderColor,
    this.bottomBorderColor,
  });

  final List<GlidingSegment<T>> segments;
  final T selectedValue;
  final ValueChanged<T> onSelected;
  final bool expanded;
  final double? segmentWidth;
  final double borderRadius;
  final EdgeInsets padding;
  final EdgeInsets segmentPadding;
  final double fontSize;
  final double subtitleFontSize;
  final bool enableBlur;
  final bool frostedThumb;
  final bool proportionalWidths;
  final double? height;
  final double sigma;
  final bool showShadow;
  final Color? trackTint;
  final Color? topBorderColor;
  final Color? bottomBorderColor;

  @override
  State<GlidingGlassSegmentedControl<T>> createState() =>
      _GlidingGlassSegmentedControlState<T>();
}

class _GlidingGlassSegmentedControlState<T>
    extends State<GlidingGlassSegmentedControl<T>>
    with SingleTickerProviderStateMixin {
  static const Cubic _springCurve = Cubic(0.18, 1.06, 0.30, 1.0);

  late final AnimationController _ctrl;
  double _fromLeftFrac = 0.0;
  double _toLeftFrac = 0.0;
  double _fromWidthFrac = 1.0;
  double _toWidthFrac = 1.0;
  double _travelDist = 0.0;
  List<double> _cachedFracs = const <double>[];

  int _resolveSelectedIndex() {
    final idx =
        widget.segments.indexWhere((s) => s.value == widget.selectedValue);
    return idx < 0 ? 0 : idx;
  }

  List<double> _computeSlotFractions() {
    final count = widget.segments.length;
    if (count == 0) return const <double>[];
    if (!widget.proportionalWidths) {
      return List<double>.filled(count, 1.0 / count, growable: false);
    }

    // Measure each label's natural width + symmetric breathing padding so
    // every tab pill hugs its word evenly just like Scankel's category bar.
    final raw = <double>[];
    for (final seg in widget.segments) {
      final tp = TextPainter(
        text: TextSpan(
          text: seg.label,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: widget.fontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      raw.add(math.max(66.0, tp.width + 32.0));
    }
    final total = raw.fold<double>(0.0, (a, b) => a + b);
    if (total <= 0) {
      return List<double>.filled(count, 1.0 / count, growable: false);
    }
    return raw.map((w) => w / total).toList(growable: false);
  }

  ({double left, double width}) _boundsForIndex(
    int idx,
    List<double> fracs,
  ) {
    if (fracs.isEmpty) return (left: 0.0, width: 1.0);
    final safeIdx = idx.clamp(0, fracs.length - 1);
    var left = 0.0;
    for (var i = 0; i < safeIdx; i++) {
      left += fracs[i];
    }
    return (left: left, width: fracs[safeIdx]);
  }

  double get _currentLeftFrac {
    final curved = _springCurve.transform(_ctrl.value);
    return lerpDouble(_fromLeftFrac, _toLeftFrac, curved) ?? _toLeftFrac;
  }

  double get _currentWidthFrac {
    final curved = _springCurve.transform(_ctrl.value);
    return lerpDouble(_fromWidthFrac, _toWidthFrac, curved) ?? _toWidthFrac;
  }

  @override
  void initState() {
    super.initState();
    _cachedFracs = _computeSlotFractions();
    final initial = _boundsForIndex(_resolveSelectedIndex(), _cachedFracs);
    _fromLeftFrac = initial.left;
    _toLeftFrac = initial.left;
    _fromWidthFrac = initial.width;
    _toWidthFrac = initial.width;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant GlidingGlassSegmentedControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _cachedFracs = _computeSlotFractions();
    final target = _boundsForIndex(_resolveSelectedIndex(), _cachedFracs);
    if ((target.left - _toLeftFrac).abs() > 0.001 ||
        (target.width - _toWidthFrac).abs() > 0.001) {
      _fromLeftFrac = _currentLeftFrac;
      _fromWidthFrac = _currentWidthFrac;
      _toLeftFrac = target.left;
      _toWidthFrac = target.width;
      _travelDist = (_toLeftFrac - _fromLeftFrac).abs().clamp(0.0, 1.0);
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.segments.length;
    if (count == 0) return const SizedBox.shrink();

    final fracs =
        _cachedFracs.length == count ? _cachedFracs : _computeSlotFractions();
    final selectedIdx = _resolveSelectedIndex();
    final innerRadius = widget.borderRadius >= 100
        ? 999.0
        : math.max(4.0, widget.borderRadius - 2.5);
    final activeFg =
        widget.frostedThumb ? AppTheme.textPrimary : AppTheme.onAccent;
    final inactiveFg =
        widget.frostedThumb ? AppTheme.glassInactiveIcon : AppTheme.textPrimary;

    return KosmoricGlass(
      height: widget.height,
      borderRadius: BorderRadius.circular(widget.borderRadius),
      padding: widget.padding,
      sigma: widget.sigma,
      enableBlur: widget.enableBlur,
      tint: widget.trackTint ?? AppTheme.glassSurfaceSubtle,
      topBorderColor: widget.topBorderColor ?? AppTheme.glassBorderTop,
      bottomBorderColor: widget.bottomBorderColor ?? AppTheme.glassBorderBottom,
      showShadow: widget.showShadow,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hasBoundedWidth =
              constraints.hasBoundedWidth && constraints.maxWidth.isFinite;
          final innerW = hasBoundedWidth ? constraints.maxWidth : 0.0;

          return Stack(
            children: <Widget>[
              // Gliding liquid-glass active thumb with dynamic velocity stretch
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _ctrl,
                  builder: (context, child) {
                    final rawT = _ctrl.value.clamp(0.0, 1.0);
                    final baseLeft = _currentLeftFrac;
                    final baseWidth = _currentWidthFrac;
                    // Liquid mercury stretch peaks at mid-flight proportional to jump distance
                    final stretchBoost =
                        0.12 * math.sin(math.pi * rawT) * _travelDist;
                    final widthFactor =
                        (baseWidth + stretchBoost).clamp(0.05, 1.0);
                    final center = baseLeft + (baseWidth * 0.5);
                    final maxLeft = math.max(0.0, 1.0 - widthFactor);
                    final leftFrac =
                        (center - (widthFactor * 0.5)).clamp(0.0, maxLeft);
                    final denom = 1.0 - widthFactor;
                    final rawAlignX = denom > 1e-6
                        ? ((2.0 * leftFrac / denom) - 1.0).clamp(-1.0, 1.0)
                        : 0.0;
                    final isRtl =
                        Directionality.of(context) == TextDirection.rtl;
                    final alignX = isRtl ? -rawAlignX : rawAlignX;

                    return Align(
                      alignment: Alignment(alignX, 0),
                      child: FractionallySizedBox(
                        widthFactor: widthFactor,
                        heightFactor: 1.0,
                        child: child,
                      ),
                    );
                  },
                  child: widget.frostedThumb
                      ? KosmoricFrostedPill(
                          borderRadius: BorderRadius.circular(innerRadius),
                        )
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: AppTheme.accent,
                            borderRadius: BorderRadius.circular(innerRadius),
                            boxShadow: const <BoxShadow>[
                              BoxShadow(
                                color: Color(0x38000000),
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                ),
              ),

              // Segment labels & tap targets
              Row(
                mainAxisSize:
                    widget.expanded ? MainAxisSize.max : MainAxisSize.min,
                children: List<Widget>.generate(count, (i) {
                  final seg = widget.segments[i];
                  final isSelected = i == selectedIdx;

                  Widget content = Padding(
                    padding: widget.segmentPadding,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 120),
                                curve: Curves.easeOutCubic,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: widget.fontSize,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: isSelected ? activeFg : inactiveFg,
                                ),
                                child: Text(
                                  seg.label,
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                              if (seg.trailingIcon != null) ...<Widget>[
                                const SizedBox(width: 2),
                                Icon(
                                  seg.trailingIcon,
                                  size: 14,
                                  color: isSelected
                                      ? activeFg
                                      : AppTheme.textMuted,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (seg.subtitle != null) ...<Widget>[
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 120),
                              curve: Curves.easeOutCubic,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: widget.subtitleFontSize,
                                fontWeight: FontWeight.w400,
                                color: isSelected
                                    ? activeFg.withValues(alpha: 0.82)
                                    : AppTheme.textMuted,
                              ),
                              child: Text(seg.subtitle!, maxLines: 1),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );

                  if (seg.customWrapper != null) {
                    content = seg.customWrapper!(context, isSelected, content);
                  } else {
                    content = InkWell(
                      borderRadius: BorderRadius.circular(innerRadius),
                      splashColor: Colors.transparent,
                      highlightColor: Colors.transparent,
                      hoverColor: Colors.transparent,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onSelected(seg.value);
                      },
                      child: Center(child: content),
                    );
                  }

                  if (widget.expanded) {
                    if (widget.proportionalWidths && hasBoundedWidth) {
                      return SizedBox(
                        width: innerW * fracs[i],
                        child: content,
                      );
                    }
                    return Expanded(child: content);
                  }
                  return SizedBox(
                    width: widget.segmentWidth,
                    child: content,
                  );
                }),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Smooth `220ms` fade + subtle scale (`0.984 -> 1.0`) route transition
/// between Project Hub, Editor, and Settings.
Future<T?> pushKosmoricRoute<T>(BuildContext context, Widget page) {
  return Navigator.of(context).push<T>(
    PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.984, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

/// Shows a dialog with a crisp `200ms` scale (`0.94 -> 1.0`) + fade entrance.
Future<T?> showKosmoricDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String barrierLabel = 'Dismiss',
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: AppTheme.scrim,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (dialogCtx, _, _) => builder(dialogCtx),
    transitionBuilder: (dialogCtx, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Smoked-glass modal dialog surface that respects keyboard [MediaQuery.viewInsets]
/// without using [IntrinsicWidth], supporting any child layout cleanly.
class KosmoricGlassDialog extends StatelessWidget {
  const KosmoricGlassDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions = const <Widget>[],
    this.maxWidth = 420,
    this.insetPadding =
        const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final double maxWidth;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) {
    final titleStyle = Theme.of(context).dialogTheme.titleTextStyle ??
        const TextStyle(
          fontFamily: 'Inter',
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: AppTheme.textPrimary,
        );

    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: KosmoricGlass(
          borderRadius: BorderRadius.circular(14),
          sigma: 16,
          tint: AppTheme.glassSurfaceDialog,
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              DefaultTextStyle(style: titleStyle, child: title),
              const SizedBox(height: 16),
              Flexible(child: content),
              if (actions.isNotEmpty) ...<Widget>[
                const SizedBox(height: 18),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
