import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/project.dart';
import '../projects/project_hub_screen.dart';
import '../projects/projects_controller.dart';
import '../settings/settings_screen.dart';
import '../shared/cutkel_logo.dart';
import '../shared/glass_widgets.dart';
import '../tools/media_tools_logic.dart';
import '../tools/tools_hub_view.dart';

String _shellTabLabel(CutkelLocalizations l10n, int index) => switch (index) {
      0 => l10n.navHome,
      1 => l10n.navProjects,
      2 => l10n.navTools,
      3 => l10n.navSettings,
      _ => l10n.navHome,
    };

class _ShellNavItem {
  const _ShellNavItem({
    required this.index,
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final int index;
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

const List<_ShellNavItem> _kShellTabs = <_ShellNavItem>[
  _ShellNavItem(
    index: 0,
    label: 'Home',
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
  ),
  _ShellNavItem(
    index: 1,
    label: 'Projects',
    icon: Icons.folder_outlined,
    activeIcon: Icons.folder_rounded,
  ),
  _ShellNavItem(
    index: 2,
    label: 'Tools',
    icon: Icons.grid_view_outlined,
    activeIcon: Icons.grid_view_rounded,
  ),
  _ShellNavItem(
    index: 3,
    label: 'Settings',
    icon: Icons.settings_outlined,
    activeIcon: Icons.settings_rounded,
  ),
];

/// Cutkel's unified 4-tab smoked-glass application shell (`Home | Projects | Tools | Settings`):
/// - Mobile (`< 820px`): Floating capsule expanding-pill smoked-glass dock + circular `+` FAB.
/// - Desktop (`>= 820px`): Collapsible floating smoked-glass left sidebar (`232px <-> 72px`).
class CutkelShellScreen extends ConsumerStatefulWidget {
  const CutkelShellScreen({super.key});

  @override
  ConsumerState<CutkelShellScreen> createState() => _CutkelShellScreenState();
}

class _CutkelShellScreenState extends ConsumerState<CutkelShellScreen> {
  int _tabIndex = 0;
  bool _sidebarExpanded = true;

  void _selectTab(int next) {
    if (next == _tabIndex || next < 0 || next >= _kShellTabs.length) return;
    HapticFeedback.selectionClick();
    setState(() => _tabIndex = next);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.hubBackground,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 820;

          final pages = <Widget>[
            _HomeTabView(
              isDesktop: isDesktop,
              onOpenProjectsTab: () => _selectTab(1),
              onOpenToolsTab: () => _selectTab(2),
            ),
            ProjectsTabView(isDesktop: isDesktop),
            ToolsHubView(isDesktop: isDesktop),
            SettingsScreen(
              embedded: true,
              isActive: _tabIndex == 3,
              bottomClearance: isDesktop ? 36 : 124,
            ),
          ];

          // CRITICAL: Keep AnimatedOpacity OUTSIDE TickerMode so outgoing
          // higher-index tabs ALWAYS finish fading down to opacity 0.0 when
          // navigating backward (e.g., 3 -> 2 -> 1 -> 0 or 3 -> 0).
          final tabStack = Stack(
            fit: StackFit.expand,
            children: List<Widget>.generate(pages.length, (index) {
              final isActive = _tabIndex == index;
              return IgnorePointer(
                ignoring: !isActive,
                child: ExcludeSemantics(
                  excluding: !isActive,
                  child: AnimatedOpacity(
                    key: ValueKey<String>('cutkel_shell_tab_$index'),
                    opacity: isActive ? 1.0 : 0.0,
                    duration: Duration(milliseconds: isActive ? 170 : 100),
                    curve: isActive ? Curves.easeOutCubic : Curves.easeOut,
                    child: TickerMode(
                      enabled: isActive,
                      child: ColoredBox(
                        color: AppTheme.hubBackground,
                        child: pages[index],
                      ),
                    ),
                  ),
                ),
              );
            }),
          );

          if (isDesktop) {
            return Row(
              children: <Widget>[
                _DesktopGlassSidebar(
                  selectedIndex: _tabIndex,
                  expanded: _sidebarExpanded,
                  onSelectTab: _selectTab,
                  onToggleExpanded: () => setState(
                    () => _sidebarExpanded = !_sidebarExpanded,
                  ),
                  onNewProject: () => promptCreateProjectAndOpen(context, ref),
                ),
                Expanded(child: tabStack),
              ],
            );
          }

          final showFab = _tabIndex == 0 || _tabIndex == 1;
          final bottomInset = MediaQuery.paddingOf(context).bottom;
          final l10n = context.l10n;

          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              tabStack,

              // Floating circular white New Project (+) FAB on Home & Projects:
              // cleanly shrinks 1.0 -> 0.0 when entering Tools/Settings and
              // pops 0.0 -> 1.0 when returning to Home/Projects.
              PositionedDirectional(
                end: 18,
                bottom: 86 + bottomInset,
                child: IgnorePointer(
                  ignoring: !showFab,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    opacity: showFab ? 1.0 : 0.0,
                    child: AnimatedScale(
                      key: const ValueKey<String>('shell_fab_scale'),
                      duration: const Duration(milliseconds: 220),
                      curve: showFab
                          ? Curves.easeOutBack
                          : Curves.easeInCubic,
                      scale: showFab ? 1.0 : 0.0,
                      child: TactileScale(
                        child: Tooltip(
                          message: l10n.actionNewProject,
                          child: Material(
                            color: AppTheme.accent,
                            shape: const CircleBorder(),
                            elevation: 6,
                            shadowColor: const Color(0xA6000000),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () =>
                                  promptCreateProjectAndOpen(context, ref),
                              child: const SizedBox(
                                width: 54,
                                height: 54,
                                child: Icon(
                                  Icons.add,
                                  size: 24,
                                  color: AppTheme.canvasBlack,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Floating capsule expanding-pill smoked-glass dock
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: _MobileFloatingGlassDock(
                          selectedIndex: _tabIndex,
                          onSelectTab: _selectTab,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// =============================================================================
// Mobile Floating Capsule Expanding-Pill Smoked-Glass Dock
// =============================================================================

class _MobileFloatingGlassDock extends StatefulWidget {
  const _MobileFloatingGlassDock({
    required this.selectedIndex,
    required this.onSelectTab,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelectTab;

  @override
  State<_MobileFloatingGlassDock> createState() =>
      _MobileFloatingGlassDockState();
}

class _MobileFloatingGlassDockState extends State<_MobileFloatingGlassDock>
    with SingleTickerProviderStateMixin {
  static const Cubic _springCurve = Cubic(0.18, 1.06, 0.30, 1.0);
  static const TextStyle _labelStyle = TextStyle(
    fontFamily: 'Inter',
    fontSize: 13.0,
    fontWeight: FontWeight.w600,
    color: AppTheme.textPrimary,
  );

  late final AnimationController _ctrl;
  List<double> _activePillWidths = const <double>[104, 118, 100, 118];
  String _measuredSignature = '';
  late List<double> _fromExpand;
  late List<double> _toExpand;
  double _fromPillLeft = 0.0;
  double _toPillLeft = 0.0;
  double _fromPillWidth = 104.0;
  double _toPillWidth = 104.0;
  double _travelDistFrac = 0.0;
  double _lastInnerW = 0.0;

  double _measureActivePillWidth(String label, TextDirection dir) {
    final tp = TextPainter(
      text: TextSpan(text: label, style: _labelStyle),
      maxLines: 1,
      textDirection: dir,
    )..layout();
    // 18px start + 20px icon + 7px gap + text width + 18px end (Scankel 1:1)
    return (18.0 + 20.0 + 7.0 + tp.width + 18.0).ceilToDouble();
  }

  void _syncMeasuredLabels(List<String> labels, TextDirection dir) {
    final sig = '${dir.name}:${labels.join('|')}';
    if (sig == _measuredSignature) return;
    _measuredSignature = sig;
    _activePillWidths = labels
        .map((label) => _measureActivePillWidth(label, dir))
        .toList(growable: false);
    if (_lastInnerW > 0) {
      final target = _targetPillBounds(widget.selectedIndex, _lastInnerW);
      _toPillLeft = target.left;
      _toPillWidth = target.width;
      if (_ctrl.value >= 0.999) {
        _fromPillLeft = target.left;
        _fromPillWidth = target.width;
      }
    }
  }

  List<double> _expandVectorFor(int activeIdx) => List<double>.generate(
        _kShellTabs.length,
        (i) => i == activeIdx ? 1.0 : 0.0,
        growable: false,
      );

  List<double> _currentExpandVector() {
    final t = Curves.easeOutCubic.transform(_ctrl.value);
    return List<double>.generate(
      _kShellTabs.length,
      (i) => lerpDouble(_fromExpand[i], _toExpand[i], t) ?? _toExpand[i],
      growable: false,
    );
  }

  ({double left, double width}) _targetPillBounds(
    int activeIdx,
    double innerW,
  ) {
    final pillW = _activePillWidths[activeIdx].clamp(88.0, innerW * 0.44);
    final inactiveSlotW = math.max(0.0, (innerW - pillW) / 3.0);
    final left = activeIdx * inactiveSlotW;
    return (left: left, width: pillW);
  }

  List<double> _slotWidthsForExpand(List<double> expand, double innerW) {
    final totalActivePortion = List<double>.generate(
      _kShellTabs.length,
      (i) => _activePillWidths[i].clamp(88.0, innerW * 0.44) * expand[i],
    ).fold<double>(0.0, (a, b) => a + b);

    final inactiveWeightSum = expand.fold<double>(
      0.0,
      (a, e) => a + (1.0 - e).clamp(0.0, 1.0),
    );
    final remainingForInactive = math.max(0.0, innerW - totalActivePortion);
    final unitInactive =
        inactiveWeightSum > 1e-4 ? remainingForInactive / inactiveWeightSum : 0.0;

    return List<double>.generate(_kShellTabs.length, (i) {
      final e = expand[i].clamp(0.0, 1.0);
      final activeW = _activePillWidths[i].clamp(88.0, innerW * 0.44);
      return (activeW * e) + (unitInactive * (1.0 - e));
    }, growable: false);
  }

  double get _currentPillLeft {
    final t = _springCurve.transform(_ctrl.value);
    return lerpDouble(_fromPillLeft, _toPillLeft, t) ?? _toPillLeft;
  }

  double get _currentPillWidth {
    final t = _springCurve.transform(_ctrl.value);
    return lerpDouble(_fromPillWidth, _toPillWidth, t) ?? _toPillWidth;
  }

  @override
  void initState() {
    super.initState();
    _activePillWidths = _kShellTabs
        .map((t) => _measureActivePillWidth(t.label, TextDirection.ltr))
        .toList(growable: false);
    _fromExpand = _expandVectorFor(widget.selectedIndex);
    _toExpand = _expandVectorFor(widget.selectedIndex);
    _fromPillWidth = _activePillWidths[widget.selectedIndex];
    _toPillWidth = _activePillWidths[widget.selectedIndex];
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant _MobileFloatingGlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _fromExpand = _currentExpandVector();
      _toExpand = _expandVectorFor(widget.selectedIndex);
      if (_lastInnerW > 0) {
        _fromPillLeft = _currentPillLeft;
        _fromPillWidth = _currentPillWidth;
        final target = _targetPillBounds(widget.selectedIndex, _lastInnerW);
        _toPillLeft = target.left;
        _toPillWidth = target.width;
        _travelDistFrac =
            ((_toPillLeft - _fromPillLeft).abs() / _lastInnerW).clamp(0.0, 1.0);
      }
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
    final l10n = context.l10n;
    final dir = Directionality.of(context);
    final tabLabels = List<String>.generate(
      _kShellTabs.length,
      (i) => _shellTabLabel(l10n, i),
      growable: false,
    );
    _syncMeasuredLabels(tabLabels, dir);

    return KosmoricGlass(
      height: 64,
      borderRadius: BorderRadius.circular(999),
      padding: const EdgeInsets.all(6),
      sigma: 20,
      tint: AppTheme.glassDockSurface,
      topBorderColor: AppTheme.glassBorderTop,
      bottomBorderColor: AppTheme.glassBorderBottom,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final innerW = constraints.maxWidth;
          final innerH = constraints.maxHeight;

          // Keep exact pixel bounds synchronized on first layout or resize.
          if ((innerW - _lastInnerW).abs() > 0.5) {
            _lastInnerW = innerW;
            final target = _targetPillBounds(widget.selectedIndex, innerW);
            _toPillLeft = target.left;
            _toPillWidth = target.width;
            if (_ctrl.value >= 0.999) {
              _fromPillLeft = target.left;
              _fromPillWidth = target.width;
            }
          }

          return AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final expand = _currentExpandVector();
              final widths = _slotWidthsForExpand(expand, innerW);
              final rawT = _ctrl.value.clamp(0.0, 1.0);

              // Liquid glass pill stretches slightly at peak travel velocity
              // just like Scankel's bottom dock pill (00:11.583).
              final baseLeft = _currentPillLeft;
              final baseW = _currentPillWidth;
              final stretchPx =
                  (innerW * 0.08) * math.sin(math.pi * rawT) * _travelDistFrac;
              final pillW = (baseW + stretchPx).clamp(72.0, innerW);
              final pillCenter = baseLeft + (baseW * 0.5);
              final pillStart =
                  (pillCenter - (pillW * 0.5)).clamp(0.0, innerW - pillW);

              return Stack(
                children: <Widget>[
                  // Gliding compact liquid-glass inner ring (RTL-safe Scankel 1:1)
                  Positioned.directional(
                    textDirection: dir,
                    start: pillStart,
                    top: 0,
                    width: pillW,
                    height: innerH,
                    child: const KosmoricFrostedPill(
                      borderRadius: BorderRadius.all(Radius.circular(999)),
                    ),
                  ),

                  // 4 dynamically expanding/collapsing dock slots
                  Row(
                    children: List<Widget>.generate(_kShellTabs.length, (i) {
                      final tab = _kShellTabs[i];
                      final label = tabLabels[i];
                      final isActive = widget.selectedIndex == i;
                      final e = expand[i].clamp(0.0, 1.0);
                      final fg = Color.lerp(
                        AppTheme.glassInactiveIcon,
                        AppTheme.textPrimary,
                        e,
                      )!;
                      final labelAlpha = ((e - 0.18) / 0.72).clamp(0.0, 1.0);

                      return SizedBox(
                        width: widths[i],
                        height: innerH,
                        child: TactileScale(
                          child: Semantics(
                            button: true,
                            selected: isActive,
                            label: label,
                            child: InkWell(
                              key: ValueKey<String>('dock_tab_$i'),
                              borderRadius: BorderRadius.circular(999),
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                              onTap: () => widget.onSelectTab(i),
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: <Widget>[
                                        Icon(
                                          isActive ? tab.activeIcon : tab.icon,
                                          size: 20,
                                          color: fg,
                                        ),
                                        if (e > 0.02)
                                          ClipRect(
                                            child: Align(
                                              alignment: AlignmentDirectional
                                                  .centerStart,
                                              widthFactor: e,
                                              child: Opacity(
                                                opacity: labelAlpha,
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsetsDirectional
                                                          .only(start: 7),
                                                  child: Text(
                                                    label,
                                                    maxLines: 1,
                                                    softWrap: false,
                                                    style: _labelStyle,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

// =============================================================================
// Desktop Collapsible Floating Smoked-Glass Left Sidebar (232px <-> 72px)
// =============================================================================

class _DesktopGlassSidebar extends StatelessWidget {
  const _DesktopGlassSidebar({
    required this.selectedIndex,
    required this.expanded,
    required this.onSelectTab,
    required this.onToggleExpanded,
    required this.onNewProject,
  });

  final int selectedIndex;
  final bool expanded;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onToggleExpanded;
  final VoidCallback onNewProject;

  static const double _itemH = 44.0;
  static const double _itemGap = 6.0;

  @override
  Widget build(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final l10n = context.l10n;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      width: expanded ? 232 : 72,
      margin: const EdgeInsetsDirectional.fromSTEB(12, 12, 0, 12),
      child: KosmoricGlass(
        borderRadius: BorderRadius.circular(16),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        sigma: 14,
        tint: AppTheme.glassSurface,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showWide = constraints.maxWidth >= 148;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Brand + collapse toggle
                SizedBox(
                  height: 36,
                  child: showWide
                      ? Row(
                          children: <Widget>[
                            const SizedBox(width: 4),
                            const CutkelLogo(size: 26),
                            const Spacer(),
                            TactileScale(
                              child: IconButton(
                                tooltip: l10n.collapseSidebar,
                                visualDensity: VisualDensity.compact,
                                onPressed: onToggleExpanded,
                                icon: Icon(
                                  isRtl
                                      ? Icons.chevron_right
                                      : Icons.chevron_left,
                                  size: 18,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        )
                      : Center(
                          child: TactileScale(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: onToggleExpanded,
                              child: Tooltip(
                                message: l10n.expandSidebar,
                                child: const CutkelLogo(
                                  size: 28,
                                  showWordmark: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 16),

                // Primary + New Project button
                TactileScale(
                  child: showWide
                      ? FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 40),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: onNewProject,
                          icon: const Icon(Icons.add, size: 17),
                          label: Text(context.l10n.actionNewProject),
                        )
                      : Tooltip(
                          message: context.l10n.actionNewProject,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(44, 40),
                              padding: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: onNewProject,
                            child: const Icon(Icons.add, size: 19),
                          ),
                        ),
                ),
                const SizedBox(height: 16),

                // Gliding vertical frosted active indicator + 4 nav items
                SizedBox(
                  height: (_itemH * _kShellTabs.length) +
                      (_itemGap * (_kShellTabs.length - 1)),
                  child: Stack(
                    children: <Widget>[
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 250),
                        curve: const Cubic(0.22, 1.08, 0.36, 1.0),
                        top: selectedIndex * (_itemH + _itemGap),
                        left: 0,
                        right: 0,
                        height: _itemH,
                        child: const KosmoricFrostedPill(
                          borderRadius: BorderRadius.all(Radius.circular(10)),
                        ),
                      ),
                      Column(
                        children: List<Widget>.generate(_kShellTabs.length, (i) {
                          final tab = _kShellTabs[i];
                          final label = _shellTabLabel(context.l10n, i);
                          final active = selectedIndex == i;
                          final fg = active
                              ? AppTheme.textPrimary
                              : AppTheme.glassInactiveIcon;

                          return Padding(
                            padding: EdgeInsets.only(
                              bottom: i == _kShellTabs.length - 1 ? 0 : _itemGap,
                            ),
                            child: TactileScale(
                              child: Tooltip(
                                message: showWide ? '' : label,
                                child: InkWell(
                                  key: ValueKey<String>('sidebar_tab_$i'),
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => onSelectTab(i),
                                  child: SizedBox(
                                    height: _itemH,
                                    child: showWide
                                        ? Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            child: Row(
                                              children: <Widget>[
                                                Icon(
                                                  active
                                                      ? tab.activeIcon
                                                      : tab.icon,
                                                  size: 19,
                                                  color: fg,
                                                ),
                                                const SizedBox(width: 11),
                                                Text(
                                                  label,
                                                  maxLines: 1,
                                                  softWrap: false,
                                                  overflow: TextOverflow.clip,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: active
                                                        ? FontWeight.w600
                                                        : FontWeight.w500,
                                                    color: fg,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          )
                                        : Center(
                                            child: Icon(
                                              active
                                                  ? tab.activeIcon
                                                  : tab.icon,
                                              size: 20,
                                              color: fg,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),

                const Spacer(),

                if (showWide)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.background.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(
                          Icons.lock_outline,
                          size: 13,
                          color: AppTheme.textSecondary,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            context.l10n.badgePrivateNoAds,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.7,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Center(
                    child: TactileScale(
                      child: IconButton(
                        tooltip: l10n.expandSidebar,
                        visualDensity: VisualDensity.compact,
                        onPressed: onToggleExpanded,
                        icon: Icon(
                          isRtl ? Icons.chevron_left : Icons.chevron_right,
                          size: 18,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// =============================================================================
// Tab 0 — Home View (Top Bar + 4x2 Quick Tools Grid + Elevated Recents Sheet)
// =============================================================================

class _HomeTabView extends ConsumerStatefulWidget {
  const _HomeTabView({
    required this.isDesktop,
    required this.onOpenProjectsTab,
    required this.onOpenToolsTab,
  });

  final bool isDesktop;
  final VoidCallback onOpenProjectsTab;
  final VoidCallback onOpenToolsTab;

  @override
  ConsumerState<_HomeTabView> createState() => _HomeTabViewState();
}

class _HomeTabViewState extends ConsumerState<_HomeTabView> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectListProvider);
    final padX = widget.isDesktop ? 28.0 : 16.0;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ColoredBox(
      color: AppTheme.hubBackground,
      child: Column(
        children: <Widget>[
          _buildHomeTopBar(context, padX),
          Expanded(
            child: CustomScrollView(
              slivers: <Widget>[
                // 4x2 Monochrome Circular Quick Tools Grid directly on #000000
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(padX, 14, padX, 20),
                    child: _buildQuickToolsGrid(context),
                  ),
                ),

                // Elevated Rounded Recents Sheet (#0F0F11, top radius 24px)
                // Always fills down behind the floating glass dock to the bottom edge.
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: AppTheme.hubSheetBg,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      padX,
                      20,
                      padX,
                      widget.isDesktop ? 32 : 124 + bottomInset,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                context.l10n.recentsTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TactileScale(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: widget.onOpenProjectsTab,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        context.l10n.actionViewAll,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        Directionality.of(context) ==
                                                TextDirection.rtl
                                            ? Icons.chevron_left
                                            : Icons.chevron_right,
                                        size: 16,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        projectsAsync.when(
                          loading: () => const Expanded(
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 42),
                                child: CircularProgressIndicator(
                                  color: AppTheme.accent,
                                ),
                              ),
                            ),
                          ),
                          error: (err, _) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            child: Text(
                              err.toString(),
                              style: Theme.of(context).textTheme.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                          ),
                          data: (projects) {
                            final q = _searchCtrl.text.trim().toLowerCase();
                            final filtered = q.isEmpty
                                ? projects
                                : projects
                                    .where(
                                      (p) => p.name.toLowerCase().contains(q),
                                    )
                                    .toList();
                            if (projects.isEmpty) {
                              return Expanded(
                                child: Center(
                                  child: _HomeRecentsEmptyState(
                                    onCreate: () => promptCreateProjectAndOpen(
                                      context,
                                      ref,
                                    ),
                                  ),
                                ),
                              );
                            }
                            if (filtered.isEmpty) {
                              return Expanded(
                                child: Center(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 32,
                                    ),
                                    child: Text(
                                      context.l10n.noProjectsMatch(
                                        _searchCtrl.text.trim(),
                                      ),
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ),
                                ),
                              );
                            }

                            final recents = filtered.take(6).toList();
                            return _buildRecentsList(context, recents);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHomeTopBar(BuildContext context, double padX) {
    final l10n = context.l10n;
    final searchField = TextField(
      controller: _searchCtrl,
      onChanged: (_) => setState(() {}),
      style: const TextStyle(
        fontSize: 14.5,
        color: AppTheme.textPrimary,
      ),
      decoration: InputDecoration(
        hintText: widget.isDesktop
            ? l10n.searchLocalProjectsHint
            : l10n.searchHint,
        hintStyle: const TextStyle(
          fontSize: 14.5,
          color: AppTheme.textMuted,
        ),
        filled: true,
        fillColor: AppTheme.hubInputBg,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(
            color: AppTheme.borderStrong,
            width: 1,
          ),
        ),
        prefixIcon: const Icon(
          Icons.search,
          size: 19,
          color: AppTheme.textMuted,
        ),
        suffixIcon: _searchCtrl.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(
                  Icons.close,
                  size: 16,
                  color: AppTheme.textSecondary,
                ),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() {});
                },
              ),
      ),
    );

    // Frameless top header directly on pure #000000 (Scankel 1:1)
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          padX,
          12,
          widget.isDesktop ? padX : 12,
          8,
        ),
        child: widget.isDesktop
            ? Row(
                children: <Widget>[
                  Text(
                    l10n.navHome,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.hubInputBg,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: AppTheme.hubHairline),
                    ),
                    child: Text(
                      l10n.badgeOnDevice,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.9,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  SizedBox(width: 260, height: 40, child: searchField),
                  const SizedBox(width: 10),
                  TactileScale(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      onPressed: () => promptCreateProjectAndOpen(context, ref),
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(l10n.actionNew),
                    ),
                  ),
                ],
              )
            : Row(
                children: <Widget>[
                  const KeyedSubtree(
                    key: ValueKey<String>('home_brand_logo'),
                    child: CutkelLogo(size: 36, showWordmark: false),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(height: 40, child: searchField),
                  ),
                  const SizedBox(width: 4),
                  TactileScale(
                    child: IconButton(
                      tooltip: l10n.actionImportMedia,
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          promptImportMediaToNewProject(context, ref),
                      icon: const Icon(
                        Icons.perm_media_outlined,
                        size: 21,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildQuickToolsGrid(BuildContext context) {
    final l10n = context.l10n;
    final items = <({
      IconData icon,
      String label,
      VoidCallback onTap,
    })>[
      (
        icon: Icons.movie_creation_outlined,
        label: l10n.actionNewProject,
        onTap: () => promptCreateProjectAndOpen(context, ref),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.quickTrim),
        label: l10n.quickTrimShort,
        onTap: () => openMediaTool(context, MediaToolKind.quickTrim),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.compressVideo),
        label: l10n.quickCompressShort,
        onTap: () => openMediaTool(context, MediaToolKind.compressVideo),
      ),
      (
        icon: Icons.perm_media_outlined,
        label: l10n.actionImportMedia,
        onTap: () => promptImportMediaToNewProject(context, ref),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.textToSpeech),
        label: l10n.toolTextToSpeech,
        onTap: () => openMediaTool(context, MediaToolKind.textToSpeech),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.videoToAudio),
        label: l10n.quickToAudioShort,
        onTap: () => openMediaTool(context, MediaToolKind.videoToAudio),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.mergeVideos),
        label: l10n.quickMergeShort,
        onTap: () => openMediaTool(context, MediaToolKind.mergeVideos),
      ),
      (
        icon: Icons.grid_view_rounded,
        label: l10n.actionAll,
        onTap: widget.onOpenToolsTab,
      ),
    ];

    return Column(
      children: <Widget>[
        for (var row = 0; row < 2; row++) ...<Widget>[
          if (row > 0) const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (var col = 0; col < 4; col++) ...<Widget>[
                if (col > 0) const SizedBox(width: 4),
                Expanded(
                  child: _QuickCircleToolTile(
                    icon: items[row * 4 + col].icon,
                    label: items[row * 4 + col].label,
                    onTap: items[row * 4 + col].onTap,
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildRecentsList(
    BuildContext context,
    List<ProjectSummary> recents,
  ) {
    if (widget.isDesktop) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final cols = constraints.maxWidth >= 900 ? 3 : 2;
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 1.32,
            ),
            itemCount: recents.length,
            itemBuilder: (context, i) {
              final s = recents[i];
              return ProjectCard(
                summary: s,
                onOpen: () => openProjectInEditor(context, ref, s.id),
                onRename: () => promptRenameProject(context, ref, s),
                onDuplicate: () => promptDuplicateProject(context, ref, s),
                onDelete: () => promptDeleteProject(context, ref, s),
              );
            },
          );
        },
      );
    }

    return Column(
      children: recents
          .map(
            (s) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: ProjectListTile(
                summary: s,
                onOpen: () => openProjectInEditor(context, ref, s.id),
                onRename: () => promptRenameProject(context, ref, s),
                onDuplicate: () => promptDuplicateProject(context, ref, s),
                onDelete: () => promptDeleteProject(context, ref, s),
              ),
            ),
          )
          .toList(),
    );
  }
}

/// Home Recents empty state matching Scankel's crisp minimal white card
/// illustration + muted caption + white-outlined rectangular button (`00:00`).
class _HomeRecentsEmptyState extends StatelessWidget {
  const _HomeRecentsEmptyState({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(
            width: 72,
            height: 82,
            child: CustomPaint(painter: _EmptySheetIllustrationPainter()),
          ),
          const SizedBox(height: 20),
          Text(
            context.l10n.noLocalProjectsYet,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              color: AppTheme.glassInactiveIcon,
            ),
          ),
          const SizedBox(height: 18),
          TactileScale(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.transparent,
                foregroundColor: AppTheme.textPrimary,
                side: const BorderSide(
                  color: Color(0xFFE4E4E7),
                  width: 1.2,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 13,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: onCreate,
              child: Text(
                context.l10n.actionNewProjectLower,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Minimal monochrome layered project sheet graphic matching Scankel's focal
/// Home Recents empty illustration.
class _EmptySheetIllustrationPainter extends CustomPainter {
  const _EmptySheetIllustrationPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Subtle offset back card
    final backRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.14, h * 0.04, w * 0.78, h * 0.88),
      const Radius.circular(6),
    );
    canvas.save();
    canvas.translate(w * 0.04, h * 0.02);
    canvas.rotate(0.06);
    canvas.drawRRect(
      backRect,
      Paint()..color = const Color(0xFF26262A),
    );
    canvas.restore();

    // Crisp front pure-light sheet
    final frontRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.06, h * 0.06, w * 0.80, h * 0.88),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      frontRect,
      Paint()..color = const Color(0xFFF4F4F6),
    );

    // Subtle monochrome timeline/content bars inside sheet
    final barPaint = Paint()
      ..color = const Color(0xFFC4C4CA)
      ..strokeCap = StrokeCap.round;

    final bars = <({double y, double widthFrac})>[
      (y: 0.28, widthFrac: 0.44),
      (y: 0.41, widthFrac: 0.56),
      (y: 0.54, widthFrac: 0.56),
      (y: 0.67, widthFrac: 0.48),
    ];

    for (final bar in bars) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          w * 0.17,
          h * bar.y,
          w * bar.widthFrac,
          3.2,
        ),
        const Radius.circular(2),
      );
      canvas.drawRRect(rect, barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _QuickCircleToolTile extends StatefulWidget {
  const _QuickCircleToolTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_QuickCircleToolTile> createState() => _QuickCircleToolTileState();
}

class _QuickCircleToolTileState extends State<_QuickCircleToolTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return TactileScale(
      pressedScale: 0.94,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 1),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: _hovered
                        ? AppTheme.elevated
                        : AppTheme.hubCircleBg,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _hovered
                          ? AppTheme.borderStrong
                          : AppTheme.hubCircleBorder,
                      width: 1,
                    ),
                  ),
                  child: Icon(
                    widget.icon,
                    size: 21,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFFE4E4E7),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
