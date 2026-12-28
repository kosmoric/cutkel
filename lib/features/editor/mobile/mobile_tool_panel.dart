import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/constants/editor_constants.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/aspect_ratio_preset.dart';
import '../../../domain/models/canvas_background.dart';
import '../../../domain/models/clip_transform.dart';
import '../../../domain/models/clip_transition.dart';
import '../../../domain/models/color_adjustments.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/models/transform_keyframe.dart';
import '../../../domain/timeline/timeline_ops.dart';
import '../../shared/custom_ratio_dialog.dart';
import '../../shared/glass_widgets.dart';
import '../editor_controller.dart';

enum MobileToolKind {
  speed,
  volume,
  opacity,
  chromaKey,
  mask,
  fade,
  adjust,
  crop,
  rotate,
  reorder,
  keyframe,
  transition,
  ratio,
  canvas,
  editText,
  textStyle,
  textFont,
  textAnimate,
  subtitles,
}

/// Compact inline `#111113` bottom panel covering ONLY the timeline/toolbar area
/// so the live video preview remains 100% visible at the top while tweaking
/// sliders, ratios, colors, fonts, text, or transitions.
class MobileToolPanel extends StatefulWidget {
  const MobileToolPanel({
    super.key,
    required this.kind,
    required this.controller,
    required this.editorState,
    required this.playheadMs,
    this.transitionClipId,
    this.onSeek,
    this.onOpenSilenceRemover,
    required this.onDone,
  });

  final MobileToolKind kind;
  final EditorSessionController controller;
  final EditorState editorState;
  final int playheadMs;
  final String? transitionClipId;
  final ValueChanged<int>? onSeek;
  final void Function(SelectedClipRef target)? onOpenSilenceRemover;
  final VoidCallback onDone;

  @override
  State<MobileToolPanel> createState() => _MobileToolPanelState();
}

class _MobileToolPanelState extends State<MobileToolPanel> {
  final TextEditingController _textCtrl = TextEditingController();
  String? _boundId;
  String? _textUndoSessionId;
  Timer? _textUndoCooldown;

  @override
  void dispose() {
    _textUndoCooldown?.cancel();
    _textCtrl.dispose();
    super.dispose();
  }

  void _syncText(String modelText) {
    if (_textCtrl.text == modelText) return;
    _textCtrl.value = TextEditingValue(
      text: modelText,
      selection: TextSelection.collapsed(offset: modelText.length),
    );
  }

