import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/project.dart';
import '../projects/project_hub_screen.dart';
import '../projects/projects_controller.dart';
import '../settings/settings_screen.dart';
import '../shared/cutkel_logo.dart';
import '../shared/glass_widgets.dart';
import '../tools/media_tools_logic.dart';
import '../tools/tools_hub_view.dart';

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
      backgroundColor: AppTheme.background,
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
              bottomClearance: isDesktop ? 32 : 108,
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
                    duration: const Duration(milliseconds: 190),
                    curve: Curves.easeOutCubic,
                    child: TickerMode(
                      enabled: isActive,
                      child: pages[index],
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

          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              tabStack,

              // Floating circular white New Project (+) FAB on Home & Projects
              Positioned(
                right: 18,
                bottom: 84 + bottomInset,
                child: IgnorePointer(
                  ignoring: !showFab,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    opacity: showFab ? 1.0 : 0.0,
                    child: AnimatedScale(
                      duration: const Duration(milliseconds: 190),
                      curve: Curves.easeOutCubic,
                      scale: showFab ? 1.0 : 0.82,
                      child: TactileScale(
                        child: Tooltip(
                          message: 'New Project',
                          child: Material(
                            color: AppTheme.accent,
                            shape: const CircleBorder(),
                            elevation: 6,
                            shadowColor: const Color(0x99000000),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () =>
                                  promptCreateProjectAndOpen(context, ref),
                              child: const SizedBox(
                                width: 52,
                                height: 52,
                                child: Icon(
                                  Icons.add,
                                  size: 24,
                                  color: AppTheme.onAccent,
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
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
  static const double _activeWeight = 2.25;
  static const double _inactiveWeight = 1.0;

  late final AnimationController _ctrl;
  late final Animation<double> _labelFade;
  int _fromIndex = 0;
  int _toIndex = 0;

  @override
  void initState() {
    super.initState();
    _fromIndex = widget.selectedIndex;
    _toIndex = widget.selectedIndex;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: 1.0,
    );
    _labelFade = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.22, 0.88, curve: Curves.easeOut),
    );
  }

  @override
  void didUpdateWidget(covariant _MobileFloatingGlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _fromIndex = _toIndex;
      _toIndex = widget.selectedIndex;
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
    return KosmoricGlass(
      height: 60,
      borderRadius: BorderRadius.circular(999),
      padding: const EdgeInsets.all(5),
      sigma: 16,
      tint: AppTheme.glassDockSurface,
      topBorderColor: AppTheme.glassBorderTop,
      bottomBorderColor: AppTheme.glassBorderBottom,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final innerW = constraints.maxWidth;
          final innerH = constraints.maxHeight;

          return AnimatedBuilder(
            animation: _ctrl,
            builder: (context, _) {
              final t = Curves.easeOutCubic.transform(_ctrl.value);

              // Compute smooth per-tab slot weights & exact pixel bounds so
              // the active frosted inner pill glides seamlessly with zero overflow.
              final weights = List<double>.generate(_kShellTabs.length, (i) {
                final startW =
                    i == _fromIndex ? _activeWeight : _inactiveWeight;
                final endW = i == _toIndex ? _activeWeight : _inactiveWeight;
                return lerpDouble(startW, endW, t) ?? endW;
              });
              final totalW = weights.fold<double>(0.0, (a, b) => a + b);

              final widths = weights
                  .map((w) => innerW * (w / totalW))
                  .toList(growable: false);
              final lefts = <double>[];
              var acc = 0.0;
              for (final w in widths) {
                lefts.add(acc);
                acc += w;
              }

              double staticLeft(int activeIdx, int targetIdx) {
                var sum = 0.0;
                const staticTotal = _activeWeight + (_inactiveWeight * 3);
                for (var i = 0; i < targetIdx; i++) {
                  sum += (i == activeIdx ? _activeWeight : _inactiveWeight);
                }
                return innerW * (sum / staticTotal);
              }

              final pillLeft = lerpDouble(
                    staticLeft(_fromIndex, _fromIndex),
                    staticLeft(_toIndex, _toIndex),
                    t,
                  ) ??
                  lefts[_toIndex];
              const staticTotal = _activeWeight + (_inactiveWeight * 3);
              final pillWidth = innerW * (_activeWeight / staticTotal);

              return Stack(
                children: <Widget>[
                  // Gliding subtle dark frosted-glass inner pill (Scankel parity)
                  Positioned(
                    left: pillLeft.clamp(0.0, innerW - pillWidth),
                    top: 0,
                    width: pillWidth,
                    height: innerH,
                    child: const KosmoricFrostedPill(
                      borderRadius: BorderRadius.all(Radius.circular(999)),
                    ),
                  ),

                  // 4 interactive expanding-pill dock slots
                  Row(
                    children: List<Widget>.generate(_kShellTabs.length, (i) {
                      final tab = _kShellTabs[i];
                      final isActive = widget.selectedIndex == i;
                      final fg = isActive
                          ? AppTheme.textPrimary
                          : AppTheme.glassInactiveIcon;

                      return SizedBox(
                        width: widths[i],
                        height: innerH,
                        child: TactileScale(
                          child: Semantics(
                            button: true,
                            selected: isActive,
                            label: tab.label,
                            child: InkWell(
                              key: ValueKey<String>('dock_tab_$i'),
                              borderRadius: BorderRadius.circular(999),
                              onTap: () => widget.onSelectTab(i),
                              child: ClipRect(
                                child: OverflowBox(
                                  minWidth: 0,
                                  maxWidth: pillWidth,
                                  alignment: Alignment.center,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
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
                                        AnimatedSize(
                                          duration: const Duration(
                                            milliseconds: 260,
                                          ),
                                          curve: Curves.easeOutCubic,
                                          alignment: Alignment.centerLeft,
                                          child: ClipRect(
                                            child: isActive
                                                ? Align(
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    widthFactor: 1.0,
                                                    child: FadeTransition(
                                                      opacity: _labelFade,
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .only(left: 7),
                                                        child: Text(
                                                          tab.label,
                                                          maxLines: 1,
                                                          softWrap: false,
                                                          overflow:
                                                              TextOverflow.clip,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 12.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: AppTheme
                                                                .textPrimary,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  )
                                                : const SizedBox.shrink(),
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
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      width: expanded ? 232 : 72,
      margin: const EdgeInsets.fromLTRB(12, 12, 0, 12),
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
                                tooltip: 'Collapse sidebar',
                                visualDensity: VisualDensity.compact,
                                onPressed: onToggleExpanded,
                                icon: const Icon(
                                  Icons.chevron_left,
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
                              child: const Tooltip(
                                message: 'Expand sidebar',
                                child: CutkelLogo(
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
                          label: const Text('New Project'),
                        )
                      : Tooltip(
                          message: 'New Project',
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
                                message: showWide ? '' : tab.label,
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
                                                  tab.label,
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
                    child: const Row(
                      children: <Widget>[
                        Icon(
                          Icons.lock_outline,
                          size: 13,
                          color: AppTheme.textSecondary,
                        ),
                        SizedBox(width: 7),
                        Text(
                          '100% OFFLINE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Center(
                    child: TactileScale(
                      child: IconButton(
                        tooltip: 'Expand sidebar',
                        visualDensity: VisualDensity.compact,
                        onPressed: onToggleExpanded,
                        icon: const Icon(
                          Icons.chevron_right,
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

    return Column(
      children: <Widget>[
        _buildHomeTopBar(context, padX),
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(bottom: widget.isDesktop ? 28 : 104),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 4x2 Monochrome Circular Quick Tools Grid
                Padding(
                  padding: EdgeInsets.fromLTRB(padX, 18, padX, 20),
                  child: _buildQuickToolsGrid(context),
                ),

                // Elevated Rounded Recents Bottom Sheet (#111113, top radius 24px)
                Container(
                  constraints: const BoxConstraints(minHeight: 340),
                  decoration: const BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(24)),
                    border: Border(
                      top: BorderSide(color: AppTheme.border, width: 1),
                    ),
                  ),
                  padding: EdgeInsets.fromLTRB(padX, 18, padX, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Text(
                            'Recents',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.25,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          TactileScale(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: widget.onOpenProjectsTab,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      'View All',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                    SizedBox(width: 2),
                                    Icon(
                                      Icons.chevron_right,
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
                      const SizedBox(height: 14),
                      projectsAsync.when(
                        loading: () => const Padding(
                          padding: EdgeInsets.symmetric(vertical: 42),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: AppTheme.accent,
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
                            return Center(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                                child: ProjectEmptyCard(
                                  compact: true,
                                  onCreate: () =>
                                      promptCreateProjectAndOpen(context, ref),
                                ),
                              ),
                            );
                          }
                          if (filtered.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 32),
                              child: Center(
                                child: Text(
                                  'No projects match "${_searchCtrl.text.trim()}"',
                                  style: Theme.of(context).textTheme.bodySmall,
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
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHomeTopBar(BuildContext context, double padX) {
    final searchField = TextField(
      controller: _searchCtrl,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: 'Search local projects...',
        prefixIcon: const Icon(
          Icons.search,
          size: 17,
          color: AppTheme.textMuted,
        ),
        suffixIcon: _searchCtrl.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(
                  Icons.close,
                  size: 15,
                  color: AppTheme.textSecondary,
                ),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() {});
                },
              ),
      ),
    );

    return KosmoricGlass(
      borderRadius: BorderRadius.zero,
      bottomEdgeOnly: true,
      showShadow: false,
      sigma: 14,
      tint: AppTheme.glassSurface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(padX, 12, padX, 12),
          child: widget.isDesktop
              ? Row(
                  children: <Widget>[
                    const Text(
                      'Home',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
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
                        color: AppTheme.elevated,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: const Text(
                        'OFFLINE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.9,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                    const Spacer(),
                    SizedBox(width: 260, height: 38, child: searchField),
                    const SizedBox(width: 10),
                    TactileScale(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onPressed: () =>
                            promptCreateProjectAndOpen(context, ref),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('New'),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const CutkelLogo(size: 28),
                        const Spacer(),
                        TactileScale(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              minimumSize: const Size(0, 36),
                            ),
                            onPressed: () =>
                                promptCreateProjectAndOpen(context, ref),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('New'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 11),
                    SizedBox(height: 40, child: searchField),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildQuickToolsGrid(BuildContext context) {
    final items = <({
      IconData icon,
      String label,
      VoidCallback onTap,
    })>[
      (
        icon: Icons.add,
        label: 'New Project',
        onTap: () => promptCreateProjectAndOpen(context, ref),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.compressVideo),
        label: 'Compress Video',
        onTap: () => openMediaTool(context, MediaToolKind.compressVideo),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.compressImage),
        label: 'Compress Image',
        onTap: () => openMediaTool(context, MediaToolKind.compressImage),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.quickTrim),
        label: 'Quick Trim',
        onTap: () => openMediaTool(context, MediaToolKind.quickTrim),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.videoToAudio),
        label: 'Video to Audio',
        onTap: () => openMediaTool(context, MediaToolKind.videoToAudio),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.textToSpeech),
        label: 'Text to Speech',
        onTap: () => openMediaTool(context, MediaToolKind.textToSpeech),
      ),
      (
        icon: iconForMediaTool(MediaToolKind.mergeVideos),
        label: 'Merge Videos',
        onTap: () => openMediaTool(context, MediaToolKind.mergeVideos),
      ),
      (
        icon: Icons.apps_outlined,
        label: 'All Tools',
        onTap: widget.onOpenToolsTab,
      ),
    ];

    return Column(
      children: <Widget>[
        for (var row = 0; row < 2; row++) ...<Widget>[
          if (row > 0) const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (var col = 0; col < 4; col++) ...<Widget>[
                if (col > 0) const SizedBox(width: 8),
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
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _hovered
                        ? AppTheme.elevated
                        : AppTheme.quickCircleBg,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _hovered
                          ? AppTheme.borderStrong
                          : AppTheme.border,
                      width: 1,
                    ),
                  ),
                  child: Icon(
                    widget.icon,
                    size: 22,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textSecondary,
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
