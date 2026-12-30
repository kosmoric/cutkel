import 'package:cutkel/core/constants/editor_constants.dart';
import 'package:cutkel/core/l10n/app_localizations.dart';
import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/clip_transition.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/models/visual_effects.dart';
import 'package:cutkel/features/editor/editor_controller.dart';
import 'package:cutkel/features/timeline/timeline_panel.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/fonts/font_manager_service.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/preview/media_kit_preview_engine.dart';
import 'package:cutkel/services/preview/preview_engine.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('v1.8.1 Preview Clock Accuracy (1.0x from frame 0)', () {
    test('microsecond wall-clock anchor has zero truncation drift across 60/120/144/240Hz', () {
      const durationMs = 27210;
      for (final frameUs in <int>[16667, 8333, 6944, 4167]) {
        const anchorElapsed = Duration(milliseconds: 100);
        const anchorTimelineMs = 810;

        // Simulate 5.0 real seconds of frame ticks.
        final ticks = (5000000 / frameUs).round();
        var currentMs = anchorTimelineMs;
        for (var i = 1; i <= ticks; i++) {
          final elapsed = anchorElapsed + Duration(microseconds: i * frameUs);
          final next = MediaKitPreviewEngine.computeAnchoredTimelineMs(
            anchorTimelineMs: anchorTimelineMs,
            anchorElapsed: anchorElapsed,
            currentElapsed: elapsed,
            durationMs: durationMs,
          );
          expect(next, greaterThanOrEqualTo(currentMs));
          currentMs = next;
        }

        // Exact 1.00x playback: 00:00.81 + 5.00s == 00:05.81 (NOT 00:04.51!).
        final expectedMs = anchorTimelineMs + ((ticks * frameUs) / 1000.0).round();
        expect(
          (currentMs - expectedMs).abs(),
          lessThanOrEqualTo(1),
          reason: 'Frame interval ${frameUs}us drifted from 1.0x clock',
        );
      }
    });

    test('clamps cleanly at durationMs without overshooting', () {
      final result = MediaKitPreviewEngine.computeAnchoredTimelineMs(
        anchorTimelineMs: 26000,
        anchorElapsed: const Duration(seconds: 2),
        currentElapsed: const Duration(seconds: 5),
        durationMs: 27210,
      );
      expect(result, 27210);
    });
  });

  group('v1.8.1 Drift-Correction Hysteresis & Zero Backward Re-Seeks', () {
    test('constant 1x playback never micro-seeks during normal 200-850ms drift', () {
      for (final drift in <int>[0, 120, 280, 350, 500, 850]) {
        expect(
          MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
            forceSeek: false,
            clipChanged: false,
            isPlaying: true,
            isRamped: false,
            driftMs: drift,
            msSincePlayStart: 18000,
            msSinceLastSeek: 18000,
          ),
          isFalse,
          reason: 'Constant 1x playback should not seek for ${drift}ms drift',
        );
      }

      // Only genuine major desync (> 900ms) triggers correction after cooldown.
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: false,
          clipChanged: false,
          isPlaying: true,
          isRamped: false,
          driftMs: 950,
          msSincePlayStart: 18000,
          msSinceLastSeek: 18000,
        ),
        isTrue,
      );
    });

    test('startup grace and cooldown suppress seek-flush feedback loops', () {
      // During first 900ms of startup, even large lag must not spam seek().
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: false,
          clipChanged: false,
          isPlaying: true,
          isRamped: false,
          driftMs: 1400,
          msSincePlayStart: 500,
          msSinceLastSeek: 5000,
        ),
        isFalse,
      );

      // Within 1800ms cooldown after a previous seek, suppress repeat seeks.
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: false,
          clipChanged: false,
          isPlaying: true,
          isRamped: false,
          driftMs: 1200,
          msSincePlayStart: 5000,
          msSinceLastSeek: 1200,
        ),
        isFalse,
      );

      // Speed-ramped clips allow tighter tracking (> 450ms) once past 450ms grace & 600ms cooldown.
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: false,
          clipChanged: false,
          isPlaying: true,
          isRamped: true,
          driftMs: 500,
          msSincePlayStart: 1200,
          msSinceLastSeek: 700,
        ),
        isTrue,
      );
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: false,
          clipChanged: false,
          isPlaying: true,
          isRamped: true,
          driftMs: 500,
          msSincePlayStart: 1200,
          msSinceLastSeek: 300,
        ),
        isFalse,
      );
    });

    test('skips redundant seek on instant Play kickoff when already parked on frame', () {
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: true,
          clipChanged: false,
          isPlaying: true,
          isRamped: false,
          driftMs: 10,
          msSincePlayStart: 0,
          msSinceLastSeek: 0,
          isCompleted: false,
        ),
        isFalse,
      );

      // Must still seek when clip completed (EOF), clip changed, or parked elsewhere.
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: true,
          clipChanged: false,
          isPlaying: true,
          isRamped: false,
          driftMs: 10,
          msSincePlayStart: 0,
          msSinceLastSeek: 0,
          isCompleted: true,
        ),
        isTrue,
      );
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: true,
          clipChanged: false,
          isPlaying: true,
          isRamped: false,
          driftMs: 150,
          msSincePlayStart: 0,
          msSinceLastSeek: 0,
        ),
        isTrue,
      );
      expect(
        MediaKitPreviewEngine.shouldCorrectPlaybackDrift(
          forceSeek: false,
          clipChanged: true,
          isPlaying: true,
          isRamped: false,
          driftMs: 0,
          msSincePlayStart: 0,
          msSinceLastSeek: 0,
        ),
        isTrue,
      );
    });
  });

  group('v1.8.1 End-of-Playback Outro-Frame Hold & Visual State Equality', () {
    test('clampVideoSeekSourceMs leaves 1-frame safety margin before strict EOF', () {
      // Reaching 27.21s clamps to 27.17s (final decodable outro frame, NOT 0).
      expect(
        MediaKitPreviewEngine.clampVideoSeekSourceMs(
          targetSourceMs: 27210,
          minSourceMs: 0,
          maxSourceMs: 27210,
        ),
        27170,
      );

      // Trimmed clip [5000..10000] clamps cleanly to 9960 at clip end.
      expect(
        MediaKitPreviewEngine.clampVideoSeekSourceMs(
          targetSourceMs: 10000,
          minSourceMs: 5000,
          maxSourceMs: 10000,
        ),
        9960,
      );

      // Mid-clip seek passes through unchanged.
      expect(
        MediaKitPreviewEngine.clampVideoSeekSourceMs(
          targetSourceMs: 14200,
          minSourceMs: 0,
          maxSourceMs: 27210,
        ),
        14200,
      );

      // Ultra-short clip shorter than margin safely returns minSourceMs.
      expect(
        MediaKitPreviewEngine.clampVideoSeekSourceMs(
          targetSourceMs: 5020,
          minSourceMs: 5000,
          maxSourceMs: 5030,
        ),
        5000,
      );
    });

    test('PreviewVisualState & EvaluatedTransform compare equal on unchanged steady frames', () {
      const a = PreviewVisualState(
        hasContent: true,
        activeSlotIndex: 0,
        evaluatedTransform: EvaluatedTransform(scale: 1.0, positionX: 0.5, positionY: 0.5),
      );
      const b = PreviewVisualState(
        hasContent: true,
        activeSlotIndex: 0,
        evaluatedTransform: EvaluatedTransform(scale: 1.0, positionX: 0.5, positionY: 0.5),
      );
      const c = PreviewVisualState(
        hasContent: true,
        activeSlotIndex: 0,
        visualEffects: VisualEffects(blurAmount: 0.3),
        evaluatedTransform: EvaluatedTransform(scale: 1.0, positionX: 0.5, positionY: 0.5),
      );
      const d = PreviewVisualState(
        hasContent: true,
        activeSlotIndex: 0,
        transitionType: TransitionType.crossfade,
        transitionProgress: 0.4,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a, isNot(equals(d)));
    });
  });

  group('v1.8.1 Smooth Continuous Desktop Timeline Follow-Scrolling', () {
    test('computeSmoothFollowScrollOffset glides continuously without page jumps', () {
      const viewportW = 1000.0;
      const maxScroll = 1400.0;

      // Inside comfort zone [120..720]: no scroll.
      expect(
        TimelinePanel.computeSmoothFollowScrollOffset(
          playheadPx: 400.0,
          currentOffset: 0.0,
          viewportWidth: viewportW,
          maxScrollExtent: maxScroll,
        ),
        isNull,
      );

      // Crossing 72% anchor (720px) during continuous playback: tracks smoothly pixel-for-pixel.
      var offset = 0.0;
      for (var px = 720.0; px <= 1800.0; px += 2.0) {
        final next = TimelinePanel.computeSmoothFollowScrollOffset(
          playheadPx: px,
          currentOffset: offset,
          viewportWidth: viewportW,
          maxScrollExtent: maxScroll,
        );
        if (next != null) {
          final delta = next - offset;
          expect(delta, greaterThan(0.0));
          expect(delta, lessThanOrEqualTo(4.0), reason: 'No abrupt page jump!');
          offset = next;
        }
      }
      expect(offset, closeTo(1080.0, 2.0));

      // Looping back from end to 00:00 eases gently across frames instead of single-frame snap.
      final firstLoopStep = TimelinePanel.computeSmoothFollowScrollOffset(
        playheadPx: 0.0,
        currentOffset: offset,
        viewportWidth: viewportW,
        maxScrollExtent: maxScroll,
      );
      expect(firstLoopStep, isNotNull);
      expect(firstLoopStep!, lessThan(offset));
      expect(firstLoopStep, greaterThan(offset * 0.7), reason: 'Must ease smoothly, not jump to 0 in 1 frame');
    });

    testWidgets('TimelinePanel smoothly follow-scrolls during desktop playback and yields to manual scroll',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 420);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const project = CutkelProject(
        id: 'p_scroll_test',
        name: 'Timeline Smooth Follow',
        createdAtMs: 1,
        updatedAtMs: 1,
        aspectRatio: AspectRatioPreset.portrait9x16,
        assets: <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: 'C:/fake/27s.mp4',
            displayName: '27s.mp4',
            durationMs: 27210,
            width: 1080,
            height: 1920,
          ),
        ],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'v1',
            assetId: 'a1',
            sourceInMs: 0,
            sourceOutMs: 27210,
          ),
        ],
      );

      final editorState = EditorState(
        project: project,
        projectDir: 'C:/fake',
        pixelsPerSecond: EditorConstants.defaultPixelsPerSecond, // 64 px/s
      );
      final ctrl = _StubTimelineController(editorState);
      final playheadMs = ValueNotifier<int>(0);
      final isPlaying = ValueNotifier<bool>(true);
      addTearDown(() {
        playheadMs.dispose();
        isPlaying.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: CutkelLocalizations.localizationsDelegates,
          supportedLocales: CutkelLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 1280,
              height: 360,
              child: TimelinePanel(
                controller: ctrl,
                editorState: editorState,
                playheadMs: playheadMs,
                isPlaying: isPlaying,
                onSeek: (ms, {exact = true}) => playheadMs.value = ms,
                onSplit: () {},
                onAddText: () {},
                onImportQuick: () {},
                onOpenVoiceover: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final hScrollFinder = find.byKey(
        const ValueKey<String>('timeline_horizontal_scroll'),
      );
      ScrollPosition horizontalPosition() {
        final scrollable = tester.state<ScrollableState>(
          find.descendant(
            of: hScrollFinder,
            matching: find.byType(Scrollable),
          ),
        );
        return scrollable.position;
      }

      expect(horizontalPosition().pixels, 0.0);
      expect(horizontalPosition().maxScrollExtent, greaterThan(500.0));

      // Advance playhead in smooth 20ms playback increments from 0s to 27.21s.
      var prevOffset = 0.0;
      var maxSingleStep = 0.0;
      for (var ms = 20; ms <= 27210; ms += 20) {
        playheadMs.value = ms;
        final current = horizontalPosition().pixels;
        final step = current - prevOffset;
        expect(step, greaterThanOrEqualTo(0.0));
        if (step > maxSingleStep) maxSingleStep = step;
        prevOffset = current;
      }
      await tester.pump();

      // Must have smoothly followed forward to show the end of the 27.21s clip,
      // with ZERO abrupt page-jumps!
      expect(prevOffset, greaterThan(700.0));
      expect(
        maxSingleStep,
        lessThanOrEqualTo(6.0),
        reason: 'Timeline scroll jumped ${maxSingleStep.toStringAsFixed(1)}px in a single tick',
      );

      // Manual user horizontal drag pauses auto-follow instead of fighting the user.
      await tester.drag(hScrollFinder, const Offset(220, 0));
      await tester.pump();
      final afterManualDrag = horizontalPosition().pixels;
      expect(afterManualDrag, lessThan(prevOffset - 100.0));

      playheadMs.value = 26500;
      await tester.pump();
      expect(horizontalPosition().pixels, closeTo(afterManualDrag, 1.0));

      // Stopping and restarting playback re-enables smooth follow cleanly.
      isPlaying.value = false;
      isPlaying.value = true;
      await tester.pump();
      expect(horizontalPosition().pixels, greaterThan(afterManualDrag));
    });
  });
}

class _StubTimelineController extends EditorSessionController {
  _StubTimelineController(this._fakeState)
      : super(
          projectId: _fakeState.project.id,
          repository: LocalProjectRepository(
            rootOverridePath: r'C:\Cutkel\build\test_tmp',
          ),
          ffmpeg: CliFfmpegExecutor(
            locator: const FfmpegLocator(),
            settingsReader: () => const CutkelSettings(),
            logger: LocalLogger(),
          ),
          picker: const MediaPickerService(),
          cacheManager: const CacheManager(),
          fontManager: FontManagerService(
            repo: LocalProjectRepository(
              rootOverridePath: r'C:\Cutkel\build\test_tmp',
            ),
            logger: LocalLogger(),
          ),
          logger: LocalLogger(),
        );

  final EditorState _fakeState;

  @override
  EditorState? get state => _fakeState;

  @override
  void selectClip(SelectedClipRef? ref) {}
}
