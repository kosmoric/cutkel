import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/constants/editor_constants.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/adjustment_clip.dart';
import '../../../domain/models/aspect_ratio_preset.dart';
import '../../../domain/models/audio_clip.dart';
import '../../../domain/models/canvas_background.dart';
import '../../../domain/models/clip_transform.dart';
import '../../../domain/models/clip_transition.dart';
import '../../../domain/models/color_adjustments.dart';
import '../../../domain/models/media_asset.dart';
import '../../../domain/models/overlay_clip.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/speed_ramp.dart';
import '../../../domain/models/subtitle_entry.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/models/transform_keyframe.dart';
import '../../../domain/models/video_clip.dart';
import '../../../domain/models/visual_effects.dart';
import '../../../domain/timeline/timeline_ops.dart';
import '../../shared/custom_ratio_dialog.dart';
import '../../shared/glass_widgets.dart';
import '../editor_controller.dart';
import 'bezier_graph_editor.dart';
import 'speed_ramp_editor.dart';

class ClipInspectorPanel extends StatefulWidget {
  const ClipInspectorPanel({
    super.key,
    required this.controller,
    required this.editorState,
    required this.playheadMs,
    required this.onSeek,
    this.onReadAloudTextClip,
    this.onOpenSilenceRemover,
    this.fullWidth = false,
  });

  final EditorSessionController controller;
  final EditorState editorState;
  final int playheadMs;
  final ValueChanged<int> onSeek;
  final void Function(TextClip clip)? onReadAloudTextClip;
  final void Function(SelectedClipRef target)? onOpenSilenceRemover;
  final bool fullWidth;

  @override
  State<ClipInspectorPanel> createState() => _ClipInspectorPanelState();
}

class _ClipInspectorPanelState extends State<ClipInspectorPanel> {
  final TextEditingController _textCtrl = TextEditingController();
  final TextEditingController _subTextCtrl = TextEditingController();
  final Uuid _uuid = const Uuid();
  String? _boundTextClipId;
  String? _boundSubId;
  String? _textUndoSessionId;
  String? _subUndoSessionId;
  Timer? _textUndoCooldown;
  Timer? _subUndoCooldown;

  @override
  void dispose() {
    _textUndoCooldown?.cancel();
    _subUndoCooldown?.cancel();
    _textCtrl.dispose();
    _subTextCtrl.dispose();
    super.dispose();
  }

  void _syncControllerText(TextEditingController ctrl, String modelText) {
    if (ctrl.text == modelText) return;
    ctrl.value = TextEditingValue(
      text: modelText,
      selection: TextSelection.collapsed(offset: modelText.length),
    );
  }

