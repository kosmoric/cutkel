import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/clip_transition.dart';
import 'package:cutkel/domain/models/color_adjustments.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ColorAdjustments generates matrix, FFmpeg filters, and round-trips', () {
    expect(ColorAdjustments.neutral.isNeutral, isTrue);
    expect(ColorAdjustments.neutral.toFfmpegFilter(), isEmpty);

    const adj = ColorAdjustments(
      brightness: 0.15,
      contrast: 1.25,
      saturation: 0.0,
      exposure: -0.5,
    );
    expect(adj.isNeutral, isFalse);
    expect(adj.toColorMatrix().length, 20);
    final filter = adj.toFfmpegFilter();
    expect(filter, contains('eq=brightness=0.15:contrast=1.25:saturation=0'));
    expect(filter, contains('exposure=exposure=-0.5'));

    final decoded = ColorAdjustments.fromJson(adj.toJson());
    expect(decoded, adj);
  });

  test('Transitions overlap adjacent clip slots and clamp to half clip length', () {
    const c1 = VideoClip(
      id: 'v1',
      assetId: 'a1',
      sourceInMs: 0,
      sourceOutMs: 4000,
      transitionOut: ClipTransition(
        type: TransitionType.crossfade,
        durationMs: 1000,
      ),
    );
    const c2 = VideoClip(
      id: 'v2',
      assetId: 'a1',
      sourceInMs: 0,
      sourceOutMs: 1200,
    );
    final slots = TimelineOps.computeVideoSlots(const <VideoClip>[c1, c2]);
    // Max allowed = min(4000, 1200) ~/ 2 = 600ms
    expect(slots[0].outgoingTransitionMs, 600);
    expect(slots[0].timelineEndMs, 4000);
    expect(slots[1].timelineStartMs, 3400);
    expect(slots[1].timelineEndMs, 4600);

    final project = const CutkelProject(
      id: 'p1',
      name: 'Trans',
      createdAtMs: 1,
      updatedAtMs: 1,
      videoClips: <VideoClip>[c1, c2],
    );
    expect(project.videoDurationMs, 4600);

    final mid = TimelineOps.resolveAt(project, 3700);
    expect(mid.activeTransition, isNotNull);
    expect(mid.activeTransition!.type, TransitionType.crossfade);
    expect(mid.activeTransition!.progress, closeTo(0.5, 0.01));
  });

  test('OverlayClip splits, trims, deletes, and renders in FFmpeg plan', () {
    const project = CutkelProject(
      id: 'p2',
      name: 'PiP',
      createdAtMs: 1,
      updatedAtMs: 1,
      assets: <MediaAsset>[
        MediaAsset(
          id: 'main',
          type: MediaAssetType.video,
          path: r'C:\media\main.mp4',
          displayName: 'main.mp4',
          durationMs: 6000,
          hasAudio: true,
        ),
        MediaAsset(
          id: 'pip_asset',
          type: MediaAssetType.video,
          path: r'C:\media\pip.mp4',
          displayName: 'pip.mp4',
          durationMs: 5000,
        ),
      ],
      videoClips: <VideoClip>[
        VideoClip(
          id: 'vc1',
          assetId: 'main',
          sourceInMs: 0,
          sourceOutMs: 6000,
          colorAdjustments: ColorAdjustments(contrast: 1.2),
          transitionOut: ClipTransition(
            type: TransitionType.fadeToBlack,
            durationMs: 500,
          ),
        ),
        VideoClip(
          id: 'vc2',
          assetId: 'main',
          sourceInMs: 0,
          sourceOutMs: 4000,
        ),
      ],
      overlayClips: <OverlayClip>[
        OverlayClip(
          id: 'ov1',
          assetId: 'pip_asset',
          timelineStartMs: 1000,
          sourceInMs: 0,
          sourceOutMs: 4000,
          scale: 0.35,
          opacity: 0.7,
          colorAdjustments: ColorAdjustments(saturation: 0.0),
        ),
      ],
    );

    final plan = FfmpegFiltergraphBuilder.build(
      project: project,
      settings: const ExportSettings(
        resolution: ExportResolution.hd720,
        fps: 30,
      ),
    );
    expect(plan.totalDurationMs, 9500);
    final script = plan.filterComplexScript;
    expect(script, contains('settb=AVTB'));
    expect(script, contains('xfade=transition=fadeblack:duration=0.500:offset=5.500'));
    expect(script, contains('acrossfade=d=0.500'));
    expect(script, contains('eq=brightness=0:contrast=1.2:saturation=1'));
    expect(script, contains('colorchannelmixer=aa=0.7'));
    expect(script, contains('eof_action=pass'));

    // Split overlay
    final split = TimelineOps.splitAtPlayhead(
      project: project,
      playheadMs: 2500,
      newClipId: 'ov2',
      selected: const SelectedClipRef(track: TrackKind.overlay, clipId: 'ov1'),
    );
    expect(split, isNotNull);
    expect(split!.project.overlayClips.length, 2);

    // Delete overlay
    final deleted = TimelineOps.deleteClip(
      project: split.project,
      target: const SelectedClipRef(track: TrackKind.overlay, clipId: 'ov2'),
    );
    expect(deleted.overlayClips.length, 1);
  });
}
