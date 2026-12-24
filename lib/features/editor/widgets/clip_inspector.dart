import 'package:material_ui/material_ui.dart';

import '../../../core/constants/editor_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/audio_clip.dart';
import '../../../domain/models/clip_transition.dart';
import '../../../domain/models/color_adjustments.dart';
import '../../../domain/models/media_asset.dart';
import '../../../domain/models/overlay_clip.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/models/video_clip.dart';
import '../editor_controller.dart';

class ClipInspectorPanel extends StatefulWidget {
  const ClipInspectorPanel({
    super.key,
    required this.controller,
    required this.editorState,
  });

  final EditorSessionController controller;
  final EditorState editorState;

  @override
  State<ClipInspectorPanel> createState() => _ClipInspectorPanelState();
}

class _ClipInspectorPanelState extends State<ClipInspectorPanel> {
  final TextEditingController _textCtrl = TextEditingController();
  String? _boundTextClipId;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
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
      }
    }

    return Container(
      width: 296,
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
                Text(
                  headerTitle,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                if (sel != null)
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
    final dims = project.aspectRatio.exportDimensions(1080);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _kv('Project', project.name),
        _kv(
          'Aspect Ratio',
          '${project.aspectRatio.label} (${dims.width}×${dims.height})',
        ),
        _kv('Duration', TimecodeFormatter.formatTimecode(project.videoDurationMs)),
        _kv('Video Clips', '${project.videoClips.length}'),
        _kv('PiP Overlays', '${project.overlayClips.length}'),
        _kv('Text Overlays', '${project.textClips.length}'),
        _kv('Audio Clips', '${project.audioClips.length}'),
        const SizedBox(height: 18),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 14),
        _sectionLabel('SHORTCUTS'),
        const SizedBox(height: 10),
        _shortcutRow('Space', 'Play / Pause'),
        _shortcutRow('S / Ctrl+B', 'Split at playhead'),
        _shortcutRow('Delete', 'Delete selected clip'),
        _shortcutRow('M', 'Mute selected clip'),
        _shortcutRow('Ctrl+Z / Y', 'Undo / Redo'),
        _shortcutRow('Ctrl+±', 'Zoom timeline'),
        _shortcutRow('← / →', 'Nudge playhead'),
      ],
    );
  }

  Widget _buildVideoInspector({
    required VideoClip clip,
    required MediaAsset? asset,
    required int index,
    required int totalCount,
  }) {
    final isImage = asset?.type == MediaAssetType.image;
    final hasNextClip = index < totalCount - 1;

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
        const SizedBox(height: 18),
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
          const SizedBox(height: 18),
          _sectionLabel('SPEED (${_fmtSpeed(clip.clampedSpeed)}x)'),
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
          const SizedBox(height: 18),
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
            ),
        ],
        const SizedBox(height: 18),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 16),
        // Basic Color Adjustments (Brightness, Contrast, Saturation, Exposure)
        _buildColorSection(
          adjustments: clip.colorAdjustments,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateVideoClip(
            clip.id,
            colorAdjustments: next,
            recordUndo: recordUndo,
          ),
        ),
        if (hasNextClip) ...<Widget>[
          const SizedBox(height: 16),
          const Divider(color: AppTheme.border),
          const SizedBox(height: 16),
          _buildTransitionSection(clip),
        ],
        const SizedBox(height: 18),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 16),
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
        Text(
          'Drag on preview to move · drag corner to resize',
          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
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
        _sectionLabel('SCALE (${(clip.scale * 100).round()}%)'),
        Slider(
          value: clip.scale.clamp(0.1, 1.0),
          min: 0.1,
          max: 1.0,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateOverlayClip(
            clip.id,
            scale: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        _sectionLabel('OPACITY (${(clip.opacity * 100).round()}%)'),
        Slider(
          value: clip.opacity.clamp(0.0, 1.0),
          min: 0.0,
          max: 1.0,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateOverlayClip(
            clip.id,
            opacity: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        _sectionLabel('X: ${(clip.positionX * 100).round()}%'),
        Slider(
          value: clip.positionX.clamp(0.05, 0.95),
          min: 0.05,
          max: 0.95,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateOverlayClip(
            clip.id,
            positionX: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        _sectionLabel('Y: ${(clip.positionY * 100).round()}%'),
        Slider(
          value: clip.positionY.clamp(0.05, 0.95),
          min: 0.05,
          max: 0.95,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateOverlayClip(
            clip.id,
            positionY: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        const SizedBox(height: 12),
        const Divider(color: AppTheme.border),
        const SizedBox(height: 16),
        _buildColorSection(
          adjustments: clip.colorAdjustments,
          onChanged: (next, {required bool recordUndo}) =>
              widget.controller.updateOverlayClip(
            clip.id,
            colorAdjustments: next,
            recordUndo: recordUndo,
          ),
        ),
      ],
    );
  }

  Widget _buildColorSection({
    required ColorAdjustments adjustments,
    required void Function(ColorAdjustments next, {required bool recordUndo})
        onChanged,
  }) {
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
              child: const Text('Reset', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _labeledSlider(
          label: 'Brightness',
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
          label: 'Contrast',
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
          label: 'Saturation',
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
          label: 'Exposure',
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
        const SizedBox(height: 18),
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
      _textCtrl.text = clip.text;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionLabel('TEXT CONTENT'),
        const SizedBox(height: 7),
        TextField(
          controller: _textCtrl,
          minLines: 2,
          maxLines: 4,
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            text: v,
            recordUndo: false,
          ),
        ),
        const SizedBox(height: 16),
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
        const SizedBox(height: 16),
        _sectionLabel('TEXT COLOR'),
        const SizedBox(height: 7),
        _colorSwatches(
          EditorConstants.textColorSwatches,
          clip.textColorArgb,
          (argb) =>
              widget.controller.updateTextClip(clip.id, textColorArgb: argb),
        ),
        const SizedBox(height: 14),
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
        const SizedBox(height: 12),
        _sectionLabel('X: ${(clip.positionX * 100).round()}%'),
        Slider(
          value: clip.positionX.clamp(0.05, 0.95),
          min: 0.05,
          max: 0.95,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            positionX: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
        _sectionLabel('Y: ${(clip.positionY * 100).round()}%'),
        Slider(
          value: clip.positionY.clamp(0.05, 0.95),
          min: 0.05,
          max: 0.95,
          onChangeStart: (_) => widget.controller.beginGesture(),
          onChanged: (v) => widget.controller.updateTextClip(
            clip.id,
            positionY: v,
            recordUndo: false,
          ),
          onChangeEnd: (_) => widget.controller.endGesture(),
        ),
      ],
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
