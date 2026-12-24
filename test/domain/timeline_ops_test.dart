import 'package:cutkel/core/utils/atempo_chain.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/domain/timeline/undo_stack.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildAtempoChain', () {
    test('keeps values within [0.5, 2.0] as single stage', () {
      expect(buildAtempoChain(0.5), 'atempo=0.5');
      expect(buildAtempoChain(1.0), 'atempo=1');
      expect(buildAtempoChain(1.5), 'atempo=1.5');
      expect(buildAtempoChain(2.0), 'atempo=2');
    });

    test('chains stages for extreme speeds 0.25x and 4.0x', () {
      expect(buildAtempoChain(0.25), 'atempo=0.5,atempo=0.5');
      expect(buildAtempoChain(4.0), 'atempo=2,atempo=2');
    });

    test('every emitted stage stays strictly inside [0.5, 2.0]', () {
      for (final speed in <double>[0.25, 0.3, 0.37, 0.75, 2.3, 3.0, 4.0]) {
        final chain = buildAtempoChain(speed);
        for (final stage in chain.split(',')) {
          final v = double.parse(stage.replaceFirst('atempo=', ''));
          expect(v, greaterThanOrEqualTo(0.5));
          expect(v, lessThanOrEqualTo(2.0));
        }
      }
    });
  });

  group('TimelineOps', () {
    late CutkelProject project;

    setUp(() {
      project = const CutkelProject(
        id: 'p1',
        name: 'Test',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: r'C:\media\one.mp4',
            displayName: 'one.mp4',
            durationMs: 10000,
            hasAudio: true,
          ),
          MediaAsset(
            id: 'a2',
            type: MediaAssetType.image,
            path: r'C:\media\still.png',
            displayName: 'still.png',
            durationMs: 5000,
          ),
          MediaAsset(
            id: 'aud1',
            type: MediaAssetType.audio,
            path: r'C:\media\vo.wav',
            displayName: 'vo.wav',
            durationMs: 8000,
            hasAudio: true,
          ),
        ],
        videoClips: <VideoClip>[
          VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 10000),
          VideoClip(id: 'v2', assetId: 'a2', sourceInMs: 0, sourceOutMs: 5000),
        ],
        audioClips: <AudioClip>[
          AudioClip(
            id: 'au1',
            assetId: 'aud1',
            timelineStartMs: 2000,
            sourceInMs: 0,
            sourceOutMs: 8000,
          ),
        ],
        textClips: <TextClip>[
          TextClip(
            id: 't1',
            timelineStartMs: 1000,
            durationMs: 4000,
            text: 'Hello Cutkel',
          ),
        ],
      );
    });

    test('computes sequential video slots and speed-adjusted duration', () {
      final faster = project.copyWith(
        videoClips: <VideoClip>[
          project.videoClips.first.copyWith(speed: 2.0),
          project.videoClips.last,
        ],
      );
      final slots = TimelineOps.computeVideoSlots(faster.videoClips);
      expect(slots[0].timelineStartMs, 0);
      expect(slots[0].timelineEndMs, 5000);
      expect(slots[1].timelineStartMs, 5000);
      expect(slots[1].timelineEndMs, 10000);
      expect(faster.videoDurationMs, 10000);
    });

    test('splits video clip accurately honoring speed factor', () {
      final sped = project.copyWith(
        videoClips: <VideoClip>[
          project.videoClips.first.copyWith(speed: 2.0),
        ],
      );
      final res = TimelineOps.splitAtPlayhead(
        project: sped,
        playheadMs: 2000,
        newClipId: 'v1b',
      );
      expect(res, isNotNull);
      expect(res!.project.videoClips.length, 2);
      expect(res.project.videoClips[0].sourceOutMs, 4000);
      expect(res.project.videoClips[1].sourceInMs, 4000);
      expect(res.project.videoClips[1].sourceOutMs, 10000);
      expect(res.newSelection.clipId, 'v1b');
    });

    test('reorders clips without losing duration', () {
      final reordered = TimelineOps.reorderVideoClip(
        project: project,
        oldIndex: 0,
        newIndex: 1,
      );
      expect(reordered.videoClips.map((c) => c.id), <String>['v2', 'v1']);
      expect(reordered.videoDurationMs, project.videoDurationMs);
    });

    test('trims video clip respecting minimum span and asset bounds', () {
      final trimmed = TimelineOps.trimVideoClip(
        project: project,
        clipId: 'v1',
        newSourceInMs: 2000,
      );
      expect(trimmed.videoClips.first.sourceInMs, 2000);
      expect(trimmed.videoClips.first.timelineDurationMs, 8000);

      final clamped = TimelineOps.trimVideoClip(
        project: trimmed,
        clipId: 'v1',
        newSourceOutMs: 999999,
      );
      expect(clamped.videoClips.first.sourceOutMs, 10000);
    });

    test('resolves active video, audio, and text clips at timestamp', () {
      final frame = TimelineOps.resolveAt(project, 3000);
      expect(frame.videoSlot?.clip.id, 'v1');
      expect(frame.videoSourceTimeMs, 3000);
      expect(frame.activeTexts.map((t) => t.id), <String>['t1']);
      expect(frame.activeAudio.map((a) => a.clip.id), <String>['au1']);
      expect(frame.activeAudio.first.sourceTimeMs, 1000);
    });

    test('UndoStack caps history and restores snapshots', () {
      final stack = UndoStack(maxStates: 2);
      final p1 = project.copyWith(name: 'One');
      final p2 = project.copyWith(name: 'Two');
      final p3 = project.copyWith(name: 'Three');
      stack.push(p1);
      stack.push(p2);
      stack.push(p3);
      expect(stack.undoCount, 2);

      final u1 = stack.undo(project.copyWith(name: 'Four'));
      expect(u1?.name, 'Three');
      final u2 = stack.undo(u1!);
      expect(u2?.name, 'Two');
      expect(stack.undo(u2!), isNull);
      expect(stack.redo(u2)?.name, 'Three');
    });
  });
}
