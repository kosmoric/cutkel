import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_localizations.dart';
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

  List<MobileToolItem> _items(CutkelLocalizations l10n) {
    final sel = widget.selection;
    final isReversed = widget.isReversed;
    final canDetachAudio = widget.canDetachAudio;
    final canReorderVideo = widget.canReorderVideo;
    if (sel == null) {
      return <MobileToolItem>[
        MobileToolItem(id: 'media', icon: Icons.cut_outlined, label: l10n.edEdit),
        MobileToolItem(id: 'audio', icon: Icons.graphic_eq, label: l10n.edAudio),
        MobileToolItem(id: 'text', icon: Icons.text_fields, label: l10n.edText),
        MobileToolItem(
          id: 'overlay',
          icon: Icons.layers_outlined,
          label: l10n.edOverlay,
        ),
        MobileToolItem(
          id: 'subtitles',
          icon: Icons.subtitles_outlined,
          label: l10n.edSubtitles,
        ),
        MobileToolItem(
          id: 'ratio',
          icon: Icons.aspect_ratio,
          label: l10n.edRatio,
        ),
        MobileToolItem(
          id: 'canvas',
          icon: Icons.blur_on_outlined,
          label: l10n.edCanvas,
        ),
        MobileToolItem(
          id: 'adjust',
          icon: Icons.tune_outlined,
          label: l10n.edAdjust,
        ),
      ];
    }

    return switch (sel.track) {
      TrackKind.video || TrackKind.overlay => <MobileToolItem>[
          MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: l10n.edSplit,
          ),
          MobileToolItem(
            id: 'speed',
            icon: Icons.speed_outlined,
            label: l10n.edSpeed,
          ),
          if (sel.track == TrackKind.video) ...<MobileToolItem>[
            MobileToolItem(
              id: 'volume',
              icon: Icons.volume_up_outlined,
              label: l10n.edVolume,
            ),
            MobileToolItem(
              id: 'fade',
              icon: Icons.graphic_eq,
              label: l10n.edFade,
            ),
          ] else ...<MobileToolItem>[
            MobileToolItem(
              id: 'opacity',
              icon: Icons.opacity_outlined,
              label: l10n.edOpacity,
            ),
            MobileToolItem(
              id: 'chroma_key',
              icon: Icons.layers_clear_outlined,
              label: l10n.edChromaKey,
            ),
            MobileToolItem(
              id: 'mask',
              icon: Icons.rounded_corner_outlined,
              label: l10n.edMask,
            ),
          ],
          MobileToolItem(
            id: 'crop',
            icon: Icons.crop_outlined,
            label: l10n.edCrop,
          ),
          MobileToolItem(
            id: 'rotate',
            icon: Icons.rotate_right,
            label: l10n.edRotate,
          ),
          if (sel.track == TrackKind.video && canReorderVideo)
            MobileToolItem(
              id: 'reorder',
              icon: Icons.swap_horiz,
              label: l10n.edReorder,
            ),
          MobileToolItem(
            id: 'adjust',
            icon: Icons.tune_outlined,
            label: l10n.edAdjust,
          ),
          MobileToolItem(
            id: 'keyframe',
            icon: Icons.diamond_outlined,
            label: l10n.edKeyframe,
          ),
          if (sel.track == TrackKind.video) ...<MobileToolItem>[
            MobileToolItem(
              id: 'freeze',
              icon: Icons.ac_unit,
              label: l10n.edFreeze,
            ),
            MobileToolItem(
              id: 'snapshot',
              icon: Icons.camera_alt_outlined,
              label: l10n.edSnapshot,
            ),
            MobileToolItem(
              id: 'reverse',
              icon: Icons.fast_rewind_outlined,
              label: isReversed ? l10n.edReversed : l10n.edReverse,
              active: isReversed,
            ),
            MobileToolItem(
              id: 'detach',
              icon: Icons.call_split,
              label: l10n.edDetach,
              enabled: canDetachAudio,
            ),
            MobileToolItem(
              id: 'silence',
              icon: Icons.graphic_eq_outlined,
              label: l10n.edRemoveSilence,
              enabled: canDetachAudio,
            ),
          ],
          MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: l10n.actionDuplicate,
          ),
          MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: l10n.actionDelete,
          ),
        ],
      TrackKind.adjustment => <MobileToolItem>[
          MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: l10n.edSplit,
          ),
          MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: l10n.actionDuplicate,
          ),
          MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: l10n.actionDelete,
          ),
        ],
      TrackKind.audio => <MobileToolItem>[
          MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: l10n.edSplit,
          ),
          MobileToolItem(
            id: 'volume',
            icon: Icons.volume_up_outlined,
            label: l10n.edVolume,
          ),
          MobileToolItem(
            id: 'fade',
            icon: Icons.graphic_eq,
            label: l10n.edFade,
          ),
          MobileToolItem(
            id: 'silence',
            icon: Icons.graphic_eq_outlined,
            label: l10n.edRemoveSilence,
          ),
          MobileToolItem(
            id: 'speed',
            icon: Icons.speed_outlined,
            label: l10n.edSpeed,
          ),
          MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: l10n.actionDuplicate,
          ),
          MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: l10n.actionDelete,
          ),
        ],
      TrackKind.text || TrackKind.subtitle => <MobileToolItem>[
          MobileToolItem(
            id: 'edit_text',
            icon: Icons.edit_outlined,
            label: l10n.edEdit,
          ),
          MobileToolItem(
            id: 'style',
            icon: Icons.format_color_text,
            label: l10n.edStyle,
          ),
          MobileToolItem(
            id: 'font',
            icon: Icons.font_download_outlined,
            label: l10n.edFont,
          ),
          if (sel.track == TrackKind.text) ...<MobileToolItem>[
            MobileToolItem(
              id: 'voice_tts',
              icon: Icons.record_voice_over_outlined,
              label: l10n.edVoice,
            ),
            MobileToolItem(
              id: 'animate',
              icon: Icons.animation_outlined,
              label: l10n.edAnimate,
            ),
            MobileToolItem(
              id: 'keyframe',
              icon: Icons.diamond_outlined,
              label: l10n.edKeyframe,
            ),
          ],
          MobileToolItem(
            id: 'split',
            icon: Icons.content_cut,
            label: l10n.edSplit,
          ),
          MobileToolItem(
            id: 'duplicate',
            icon: Icons.copy_all_outlined,
            label: l10n.actionDuplicate,
          ),
          MobileToolItem(
            id: 'delete',
            icon: Icons.delete_outline,
            label: l10n.actionDelete,
          ),
        ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final items = _items(context.l10n);
    final hasSelection = widget.selection != null;

    final isRtl = Directionality.of(context) == TextDirection.rtl;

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
            alignment: AlignmentDirectional.centerStart,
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
                          border: BorderDirectional(
                            end: BorderSide(color: AppTheme.glassBorderTop),
                          ),
                        ),
                        child: Icon(
                          isRtl ? Icons.chevron_right : Icons.chevron_left,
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
