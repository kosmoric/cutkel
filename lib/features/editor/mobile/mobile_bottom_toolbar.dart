import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../domain/models/project.dart';
import '../../shared/glass_widgets.dart';

class MobileToolItem {
  const MobileToolItem({
    required this.id,
    required this.icon,
    required this.label,
    this.active = false,
    this.enabled = true,
  });

  final String id;
  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;
}

/// Context-aware monochrome smoked-glass bottom toolbar for mobile editing:
/// - Default (no selection): `Edit · Audio · Text · Overlay · Subtitles · Ratio · Canvas · Adjust`
/// - Selected clip: pinned `<` back button + context actions tailored to clip track,
///   with smooth animated entrance and tactile press bounce.
class MobileBottomToolbar extends StatefulWidget {
  const MobileBottomToolbar({
    super.key,
    required this.selection,
    required this.isReversed,
    required this.canDetachAudio,
    this.canReorderVideo = false,
    required this.onDeselect,
    required this.onAction,
  });

  final SelectedClipRef? selection;
  final bool isReversed;
  final bool canDetachAudio;
  final bool canReorderVideo;
  final VoidCallback onDeselect;
  final ValueChanged<String> onAction;

  @override
  State<MobileBottomToolbar> createState() => _MobileBottomToolbarState();
}