  Future<void> _promptCustomChromaColor(OverlayClip clip) async {
    final initialHex =
        (clip.chromaKeyColorArgb & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    final chosen = await showKosmoricDialog<int>(
      context: context,
      builder: (_) => _CustomChromaHexDialog(initialHex: initialHex),
    );
    if (chosen != null && mounted) {
      widget.controller.updateOverlayClip(
        clip.id,
        chromaKeyColorArgb: chosen,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.editorState;
    final sel = state.selection;

    Widget content;
    String headerTitle = 'Project Details';

    if (sel == null) {
      content = _buildProjectSummary(state.project);
    } else {
      switch (sel.track) {
        case TrackKind.video:
          final clip = state.project.videoClipById(sel.clipId);
          if (clip == null) {
            content = _buildProjectSummary(state.project);
          } else {
            final idx = state.project.videoClips.indexOf(clip);
            final asset = state.project.assetById(clip.assetId);
            headerTitle =
                asset?.type == MediaAssetType.image ? 'Image Clip' : 'Video Clip';
            content = _buildVideoInspector(
              project: state.project,
              clip: clip,
              asset: asset,
              index: idx,
              totalCount: state.project.videoClips.length,
            );
          }
        case TrackKind.overlay:
          final clip = state.project.overlayClipById(sel.clipId);
          if (clip == null) {
            content = _buildProjectSummary(state.project);
          } else {
            final asset = state.project.assetById(clip.assetId);
            headerTitle = 'PiP Overlay';
            content = _buildOverlayInspector(clip: clip, asset: asset);
          }
        case TrackKind.adjustment:
          final clip = state.project.adjustmentClipById(sel.clipId);
          if (clip == null) {
            content = _buildProjectSummary(state.project);
          } else {
            headerTitle = context.l10n.edAdjustmentLayer;
            content = _buildAdjustmentInspector(clip);
          }
        case TrackKind.audio:
          final clip = state.project.audioClipById(sel.clipId);
          if (clip == null) {
            content = _buildProjectSummary(state.project);
          } else {
            final asset = state.project.assetById(clip.assetId);
            headerTitle = 'Audio Clip';
            content = _buildAudioInspector(clip: clip, asset: asset);
          }
        case TrackKind.text:
          final clip = state.project.textClipById(sel.clipId);
          if (clip == null) {
            content = _buildProjectSummary(state.project);
          } else {
            headerTitle = 'Text Overlay';
            content = _buildTextInspector(clip);
          }
        case TrackKind.subtitle:
          final sub = state.project.subtitleById(sel.clipId);
          if (sub == null) {
            content = _buildProjectSummary(state.project);
          } else {
            headerTitle = 'Subtitle Entry';
            content = _buildSubtitleInspector(state.project, sub);
          }
      }
    }

    return Container(
      width: widget.fullWidth ? null : 304,
      color: AppTheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    headerTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                if (sel != null) ...<Widget>[
                  IconButton(
                    tooltip: 'Duplicate clip (Ctrl+D)',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.controller.duplicateSelected,
                    icon: const Icon(
                      Icons.copy_all_outlined,
                      size: 17,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Delete clip (Del)',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.controller.deleteSelected,
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 17,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: content,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProjectSummary(CutkelProject project) {
    final dims = project.exportDimensions(1080);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _kv('Project', project.name),
        _kv(
          'Aspect Ratio',
          '${project.aspectRatioLabel} (${dims.width}×${dims.height})',
        ),
        _kv('Duration', TimecodeFormatter.formatTimecode(project.videoDurationMs)),
        _kv('Video Clips', '${project.videoClips.length}'),
        _kv('PiP Overlays', '${project.overlayClips.length}'),
        _kv('Text Overlays', '${project.textClips.length}'),
        _kv('Subtitles', '${project.subtitles.length}'),
        _kv('Audio Clips', '${project.audioClips.length}'),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildAspectRatioSection(project),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildCanvasBackgroundSection(project),
        const SizedBox(height: 18),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _sectionLabel('SHORTCUTS'),
        const SizedBox(height: 10),
        _shortcutRow('Space', 'Play / Pause'),
        _shortcutRow('S / Ctrl+B', 'Split at playhead'),
        _shortcutRow('Delete', 'Remove selected clip'),
        _shortcutRow('K', 'Add / update keyframe'),
        _shortcutRow('Ctrl+Z / Y', 'Undo / Redo'),
        _shortcutRow('+ / −', 'Zoom timeline'),
        _shortcutRow('← / →', 'Frame scrub (~1 frame)'),
        _shortcutRow('?', 'All shortcuts'),
      ],
    );
  }

  Widget _buildAspectRatioSection(CutkelProject project) {
    final isCustom = project.aspectRatio == AspectRatioPreset.custom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('CANVAS RATIO'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: AspectRatioPreset.values.map((preset) {
            final active = project.aspectRatio == preset;
            return _presetChip(
              preset == AspectRatioPreset.custom && isCustom
                  ? project.aspectRatioLabel
                  : preset.label,
              active,
              () {
                if (preset == AspectRatioPreset.custom) {
                  _promptCustomRatio(project);
                } else {
                  widget.controller.setAspectRatio(preset);
                }
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  Future<void> _promptCustomRatio(CutkelProject project) async {
    final res = await showCustomAspectRatioDialog(
      context: context,
      initialWidth: project.customAspectWidth ?? 4,
      initialHeight: project.customAspectHeight ?? 5,
    );
    if (res != null) {
      widget.controller.setAspectRatio(
        AspectRatioPreset.custom,
        customWidth: res.width,
        customHeight: res.height,
      );
    }
  }

  Widget _buildCanvasBackgroundSection(CutkelProject project) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('CANVAS BACKGROUND'),
        const SizedBox(height: 8),
        Row(
          children: CanvasBackgroundMode.values.map((mode) {
            final active = project.canvasBackground == mode;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  right: mode == CanvasBackgroundMode.values.last ? 0 : 6,
                ),
                child: _presetChip(
                  mode.label,
                  active,
                  () => widget.controller.setCanvasBackground(mode),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildVideoInspector({
    required CutkelProject project,
    required VideoClip clip,
    required MediaAsset? asset,
    required int index,
    required int totalCount,
  }) {
    final isImage = asset?.type == MediaAssetType.image;
    final hasNextClip = index < totalCount - 1;
    final slots = TimelineOps.computeVideoSlots(project.videoClips);
    final slot = index >= 0 && index < slots.length ? slots[index] : null;
    final clipStartMs = slot?.timelineStartMs ?? 0;
    final clipDurationMs = slot?.timelineDurationMs ?? clip.timelineDurationMs;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          asset?.displayName ?? 'Missing Media',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          isImage
              ? 'Still Image • ${asset?.width ?? '?'}×${asset?.height ?? '?'}'
              : '${asset?.width ?? '?'}×${asset?.height ?? '?'} • ${(asset?.fps ?? 0).toStringAsFixed(0)} fps • ${asset?.hasAudio == true ? 'Audio' : 'Silent'}',
          style: AppTheme.monoStyle.copyWith(
            fontSize: 10.5,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 16),
        if (isImage) ...<Widget>[
          _sectionLabel('DISPLAY DURATION'),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Text(
                '${(clip.timelineDurationMs / 1000).toStringAsFixed(1)}s',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 12,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              _stepBtn('-1s', () {
                widget.controller.updateVideoClip(
                  clip.id,
                  imageDurationMs: clip.timelineDurationMs - 1000,
                );
              }),
              const SizedBox(width: 6),
              _stepBtn('+1s', () {
                widget.controller.updateVideoClip(
                  clip.id,
                  imageDurationMs: clip.timelineDurationMs + 1000,
                );
              }),
            ],
          ),
          Slider(
            value: (clip.timelineDurationMs / 1000.0).clamp(0.2, 60.0),
            min: 0.2,
            max: 60.0,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateVideoClip(
              clip.id,
              imageDurationMs: (v * 1000).round(),
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
        ] else ...<Widget>[
          _sectionLabel('TRIM (SOURCE)'),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              Expanded(
                child: _trimBox(
                  'In',
                  TimecodeFormatter.formatTimecode(clip.sourceInMs),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _trimBox(
                  'Out',
                  TimecodeFormatter.formatTimecode(clip.sourceOutMs),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Timeline length: ${TimecodeFormatter.formatTimecode(clip.timelineDurationMs)}',
            style: AppTheme.monoStyle.copyWith(
              fontSize: 11,
              color: AppTheme.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          _buildSpeedRampSection(
            clip: clip,
            clipStartMs: clipStartMs,
            clipDurationMs: clipDurationMs,
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              _sectionLabel('AUDIO (${(clip.volume * 100).round()}%)'),
              const Spacer(),
              _muteToggleButton(
                muted: clip.isMuted,
                onTap: () => widget.controller.updateVideoClip(
                  clip.id,
                  isMuted: !clip.isMuted,
                ),
              ),
            ],
          ),
          Slider(
            value: clip.volume.clamp(
              EditorConstants.minVolume,
              EditorConstants.maxVolume,
            ),
            min: EditorConstants.minVolume,
            max: EditorConstants.maxVolume,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: asset?.hasAudio == true
                ? (v) => widget.controller.updateVideoClip(
                      clip.id,
                      volume: v,
                      isMuted: false,
                      recordUndo: false,
                    )
                : null,
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
          if (asset?.hasAudio == false)
            const Text(
              'Source clip has no audio stream.',
              style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
            )
          else ...<Widget>[
            _labeledSlider(
              label: 'Fade In',
              valueLabel: '${(clip.fadeInMs / 1000).toStringAsFixed(1)}s',
              value: clip.fadeInMs / 1000.0,
              min: 0.0,
              max: 5.0,
              onChangeStart: () => widget.controller.beginGesture(),
              onChanged: (v) => widget.controller.updateVideoClip(
                clip.id,
                fadeInMs: (v * 1000).round(),
                recordUndo: false,
              ),
              onChangeEnd: () => widget.controller.endGesture(),
            ),
            _labeledSlider(
              label: 'Fade Out',
              valueLabel: '${(clip.fadeOutMs / 1000).toStringAsFixed(1)}s',
              value: clip.fadeOutMs / 1000.0,
              min: 0.0,
              max: 5.0,
              onChangeStart: () => widget.controller.beginGesture(),
              onChanged: (v) => widget.controller.updateVideoClip(
                clip.id,
                fadeOutMs: (v * 1000).round(),
                recordUndo: false,
              ),
              onChangeEnd: () => widget.controller.endGesture(),
            ),
            const SizedBox(height: 8),
            _buildAudioDspControls(
              denoiseEnabled: clip.denoiseEnabled,
              normalizeAudio: clip.normalizeAudio,
              onToggleDenoise: () => widget.controller.updateVideoClip(
                clip.id,
                denoiseEnabled: !clip.denoiseEnabled,
              ),
              onToggleNormalize: () => widget.controller.updateVideoClip(
                clip.id,
                normalizeAudio: !clip.normalizeAudio,
              ),
              onOpenSilenceRemover: widget.onOpenSilenceRemover == null
                  ? null
                  : () => widget.onOpenSilenceRemover!(
                        SelectedClipRef(
                          track: TrackKind.video,
                          clipId: clip.id,
                        ),
                      ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  minimumSize: const Size(0, 34),
                ),
                onPressed: () =>
                    widget.controller.detachAudioFromVideo(clip.id),
                icon: const Icon(Icons.call_split, size: 15),
                label: const Text(
                  'Detach Audio to Track',
                  style: TextStyle(fontSize: 11.5),
                ),
              ),
            ),
          ],
        ],
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _sectionLabel('FRAME & REVERSE'),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  minimumSize: const Size(0, 34),
                ),
                onPressed: () =>
                    widget.controller.freezeFrameAtPlayhead(widget.playheadMs),
                icon: const Icon(Icons.ac_unit, size: 14),
                label: const Text('Freeze 3s', style: TextStyle(fontSize: 11)),
              ),
            ),
            if (!isImage) ...<Widget>[
              const SizedBox(width: 6),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final reversing = widget.editorState.reversingClipIds
                        .contains(clip.id);
                    return OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: clip.isReversed
                            ? AppTheme.accent
                            : AppTheme.elevated,
                        foregroundColor: clip.isReversed
                            ? AppTheme.onAccent
                            : AppTheme.textPrimary,
                        side: BorderSide(
                          color: clip.isReversed
                              ? AppTheme.accent
                              : AppTheme.border,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        minimumSize: const Size(0, 34),
                      ),
                      onPressed: reversing
                          ? null
                          : () => widget.controller
                              .toggleReverseVideoClip(clip.id),
                      icon: reversing
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: AppTheme.textPrimary,
                              ),
                            )
                          : const Icon(Icons.fast_rewind_outlined, size: 14),
                      label: Text(
                        reversing
                            ? 'Reversing'
                            : (clip.isReversed ? 'Reversed' : 'Reverse'),
                        style: const TextStyle(fontSize: 11),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildCanvasBackgroundSection(project),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildTransformSection(
          transform: clip.transform,
          asset: asset,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateVideoClip(
            clip.id,
            transform: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildKeyframeSection(
          keyframes: clip.keyframes,
          clipStartMs: clipStartMs,
          clipDurationMs: clipDurationMs,
          fallback: const EvaluatedTransform(),
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateVideoClip(
            clip.id,
            keyframes: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildColorSection(
          clipId: clip.id,
          isOverlay: false,
          adjustments: clip.colorAdjustments,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateVideoClip(
            clip.id,
            colorAdjustments: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildVisualEffectsSection(
          effects: clip.visualEffects,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateVideoClip(
            clip.id,
            visualEffects: next,
            recordUndo: recordUndo,
          ),
        ),
        if (hasNextClip) ...<Widget>[
          const SizedBox(height: 16),
          const Divider(color: AppTheme.border),
          const SizedBox(height: 14),
          _buildTransitionSection(clip),
        ],
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _sectionLabel('REORDER ON VIDEO TRACK'),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: index > 0
                    ? () => widget.controller.reorderVideoClip(index, index - 1)
                    : null,
                icon: const Icon(Icons.arrow_back, size: 15),
                label: const Text('Earlier'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: hasNextClip
                    ? () => widget.controller.reorderVideoClip(index, index + 1)
                    : null,
                icon: const Icon(Icons.arrow_forward, size: 15),
                label: const Text('Later'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTransformSection({
    required ClipTransform transform,
    required MediaAsset? asset,
    required void Function(ClipTransform next, {required bool recordUndo})
        onChanged,
  }) {
    final srcW = (asset?.width ?? 16).toDouble();
    final srcH = (asset?.height ?? 9).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _sectionLabel('CROP, ROTATE & FLIP')),
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 24),
              ),
              onPressed: transform.isIdentity
                  ? null
                  : () => onChanged(ClipTransform.none, recordUndo: true),
              child: const Text('Reset', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Rotate 90° & Flip H/V quick actions
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: () => onChanged(
                  transform.copyWith(
                    rotationSteps90: (transform.rotationSteps90 + 1) % 4,
                  ),
                  recordUndo: true,
                ),
                icon: const Icon(Icons.rotate_right, size: 15),
                label: Text(
                  '${transform.rotationSteps90 * 90}°',
                  style: AppTheme.monoStyle.copyWith(fontSize: 11),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _toggleIconChip(
              icon: Icons.flip,
              label: 'Flip H',
              active: transform.flipHorizontal,
              onTap: () => onChanged(
                transform.copyWith(flipHorizontal: !transform.flipHorizontal),
                recordUndo: true,
              ),
            ),
            const SizedBox(width: 6),
            _toggleIconChip(
              icon: Icons.flip_camera_android_outlined,
              label: 'Flip V',
              active: transform.flipVertical,
              onTap: () => onChanged(
                transform.copyWith(flipVertical: !transform.flipVertical),
                recordUndo: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _labeledSlider(
          label: 'Fine angle',
          valueLabel: '${transform.fineRotationDeg.toStringAsFixed(1)}°',
          value: transform.fineRotationDeg,
          min: -45.0,
          max: 45.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => onChanged(
            transform.copyWith(fineRotationDeg: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 6),
        const Text(
          'Crop presets',
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: CropRatioPreset.values.map((preset) {
            return _presetChip(
              preset.label,
              preset == CropRatioPreset.free && !transform.hasCrop,
              () {
                if (preset.ratio == null) {
                  onChanged(
                    transform.copyWith(
                      cropLeft: 0,
                      cropTop: 0,
                      cropRight: 0,
                      cropBottom: 0,
                    ),
                    recordUndo: true,
                  );
                } else {
                  onChanged(
                    transform.withCropRatio(
                      targetRatio: preset.ratio!,
                      sourceWidth: srcW,
                      sourceHeight: srcH,
                    ),
                    recordUndo: true,
                  );
                }
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        _labeledSlider(
          label: 'Crop Left',
          valueLabel: '${(transform.cropLeft * 100).round()}%',
          value: transform.cropLeft,
          min: 0.0,
          max: 0.45,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => onChanged(
            transform.copyWith(cropLeft: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Crop Right',
          valueLabel: '${(transform.cropRight * 100).round()}%',
          value: transform.cropRight,
          min: 0.0,
          max: 0.45,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => onChanged(
            transform.copyWith(cropRight: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Crop Top',
          valueLabel: '${(transform.cropTop * 100).round()}%',
          value: transform.cropTop,
          min: 0.0,
          max: 0.45,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => onChanged(
            transform.copyWith(cropTop: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Crop Bottom',
          valueLabel: '${(transform.cropBottom * 100).round()}%',
          value: transform.cropBottom,
          min: 0.0,
          max: 0.45,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => onChanged(
            transform.copyWith(cropBottom: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
      ],
    );
  }

  Widget _buildKeyframeSection({
    required List<TransformKeyframe> keyframes,
    required int clipStartMs,
    required int clipDurationMs,
    required EvaluatedTransform fallback,
    required void Function(
      List<TransformKeyframe> next, {
      required bool recordUndo,
    }) onChanged,
  }) {
    final sorted = KeyframeEvaluator.sorted(keyframes);
    final localMs = (widget.playheadMs - clipStartMs).clamp(0, clipDurationMs);
    final near = KeyframeEvaluator.findNear(sorted, localMs, toleranceMs: 80);
    final evaluated = KeyframeEvaluator.evaluate(
      sorted,
      localMs,
      fallback: fallback,
    );

    TransformKeyframe? prevKf;
    TransformKeyframe? nextKf;
    TransformKeyframe? segmentOwnerKf;
    for (final k in sorted) {
      if (k.timeOffsetMs <= localMs + 80) segmentOwnerKf = k;
      if (k.timeOffsetMs < localMs - 80) prevKf = k;
      if (k.timeOffsetMs > localMs + 80 && nextKf == null) nextKf = k;
    }
    final easingTarget = near ?? segmentOwnerKf ?? (sorted.isNotEmpty ? sorted.first : null);
    final activeEasing = easingTarget?.easing ?? KeyframeEasing.linear;
    final activeCurve =
        easingTarget?.resolvedCurve ?? CubicBezierPoints.linear;

    void updateEasingTarget(
      TransformKeyframe Function(TransformKeyframe base) fn, {
      required bool recordUndo,
    }) {
      final target = easingTarget;
      if (target == null) return;
      final updated = sorted
          .map((k) => k.id == target.id ? fn(k) : k)
          .toList(growable: false);
      onChanged(updated, recordUndo: recordUndo);
    }

    void mutateActive(TransformKeyframe Function(TransformKeyframe base) fn,
        {required bool recordUndo}) {
      final base = near ??
          TransformKeyframe(
            id: _uuid.v4(),
            timeOffsetMs: localMs,
            scale: evaluated.scale,
            positionX: evaluated.positionX,
            positionY: evaluated.positionY,
            rotationDeg: evaluated.rotationDeg,
            opacity: evaluated.opacity,
          );
      final updated = fn(base);
      onChanged(
        KeyframeEvaluator.upsert(sorted, updated),
        recordUndo: recordUndo,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _sectionLabel('KEYFRAMES (${sorted.length})'),
            const Spacer(),
            IconButton(
              tooltip: 'Previous keyframe',
              visualDensity: VisualDensity.compact,
              onPressed: prevKf == null
                  ? null
                  : () => widget.onSeek(clipStartMs + prevKf!.timeOffsetMs),
              icon: const Icon(Icons.chevron_left, size: 16),
            ),
            IconButton(
              tooltip: 'Next keyframe',
              visualDensity: VisualDensity.compact,
              onPressed: nextKf == null
                  ? null
                  : () => widget.onSeek(clipStartMs + nextKf!.timeOffsetMs),
              icon: const Icon(Icons.chevron_right, size: 16),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  backgroundColor:
                      near != null ? AppTheme.accent : AppTheme.elevated,
                  foregroundColor:
                      near != null ? AppTheme.onAccent : AppTheme.textPrimary,
                  side: BorderSide(
                    color: near != null ? AppTheme.accent : AppTheme.border,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: () {
                  mutateActive((k) => k, recordUndo: true);
                },
                icon: const Icon(Icons.diamond_outlined, size: 14),
                label: Text(
                  near != null ? 'Update ◆' : 'Add ◆',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                minimumSize: const Size(0, 32),
              ),
              onPressed: near == null
                  ? null
                  : () {
                      onChanged(
                        sorted.where((k) => k.id != near.id).toList(),
                        recordUndo: true,
                      );
                    },
              child: const Text('Remove', style: TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
        if (sorted.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(child: _sectionLabel(context.l10n.edGraphEditor)),
              const SizedBox(width: 6),
              Text(
                _easingLabel(context.l10n, activeEasing),
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: KeyframeEasing.values
                .where((m) => m != KeyframeEasing.custom || activeEasing == KeyframeEasing.custom)
                .map((mode) {
              return _presetChip(
                _easingLabel(context.l10n, mode),
                activeEasing == mode,
                () {
                  if (mode == KeyframeEasing.custom) return;
                  updateEasingTarget(
                    (k) => k.copyWith(easing: mode),
                    recordUndo: true,
                  );
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          CubicBezierGraphEditor(
            curve: activeCurve,
            onDragStart: () => widget.controller.beginGesture(),
            onChanged: (nextCurve) => updateEasingTarget(
              (k) => k.copyWith(customCurve: nextCurve),
              recordUndo: false,
            ),
            onDragEnd: () => widget.controller.endGesture(),
          ),
          const SizedBox(height: 10),
          _labeledSlider(
            label: 'Zoom (Scale)',
            valueLabel: '${(evaluated.scale * 100).round()}%',
            value: evaluated.scale,
            min: 0.2,
            max: 3.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) =>
                mutateActive((k) => k.copyWith(scale: v), recordUndo: false),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
          _labeledSlider(
            label: 'Position X',
            valueLabel: '${(evaluated.positionX * 100).round()}%',
            value: evaluated.positionX,
            min: 0.0,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => mutateActive(
              (k) => k.copyWith(positionX: v),
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
          _labeledSlider(
            label: 'Position Y',
            valueLabel: '${(evaluated.positionY * 100).round()}%',
            value: evaluated.positionY,
            min: 0.0,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => mutateActive(
              (k) => k.copyWith(positionY: v),
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
          _labeledSlider(
            label: 'Rotation',
            valueLabel: '${evaluated.rotationDeg.round()}°',
            value: evaluated.rotationDeg,
            min: -180.0,
            max: 180.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => mutateActive(
              (k) => k.copyWith(rotationDeg: v),
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
          _labeledSlider(
            label: 'Opacity',
            valueLabel: '${(evaluated.opacity * 100).round()}%',
            value: evaluated.opacity,
            min: 0.0,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) =>
                mutateActive((k) => k.copyWith(opacity: v), recordUndo: false),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
        ] else ...<Widget>[
          const SizedBox(height: 6),
          const Text(
            'Add keyframes at different playhead times to animate zoom, position, rotation, or opacity.',
            style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ],
      ],
    );
  }

  Widget _buildTransitionSection(VideoClip clip) {
    final trans = clip.transitionOut;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('TRANSITION TO NEXT CLIP'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: TransitionType.values.map((t) {
            final active = trans.type == t;
            return _presetChip(
              t.label,
              active,
              () => widget.controller.updateVideoClip(
                clip.id,
                transitionOut: trans.copyWith(type: t),
              ),
            );
          }).toList(),
        ),
        if (trans.type != TransitionType.none) ...<Widget>[
          const SizedBox(height: 12),
          _sectionLabel(
            'DURATION (${(trans.clampedDurationMs / 1000).toStringAsFixed(1)}s)',
          ),
          Slider(
            value: (trans.clampedDurationMs / 1000.0).clamp(0.2, 2.0),
            min: 0.2,
            max: 2.0,
            divisions: 18,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateVideoClip(
              clip.id,
              transitionOut: trans.copyWith(durationMs: (v * 1000).round()),
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
        ],
      ],
    );
  }

  Widget _buildOverlayInspector({
    required OverlayClip clip,
    required MediaAsset? asset,
  }) {
    final isImage = asset?.type == MediaAssetType.image;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          asset?.displayName ?? 'Missing Overlay',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Drag on preview to move · drag corner to resize',
          style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
        const SizedBox(height: 16),
        if (isImage) ...<Widget>[
          _sectionLabel(
            'DURATION (${(clip.timelineDurationMs / 1000).toStringAsFixed(1)}s)',
          ),
          Slider(
            value: (clip.timelineDurationMs / 1000.0).clamp(0.2, 60.0),
            min: 0.2,
            max: 60.0,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateOverlayClip(
              clip.id,
              imageDurationMs: (v * 1000).round(),
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
        ] else ...<Widget>[
          _sectionLabel('SPEED (${_fmtSpeed(clip.clampedSpeed)}x)'),
          Slider(
            value: clip.clampedSpeed,
            min: EditorConstants.minSpeed,
            max: EditorConstants.maxSpeed,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateOverlayClip(
              clip.id,
              speed: double.parse(v.toStringAsFixed(2)),
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
        ],
        _labeledSlider(
          label: 'Scale',
          valueLabel: '${(clip.scale * 100).round()}%',
          value: clip.scale,
          min: 0.1,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateOverlayClip(
            clip.id,
            scale: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        if (clip.keyframes.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          const Text(
            'Opacity is controlled by Keyframes below.',
            style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ] else
          _labeledSlider(
            label: 'Opacity',
            valueLabel: '${(clip.opacity * 100).round()}%',
            value: clip.opacity,
            min: 0.0,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateOverlayClip(
              clip.id,
              opacity: v,
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
        const SizedBox(height: 12),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildOverlayBlendModeSection(clip),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildOverlayMaskSection(clip),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildChromaKeySection(clip),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildTransformSection(
          transform: clip.transform,
          asset: asset,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateOverlayClip(
            clip.id,
            transform: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildKeyframeSection(
          keyframes: clip.keyframes,
          clipStartMs: clip.timelineStartMs,
          clipDurationMs: clip.timelineDurationMs,
          fallback: EvaluatedTransform(
            scale: 1.0,
            positionX: clip.positionX,
            positionY: clip.positionY,
            opacity: clip.opacity,
          ),
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateOverlayClip(
            clip.id,
            keyframes: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildColorSection(
          clipId: clip.id,
          isOverlay: true,
          adjustments: clip.colorAdjustments,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateOverlayClip(
            clip.id,
            colorAdjustments: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildVisualEffectsSection(
          effects: clip.visualEffects,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateOverlayClip(
            clip.id,
            visualEffects: next,
            recordUndo: recordUndo,
          ),
        ),
      ],
    );
  }

  Widget _buildAudioDspControls({
    required bool denoiseEnabled,
    required bool normalizeAudio,
    required VoidCallback onToggleDenoise,
    required VoidCallback onToggleNormalize,
    VoidCallback? onOpenSilenceRemover,
  }) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel(l10n.edAudioDsp),
        const SizedBox(height: 7),
        Row(
          children: <Widget>[
            Expanded(
              child: _presetChip(
                l10n.edDenoise,
                denoiseEnabled,
                onToggleDenoise,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _presetChip(
                l10n.edNormalize,
                normalizeAudio,
                onToggleNormalize,
              ),
            ),
          ],
        ),
        if (onOpenSilenceRemover != null) ...<Widget>[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                minimumSize: const Size(0, 34),
              ),
              onPressed: onOpenSilenceRemover,
              icon: const Icon(Icons.graphic_eq_outlined, size: 15),
              label: Text(
                l10n.silenceRemoverTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _easingLabel(CutkelLocalizations l10n, KeyframeEasing mode) {
    return switch (mode) {
      KeyframeEasing.linear => l10n.edEasingLinear,
      KeyframeEasing.easeInOut => l10n.edEasingEaseInOut,
      KeyframeEasing.easeOutExpo => l10n.edEasingEaseOut,
      KeyframeEasing.easeIn => l10n.edEasingEaseIn,
      KeyframeEasing.fastSlowFast => l10n.edEasingFastSlowFast,
      KeyframeEasing.overshoot => l10n.edEasingOvershoot,
      KeyframeEasing.custom => l10n.edEasingCustom,
    };
  }

  String _blendModeLabel(CutkelLocalizations l10n, OverlayBlendMode mode) {
    return switch (mode) {
      OverlayBlendMode.normal => l10n.edBlendNormal,
      OverlayBlendMode.screen => l10n.edBlendScreen,
      OverlayBlendMode.add => l10n.edBlendAdd,
      OverlayBlendMode.multiply => l10n.edBlendMultiply,
      OverlayBlendMode.overlay => l10n.edBlendOverlay,
      OverlayBlendMode.lighten => l10n.edBlendLighten,
      OverlayBlendMode.darken => l10n.edBlendDarken,
    };
  }

  Widget _buildOverlayBlendModeSection(OverlayClip clip) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _sectionLabel(l10n.edBlendModeTitle.toUpperCase()),
            ),
            const SizedBox(width: 6),
            Text(
              _blendModeLabel(l10n, clip.blendMode),
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: OverlayBlendMode.values.map((mode) {
            return _presetChip(
              _blendModeLabel(l10n, mode),
              clip.blendMode == mode,
              () => widget.controller.updateOverlayClip(
                clip.id,
                blendMode: mode,
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildOverlayMaskSection(OverlayClip clip) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _sectionLabel(l10n.edMaskTitle.toUpperCase()),
            const Spacer(),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 24),
              ),
              onPressed: clip.hasCornerMask
                  ? () => widget.controller.updateOverlayClip(
                        clip.id,
                        cornerRadiusRatio: 0.0,
                      )
                  : null,
              child: Text(
                l10n.actionReset,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <({String label, double ratio})>[
            (label: l10n.edMaskSharp, ratio: 0.0),
            (label: l10n.edMaskRounded, ratio: 0.14),
            (label: l10n.edMaskCircle, ratio: 0.5),
          ].map((preset) {
            final active = (clip.cornerRadiusRatio - preset.ratio).abs() < 0.02;
            return _presetChip(
              preset.label,
              active,
              () => widget.controller.updateOverlayClip(
                clip.id,
                cornerRadiusRatio: preset.ratio,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        _labeledSlider(
          label: l10n.edCornerRadius,
          valueLabel: '${(clip.cornerRadiusRatio * 200).round()}%',
          value: clip.cornerRadiusRatio,
          min: 0.0,
          max: 0.5,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateOverlayClip(
            clip.id,
            cornerRadiusRatio: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
      ],
    );
  }

  Widget _buildChromaKeySection(OverlayClip clip) {
    final l10n = context.l10n;
    final presets = <({String label, int argb})>[
      (label: l10n.edPresetGreen, argb: 0xFF00FF00),
      (label: l10n.edPresetBlue, argb: 0xFF0000FF),
      (label: l10n.edPresetBlack, argb: 0xFF000000),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _sectionLabel(l10n.edChromaKeyTitle.toUpperCase()),
            const Spacer(),
            Switch(
              value: clip.chromaKeyEnabled,
              onChanged: (enabled) => widget.controller.updateOverlayClip(
                clip.id,
                chromaKeyEnabled: enabled,
              ),
            ),
          ],
        ),
        if (clip.chromaKeyEnabled) ...<Widget>[
          if (!ui.ImageFilter.isShaderFilterSupported) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: AppTheme.elevated,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.border),
              ),
              child: const Text(
                'Live preview requires Impeller; applies accurately on Export.',
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.35,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Text(
                l10n.edKeyColor,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textSecondary,
                ),
              ),
              const Spacer(),
              Text(
                '#${(clip.chromaKeyColorArgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10.5,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: presets.map((preset) {
              final active =
                  (clip.chromaKeyColorArgb & 0xFFFFFF) == (preset.argb & 0xFFFFFF);
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: preset == presets.last ? 0 : 6,
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => widget.controller.updateOverlayClip(
                      clip.id,
                      chromaKeyColorArgb: preset.argb,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: active ? AppTheme.accent : AppTheme.elevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: active ? AppTheme.accent : AppTheme.border,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: Color(preset.argb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: active
                                    ? AppTheme.onAccent
                                    : AppTheme.borderStrong,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              preset.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: active
                                    ? AppTheme.onAccent
                                    : AppTheme.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              for (final hex in const <int>[
                0xFFFFFFFF,
                0xFF00FFFF,
                0xFFFF00FF,
                0xFFFFFF00,
                0xFFFF0000,
              ]) ...<Widget>[
                InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => widget.controller.updateOverlayClip(
                    clip.id,
                    chromaKeyColorArgb: hex,
                  ),
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Color(hex),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: (clip.chromaKeyColorArgb & 0xFFFFFF) ==
                                (hex & 0xFFFFFF)
                            ? AppTheme.accent
                            : AppTheme.borderStrong,
                        width: (clip.chromaKeyColorArgb & 0xFFFFFF) ==
                                (hex & 0xFFFFFF)
                            ? 2
                            : 1,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              const Spacer(),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(0, 26),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => unawaited(_promptCustomChromaColor(clip)),
                child: Text(
                  'Custom Hex',
                  style: AppTheme.monoStyle.copyWith(fontSize: 10.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _labeledSlider(
            label: l10n.edSimilarity,
            valueLabel: '${(clip.chromaKeySimilarity * 100).round()}%',
            value: clip.chromaKeySimilarity,
            min: 0.05,
            max: 0.50,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateOverlayClip(
              clip.id,
              chromaKeySimilarity: v,
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
          _labeledSlider(
            label: l10n.edEdgeBlend,
            valueLabel: '${(clip.chromaKeyBlend * 100).round()}%',
            value: clip.chromaKeyBlend,
            min: 0.0,
            max: 0.30,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateOverlayClip(
              clip.id,
              chromaKeyBlend: v,
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
        ],
      ],
    );
  }

  Widget _buildAdjustmentInspector(AdjustmentClip clip) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          clip.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.edAdjustmentScopeHint,
          style: const TextStyle(
            fontSize: 11,
            height: 1.4,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 14),
        _sectionLabel(
          'DURATION (${(clip.durationMs / 1000).toStringAsFixed(1)}s)',
        ),
        Slider(
          value: (clip.durationMs / 1000.0).clamp(0.2, 60.0),
          min: 0.2,
          max: 60.0,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAdjustmentClip(
            clip.id,
            durationMs: (v * 1000).round(),
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edAdjustmentStrength,
          valueLabel: '${(clip.opacity * 100).round()}%',
          value: clip.opacity,
          min: 0.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAdjustmentClip(
            clip.id,
            opacity: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: _sectionLabel(l10n.edCameraShakeTitle.toUpperCase()),
            ),
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 24),
              ),
              onPressed: clip.hasShake
                  ? () => widget.controller.updateAdjustmentClip(
                        clip.id,
                        shakeIntensity: 0.0,
                        shakeFrequencyHz: 6.0,
                        shakeRotationDeg: 0.0,
                      )
                  : null,
              child: Text(
                l10n.actionReset,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _labeledSlider(
          label: l10n.edShakeIntensity,
          valueLabel: '${(clip.shakeIntensity * 100).round()}%',
          value: clip.shakeIntensity,
          min: AdjustmentClip.minShakeIntensity,
          max: AdjustmentClip.maxShakeIntensity,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAdjustmentClip(
            clip.id,
            shakeIntensity: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edShakeFrequency,
          valueLabel: '${clip.shakeFrequencyHz.toStringAsFixed(1)} Hz',
          value: clip.shakeFrequencyHz,
          min: AdjustmentClip.minShakeFrequencyHz,
          max: AdjustmentClip.maxShakeFrequencyHz,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAdjustmentClip(
            clip.id,
            shakeFrequencyHz: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edShakeRotation,
          valueLabel: '${clip.shakeRotationDeg.toStringAsFixed(1)}°',
          value: clip.shakeRotationDeg,
          min: AdjustmentClip.minShakeRotationDeg,
          max: AdjustmentClip.maxShakeRotationDeg,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAdjustmentClip(
            clip.id,
            shakeRotationDeg: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildColorSection(
          clipId: clip.id,
          isOverlay: false,
          isAdjustment: true,
          adjustments: clip.colorAdjustments,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateAdjustmentClip(
            clip.id,
            colorAdjustments: next,
            recordUndo: recordUndo,
          ),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildVisualEffectsSection(
          effects: clip.visualEffects,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateAdjustmentClip(
            clip.id,
            visualEffects: next,
            recordUndo: recordUndo,
          ),
        ),
      ],
    );
  }

  String _speedRampLabel(CutkelLocalizations l10n, SpeedRampPreset preset) =>
      switch (preset) {
        SpeedRampPreset.none => l10n.edRampNone,
        SpeedRampPreset.montage => l10n.edRampMontage,
        SpeedRampPreset.hero => l10n.edRampHero,
        SpeedRampPreset.bullet => l10n.edRampBullet,
        SpeedRampPreset.jumpCut => l10n.edRampJumpCut,
        SpeedRampPreset.flashIn => l10n.edRampFlashIn,
        SpeedRampPreset.flashOut => l10n.edRampFlashOut,
        SpeedRampPreset.custom => l10n.edRampCustom,
      };

  Widget _buildSpeedRampSection({
    required VideoClip clip,
    required int clipStartMs,
    required int clipDurationMs,
  }) {
    final l10n = context.l10n;
    final activePreset =
        clip.hasSpeedRamp ? clip.speedRamp!.preset : SpeedRampPreset.none;
    final localMs = (widget.playheadMs - clipStartMs).clamp(0, clipDurationMs);
    final playheadSourceFrac = clip.hasSpeedRamp && clip.sourceDurationMs > 0
        ? clip.speedRamp!
            .sourceFracAtTimelineMs(localMs, clip.sourceDurationMs)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _sectionLabel(
                clip.hasSpeedRamp
                    ? l10n.edSpeedRampTitle
                    : 'SPEED (${_fmtSpeed(clip.clampedSpeed)}x)',
              ),
            ),
            if (clip.hasSpeedRamp) ...<Widget>[
              const SizedBox(width: 6),
              Text(
                '${TimecodeFormatter.formatCompact(clip.sourceDurationMs)} → ${TimecodeFormatter.formatCompact(clip.timelineDurationMs)}',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: SpeedRampPreset.values
              .where((p) =>
                  p != SpeedRampPreset.custom ||
                  activePreset == SpeedRampPreset.custom)
              .map((preset) {
            final active = activePreset == preset;
            return _presetChip(
              _speedRampLabel(l10n, preset),
              active,
              () {
                if (preset == SpeedRampPreset.none) {
                  widget.controller.updateVideoClip(
                    clip.id,
                    clearSpeedRamp: true,
                  );
                } else if (preset != SpeedRampPreset.custom) {
                  widget.controller.updateVideoClip(
                    clip.id,
                    speedRamp: SpeedRampCurve.fromPreset(preset),
                  );
                }
              },
            );
          }).toList(),
        ),
        if (clip.hasSpeedRamp) ...<Widget>[
          const SizedBox(height: 10),
          SpeedRampCurveEditor(
            curve: clip.speedRamp!,
            playheadSourceFrac: playheadSourceFrac,
            onDragStart: () => widget.controller.beginGesture(),
            onChanged: (nextCurve) => widget.controller.updateVideoClip(
              clip.id,
              speedRamp: nextCurve,
              recordUndo: false,
            ),
            onDragEnd: () => widget.controller.endGesture(),
          ),
        ] else ...<Widget>[
          Slider(
            value: clip.clampedSpeed,
            min: EditorConstants.minSpeed,
            max: EditorConstants.maxSpeed,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateVideoClip(
              clip.id,
              speed: double.parse(v.toStringAsFixed(2)),
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <double>[0.25, 0.5, 1.0, 1.5, 2.0, 4.0].map((preset) {
              final active = (clip.clampedSpeed - preset).abs() < 0.01;
              return _presetChip(
                '${_fmtSpeed(preset)}x',
                active,
                () => widget.controller.updateVideoClip(clip.id, speed: preset),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildVisualEffectsSection({
    required VisualEffects effects,
    required void Function(VisualEffects next, {required bool recordUndo})
        onChanged,
  }) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _sectionLabel(l10n.edVisualEffectsTitle)),
            const SizedBox(width: 6),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 24),
              ),
              onPressed: effects.isNone
                  ? null
                  : () => onChanged(VisualEffects.none, recordUndo: true),
              child: Text(
                l10n.actionReset,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _labeledSlider(
          label: l10n.edEffectBlur,
          valueLabel: effects.hasBlur
              ? '${(effects.blurAmount * 100).round()}%'
              : 'Off',
          value: effects.blurAmount,
          min: 0.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(effects.copyWith(blurAmount: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edEffectGlowIntensity,
          valueLabel: effects.hasGlow
              ? '${(effects.glowIntensity * 100).round()}%'
              : 'Off',
          value: effects.glowIntensity,
          min: 0.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(effects.copyWith(glowIntensity: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        if (effects.hasGlow)
          _labeledSlider(
            label: l10n.edEffectGlowRadius,
            valueLabel: '${(effects.glowRadius * 100).round()}%',
            value: effects.glowRadius,
            min: 0.0,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) =>
                onChanged(effects.copyWith(glowRadius: v), recordUndo: false),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
        _labeledSlider(
          label: l10n.edEffectRgbSplit,
          valueLabel: effects.hasRgbSplit
              ? '${(effects.rgbSplit * 100).round()}%'
              : 'Off',
          value: effects.rgbSplit,
          min: 0.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(effects.copyWith(rgbSplit: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
      ],
    );
  }

  Widget _buildColorSection({
    required String clipId,
    required bool isOverlay,
    bool isAdjustment = false,
    required ColorAdjustments adjustments,
    required void Function(ColorAdjustments next, {required bool recordUndo})
        onChanged,
  }) {
    final l10n = context.l10n;
    final lutName =
        adjustments.hasLut ? p.basename(adjustments.lutPath!) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _sectionLabel('COLOR ADJUSTMENTS'),
            const Spacer(),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: const Size(0, 24),
              ),
              onPressed: adjustments.isNeutral
                  ? null
                  : () => onChanged(ColorAdjustments.neutral, recordUndo: true),
              child: Text(
                l10n.actionReset,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _labeledSlider(
          label: l10n.edBrightness,
          valueLabel: _signedPct(adjustments.brightness),
          value: adjustments.brightness,
          min: -1.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(adjustments.copyWith(brightness: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edContrast,
          valueLabel: '${(adjustments.contrast * 100).round()}%',
          value: adjustments.contrast,
          min: 0.2,
          max: 2.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(adjustments.copyWith(contrast: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edSaturation,
          valueLabel: '${(adjustments.saturation * 100).round()}%',
          value: adjustments.saturation,
          min: 0.0,
          max: 3.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(adjustments.copyWith(saturation: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edExposure,
          valueLabel:
              '${adjustments.exposure >= 0 ? '+' : ''}${adjustments.exposure.toStringAsFixed(2)} EV',
          value: adjustments.exposure,
          min: -2.0,
          max: 2.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(adjustments.copyWith(exposure: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edTemperature,
          valueLabel: _signedPct(adjustments.temperature),
          value: adjustments.temperature,
          min: -1.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => onChanged(
            adjustments.copyWith(temperature: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edVignette,
          valueLabel: '${(adjustments.vignette * 100).round()}%',
          value: adjustments.vignette,
          min: 0.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(adjustments.copyWith(vignette: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: l10n.edSharpen,
          valueLabel: '${(adjustments.sharpen * 100).round()}%',
          value: adjustments.sharpen,
          min: 0.0,
          max: 1.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) =>
              onChanged(adjustments.copyWith(sharpen: v), recordUndo: false),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.edCubeLut,
          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 34),
                ),
                onPressed: () => widget.controller.importCubeLutForClip(
                  clipId: clipId,
                  isOverlay: isOverlay,
                  isAdjustment: isAdjustment,
                ),
                icon: const Icon(Icons.color_lens_outlined, size: 15),
                label: Text(
                  lutName ?? l10n.edImportLut,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ),
            if (adjustments.hasLut) ...<Widget>[
              const SizedBox(width: 6),
              IconButton(
                tooltip: l10n.edRemoveLut,
                visualDensity: VisualDensity.compact,
                onPressed: () => onChanged(
                  adjustments.copyWith(clearLutPath: true),
                  recordUndo: true,
                ),
                icon: const Icon(
                  Icons.close,
                  size: 16,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildAudioInspector({
    required AudioClip clip,
    required MediaAsset? asset,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          asset?.displayName ?? 'Missing Audio',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          'Starts at ${TimecodeFormatter.formatTimecode(clip.timelineStartMs)}',
          style: AppTheme.monoStyle.copyWith(
            fontSize: 11,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 18),
        _sectionLabel('TRIM (SOURCE)'),
        const SizedBox(height: 7),
        Row(
          children: <Widget>[
            Expanded(
              child: _trimBox(
                'In',
                TimecodeFormatter.formatTimecode(clip.sourceInMs),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _trimBox(
                'Out',
                TimecodeFormatter.formatTimecode(clip.sourceOutMs),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: <Widget>[
            _sectionLabel('VOLUME (${(clip.volume * 100).round()}%)'),
            const Spacer(),
            _muteToggleButton(
              muted: clip.isMuted,
              onTap: () => widget.controller.updateAudioClip(
                clip.id,
                isMuted: !clip.isMuted,
              ),
            ),
          ],
        ),
        Slider(
          value: clip.volume.clamp(
            EditorConstants.minVolume,
            EditorConstants.maxVolume,
          ),
          min: EditorConstants.minVolume,
          max: EditorConstants.maxVolume,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAudioClip(
            clip.id,
            volume: v,
            isMuted: false,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        const SizedBox(height: 10),
        _labeledSlider(
          label: 'Fade In',
          valueLabel: '${(clip.fadeInMs / 1000).toStringAsFixed(1)}s',
          value: clip.fadeInMs / 1000.0,
          min: 0.0,
          max: 5.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAudioClip(
            clip.id,
            fadeInMs: (v * 1000).round(),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Fade Out',
          valueLabel: '${(clip.fadeOutMs / 1000).toStringAsFixed(1)}s',
          value: clip.fadeOutMs / 1000.0,
          min: 0.0,
          max: 5.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAudioClip(
            clip.id,
            fadeOutMs: (v * 1000).round(),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 10),
        _buildAudioDspControls(
          denoiseEnabled: clip.denoiseEnabled,
          normalizeAudio: clip.normalizeAudio,
          onToggleDenoise: () => widget.controller.updateAudioClip(
            clip.id,
            denoiseEnabled: !clip.denoiseEnabled,
          ),
          onToggleNormalize: () => widget.controller.updateAudioClip(
            clip.id,
            normalizeAudio: !clip.normalizeAudio,
          ),
          onOpenSilenceRemover: widget.onOpenSilenceRemover == null
              ? null
              : () => widget.onOpenSilenceRemover!(
                    SelectedClipRef(
                      track: TrackKind.audio,
                      clipId: clip.id,
                    ),
                  ),
        ),
        const SizedBox(height: 16),
        _sectionLabel('SPEED (${_fmtSpeed(clip.clampedSpeed)}x)'),
        Slider(
          value: clip.clampedSpeed,
          min: EditorConstants.minSpeed,
          max: EditorConstants.maxSpeed,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateAudioClip(
            clip.id,
            speed: double.parse(v.toStringAsFixed(2)),
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <double>[0.25, 0.5, 1.0, 1.5, 2.0, 4.0].map((preset) {
            final active = (clip.clampedSpeed - preset).abs() < 0.01;
            return _presetChip(
              '${_fmtSpeed(preset)}x',
              active,
              () => widget.controller.updateAudioClip(clip.id, speed: preset),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildTextInspector(TextClip clip) {
    if (_boundTextClipId != clip.id) {
      _boundTextClipId = clip.id;
      _textUndoSessionId = null;
      _syncControllerText(_textCtrl, clip.text);
    } else if (_textCtrl.text != clip.text) {
      // Model changed externally (e.g. Undo/Redo) — sync field immediately.
      _textUndoSessionId = null;
      _syncControllerText(_textCtrl, clip.text);
    }
    final fonts = widget.controller.availableFonts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('TEXT CONTENT (RTL / KURDISH / ARABIC READY)'),
        const SizedBox(height: 7),
        TextField(
          controller: _textCtrl,
          minLines: 2,
          maxLines: 4,
          textDirection:
              clip.effectiveIsRtl ? TextDirection.rtl : TextDirection.ltr,
          onChanged: (v) {
            final shouldRecord = _textUndoSessionId != clip.id;
            _textUndoSessionId = clip.id;
            _textUndoCooldown?.cancel();
            _textUndoCooldown = Timer(const Duration(milliseconds: 1400), () {
              _textUndoSessionId = null;
            });
            widget.controller.updateTextClip(
              clip.id,
              text: v,
              recordUndo: shouldRecord,
            );
          },
        ),
        if (widget.onReadAloudTextClip != null) ...<Widget>[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 9),
                minimumSize: const Size(0, 36),
              ),
              onPressed: () => widget.onReadAloudTextClip!(clip),
              icon: const Icon(Icons.record_voice_over_outlined, size: 15),
              label: const Text(
                'Read Aloud (Male Voice)',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            _sectionLabel('DIRECTION'),
            const Spacer(),
            _presetChip(
              'Auto',
              clip.isRtl == null,
              () => widget.controller.updateTextClip(
                clip.id,
                clearIsRtl: true,
              ),
            ),
            const SizedBox(width: 5),
            _presetChip(
              'RTL',
              clip.isRtl == true,
              () => widget.controller.updateTextClip(clip.id, isRtl: true),
            ),
            const SizedBox(width: 5),
            _presetChip(
              'LTR',
              clip.isRtl == false,
              () => widget.controller.updateTextClip(clip.id, isRtl: false),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildFontSelectorSection(
          selectedFamily: clip.fontFamily,
          onSelect: (family) =>
              widget.controller.updateTextClip(clip.id, fontFamily: family),
          fonts: fonts.map((f) => f.familyName).toList(),
        ),
        const SizedBox(height: 14),
        _sectionLabel(
          'DURATION (${(clip.durationMs / 1000).toStringAsFixed(1)}s)',
        ),
        Slider(
          value: (clip.durationMs / 1000.0).clamp(0.2, 30.0),
          min: 0.2,
          max: 30.0,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            durationMs: (v * 1000).round(),
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        const SizedBox(height: 8),
        _sectionLabel(
          'FONT SIZE (${(clip.fontSizeRatio * 1080).round()} px @1080p)',
        ),
        Slider(
          value: clip.fontSizeRatio.clamp(
            EditorConstants.minFontSizeRatio,
            EditorConstants.maxFontSizeRatio,
          ),
          min: EditorConstants.minFontSizeRatio,
          max: EditorConstants.maxFontSizeRatio,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            fontSizeRatio: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            _presetChip(
              'Bold',
              clip.bold,
              () => widget.controller.updateTextClip(clip.id, bold: !clip.bold),
            ),
            const Spacer(),
            for (final a in OverlayTextAlign.values)
              Padding(
                padding: const EdgeInsets.only(left: 5),
                child: _presetChip(
                  switch (a) {
                    OverlayTextAlign.left => 'L',
                    OverlayTextAlign.center => 'C',
                    OverlayTextAlign.right => 'R',
                  },
                  clip.alignment == a,
                  () => widget.controller.updateTextClip(clip.id, alignment: a),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _labeledSlider(
          label: 'Line spacing',
          valueLabel: '${clip.lineSpacing.toStringAsFixed(2)}×',
          value: clip.lineSpacing,
          min: 0.8,
          max: 2.5,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            lineSpacing: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Letter spacing',
          valueLabel: clip.letterSpacing.toStringAsFixed(1),
          value: clip.letterSpacing,
          min: -2.0,
          max: 12.0,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            letterSpacing: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 12),
        _sectionLabel('TEXT COLOR'),
        const SizedBox(height: 7),
        _colorSwatches(
          EditorConstants.textColorSwatches,
          clip.textColorArgb,
          (argb) =>
              widget.controller.updateTextClip(clip.id, textColorArgb: argb),
        ),
        const SizedBox(height: 14),
        _labeledSlider(
          label: 'Outline / Stroke',
          valueLabel: clip.strokeWidthRatio <= 0.001
              ? 'Off'
              : '${(clip.strokeWidthRatio * 100).toStringAsFixed(1)}%',
          value: clip.strokeWidthRatio,
          min: 0.0,
          max: 0.15,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            strokeWidthRatio: v,
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        if (clip.strokeWidthRatio > 0.001) ...<Widget>[
          const SizedBox(height: 6),
          _colorSwatches(
            EditorConstants.boxColorSwatches,
            clip.strokeColorArgb,
            (argb) => widget.controller
                .updateTextClip(clip.id, strokeColorArgb: argb),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: <Widget>[
            _sectionLabel('DROP SHADOW'),
            const Spacer(),
            Switch(
              value: clip.hasShadow,
              onChanged: (v) => widget.controller.updateTextClip(
                clip.id,
                hasShadow: v,
              ),
            ),
          ],
        ),
        if (clip.hasShadow)
          _labeledSlider(
            label: 'Shadow opacity',
            valueLabel: '${(clip.shadowOpacity * 100).round()}%',
            value: clip.shadowOpacity,
            min: 0.0,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateTextClip(
              clip.id,
              shadowOpacity: v,
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
        Row(
          children: <Widget>[
            _sectionLabel('BACKGROUND BOX'),
            const Spacer(),
            Switch(
              value: clip.hasBackgroundBox,
              onChanged: (v) => widget.controller.updateTextClip(
                clip.id,
                hasBackgroundBox: v,
              ),
            ),
          ],
        ),
        if (clip.hasBackgroundBox) ...<Widget>[
          _colorSwatches(
            EditorConstants.boxColorSwatches,
            clip.boxColorArgb,
            (argb) =>
                widget.controller.updateTextClip(clip.id, boxColorArgb: argb),
          ),
          const SizedBox(height: 12),
          _sectionLabel('BOX OPACITY (${(clip.boxOpacity * 100).round()}%)'),
          Slider(
            value: clip.boxOpacity.clamp(0.0, 1.0),
            min: 0.05,
            max: 1.0,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateTextClip(
              clip.id,
              boxOpacity: v,
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
        ],
        const SizedBox(height: 12),
        if (clip.keyframes.isNotEmpty) ...<Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppTheme.border),
            ),
            child: const Text(
              'Position, Rotation & Animations are controlled by Keyframes below.',
              style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
            ),
          ),
        ] else ...<Widget>[
          Row(
            children: <Widget>[
              _sectionLabel('ROTATION (${clip.rotationDeg.round()}°)'),
              const Spacer(),
              if (clip.rotationDeg.abs() >= 0.1)
                TextButton(
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: const Size(0, 24),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => widget.controller.updateTextClip(
                    clip.id,
                    rotationDeg: 0.0,
                  ),
                  child: const Text('0° Reset', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          Slider(
            value: clip.rotationDeg.clamp(-180.0, 180.0),
            min: -180.0,
            max: 180.0,
            onChangeStart: (_) => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateTextClip(
              clip.id,
              rotationDeg: v,
              recordUndo: false,
            ),
            onChangeEnd: (_) => widget.controller.endGesture(),
          ),
          const SizedBox(height: 12),
          _sectionLabel('POSITION PRESETS (OR DRAG ON PREVIEW)'),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              Expanded(
                child: _presetChip(
                  'Top',
                  clip.positionY < 0.25,
                  () => widget.controller.updateTextClip(
                    clip.id,
                    positionX: 0.5,
                    positionY: 0.14,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _presetChip(
                  'Center',
                  clip.positionY >= 0.35 && clip.positionY <= 0.65,
                  () => widget.controller.updateTextClip(
                    clip.id,
                    positionX: 0.5,
                    positionY: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _presetChip(
                  'Bottom',
                  clip.positionY > 0.72,
                  () => widget.controller.updateTextClip(
                    clip.id,
                    positionX: 0.5,
                    positionY: 0.84,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(color: AppTheme.border),
          const SizedBox(height: 14),
          _sectionLabel('ENTRANCE / EXIT ANIMATIONS'),
          const SizedBox(height: 8),
          const Text(
            'Enter',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: TextAnimationType.values.map((t) {
              return _presetChip(
                t.label,
                clip.enterAnimation == t,
                () => widget.controller.updateTextClip(
                  clip.id,
                  enterAnimation: t,
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          const Text(
            'Exit',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: TextAnimationType.values.map((t) {
              return _presetChip(
                t.label,
                clip.exitAnimation == t,
                () => widget.controller.updateTextClip(
                  clip.id,
                  exitAnimation: t,
                ),
              );
            }).toList(),
          ),
          if (clip.hasAnimation) ...<Widget>[
            const SizedBox(height: 8),
            _labeledSlider(
              label: 'Animation duration',
              valueLabel:
                  '${(clip.animationDurationMs / 1000).toStringAsFixed(2)}s',
              value: clip.animationDurationMs / 1000.0,
              min: 0.2,
              max: 1.5,
              onChangeStart: () => widget.controller.beginGesture(),
              onChanged: (v) => widget.controller.updateTextClip(
                clip.id,
                animationDurationMs: (v * 1000).round(),
                recordUndo: false,
              ),
              onChangeEnd: () => widget.controller.endGesture(),
            ),
          ],
        ],
        const SizedBox(height: 14),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _buildKeyframeSection(
          keyframes: clip.keyframes,
          clipStartMs: clip.timelineStartMs,
          clipDurationMs: clip.durationMs,
          fallback: EvaluatedTransform(
            scale: 1.0,
            positionX: clip.positionX,
            positionY: clip.positionY,
            rotationDeg: clip.rotationDeg,
            opacity: 1.0,
          ),
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateTextClip(
            clip.id,
            keyframes: next,
            recordUndo: recordUndo,
          ),
        ),
      ],
    );
  }

  Widget _buildSubtitleInspector(CutkelProject project, SubtitleEntry sub) {
    if (_boundSubId != sub.id) {
      _boundSubId = sub.id;
      _subUndoSessionId = null;
      _syncControllerText(_subTextCtrl, sub.text);
    } else if (_subTextCtrl.text != sub.text) {
      _subUndoSessionId = null;
      _syncControllerText(_subTextCtrl, sub.text);
    }
    final style = project.subtitleStyle;
    final fonts = widget.controller.availableFonts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('SUBTITLE TEXT (MANUAL .SRT)'),
        const SizedBox(height: 7),
        TextField(
          controller: _subTextCtrl,
          minLines: 2,
          maxLines: 4,
          textDirection: (style.isRtl ?? containsRtlCharacters(sub.text))
              ? TextDirection.rtl
              : TextDirection.ltr,
          onChanged: (v) {
            final shouldRecord = _subUndoSessionId != sub.id;
            _subUndoSessionId = sub.id;
            _subUndoCooldown?.cancel();
            _subUndoCooldown = Timer(const Duration(milliseconds: 1400), () {
              _subUndoSessionId = null;
            });
            widget.controller.updateSubtitleEntry(
              sub.id,
              text: v,
              recordUndo: shouldRecord,
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: _trimBox(
                'Start',
                TimecodeFormatter.formatTimecode(sub.startMs),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _trimBox(
                'End',
                TimecodeFormatter.formatTimecode(sub.endMs),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            _stepBtn('−0.5s', () {
              widget.controller.updateSubtitleEntry(
                sub.id,
                endMs: sub.endMs - 500,
              );
            }),
            const SizedBox(width: 6),
            _stepBtn('+0.5s', () {
              widget.controller.updateSubtitleEntry(
                sub.id,
                endMs: sub.endMs + 500,
              );
            }),
            const Spacer(),
            Text(
              '${(sub.durationMs / 1000).toStringAsFixed(1)}s',
              style: AppTheme.monoStyle.copyWith(
                fontSize: 11,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: widget.controller.importSrtFile,
                child: const Text('Import .srt', style: TextStyle(fontSize: 11)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: widget.controller.exportSrtFile,
                child: const Text('Export .srt', style: TextStyle(fontSize: 11)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _sectionLabel('GLOBAL SUBTITLE STYLE'),
        const SizedBox(height: 10),
        _buildFontSelectorSection(
          selectedFamily: style.fontFamily,
          onSelect: (family) => widget.controller
              .updateSubtitleStyle(style.copyWith(fontFamily: family)),
          fonts: fonts.map((f) => f.familyName).toList(),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            _presetChip(
              'Bold',
              style.bold,
              () => widget.controller
                  .updateSubtitleStyle(style.copyWith(bold: !style.bold)),
            ),
            const Spacer(),
            _presetChip(
              'Auto',
              style.isRtl == null,
              () => widget.controller
                  .updateSubtitleStyle(style.copyWith(clearIsRtl: true)),
            ),
            const SizedBox(width: 5),
            _presetChip(
              'RTL',
              style.isRtl == true,
              () => widget.controller
                  .updateSubtitleStyle(style.copyWith(isRtl: true)),
            ),
            const SizedBox(width: 5),
            _presetChip(
              'LTR',
              style.isRtl == false,
              () => widget.controller
                  .updateSubtitleStyle(style.copyWith(isRtl: false)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _labeledSlider(
          label: 'Font size',
          valueLabel: '${(style.fontSizeRatio * 1080).round()} px',
          value: style.fontSizeRatio,
          min: 0.025,
          max: 0.14,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateSubtitleStyle(
            style.copyWith(fontSizeRatio: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Vertical position',
          valueLabel: '${(style.positionY * 100).round()}%',
          value: style.positionY,
          min: 0.08,
          max: 0.94,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateSubtitleStyle(
            style.copyWith(positionY: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Outline / Stroke',
          valueLabel: style.strokeWidthRatio <= 0.001
              ? 'Off'
              : '${(style.strokeWidthRatio * 100).toStringAsFixed(1)}%',
          value: style.strokeWidthRatio,
          min: 0.0,
          max: 0.15,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateSubtitleStyle(
            style.copyWith(strokeWidthRatio: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        _labeledSlider(
          label: 'Line spacing',
          valueLabel: '${style.lineSpacing.toStringAsFixed(2)}×',
          value: style.lineSpacing,
          min: 0.8,
          max: 2.5,
          onChangeStart: () => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateSubtitleStyle(
            style.copyWith(lineSpacing: v),
            recordUndo: false,
          ),
          onChangeEnd: () => widget.controller.endGesture(),
        ),
        const SizedBox(height: 8),
        _sectionLabel('TEXT COLOR'),
        const SizedBox(height: 7),
        _colorSwatches(
          EditorConstants.textColorSwatches,
          style.textColorArgb,
          (argb) => widget.controller
              .updateSubtitleStyle(style.copyWith(textColorArgb: argb)),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            _sectionLabel('BACKGROUND BOX'),
            const Spacer(),
            Switch(
              value: style.hasBackgroundBox,
              onChanged: (v) => widget.controller.updateSubtitleStyle(
                style.copyWith(hasBackgroundBox: v),
              ),
            ),
          ],
        ),
        if (style.hasBackgroundBox)
          _labeledSlider(
            label: 'Box opacity',
            valueLabel: '${(style.boxOpacity * 100).round()}%',
            value: style.boxOpacity,
            min: 0.05,
            max: 1.0,
            onChangeStart: () => widget.controller.beginGesture(),
            onChanged: (v) => widget.controller.updateSubtitleStyle(
              style.copyWith(boxOpacity: v),
              recordUndo: false,
            ),
            onChangeEnd: () => widget.controller.endGesture(),
          ),
      ],
    );
  }

  Widget _buildFontSelectorSection({
    required String selectedFamily,
    required List<String> fonts,
    required ValueChanged<String> onSelect,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _sectionLabel('FONT'),
            const Spacer(),
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                minimumSize: const Size(0, 24),
              ),
              onPressed: () async {
                final font = await widget.controller.importCustomFont();
                if (font != null) onSelect(font.familyName);
              },
              icon: const Icon(Icons.add, size: 13),
              label: const Text('Import', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: fonts.map((family) {
            return _presetChip(
              family,
              selectedFamily == family,
              () => onSelect(family),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _labeledSlider({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required VoidCallback onChangeStart,
    required ValueChanged<double> onChanged,
    required VoidCallback onChangeEnd,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecondary,
              ),
            ),
            Text(
              valueLabel,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChangeStart: (_) => onChangeStart(),
          onChanged: onChanged,
          onChangeEnd: (_) => onChangeEnd(),
        ),
      ],
    );
  }

  Widget _toggleIconChip({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: active ? AppTheme.accent : AppTheme.elevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: active ? AppTheme.accent : AppTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 14,
              color: active ? AppTheme.onAccent : AppTheme.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: active ? AppTheme.onAccent : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _colorSwatches(
    List<int> swatches,
    int selectedArgb,
    ValueChanged<int> onPick,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: swatches.map((argb) {
        final selected = argb == selectedArgb;
        return InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onPick(argb),
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: Color(argb),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? AppTheme.accent : AppTheme.borderStrong,
                width: selected ? 2.2 : 1.0,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _muteToggleButton({required bool muted, required VoidCallback onTap}) {
    return InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: muted ? AppTheme.accent : AppTheme.elevated,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: muted ? AppTheme.accent : AppTheme.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              size: 13,
              color: muted ? AppTheme.onAccent : AppTheme.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              muted ? 'Muted' : 'Mute',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                color: muted ? AppTheme.onAccent : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _presetChip(String label, bool active, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppTheme.accent : AppTheme.elevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: active ? AppTheme.accent : AppTheme.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? AppTheme.onAccent : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _stepBtn(String label, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: AppTheme.elevated,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: AppTheme.border),
          ),
          child: Text(label, style: AppTheme.monoStyle.copyWith(fontSize: 10.5)),
        ),
      );

  Widget _trimBox(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: AppTheme.background,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              label,
              style: const TextStyle(fontSize: 9.5, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 1),
            Text(value, style: AppTheme.monoStyle.copyWith(fontSize: 11.5)),
          ],
        ),
      );

  Widget _sectionLabel(String text) => Text(
        text,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: AppTheme.textMuted,
        ),
      );

  Widget _kv(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              label,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 11.5,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _shortcutRow(String key, String action) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.elevated,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppTheme.border),
              ),
              child: Text(
                key,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                action,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textMuted,
                ),
              ),
            ),
          ],
        ),
      );

  String _signedPct(double v) {
    final pct = (v * 100).round();
    return pct > 0 ? '+$pct' : '$pct';
  }

  String _fmtSpeed(double s) {
    final fixed = s.toStringAsFixed(2);
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}

class _CustomChromaHexDialog extends StatefulWidget {
  const _CustomChromaHexDialog({required this.initialHex});

  final String initialHex;

  @override
  State<_CustomChromaHexDialog> createState() => _CustomChromaHexDialogState();
}

class _CustomChromaHexDialogState extends State<_CustomChromaHexDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialHex);
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  int? _parseHex(String raw) {
    final cleaned = raw.trim().replaceFirst('#', '').replaceFirst('0x', '');
    if (cleaned.length != 6) return null;
    final val = int.tryParse(cleaned, radix: 16);
    if (val == null) return null;
    return 0xFF000000 | val;
  }

  void _submit() {
    final parsed = _parseHex(_ctrl.text);
    if (parsed == null) {
      setState(() => _error = 'Enter 6 hex digits (e.g. 00FF00)');
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final previewArgb = _parseHex(_ctrl.text);
    return KosmoricGlassDialog(
      maxWidth: 340,
      title: Text(context.l10n.edKeyColor),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: previewArgb != null
                      ? Color(previewArgb)
                      : AppTheme.elevated,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.borderStrong),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    prefixText: '#',
                    hintText: '00FF00',
                    errorText: _error,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _submit(),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.actionCancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(context.l10n.actionSave),
        ),
      ],
    );
  }
}