  Future<void> _promptCustomChromaColor(String clipId, int currentArgb) async {
    final initialHex =
        (currentArgb & 0x00FFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    final chosen = await showKosmoricDialog<int>(
      context: context,
      builder: (_) => _MobileChromaHexDialog(initialHex: initialHex),
    );
    if (chosen != null && mounted) {
      widget.controller.updateOverlayClip(
        clipId,
        chromaKeyColorArgb: chosen,
      );
    }
  }

  String _title(CutkelLocalizations l10n) => switch (widget.kind) {
        MobileToolKind.speed => l10n.edSpeed,
        MobileToolKind.volume => l10n.edVolume,
        MobileToolKind.opacity => l10n.edOpacity,
        MobileToolKind.chromaKey => l10n.edChromaKeyTitle,
        MobileToolKind.mask => l10n.edMaskTitle,
        MobileToolKind.fade => 'Audio Fade',
        MobileToolKind.adjust => l10n.edAdjust,
        MobileToolKind.crop => l10n.edCrop,
        MobileToolKind.rotate => 'Rotate & Flip',
        MobileToolKind.reorder => 'Reorder Clip',
        MobileToolKind.keyframe => 'Keyframes',
        MobileToolKind.transition => 'Transition',
        MobileToolKind.ratio => 'Aspect Ratio',
        MobileToolKind.canvas => 'Canvas Background',
        MobileToolKind.editText => 'Edit Text',
        MobileToolKind.textStyle => 'Text Style',
        MobileToolKind.textFont => 'Font & Direction',
        MobileToolKind.textAnimate => 'Animation',
        MobileToolKind.subtitles => 'Subtitles (.srt)',
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return KosmoricGlass(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      sigma: 16,
      tint: AppTheme.glassSurfaceDialog,
      child: Column(
        children: <Widget>[
          const SizedBox(height: 6),
          Container(
            width: 32,
            height: 3.2,
            decoration: BoxDecoration(
              color: AppTheme.glassBorderTop,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
              child: Row(
                children: <Widget>[
                  Text(
                    _title(l10n),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  TactileScale(
                    child: IconButton(
                      tooltip: l10n.actionDone,
                      onPressed: widget.onDone,
                      icon: const Icon(
                        Icons.check,
                        size: 20,
                        color: AppTheme.accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, color: AppTheme.glassBorderBottom),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: _buildBody(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final project = widget.editorState.project;
    final sel = widget.editorState.selection;

    switch (widget.kind) {
      case MobileToolKind.ratio:
        return _buildRatio(project);
      case MobileToolKind.canvas:
        return _buildCanvas(project);
      case MobileToolKind.subtitles:
        return _buildSubtitlesMenu(project);
      case MobileToolKind.transition:
        final clipId = widget.transitionClipId ??
            (sel?.track == TrackKind.video ? sel!.clipId : null);
        if (clipId == null) return _hint('Select a clip before a seam.');
        return _buildTransition(project, clipId);
      case MobileToolKind.speed:
        return _buildSpeed(project, sel);
      case MobileToolKind.volume:
        return _buildVolume(project, sel);
      case MobileToolKind.opacity:
        return _buildOpacity(project, sel);
      case MobileToolKind.chromaKey:
        return _buildChromaKey(project, sel);
      case MobileToolKind.mask:
        return _buildMask(project, sel);
      case MobileToolKind.fade:
        return _buildFade(project, sel);
      case MobileToolKind.adjust:
        return _buildAdjust(project, sel);
      case MobileToolKind.crop:
        return _buildCrop(project, sel);
      case MobileToolKind.rotate:
        return _buildRotate(project, sel);
      case MobileToolKind.reorder:
        return _buildReorder(project, sel);
      case MobileToolKind.keyframe:
        return _buildKeyframe(project, sel);
      case MobileToolKind.editText:
        return _buildEditText(project, sel);
      case MobileToolKind.textStyle:
        return _buildTextStyle(project, sel);
      case MobileToolKind.textFont:
        return _buildTextFont(project, sel);
      case MobileToolKind.textAnimate:
        return _buildTextAnimate(project, sel);
    }
  }

  Widget _buildRatio(CutkelProject project) {
    final isCustom = project.aspectRatio == AspectRatioPreset.custom;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: AspectRatioPreset.values.map((preset) {
        final active = project.aspectRatio == preset;
        return _chip(
          preset == AspectRatioPreset.custom && isCustom
              ? project.aspectRatioLabel
              : preset.label,
          active,
          () async {
            if (preset == AspectRatioPreset.custom) {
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
            } else {
              widget.controller.setAspectRatio(preset);
            }
          },
        );
      }).toList(),
    );
  }

  Widget _buildCanvas(CutkelProject project) {
    return GlidingGlassSegmentedControl<CanvasBackgroundMode>(
      enableBlur: false,
      borderRadius: 9,
      segmentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      fontSize: 12,
      selectedValue: project.canvasBackground,
      onSelected: widget.controller.setCanvasBackground,
      segments: CanvasBackgroundMode.values
          .map(
            (mode) => GlidingSegment<CanvasBackgroundMode>(
              value: mode,
              label: mode.label,
            ),
          )
          .toList(),
    );
  }

  Widget _buildSubtitlesMenu(CutkelProject project) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: FilledButton.icon(
                onPressed: () {
                  widget.controller.addSubtitleEntry(atMs: widget.playheadMs);
                  widget.onDone();
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Entry'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: widget.controller.importSrtFile,
                child: const Text('Import .srt'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: project.subtitles.isEmpty
              ? null
              : widget.controller.exportSrtFile,
          child: Text('Export .srt (${project.subtitles.length})'),
        ),
      ],
    );
  }

  Widget _buildTransition(CutkelProject project, String clipId) {
    final clip = project.videoClipById(clipId);
    if (clip == null) return _hint('Clip not found.');
    final trans = clip.transitionOut;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: TransitionType.values.map((t) {
            return _chip(
              t.label,
              trans.type == t,
              () => widget.controller.updateVideoClip(
                clip.id,
                transitionOut: trans.copyWith(type: t),
              ),
            );
          }).toList(),
        ),
        if (trans.type != TransitionType.none) ...<Widget>[
          const SizedBox(height: 12),
          _slider(
            label: 'Duration',
            valueLabel: '${(trans.clampedDurationMs / 1000).toStringAsFixed(1)}s',
            value: trans.clampedDurationMs / 1000.0,
            min: 0.2,
            max: 2.0,
            onChanged: (v) => widget.controller.updateVideoClip(
              clip.id,
              transitionOut: trans.copyWith(durationMs: (v * 1000).round()),
              recordUndo: false,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSpeed(CutkelProject project, SelectedClipRef? sel) {
    double cur = 1.0;
    void Function(double, bool)? apply;
    if (sel?.track == TrackKind.video) {
      final c = project.videoClipById(sel!.clipId);
      if (c != null) {
        cur = c.clampedSpeed;
        apply = (v, u) => widget.controller.updateVideoClip(
              c.id,
              speed: double.parse(v.toStringAsFixed(2)),
              recordUndo: u,
            );
      }
    } else if (sel?.track == TrackKind.overlay) {
      final c = project.overlayClipById(sel!.clipId);
      if (c != null) {
        cur = c.clampedSpeed;
        apply = (v, u) => widget.controller.updateOverlayClip(
              c.id,
              speed: double.parse(v.toStringAsFixed(2)),
              recordUndo: u,
            );
      }
    } else if (sel?.track == TrackKind.audio) {
      final c = project.audioClipById(sel!.clipId);
      if (c != null) {
        cur = c.clampedSpeed;
        apply = (v, u) => widget.controller.updateAudioClip(
              c.id,
              speed: double.parse(v.toStringAsFixed(2)),
              recordUndo: u,
            );
      }
    }
    if (apply == null) return _hint('Select a clip to adjust speed.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _slider(
          label: 'Speed',
          valueLabel: '${cur.toStringAsFixed(2)}x',
          value: cur,
          min: EditorConstants.minSpeed,
          max: EditorConstants.maxSpeed,
          onChanged: (v) => apply!(v, false),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <double>[0.25, 0.5, 1.0, 1.5, 2.0, 4.0].map((p) {
            return _chip(
              '${p == p.roundToDouble() ? p.toInt() : p}x',
              (cur - p).abs() < 0.01,
              () => apply!(p, true),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildVolume(CutkelProject project, SelectedClipRef? sel) {
    final l10n = context.l10n;
    if (sel?.track == TrackKind.video) {
      final c = project.videoClipById(sel!.clipId);
      if (c == null) return _hint('Select a clip.');
      return Column(
        children: <Widget>[
          _slider(
            label: l10n.edVolume,
            valueLabel: c.isMuted ? 'Muted' : '${(c.volume * 100).round()}%',
            value: c.volume,
            min: EditorConstants.minVolume,
            max: EditorConstants.maxVolume,
            onChanged: (v) => widget.controller.updateVideoClip(
              c.id,
              volume: v,
              isMuted: false,
              recordUndo: false,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: <Widget>[
              _chip(
                c.isMuted ? 'Unmute Clip' : 'Mute Clip',
                c.isMuted,
                () => widget.controller.updateVideoClip(
                  c.id,
                  isMuted: !c.isMuted,
                ),
              ),
              _chip(
                l10n.edDenoise,
                c.denoiseEnabled,
                () => widget.controller.updateVideoClip(
                  c.id,
                  denoiseEnabled: !c.denoiseEnabled,
                ),
              ),
              _chip(
                l10n.edNormalize,
                c.normalizeAudio,
                () => widget.controller.updateVideoClip(
                  c.id,
                  normalizeAudio: !c.normalizeAudio,
                ),
              ),
              if (widget.onOpenSilenceRemover != null &&
                  (project.assetById(c.assetId)?.hasAudio ?? false))
                _chip(
                  l10n.toolRemoveSilence,
                  false,
                  () => widget.onOpenSilenceRemover!(
                    SelectedClipRef(track: TrackKind.video, clipId: c.id),
                  ),
                ),
            ],
          ),
        ],
      );
    }
    if (sel?.track == TrackKind.audio) {
      final c = project.audioClipById(sel!.clipId);
      if (c == null) return _hint('Select an audio clip.');
      return Column(
        children: <Widget>[
          _slider(
            label: l10n.edVolume,
            valueLabel: c.isMuted ? 'Muted' : '${(c.volume * 100).round()}%',
            value: c.volume,
            min: EditorConstants.minVolume,
            max: EditorConstants.maxVolume,
            onChanged: (v) => widget.controller.updateAudioClip(
              c.id,
              volume: v,
              isMuted: false,
              recordUndo: false,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: <Widget>[
              _chip(
                c.isMuted ? 'Unmute' : 'Mute',
                c.isMuted,
                () => widget.controller.updateAudioClip(
                  c.id,
                  isMuted: !c.isMuted,
                ),
              ),
              _chip(
                l10n.edDenoise,
                c.denoiseEnabled,
                () => widget.controller.updateAudioClip(
                  c.id,
                  denoiseEnabled: !c.denoiseEnabled,
                ),
              ),
              _chip(
                l10n.edNormalize,
                c.normalizeAudio,
                () => widget.controller.updateAudioClip(
                  c.id,
                  normalizeAudio: !c.normalizeAudio,
                ),
              ),
              if (widget.onOpenSilenceRemover != null)
                _chip(
                  l10n.toolRemoveSilence,
                  false,
                  () => widget.onOpenSilenceRemover!(
                    SelectedClipRef(track: TrackKind.audio, clipId: c.id),
                  ),
                ),
            ],
          ),
        ],
      );
    }
    return _hint('Select a video or audio clip.');
  }

  Widget _buildOpacity(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track != TrackKind.overlay) {
      return _hint('Select a PiP overlay clip to adjust opacity.');
    }
    final c = project.overlayClipById(sel!.clipId);
    if (c == null) return _hint('Overlay clip not found.');
    if (c.keyframes.isNotEmpty) {
      return _hint('Opacity is controlled by Keyframes on this clip.');
    }
    return _slider(
      label: context.l10n.edOpacity,
      valueLabel: '${(c.opacity * 100).round()}%',
      value: c.opacity,
      min: 0.0,
      max: 1.0,
      onChanged: (v) => widget.controller.updateOverlayClip(
        c.id,
        opacity: v,
        recordUndo: false,
      ),
    );
  }

  Widget _buildChromaKey(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track != TrackKind.overlay) {
      return _hint('Select a PiP overlay clip to use Chroma Key.');
    }
    final c = project.overlayClipById(sel!.clipId);
    if (c == null) return _hint('Overlay clip not found.');
    final l10n = context.l10n;
    final presets = <({String label, int argb})>[
      (label: l10n.edPresetGreen, argb: 0xFF00FF00),
      (label: l10n.edPresetBlue, argb: 0xFF0000FF),
      (label: l10n.edPresetBlack, argb: 0xFF000000),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              l10n.edChromaKeyTitle,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.textPrimary,
              ),
            ),
            const Spacer(),
            Switch(
              value: c.chromaKeyEnabled,
              onChanged: (enabled) => widget.controller.updateOverlayClip(
                c.id,
                chromaKeyEnabled: enabled,
              ),
            ),
          ],
        ),
        if (c.chromaKeyEnabled) ...<Widget>[
          if (!ui.ImageFilter.isShaderFilterSupported) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppTheme.elevated,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: AppTheme.border),
              ),
              child: const Text(
                'Live preview requires Impeller; applies accurately on Export.',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              ...presets.map((preset) {
                final active = (c.chromaKeyColorArgb & 0xFFFFFF) ==
                    (preset.argb & 0xFFFFFF);
                return _chip(
                  preset.label,
                  active,
                  () => widget.controller.updateOverlayClip(
                    c.id,
                    chromaKeyColorArgb: preset.argb,
                  ),
                );
              }),
              _chip(
                '#${(c.chromaKeyColorArgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                !presets.any(
                  (p) => (p.argb & 0xFFFFFF) == (c.chromaKeyColorArgb & 0xFFFFFF),
                ),
                () => unawaited(
                  _promptCustomChromaColor(c.id, c.chromaKeyColorArgb),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _slider(
            label: l10n.edSimilarity,
            valueLabel: '${(c.chromaKeySimilarity * 100).round()}%',
            value: c.chromaKeySimilarity,
            min: 0.05,
            max: 0.50,
            onChanged: (v) => widget.controller.updateOverlayClip(
              c.id,
              chromaKeySimilarity: v,
              recordUndo: false,
            ),
          ),
          _slider(
            label: l10n.edEdgeBlend,
            valueLabel: '${(c.chromaKeyBlend * 100).round()}%',
            value: c.chromaKeyBlend,
            min: 0.0,
            max: 0.30,
            onChanged: (v) => widget.controller.updateOverlayClip(
              c.id,
              chromaKeyBlend: v,
              recordUndo: false,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMask(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track != TrackKind.overlay) {
      return _hint('Select a PiP overlay clip to adjust mask.');
    }
    final c = project.overlayClipById(sel!.clipId);
    if (c == null) return _hint('Overlay clip not found.');
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <({String label, double ratio})>[
            (label: l10n.edMaskSharp, ratio: 0.0),
            (label: l10n.edMaskRounded, ratio: 0.14),
            (label: l10n.edMaskCircle, ratio: 0.5),
          ].map((preset) {
            return _chip(
              preset.label,
              (c.cornerRadiusRatio - preset.ratio).abs() < 0.02,
              () => widget.controller.updateOverlayClip(
                c.id,
                cornerRadiusRatio: preset.ratio,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        _slider(
          label: l10n.edCornerRadius,
          valueLabel: '${(c.cornerRadiusRatio * 200).round()}%',
          value: c.cornerRadiusRatio,
          min: 0.0,
          max: 0.5,
          onChanged: (v) => widget.controller.updateOverlayClip(
            c.id,
            cornerRadiusRatio: v,
            recordUndo: false,
          ),
        ),
      ],
    );
  }

  Widget _buildKeyframe(CutkelProject project, SelectedClipRef? sel) {
    if (sel == null) return _hint('Select a video, overlay, or text clip.');

    List<TransformKeyframe> keyframes;
    int clipStartMs;
    int clipDurationMs;
    EvaluatedTransform fallback;
    void Function(List<TransformKeyframe>, {required bool recordUndo}) onSave;

    if (sel.track == TrackKind.video) {
      final slots = TimelineOps.computeVideoSlots(project.videoClips);
      final slotIdx = slots.indexWhere((s) => s.clip.id == sel.clipId);
      if (slotIdx < 0) return _hint('Video clip not found.');
      final slot = slots[slotIdx];
      keyframes = slot.clip.keyframes;
      clipStartMs = slot.timelineStartMs;
      clipDurationMs = slot.timelineDurationMs;
      fallback = const EvaluatedTransform();
      onSave = (next, {required bool recordUndo}) =>
          widget.controller.updateVideoClip(
            slot.clip.id,
            keyframes: next,
            recordUndo: recordUndo,
          );
    } else if (sel.track == TrackKind.overlay) {
      final clip = project.overlayClipById(sel.clipId);
      if (clip == null) return _hint('Overlay clip not found.');
      keyframes = clip.keyframes;
      clipStartMs = clip.timelineStartMs;
      clipDurationMs = clip.timelineDurationMs;
      fallback = EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: 0.0,
        opacity: clip.opacity,
      );
      onSave = (next, {required bool recordUndo}) =>
          widget.controller.updateOverlayClip(
            clip.id,
            keyframes: next,
            recordUndo: recordUndo,
          );
    } else if (sel.track == TrackKind.text) {
      final clip = project.textClipById(sel.clipId);
      if (clip == null) return _hint('Text clip not found.');
      keyframes = clip.keyframes;
      clipStartMs = clip.timelineStartMs;
      clipDurationMs = clip.durationMs;
      fallback = EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: clip.rotationDeg,
        opacity: 1.0,
      );
      onSave = (next, {required bool recordUndo}) =>
          widget.controller.updateTextClip(
            clip.id,
            keyframes: next,
            recordUndo: recordUndo,
          );
    } else {
      return _hint('Keyframes apply to Video, Overlay, and Text clips.');
    }

    final sorted = List<TransformKeyframe>.from(keyframes)
      ..sort((a, b) => a.timeOffsetMs.compareTo(b.timeOffsetMs));
    final localMs = (widget.playheadMs - clipStartMs).clamp(0, clipDurationMs);
    final ev = KeyframeEvaluator.evaluate(sorted, localMs, fallback: fallback);

    TransformKeyframe? near;
    for (final k in sorted) {
      if ((k.timeOffsetMs - localMs).abs() <= 80) {
        near = k;
        break;
      }
    }

    TransformKeyframe? prevKf;
    TransformKeyframe? nextKf;
    for (final k in sorted) {
      if (k.timeOffsetMs < localMs - 80) prevKf = k;
      if (nextKf == null && k.timeOffsetMs > localMs + 80) nextKf = k;
    }

    void mutateActive(
      TransformKeyframe Function(TransformKeyframe base) updater, {
      required bool recordUndo,
    }) {
      final base = near ??
          TransformKeyframe(
            id: 'mkf_${localMs}_${sorted.length}',
            timeOffsetMs: localMs,
            scale: ev.scale,
            positionX: ev.positionX,
            positionY: ev.positionY,
            rotationDeg: ev.rotationDeg,
            opacity: ev.opacity,
          );
      final updated = KeyframeEvaluator.upsert(sorted, updater(base));
      onSave(updated, recordUndo: recordUndo);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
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
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => mutateActive((k) => k, recordUndo: true),
                icon: const Icon(Icons.diamond_outlined, size: 15),
                label: Text(
                  near != null ? 'Update ◆' : 'Add ◆',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: near == null
                  ? null
                  : () => onSave(
                        sorted.where((k) => k.id != near!.id).toList(),
                        recordUndo: true,
                      ),
              child: const Text('Remove', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Previous keyframe',
              visualDensity: VisualDensity.compact,
              onPressed: prevKf == null || widget.onSeek == null
                  ? null
                  : () => widget.onSeek!(clipStartMs + prevKf!.timeOffsetMs),
              icon: const Icon(Icons.chevron_left, size: 20),
            ),
            IconButton(
              tooltip: 'Next keyframe',
              visualDensity: VisualDensity.compact,
              onPressed: nextKf == null || widget.onSeek == null
                  ? null
                  : () => widget.onSeek!(clipStartMs + nextKf!.timeOffsetMs),
              icon: const Icon(Icons.chevron_right, size: 20),
            ),
          ],
        ),
        if (sorted.isEmpty) ...<Widget>[
          const SizedBox(height: 10),
          const Text(
            'Tap Add ◆ at two or more timestamps to animate Zoom, Position, Rotation, and Opacity.',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
          ),
        ] else ...<Widget>[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: KeyframeEasing.values
                .where((m) =>
                    m != KeyframeEasing.custom ||
                    (near ?? sorted.first).easing == KeyframeEasing.custom)
                .map((mode) {
              final active = (near ?? sorted.first).easing == mode;
              return _chip(
                mode.label,
                active,
                () {
                  if (mode == KeyframeEasing.custom) return;
                  mutateActive(
                    (k) => k.copyWith(easing: mode),
                    recordUndo: true,
                  );
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          _slider(
            label: 'Scale (Zoom)',
            valueLabel: '${(ev.scale * 100).round()}%',
            value: ev.scale,
            min: 0.2,
            max: 3.0,
            onChanged: (v) =>
                mutateActive((k) => k.copyWith(scale: v), recordUndo: false),
          ),
          _slider(
            label: 'Position X',
            valueLabel: '${(ev.positionX * 100).round()}%',
            value: ev.positionX,
            min: 0.0,
            max: 1.0,
            onChanged: (v) => mutateActive(
              (k) => k.copyWith(positionX: v),
              recordUndo: false,
            ),
          ),
          _slider(
            label: 'Position Y',
            valueLabel: '${(ev.positionY * 100).round()}%',
            value: ev.positionY,
            min: 0.0,
            max: 1.0,
            onChanged: (v) => mutateActive(
              (k) => k.copyWith(positionY: v),
              recordUndo: false,
            ),
          ),
          _slider(
            label: 'Rotation',
            valueLabel: '${ev.rotationDeg.round()}°',
            value: ev.rotationDeg,
            min: -180.0,
            max: 180.0,
            onChanged: (v) => mutateActive(
              (k) => k.copyWith(rotationDeg: v),
              recordUndo: false,
            ),
          ),
          _slider(
            label: 'Opacity',
            valueLabel: '${(ev.opacity * 100).round()}%',
            value: ev.opacity,
            min: 0.0,
            max: 1.0,
            onChanged: (v) =>
                mutateActive((k) => k.copyWith(opacity: v), recordUndo: false),
          ),
        ],
      ],
    );
  }

  Widget _buildFade(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track == TrackKind.video) {
      final c = project.videoClipById(sel!.clipId);
      if (c == null) return _hint('Select a video clip.');
      return Column(
        children: <Widget>[
          _slider(
            label: 'Fade In',
            valueLabel: '${(c.fadeInMs / 1000).toStringAsFixed(1)}s',
            value: c.fadeInMs / 1000.0,
            min: 0.0,
            max: 5.0,
            onChanged: (v) => widget.controller.updateVideoClip(
              c.id,
              fadeInMs: (v * 1000).round(),
              recordUndo: false,
            ),
          ),
          _slider(
            label: 'Fade Out',
            valueLabel: '${(c.fadeOutMs / 1000).toStringAsFixed(1)}s',
            value: c.fadeOutMs / 1000.0,
            min: 0.0,
            max: 5.0,
            onChanged: (v) => widget.controller.updateVideoClip(
              c.id,
              fadeOutMs: (v * 1000).round(),
              recordUndo: false,
            ),
          ),
        ],
      );
    }
    if (sel?.track == TrackKind.audio) {
      final c = project.audioClipById(sel!.clipId);
      if (c == null) return _hint('Select an audio clip.');
      return Column(
        children: <Widget>[
          _slider(
            label: 'Fade In',
            valueLabel: '${(c.fadeInMs / 1000).toStringAsFixed(1)}s',
            value: c.fadeInMs / 1000.0,
            min: 0.0,
            max: 5.0,
            onChanged: (v) => widget.controller.updateAudioClip(
              c.id,
              fadeInMs: (v * 1000).round(),
              recordUndo: false,
            ),
          ),
          _slider(
            label: 'Fade Out',
            valueLabel: '${(c.fadeOutMs / 1000).toStringAsFixed(1)}s',
            value: c.fadeOutMs / 1000.0,
            min: 0.0,
            max: 5.0,
            onChanged: (v) => widget.controller.updateAudioClip(
              c.id,
              fadeOutMs: (v * 1000).round(),
              recordUndo: false,
            ),
          ),
        ],
      );
    }
    return _hint('Select a video or audio clip to set fades.');
  }

  Widget _buildAdjust(CutkelProject project, SelectedClipRef? sel) {
    final isOverlay = sel?.track == TrackKind.overlay;
    final targetId = sel?.track == TrackKind.video || isOverlay
        ? sel!.clipId
        : (TimelineOps.resolveAt(project, widget.playheadMs).videoSlot?.clip.id ??
            (project.videoClips.isNotEmpty ? project.videoClips.first.id : null));
    if (targetId == null) return _hint('Add a video or image clip first.');

    final adj = isOverlay
        ? (project.overlayClipById(targetId)?.colorAdjustments ??
            ColorAdjustments.neutral)
        : (project.videoClipById(targetId)?.colorAdjustments ??
            ColorAdjustments.neutral);

    void update(ColorAdjustments next, bool undo) {
      if (isOverlay) {
        widget.controller.updateOverlayClip(
          targetId,
          colorAdjustments: next,
          recordUndo: undo,
        );
      } else {
        widget.controller.updateVideoClip(
          targetId,
          colorAdjustments: next,
          recordUndo: undo,
        );
      }
    }

    final l10n = context.l10n;
    final lutName = adj.hasLut ? p.basename(adj.lutPath!) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _slider(
          label: l10n.edBrightness,
          valueLabel: '${(adj.brightness * 100).round()}',
          value: adj.brightness,
          min: -1.0,
          max: 1.0,
          onChanged: (v) => update(adj.copyWith(brightness: v), false),
        ),
        _slider(
          label: l10n.edContrast,
          valueLabel: '${(adj.contrast * 100).round()}%',
          value: adj.contrast,
          min: 0.2,
          max: 2.0,
          onChanged: (v) => update(adj.copyWith(contrast: v), false),
        ),
        _slider(
          label: l10n.edSaturation,
          valueLabel: '${(adj.saturation * 100).round()}%',
          value: adj.saturation,
          min: 0.0,
          max: 3.0,
          onChanged: (v) => update(adj.copyWith(saturation: v), false),
        ),
        _slider(
          label: l10n.edExposure,
          valueLabel: '${adj.exposure.toStringAsFixed(2)} EV',
          value: adj.exposure,
          min: -2.0,
          max: 2.0,
          onChanged: (v) => update(adj.copyWith(exposure: v), false),
        ),
        _slider(
          label: l10n.edTemperature,
          valueLabel: '${(adj.temperature * 100).round()}',
          value: adj.temperature,
          min: -1.0,
          max: 1.0,
          onChanged: (v) => update(adj.copyWith(temperature: v), false),
        ),
        _slider(
          label: l10n.edVignette,
          valueLabel: '${(adj.vignette * 100).round()}%',
          value: adj.vignette,
          min: 0.0,
          max: 1.0,
          onChanged: (v) => update(adj.copyWith(vignette: v), false),
        ),
        _slider(
          label: l10n.edSharpen,
          valueLabel: '${(adj.sharpen * 100).round()}%',
          value: adj.sharpen,
          min: 0.0,
          max: 1.0,
          onChanged: (v) => update(adj.copyWith(sharpen: v), false),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => widget.controller.importCubeLutForClip(
                  clipId: targetId,
                  isOverlay: isOverlay,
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
            if (adj.hasLut) ...<Widget>[
              const SizedBox(width: 6),
              IconButton(
                tooltip: l10n.edRemoveLut,
                visualDensity: VisualDensity.compact,
                onPressed: () => update(adj.copyWith(clearLutPath: true), true),
                icon: const Icon(Icons.close, size: 16),
              ),
            ],
            const SizedBox(width: 6),
            TextButton(
              onPressed: adj.isNeutral
                  ? null
                  : () => update(ColorAdjustments.neutral, true),
              child: Text(l10n.actionReset),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCrop(CutkelProject project, SelectedClipRef? sel) {
    final res = _resolveTransform(project, sel);
    if (res == null) return _hint('Select a video or overlay clip.');
    final t = res.transform;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: CropRatioPreset.values.map((preset) {
            return _chip(
              preset.label,
              preset == CropRatioPreset.free && !t.hasCrop,
              () {
                if (preset.ratio == null) {
                  res.apply(
                    t.copyWith(
                      cropLeft: 0,
                      cropTop: 0,
                      cropRight: 0,
                      cropBottom: 0,
                    ),
                    true,
                  );
                } else {
                  res.apply(
                    t.withCropRatio(
                      targetRatio: preset.ratio!,
                      sourceWidth: res.srcW,
                      sourceHeight: res.srcH,
                    ),
                    true,
                  );
                }
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        _slider(
          label: 'Left',
          valueLabel: '${(t.cropLeft * 100).round()}%',
          value: t.cropLeft,
          min: 0.0,
          max: 0.45,
          onChanged: (v) => res.apply(t.copyWith(cropLeft: v), false),
        ),
        _slider(
          label: 'Top',
          valueLabel: '${(t.cropTop * 100).round()}%',
          value: t.cropTop,
          min: 0.0,
          max: 0.45,
          onChanged: (v) => res.apply(t.copyWith(cropTop: v), false),
        ),
        _slider(
          label: 'Right',
          valueLabel: '${(t.cropRight * 100).round()}%',
          value: t.cropRight,
          min: 0.0,
          max: 0.45,
          onChanged: (v) => res.apply(t.copyWith(cropRight: v), false),
        ),
        _slider(
          label: 'Bottom',
          valueLabel: '${(t.cropBottom * 100).round()}%',
          value: t.cropBottom,
          min: 0.0,
          max: 0.45,
          onChanged: (v) => res.apply(t.copyWith(cropBottom: v), false),
        ),
      ],
    );
  }

  Widget _buildRotate(CutkelProject project, SelectedClipRef? sel) {
    final res = _resolveTransform(project, sel);
    if (res == null) return _hint('Select a video or overlay clip.');
    final t = res.transform;

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _chip(
                'Rotate ${t.rotationSteps90 * 90}°',
                false,
                () => res.apply(
                  t.copyWith(rotationSteps90: (t.rotationSteps90 + 1) % 4),
                  true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _chip(
                'Flip H',
                t.flipHorizontal,
                () => res.apply(
                  t.copyWith(flipHorizontal: !t.flipHorizontal),
                  true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _chip(
                'Flip V',
                t.flipVertical,
                () => res.apply(
                  t.copyWith(flipVertical: !t.flipVertical),
                  true,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _slider(
          label: 'Fine angle',
          valueLabel: '${t.fineRotationDeg.toStringAsFixed(1)}°',
          value: t.fineRotationDeg,
          min: -45.0,
          max: 45.0,
          onChanged: (v) => res.apply(t.copyWith(fineRotationDeg: v), false),
        ),
      ],
    );
  }

  Widget _buildReorder(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track != TrackKind.video) {
      return _hint('Select a video clip to reorder.');
    }
    final clips = project.videoClips;
    if (clips.length < 2) {
      return _hint('Add at least two clips to reorder.');
    }
    final index = clips.indexWhere((c) => c.id == sel!.clipId);
    if (index < 0) return _hint('Clip not found.');
    final canLeft = index > 0;
    final canRight = index < clips.length - 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(
          child: Text(
            'Clip ${index + 1} of ${clips.length}',
            style: AppTheme.monoStyle.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: canLeft
                    ? () => widget.controller.reorderVideoClip(index, index - 1)
                    : null,
                icon: const Icon(Icons.chevron_left, size: 18),
                label: const Text('Move Left'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: canRight
                    ? () => widget.controller.reorderVideoClip(index, index + 1)
                    : null,
                icon: const Icon(Icons.chevron_right, size: 18),
                label: const Text('Move Right'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  ({
    ClipTransform transform,
    double srcW,
    double srcH,
    void Function(ClipTransform, bool) apply,
  })? _resolveTransform(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track == TrackKind.video) {
      final c = project.videoClipById(sel!.clipId);
      if (c == null) return null;
      final a = project.assetById(c.assetId);
      return (
        transform: c.transform,
        srcW: (a?.width ?? 16).toDouble(),
        srcH: (a?.height ?? 9).toDouble(),
        apply: (next, undo) => widget.controller.updateVideoClip(
              c.id,
              transform: next,
              recordUndo: undo,
            ),
      );
    }
    if (sel?.track == TrackKind.overlay) {
      final c = project.overlayClipById(sel!.clipId);
      if (c == null) return null;
      final a = project.assetById(c.assetId);
      return (
        transform: c.transform,
        srcW: (a?.width ?? 16).toDouble(),
        srcH: (a?.height ?? 9).toDouble(),
        apply: (next, undo) => widget.controller.updateOverlayClip(
              c.id,
              transform: next,
              recordUndo: undo,
            ),
      );
    }
    return null;
  }

  Widget _buildEditText(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track == TrackKind.text) {
      final c = project.textClipById(sel!.clipId);
      if (c == null) return _hint('Select a text clip.');
      if (_boundId != c.id || _textCtrl.text != c.text) {
        _boundId = c.id;
        _textUndoSessionId = null;
        _syncText(c.text);
      }
      return TextField(
        controller: _textCtrl,
        minLines: 2,
        maxLines: 4,
        textDirection: c.effectiveIsRtl ? TextDirection.rtl : TextDirection.ltr,
        onChanged: (v) {
          final shouldRecord = _textUndoSessionId != c.id;
          _textUndoSessionId = c.id;
          _textUndoCooldown?.cancel();
          _textUndoCooldown = Timer(const Duration(milliseconds: 1400), () {
            _textUndoSessionId = null;
          });
          widget.controller.updateTextClip(
            c.id,
            text: v,
            recordUndo: shouldRecord,
          );
        },
      );
    }
    if (sel?.track == TrackKind.subtitle) {
      final s = project.subtitleById(sel!.clipId);
      if (s == null) return _hint('Select a subtitle entry.');
      if (_boundId != s.id || _textCtrl.text != s.text) {
        _boundId = s.id;
        _textUndoSessionId = null;
        _syncText(s.text);
      }
      return TextField(
        controller: _textCtrl,
        minLines: 2,
        maxLines: 4,
        textDirection: containsRtlCharacters(s.text)
            ? TextDirection.rtl
            : TextDirection.ltr,
        onChanged: (v) {
          final shouldRecord = _textUndoSessionId != s.id;
          _textUndoSessionId = s.id;
          _textUndoCooldown?.cancel();
          _textUndoCooldown = Timer(const Duration(milliseconds: 1400), () {
            _textUndoSessionId = null;
          });
          widget.controller.updateSubtitleEntry(
            s.id,
            text: v,
            recordUndo: shouldRecord,
          );
        },
      );
    }
    return _hint('Select a text or subtitle clip.');
  }

  Widget _buildTextStyle(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track == TrackKind.subtitle) {
      final st = project.subtitleStyle;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _slider(
            label: 'Size',
            valueLabel: '${(st.fontSizeRatio * 1080).round()} px',
            value: st.fontSizeRatio,
            min: 0.025,
            max: 0.14,
            onChanged: (v) => widget.controller.updateSubtitleStyle(
              st.copyWith(fontSizeRatio: v),
              recordUndo: false,
            ),
          ),
          _slider(
            label: 'Position Y',
            valueLabel: '${(st.positionY * 100).round()}%',
            value: st.positionY,
            min: 0.08,
            max: 0.94,
            onChanged: (v) => widget.controller.updateSubtitleStyle(
              st.copyWith(positionY: v),
              recordUndo: false,
            ),
          ),
          Row(
            children: <Widget>[
              _chip(
                'Box',
                st.hasBackgroundBox,
                () => widget.controller.updateSubtitleStyle(
                  st.copyWith(hasBackgroundBox: !st.hasBackgroundBox),
                ),
              ),
              const SizedBox(width: 8),
              _chip(
                'Bold',
                st.bold,
                () => widget.controller.updateSubtitleStyle(
                  st.copyWith(bold: !st.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Text Color',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 6),
          _swatches(
            EditorConstants.textColorSwatches,
            st.textColorArgb,
            (argb) => widget.controller.updateSubtitleStyle(
              st.copyWith(textColorArgb: argb),
            ),
          ),
          if (st.hasBackgroundBox) ...<Widget>[
            const SizedBox(height: 12),
            const Text(
              'Box Color',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 6),
            _swatches(
              EditorConstants.boxColorSwatches,
              st.boxColorArgb,
              (argb) => widget.controller.updateSubtitleStyle(
                st.copyWith(boxColorArgb: argb),
              ),
            ),
            const SizedBox(height: 8),
            _slider(
              label: 'Box Opacity',
              valueLabel: '${(st.boxOpacity * 100).round()}%',
              value: st.boxOpacity,
              min: 0.05,
              max: 1.0,
              onChanged: (v) => widget.controller.updateSubtitleStyle(
                st.copyWith(boxOpacity: v),
                recordUndo: false,
              ),
            ),
          ],
        ],
      );
    }
    if (sel?.track != TrackKind.text) return _hint('Select a text clip.');
    final c = project.textClipById(sel!.clipId);
    if (c == null) return _hint('Select a text clip.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _slider(
          label: 'Size',
          valueLabel: '${(c.fontSizeRatio * 1080).round()} px',
          value: c.fontSizeRatio,
          min: EditorConstants.minFontSizeRatio,
          max: EditorConstants.maxFontSizeRatio,
          onChanged: (v) => widget.controller.updateTextClip(
            c.id,
            fontSizeRatio: v,
            recordUndo: false,
          ),
        ),
        _slider(
          label: 'Outline',
          valueLabel: c.strokeWidthRatio <= 0.001
              ? 'Off'
              : '${(c.strokeWidthRatio * 100).toStringAsFixed(1)}%',
          value: c.strokeWidthRatio,
          min: 0.0,
          max: 0.15,
          onChanged: (v) => widget.controller.updateTextClip(
            c.id,
            strokeWidthRatio: v,
            recordUndo: false,
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _chip(
              'Bold',
              c.bold,
              () => widget.controller.updateTextClip(c.id, bold: !c.bold),
            ),
            _chip(
              'Box',
              c.hasBackgroundBox,
              () => widget.controller.updateTextClip(
                c.id,
                hasBackgroundBox: !c.hasBackgroundBox,
              ),
            ),
            _chip(
              'Shadow',
              c.hasShadow,
              () => widget.controller.updateTextClip(
                c.id,
                hasShadow: !c.hasShadow,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Alignment',
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        GlidingGlassSegmentedControl<OverlayTextAlign>(
          enableBlur: false,
          borderRadius: 8,
          segmentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          fontSize: 12,
          selectedValue: c.alignment,
          onSelected: (align) => widget.controller.updateTextClip(
            c.id,
            alignment: align,
          ),
          segments: const <GlidingSegment<OverlayTextAlign>>[
            GlidingSegment<OverlayTextAlign>(
              value: OverlayTextAlign.left,
              label: 'Left',
            ),
            GlidingSegment<OverlayTextAlign>(
              value: OverlayTextAlign.center,
              label: 'Center',
            ),
            GlidingSegment<OverlayTextAlign>(
              value: OverlayTextAlign.right,
              label: 'Right',
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Text Color',
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        _swatches(
          EditorConstants.textColorSwatches,
          c.textColorArgb,
          (argb) => widget.controller.updateTextClip(
            c.id,
            textColorArgb: argb,
          ),
        ),
        if (c.hasBackgroundBox) ...<Widget>[
          const SizedBox(height: 12),
          const Text(
            'Box Color',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 6),
          _swatches(
            EditorConstants.boxColorSwatches,
            c.boxColorArgb,
            (argb) => widget.controller.updateTextClip(
              c.id,
              boxColorArgb: argb,
            ),
          ),
          const SizedBox(height: 8),
          _slider(
            label: 'Box Opacity',
            valueLabel: '${(c.boxOpacity * 100).round()}%',
            value: c.boxOpacity,
            min: 0.05,
            max: 1.0,
            onChanged: (v) => widget.controller.updateTextClip(
              c.id,
              boxOpacity: v,
              recordUndo: false,
            ),
          ),
        ],
      ],
    );
  }

  Widget _swatches(
    List<int> colors,
    int selectedArgb,
    ValueChanged<int> onPick,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: colors.map((argb) {
        final active = argb == selectedArgb;
        return InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onPick(argb),
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: Color(argb),
              shape: BoxShape.circle,
              border: Border.all(
                color: active ? AppTheme.accent : AppTheme.borderStrong,
                width: active ? 2.4 : 1.0,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildTextFont(CutkelProject project, SelectedClipRef? sel) {
    final fonts = widget.controller.availableFonts;
    if (sel?.track == TrackKind.subtitle) {
      final st = project.subtitleStyle;
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: <Widget>[
          for (final f in fonts)
            _chip(
              f.familyName,
              st.fontFamily == f.familyName,
              () => widget.controller.updateSubtitleStyle(
                st.copyWith(fontFamily: f.familyName),
              ),
            ),
          _chip('+ Import Font', false, () async {
            final f = await widget.controller.importCustomFont();
            if (f != null) {
              widget.controller.updateSubtitleStyle(
                st.copyWith(fontFamily: f.familyName),
              );
            }
          }),
        ],
      );
    }
    if (sel?.track != TrackKind.text) return _hint('Select a text clip.');
    final c = project.textClipById(sel!.clipId);
    if (c == null) return _hint('Select a text clip.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final f in fonts)
              _chip(
                f.familyName,
                c.fontFamily == f.familyName,
                () => widget.controller.updateTextClip(
                  c.id,
                  fontFamily: f.familyName,
                ),
              ),
            _chip('+ Import Font', false, () async {
              final f = await widget.controller.importCustomFont();
              if (f != null) {
                widget.controller.updateTextClip(
                  c.id,
                  fontFamily: f.familyName,
                );
              }
            }),
          ],
        ),
        const SizedBox(height: 12),
        GlidingGlassSegmentedControl<String>(
          enableBlur: false,
          borderRadius: 8,
          segmentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          fontSize: 12,
          selectedValue:
              c.isRtl == null ? 'auto' : (c.isRtl == true ? 'rtl' : 'ltr'),
          onSelected: (mode) {
            if (mode == 'auto') {
              widget.controller.updateTextClip(c.id, clearIsRtl: true);
            } else if (mode == 'rtl') {
              widget.controller.updateTextClip(c.id, isRtl: true);
            } else {
              widget.controller.updateTextClip(c.id, isRtl: false);
            }
          },
          segments: const <GlidingSegment<String>>[
            GlidingSegment<String>(value: 'auto', label: 'Auto RTL'),
            GlidingSegment<String>(value: 'rtl', label: 'RTL'),
            GlidingSegment<String>(value: 'ltr', label: 'LTR'),
          ],
        ),
      ],
    );
  }

  Widget _buildTextAnimate(CutkelProject project, SelectedClipRef? sel) {
    if (sel?.track != TrackKind.text) {
      return _hint('Animations apply to Text overlay clips.');
    }
    final c = project.textClipById(sel!.clipId);
    if (c == null) return _hint('Select a text clip.');
    if (c.keyframes.isNotEmpty) {
      return _hint('Animations are controlled by Keyframes on this clip.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Enter',
          style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: TextAnimationType.values.map((t) {
            return _chip(
              t.label,
              c.enterAnimation == t,
              () => widget.controller.updateTextClip(c.id, enterAnimation: t),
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
          spacing: 6,
          runSpacing: 6,
          children: TextAnimationType.values.map((t) {
            return _chip(
              t.label,
              c.exitAnimation == t,
              () => widget.controller.updateTextClip(c.id, exitAnimation: t),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _slider({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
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
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
            Text(
              valueLabel,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 11,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: onChanged,
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
      ],
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return TactileScale(
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: active ? AppTheme.accent : AppTheme.elevated,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? AppTheme.accent : AppTheme.border,
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? AppTheme.onAccent : AppTheme.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _hint(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            text,
            style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
        ),
      );
}

class _MobileChromaHexDialog extends StatefulWidget {
  const _MobileChromaHexDialog({required this.initialHex});

  final String initialHex;

  @override
  State<_MobileChromaHexDialog> createState() => _MobileChromaHexDialogState();
}

class _MobileChromaHexDialogState extends State<_MobileChromaHexDialog> {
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
      content: Row(
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: previewArgb != null ? Color(previewArgb) : AppTheme.elevated,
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