class _MobileBottomToolbarState extends State<MobileBottomToolbar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _switchCtrl;
  double _slideDir = 1.0;

  @override
  void initState() {
    super.initState();
    _switchCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant MobileBottomToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selection?.track != widget.selection?.track) {
      _slideDir = widget.selection != null ? 1.0 : -1.0;
      _switchCtrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _switchCtrl.dispose();
    super.dispose();
  }

  List<MobileToolItem> _items() {
    final sel = widget.selection;
    final isReversed = widget.isReversed;
    final canDetachAudio = widget.canDetachAudio;
    final canReorderVideo = widget.canReorderVideo;
    if (sel == null) {
      return const <MobileToolItem>[
        MobileToolItem(id: 'media', icon: Icons.cut_outlined, label: 'Edit'),
        MobileToolItem(id: 'audio', icon: Icons.graphic_eq, label: 'Audio'),
        MobileToolItem(id: 'text', icon: Icons.text_fields, label: 'Text'),
        MobileToolItem(
          id: 'overlay',
          icon: Icons.layers_outlined,
          label: 'Overlay',
        ),
        MobileToolItem(
          id: 'subtitles',
          icon: Icons.subtitles_outlined,
          label: 'Subtitles',
        ),
        MobileToolItem(
          id: 'ratio',
          icon: Icons.aspect_ratio,
          label: 'Ratio',
        ),
        MobileToolItem(
          id: 'canvas',
          icon: Icons.blur_on_outlined,
          label: 'Canvas',
        ),
        MobileToolItem(
          id: 'adjust',
          icon: Icons.tune_outlined,
          label: 'Adjust',
        ),
      ];
    }

    return switch (sel.track) {
      TrackKind.video || TrackKind.overlay => <MobileToolItem>[
          const MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: 'Split',
          ),
          const MobileToolItem(
            id: 'speed',
            icon: Icons.speed_outlined,
            label: 'Speed',
          ),
          if (sel.track == TrackKind.video) ...<MobileToolItem>[
            const MobileToolItem(
              id: 'volume',
              icon: Icons.volume_up_outlined,
              label: 'Volume',
            ),
            const MobileToolItem(
              id: 'fade',
              icon: Icons.graphic_eq,
              label: 'Fade',
            ),
          ] else
            const MobileToolItem(
              id: 'opacity',
              icon: Icons.opacity_outlined,
              label: 'Opacity',
            ),
          const MobileToolItem(
            id: 'crop',
            icon: Icons.crop_outlined,
            label: 'Crop',
          ),
          const MobileToolItem(
            id: 'rotate',
            icon: Icons.rotate_right,
            label: 'Rotate',
          ),
          if (sel.track == TrackKind.video && canReorderVideo)
            const MobileToolItem(
              id: 'reorder',
              icon: Icons.swap_horiz,
              label: 'Reorder',
            ),
          const MobileToolItem(
            id: 'adjust',
            icon: Icons.tune_outlined,
            label: 'Adjust',
          ),
          const MobileToolItem(
            id: 'keyframe',
            icon: Icons.diamond_outlined,
            label: 'Keyframe',
          ),
          if (sel.track == TrackKind.video) ...<MobileToolItem>[
            const MobileToolItem(
              id: 'freeze',
              icon: Icons.ac_unit,
              label: 'Freeze',
            ),
            MobileToolItem(
              id: 'reverse',
              icon: Icons.fast_rewind_outlined,
              label: isReversed ? 'Reversed' : 'Reverse',
              active: isReversed,
            ),
            MobileToolItem(
              id: 'detach',
              icon: Icons.call_split,
              label: 'Detach',
              enabled: canDetachAudio,
            ),
          ],
          const MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: 'Duplicate',
          ),
          const MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: 'Delete',
          ),
        ],
      TrackKind.audio => const <MobileToolItem>[
          MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: 'Split',
          ),
          MobileToolItem(
            id: 'volume',
            icon: Icons.volume_up_outlined,
            label: 'Volume',
          ),
          MobileToolItem(
            id: 'fade',
            icon: Icons.graphic_eq,
            label: 'Fade',
          ),
          MobileToolItem(
            id: 'speed',
            icon: Icons.speed_outlined,
            label: 'Speed',
          ),
          MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: 'Duplicate',
          ),
          MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: 'Delete',
          ),
        ],
      TrackKind.text || TrackKind.subtitle => <MobileToolItem>[
          const MobileToolItem(
            id: 'edit_text',
            icon: Icons.edit_outlined,
            label: 'Edit',
          ),
          const MobileToolItem(
            id: 'style',
            icon: Icons.format_color_text,
            label: 'Style',
          ),
          const MobileToolItem(
            id: 'font',
            icon: Icons.font_download_outlined,
            label: 'Font',
          ),
          if (sel.track == TrackKind.text) ...<MobileToolItem>[
            const MobileToolItem(
              id: 'voice_tts',
              icon: Icons.record_voice_over_outlined,
              label: 'Voice',
            ),
            const MobileToolItem(
              id: 'animate',
              icon: Icons.animation_outlined,
              label: 'Animate',
            ),
            const MobileToolItem(
              id: 'keyframe',
              icon: Icons.diamond_outlined,
              label: 'Keyframe',
            ),
          ],
          const MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: 'Split',
          ),
          const MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: 'Duplicate',
          ),
          const MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: 'Delete',
          ),
        ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final items = _items();
    final hasSelection = widget.selection != null;

    return KosmoricGlass(
      height: 62,
      borderRadius: BorderRadius.zero,
      topEdgeOnly: true,
      showShadow: false,
      sigma: 14,
      tint: AppTheme.glassSurface,
      child: Row(
        children: <Widget>[
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.centerLeft,
            child: hasSelection
                ? TactileScale(
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onDeselect();
                      },
                      child: Container(
                        width: 44,
                        height: 62,
                        decoration: const BoxDecoration(
                          border: Border(
                            right: BorderSide(color: AppTheme.glassBorderTop),
                          ),
                        ),
                        child: const Icon(
                          Icons.chevron_left,
                          size: 22,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: _switchCtrl,
              builder: (context, child) {
                final curved =
                    Curves.easeOutCubic.transform(_switchCtrl.value);
                return Opacity(
                  opacity: 0.28 + (0.72 * curved),
                  child: Transform.translate(
                    offset: Offset((1.0 - curved) * 12.0 * _slideDir, 0),
                    child: child,
                  ),
                );
              },
              child: ListView.separated(
                key: ValueKey<TrackKind?>(widget.selection?.track),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 4),
                itemBuilder: (context, index) {
                  final item = items[index];
                  final fg = !item.enabled
                      ? AppTheme.textMuted
                      : (item.active
                          ? AppTheme.textPrimary
                          : AppTheme.textSecondary);
                  return TactileScale(
                    enabled: item.enabled,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: item.enabled
                          ? () {
                              HapticFeedback.selectionClick();
                              widget.onAction(item.id);
                            }
                          : null,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 58),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Icon(
                              item.icon,
                              size: 20,
                              color: item.enabled && item.active
                                  ? AppTheme.accent
                                  : fg,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item.label,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: item.active
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: item.enabled && item.active
                                    ? AppTheme.accent
                                    : fg,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
