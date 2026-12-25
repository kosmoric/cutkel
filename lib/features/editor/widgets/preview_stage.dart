import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/clip_transform.dart';
import '../../../domain/models/media_asset.dart';
import '../../../domain/models/overlay_clip.dart';
import '../../../domain/models/project.dart';
import '../../../domain/models/text_clip.dart';
import '../../../domain/models/transform_keyframe.dart';
import '../../../domain/timeline/timeline_ops.dart';
import '../../../services/ffmpeg/text_overlay_rasterizer.dart';
import '../../../services/preview/preview_engine.dart';
import '../editor_controller.dart';

class PreviewStage extends StatelessWidget {
  const PreviewStage({
    super.key,
    required this.previewEngine,
    required this.controller,
    required this.editorState,
    this.compact = false,
    this.frameless = false,
    this.hideTransport = false,
  });

  final PreviewEngine previewEngine;
  final EditorSessionController controller;
  final EditorState editorState;
  final bool compact;
  final bool frameless;
  final bool hideTransport;

  @override
  Widget build(BuildContext context) {
    final project = editorState.project;
    final ratio = project.canvasRatio;

    return Container(
      color: AppTheme.background,
      child: Column(
        children: <Widget>[
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(frameless ? 0 : (compact ? 14 : 22)),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final maxW = constraints.maxWidth;
                  final maxH = constraints.maxHeight;
                  double canvasW = maxW;
                  double canvasH = maxW / ratio;
                  if (canvasH > maxH) {
                    canvasH = maxH;
                    canvasW = maxH * ratio;
                  }
                  if (canvasW < 40) canvasW = 40;
                  if (canvasH < 40) canvasH = 40;

                  return Center(
                    child: Container(
                      width: canvasW,
                      height: canvasH,
                      decoration: BoxDecoration(
                        color: AppTheme.canvasBlack,
                        borderRadius: BorderRadius.circular(frameless ? 0 : 3),
                        border: frameless
                            ? null
                            : Border.all(color: AppTheme.border, width: 1),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          previewEngine.buildVideoSurface(fit: BoxFit.contain),
                          // Empty or missing-media indicator
                          ValueListenableBuilder<PreviewVisualState>(
                            valueListenable: previewEngine.visualState,
                            builder: (context, visual, _) {
                              if (visual.isMissingMedia) {
                                return const Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        Icons.broken_image_outlined,
                                        color: AppTheme.textPrimary,
                                        size: 34,
                                      ),
                                      SizedBox(height: 8),
                                      Text(
                                        'Media file missing on disk',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }
                              if (!visual.hasContent &&
                                  project.videoClips.isEmpty) {
                                return const Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        Icons.video_library_outlined,
                                        color: AppTheme.borderStrong,
                                        size: 36,
                                      ),
                                      SizedBox(height: 8),
                                      Text(
                                        'Preview Canvas',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                          // Picture-in-Picture Overlays (draggable & resizable)
                          ValueListenableBuilder<int>(
                            valueListenable: previewEngine.playheadMs,
                            builder: (context, ms, _) {
                              final frame = TimelineOps.resolveAt(project, ms);
                              return Stack(
                                children: frame.activeOverlays.map((activeOv) {
                                  final clip = activeOv.clip;
                                  final asset = project.assetById(clip.assetId);
                                  if (asset == null) {
                                    return const SizedBox.shrink();
                                  }
                                  final selected = editorState.selection ==
                                      SelectedClipRef(
                                        track: TrackKind.overlay,
                                        clipId: clip.id,
                                      );
                                  return _InteractivePipOverlay(
                                    clip: clip,
                                    asset: asset,
                                    playheadMs: ms,
                                    previewEngine: previewEngine,
                                    canvasWidth: canvasW,
                                    canvasHeight: canvasH,
                                    selected: selected,
                                    onTap: () => controller.selectClip(
                                      SelectedClipRef(
                                        track: TrackKind.overlay,
                                        clipId: clip.id,
                                      ),
                                    ),
                                    onGestureStart: controller.beginGesture,
                                    onGestureEnd: controller.endGesture,
                                    onMoveDelta: (dx, dy) {
                                      final cur = editorState.project
                                          .overlayClipById(clip.id);
                                      if (cur == null) return;
                                      controller.updateOverlayClip(
                                        clip.id,
                                        positionX:
                                            cur.positionX + dx / canvasW,
                                        positionY:
                                            cur.positionY + dy / canvasH,
                                        recordUndo: false,
                                      );
                                    },
                                    onResizeDelta: (dx) {
                                      final cur = editorState.project
                                          .overlayClipById(clip.id);
                                      if (cur == null) return;
                                      controller.updateOverlayClip(
                                        clip.id,
                                        scale: cur.scale + (dx / canvasW) * 1.4,
                                        recordUndo: false,
                                      );
                                    },
                                  );
                                }).toList(),
                              );
                            },
                          ),
                          // Live draggable TextClip overlays (RTL/bidi + animations)
                          ValueListenableBuilder<int>(
                            valueListenable: previewEngine.playheadMs,
                            builder: (context, ms, _) {
                              final frame = TimelineOps.resolveAt(project, ms);
                              return Stack(
                                children: <Widget>[
                                  ...frame.activeSubtitles.map((sub) {
                                    final asText =
                                        project.subtitleStyle.toTextClip(sub);
                                    final selected = editorState.selection ==
                                        SelectedClipRef(
                                          track: TrackKind.subtitle,
                                          clipId: sub.id,
                                        );
                                    return _InteractiveTextOverlay(
                                      clip: asText,
                                      playheadMs: ms,
                                      canvasWidth: canvasW,
                                      canvasHeight: canvasH,
                                      selected: selected,
                                      onTap: () => controller.selectClip(
                                        SelectedClipRef(
                                          track: TrackKind.subtitle,
                                          clipId: sub.id,
                                        ),
                                      ),
                                      onDragStart: () {},
                                      onDragEnd: () {},
                                      onDragDelta: (_, _) {},
                                    );
                                  }),
                                  ...frame.activeTexts.map((clip) {
                                    final selected = editorState.selection ==
                                        SelectedClipRef(
                                          track: TrackKind.text,
                                          clipId: clip.id,
                                        );
                                    return _InteractiveTextOverlay(
                                      clip: clip,
                                      playheadMs: ms,
                                      canvasWidth: canvasW,
                                      canvasHeight: canvasH,
                                      selected: selected,
                                      onTap: () => controller.selectClip(
                                        SelectedClipRef(
                                          track: TrackKind.text,
                                          clipId: clip.id,
                                        ),
                                      ),
                                      onDragStart: controller.beginGesture,
                                      onDragEnd: controller.endGesture,
                                      onDragDelta: (dx, dy) {
                                        final current = editorState.project
                                            .textClipById(clip.id);
                                        if (current == null) return;
                                        controller.updateTextClip(
                                          clip.id,
                                          positionX:
                                              current.positionX + dx / canvasW,
                                          positionY:
                                              current.positionY + dy / canvasH,
                                          recordUndo: false,
                                        );
                                      },
                                    );
                                  }),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (!hideTransport) _buildTransportBar(project),
        ],
      ),
    );
  }

  Widget _buildTransportBar(CutkelProject project) {
    final totalMs = project.videoDurationMs;
    if (compact) {
      return Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: const BoxDecoration(
          color: AppTheme.background,
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: ValueListenableBuilder<int>(
                valueListenable: previewEngine.playheadMs,
                builder: (context, ms, _) {
                  return Text(
                    '${TimecodeFormatter.formatCompact(ms)} / ${TimecodeFormatter.formatCompact(totalMs)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  );
                },
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: previewEngine.isPlaying,
              builder: (context, playing, _) {
                return IconButton.filled(
                  tooltip: playing ? 'Pause' : 'Play',
                  style: IconButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                    foregroundColor: AppTheme.onAccent,
                    minimumSize: const Size(34, 34),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: previewEngine.togglePlayPause,
                  icon: Icon(
                    playing ? Icons.pause : Icons.play_arrow,
                    size: 19,
                  ),
                );
              },
            ),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  IconButton(
                    tooltip: 'Save snapshot PNG',
                    visualDensity: VisualDensity.compact,
                    onPressed: project.videoClips.isEmpty
                        ? null
                        : () => controller.saveSnapshotAtPlayhead(
                              previewEngine.playheadMs.value,
                            ),
                    icon: const Icon(
                      Icons.camera_alt_outlined,
                      size: 18,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  _PreviewMuteButton(previewEngine: previewEngine),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: <Widget>[
          ValueListenableBuilder<int>(
            valueListenable: previewEngine.playheadMs,
            builder: (context, ms, _) {
              return Text(
                '${TimecodeFormatter.formatTimecode(ms)} / ${TimecodeFormatter.formatTimecode(totalMs)}',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              );
            },
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Jump to start',
            visualDensity: VisualDensity.compact,
            onPressed: () => previewEngine.seekTo(0, exact: true),
            icon: const Icon(
              Icons.skip_previous_outlined,
              size: 20,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(width: 6),
          ValueListenableBuilder<bool>(
            valueListenable: previewEngine.isPlaying,
            builder: (context, playing, _) {
              return IconButton.filled(
                tooltip: playing ? 'Pause (Space)' : 'Play (Space)',
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.accent,
                  foregroundColor: AppTheme.onAccent,
                  minimumSize: const Size(34, 34),
                  padding: EdgeInsets.zero,
                ),
                onPressed: previewEngine.togglePlayPause,
                icon: Icon(
                  playing ? Icons.pause : Icons.play_arrow,
                  size: 19,
                ),
              );
            },
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Jump to end',
            visualDensity: VisualDensity.compact,
            onPressed: () => previewEngine.seekTo(totalMs, exact: true),
            icon: const Icon(
              Icons.skip_next_outlined,
              size: 20,
              color: AppTheme.textPrimary,
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Save snapshot PNG',
            visualDensity: VisualDensity.compact,
            onPressed: project.videoClips.isEmpty
                ? null
                : () => controller
                    .saveSnapshotAtPlayhead(previewEngine.playheadMs.value),
            icon: const Icon(
              Icons.camera_alt_outlined,
              size: 18,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(width: 4),
          _PreviewMuteButton(previewEngine: previewEngine),
        ],
      ),
    );
  }
}

class _PreviewMuteButton extends StatefulWidget {
  const _PreviewMuteButton({required this.previewEngine});

  final PreviewEngine previewEngine;

  @override
  State<_PreviewMuteButton> createState() => _PreviewMuteButtonState();
}

class _PreviewMuteButtonState extends State<_PreviewMuteButton> {
  @override
  Widget build(BuildContext context) {
    final muted = widget.previewEngine.previewMuted;
    return IconButton(
      tooltip: muted ? 'Unmute preview output' : 'Mute preview output',
      visualDensity: VisualDensity.compact,
      onPressed: () {
        setState(() {
          widget.previewEngine.setPreviewMuted(!muted);
        });
      },
      icon: Icon(
        muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
        size: 18,
        color: muted ? AppTheme.textPrimary : AppTheme.textSecondary,
      ),
    );
  }
}

class _NormalizedCropClipper extends CustomClipper<Rect> {
  const _NormalizedCropClipper(this.transform);
  final ClipTransform transform;

  @override
  Rect getClip(Size size) {
    final l = size.width * transform.cropLeft;
    final t = size.height * transform.cropTop;
    final r = size.width * (1.0 - transform.cropRight);
    final b = size.height * (1.0 - transform.cropBottom);
    return Rect.fromLTRB(l, t, r > l ? r : l + 1, b > t ? b : t + 1);
  }

  @override
  bool shouldReclip(covariant _NormalizedCropClipper oldClipper) =>
      oldClipper.transform != transform;
}

class _InteractivePipOverlay extends StatelessWidget {
  const _InteractivePipOverlay({
    required this.clip,
    required this.asset,
    required this.playheadMs,
    required this.previewEngine,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.selected,
    required this.onTap,
    required this.onGestureStart,
    required this.onGestureEnd,
    required this.onMoveDelta,
    required this.onResizeDelta,
  });

  final OverlayClip clip;
  final MediaAsset asset;
  final int playheadMs;
  final PreviewEngine previewEngine;
  final double canvasWidth;
  final double canvasHeight;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onGestureStart;
  final VoidCallback onGestureEnd;
  final void Function(double dx, double dy) onMoveDelta;
  final void Function(double dx) onResizeDelta;

  @override
  Widget build(BuildContext context) {
    final localMs =
        (playheadMs - clip.timelineStartMs).clamp(0, clip.timelineDurationMs);
    final kf = KeyframeEvaluator.evaluate(
      clip.keyframes,
      localMs,
      fallback: EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: 0.0,
        opacity: clip.opacity,
      ),
    );
    final effectivePosX = clip.keyframes.isNotEmpty ? kf.positionX : clip.positionX;
    final effectivePosY = clip.keyframes.isNotEmpty ? kf.positionY : clip.positionY;
    final effectiveScale =
        (clip.scale * (clip.keyframes.isNotEmpty ? kf.scale : 1.0))
            .clamp(0.08, 2.0);
    final effectiveOpacity =
        (clip.keyframes.isNotEmpty ? kf.opacity : clip.opacity).clamp(0.0, 1.0);
    final totalRotDeg =
        clip.transform.totalRotationDeg + (clip.keyframes.isNotEmpty ? kf.rotationDeg : 0.0);

    final pipW = (canvasWidth * effectiveScale).clamp(24.0, canvasWidth * 1.5);
    final aspect = (asset.width != null &&
            asset.height != null &&
            asset.height! > 0)
        ? asset.width! / asset.height!
        : (16 / 9);
    final pipH = (pipW / aspect).clamp(18.0, canvasHeight * 1.5);
    final left = (effectivePosX * canvasWidth) - (pipW / 2);
    final top = (effectivePosY * canvasHeight) - (pipH / 2);

    Widget media = asset.type == MediaAssetType.image
        ? Image.file(
            File(asset.path),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : previewEngine.buildOverlayVideoSurface(clip.id, fit: BoxFit.contain);

    if (clip.transform.hasCrop) {
      media = ClipRect(
        clipper: _NormalizedCropClipper(clip.transform),
        child: media,
      );
    }
    if (clip.transform.flipHorizontal || clip.transform.flipVertical) {
      media = Transform.scale(
        scaleX: clip.transform.flipHorizontal ? -1.0 : 1.0,
        scaleY: clip.transform.flipVertical ? -1.0 : 1.0,
        child: media,
      );
    }
    if (!clip.colorAdjustments.isNeutral) {
      media = ColorFiltered(
        colorFilter: ColorFilter.matrix(clip.colorAdjustments.toColorMatrix()),
        child: media,
      );
    }
    if (totalRotDeg.abs() >= 0.05) {
      media = Transform.rotate(
        angle: totalRotDeg * math.pi / 180.0,
        child: media,
      );
    }

    return Positioned(
      left: left,
      top: top,
      width: pipW,
      height: pipH,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              onTap: onTap,
              onPanStart: (_) {
                onTap();
                onGestureStart();
              },
              onPanUpdate: (d) => onMoveDelta(d.delta.dx, d.delta.dy),
              onPanEnd: (_) => onGestureEnd(),
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: Container(
                  decoration: BoxDecoration(
                    border: selected
                        ? Border.all(color: AppTheme.accent, width: 1.5)
                        : null,
                  ),
                  child: Opacity(
                    opacity: effectiveOpacity,
                    child: media,
                  ),
                ),
              ),
            ),
          ),
          if (selected)
            Positioned(
              right: -6,
              bottom: -6,
              child: GestureDetector(
                onPanStart: (_) => onGestureStart(),
                onPanUpdate: (d) => onResizeDelta(d.delta.dx),
                onPanEnd: (_) => onGestureEnd(),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeUpLeftDownRight,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: AppTheme.accent,
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(color: AppTheme.background, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InteractiveTextOverlay extends StatelessWidget {
  const _InteractiveTextOverlay({
    required this.clip,
    required this.playheadMs,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.selected,
    required this.onTap,
    required this.onDragStart,
    required this.onDragEnd,
    required this.onDragDelta,
  });

  final TextClip clip;
  final int playheadMs;
  final double canvasWidth;
  final double canvasHeight;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDragStart;
  final VoidCallback onDragEnd;
  final void Function(double dx, double dy) onDragDelta;

  @override
  Widget build(BuildContext context) {
    final localMs =
        (playheadMs - clip.timelineStartMs).clamp(0, clip.durationMs);
    final hasKfs = clip.keyframes.isNotEmpty;
    final kf = KeyframeEvaluator.evaluate(
      clip.keyframes,
      localMs,
      fallback: EvaluatedTransform(
        scale: 1.0,
        positionX: clip.positionX,
        positionY: clip.positionY,
        rotationDeg: 0.0,
        opacity: 1.0,
      ),
    );

    final posX = hasKfs ? kf.positionX : clip.positionX;
    final anim = clip.evaluateAnimation(localMs);
    final posY =
        (hasKfs ? kf.positionY : clip.positionY) + (hasKfs ? 0.0 : anim.offsetYFraction);
    final scale =
        ((hasKfs ? kf.scale : 1.0) * (hasKfs ? 1.0 : anim.scale)).clamp(0.1, 4.0);
    final rotRad = hasKfs ? kf.rotationDeg * math.pi / 180.0 : 0.0;
    final opacity =
        ((hasKfs ? kf.opacity : 1.0) * (hasKfs ? 1.0 : anim.opacity)).clamp(0.0, 1.0);

    final fontSize =
        TextOverlayStyleHelper.fontSizeForHeight(clip, canvasHeight);
    final padding = TextOverlayStyleHelper.boxPaddingForFont(fontSize);
    final radius = TextOverlayStyleHelper.boxRadiusForFont(fontSize);
    final align = TextOverlayStyleHelper.toTextAlign(clip.alignment);
    final direction = TextOverlayStyleHelper.toTextDirection(clip);
    final strokeW = TextOverlayStyleHelper.strokeWidthForFont(clip, fontSize);

    final textWidget = strokeW > 0.01
        ? Stack(
            children: <Widget>[
              Text(
                clip.text,
                textAlign: align,
                textDirection: direction,
                style: TextOverlayStyleHelper.buildStrokeStyle(clip, fontSize),
              ),
              Text(
                clip.text,
                textAlign: align,
                textDirection: direction,
                style: TextOverlayStyleHelper.buildFillStyle(clip, fontSize),
              ),
            ],
          )
        : Text(
            clip.text,
            textAlign: align,
            textDirection: direction,
            style: TextOverlayStyleHelper.buildFillStyle(clip, fontSize),
          );

    return Align(
      alignment: Alignment((posX * 2) - 1, (posY * 2) - 1),
      child: Opacity(
        opacity: opacity,
        child: Transform.rotate(
          angle: rotRad,
          child: Transform.scale(
            scale: scale,
            child: GestureDetector(
              onTap: onTap,
              onPanStart: (_) {
                onTap();
                onDragStart();
              },
              onPanUpdate: (d) => onDragDelta(d.delta.dx, d.delta.dy),
              onPanEnd: (_) => onDragEnd(),
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: canvasWidth * 0.88),
                  child: Container(
                    padding: padding,
                    decoration: BoxDecoration(
                      color: clip.hasBackgroundBox
                          ? Color(clip.boxColorArgb).withValues(
                              alpha: clip.boxOpacity.clamp(0.0, 1.0),
                            )
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(radius),
                      border: selected
                          ? Border.all(color: AppTheme.accent, width: 1.5)
                          : null,
                    ),
                    child: textWidget,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
