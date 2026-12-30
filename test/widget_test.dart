import 'dart:io';

import 'package:cutkel/app.dart';
import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/clip_transition.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/subtitle_entry.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/features/editor/editor_controller.dart';
import 'package:cutkel/features/editor/mobile/mobile_bottom_toolbar.dart';
import 'package:cutkel/features/editor/mobile/mobile_timeline.dart';
import 'package:cutkel/features/editor/mobile/mobile_tool_panel.dart';
import 'package:cutkel/features/editor/widgets/clip_inspector.dart';
import 'package:cutkel/features/export/export_dialog.dart';
import 'package:cutkel/features/projects/projects_controller.dart';
import 'package:cutkel/features/settings/settings_screen.dart';
import 'package:cutkel/features/shared/glass_widgets.dart';
import 'package:cutkel/features/tools/media_tools_logic.dart';
import 'package:cutkel/features/tools/text_to_speech_screen.dart';
import 'package:cutkel/features/tools/tools_hub_view.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/fonts/font_manager_service.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/providers.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:cutkel/services/tts/tts_voice_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _EmptyProjectListNotifier extends ProjectListNotifier {
  @override
  Future<List<ProjectSummary>> build() async => const <ProjectSummary>[];
}

class _TestTimelineController extends EditorSessionController {
  _TestTimelineController(EditorState initial)
      : _fakeState = initial,
        super(
          projectId: initial.project.id,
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

  EditorState _fakeState;

  @override
  EditorState? get state => _fakeState;

  @override
  void beginGesture() {}

  @override
  void endGesture() {}

  @override
  void selectClip(SelectedClipRef? ref) {
    _fakeState = _fakeState.copyWith(
      selection: ref,
      clearSelection: ref == null,
    );
    notifyListeners();
  }

  @override
  void updateTextClip(
    String clipId, {
    String? text,
    String? fontFamily,
    double? fontSizeRatio,
    int? textColorArgb,
    bool? hasBackgroundBox,
    int? boxColorArgb,
    double? boxOpacity,
    int? strokeColorArgb,
    double? strokeWidthRatio,
    bool? hasShadow,
    double? shadowOpacity,
    double? lineSpacing,
    double? letterSpacing,
    bool? isRtl,
    bool clearIsRtl = false,
    double? positionX,
    double? positionY,
    double? rotationDeg,
    OverlayTextAlign? alignment,
    bool? bold,
    int? timelineStartMs,
    int? durationMs,
    TextAnimationType? enterAnimation,
    TextAnimationType? exitAnimation,
    int? animationDurationMs,
    dynamic keyframes,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.textClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        timelineStartMs: timelineStartMs ?? c.timelineStartMs,
        durationMs: durationMs ?? c.durationMs,
        rotationDeg: rotationDeg ?? c.rotationDeg,
        keyframes: keyframes is List<TransformKeyframe> ? keyframes : c.keyframes,
      );
    }).toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(textClips: updated),
    );
    notifyListeners();
  }

  @override
  void updateVideoClip(
    String clipId, {
    double? speed,
    dynamic speedRamp,
    bool clearSpeedRamp = false,
    double? volume,
    bool? isMuted,
    int? fadeInMs,
    int? fadeOutMs,
    bool? denoiseEnabled,
    bool? normalizeAudio,
    int? imageDurationMs,
    dynamic colorAdjustments,
    dynamic visualEffects,
    dynamic transform,
    List<TransformKeyframe>? keyframes,
    dynamic transitionOut,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.videoClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        denoiseEnabled: denoiseEnabled ?? c.denoiseEnabled,
        normalizeAudio: normalizeAudio ?? c.normalizeAudio,
        keyframes: keyframes ?? c.keyframes,
      );
    }).toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(videoClips: updated),
    );
    notifyListeners();
  }

  @override
  void reorderVideoClip(int oldIndex, int newIndex) {
    final updated = TimelineOps.reorderVideoClip(
      project: _fakeState.project,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    _fakeState = _fakeState.copyWith(project: updated);
    notifyListeners();
  }
}

void main() {
  testWidgets('Project Hub renders clean offline empty state', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cutkel'), findsWidgets);
    expect(find.text('ON-DEVICE'), findsWidgets);
    expect(find.text('No local projects yet'), findsWidgets);
    expect(find.text('New project'), findsWidgets);
  });

  testWidgets('Project Hub top bar fits at narrow 800px width', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('home_brand_logo')),
      findsOneWidget,
    );
    expect(find.text('No local projects yet'), findsWidgets);
    expect(find.text('Recents'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('dock_tab_0')), findsOneWidget);
  });

  testWidgets('Project Hub respects Android status & gesture insets at 390px',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 34);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    final logoTop = tester
        .getTopLeft(find.byKey(const ValueKey<String>('home_brand_logo')))
        .dy;
    final dockBottom = tester
        .getBottomLeft(find.byKey(const ValueKey<String>('dock_tab_0')))
        .dy;
    final searchWidth = tester.getSize(find.byType(TextField).first).width;

    expect(logoTop, greaterThanOrEqualTo(48));
    expect(dockBottom, lessThanOrEqualTo(844 - 34));
    expect(searchWidth, greaterThan(220));
  });

  testWidgets('Selecting Settings tab opens embedded Settings & About view',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
          projectRepositoryProvider.overrideWithValue(
            LocalProjectRepository(rootOverridePath: r'C:\Cutkel\build\test_tmp'),
          ),
          ffmpegStatusProvider.overrideWith(
            (ref) async => const FfmpegToolStatus(
              isAvailable: true,
              sourceLabel: 'Bundled',
              hasLibx264: true,
              hasAac: true,
            ),
          ),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('sidebar_tab_3')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(find.text('LOCAL STORAGE USED'), findsOneWidget);
    expect(find.text('ABOUT'), findsOneWidget);
    expect(find.text('v1.8.1 · MIT License'), findsOneWidget);
    expect(
      find.text('Built by Kosmoric — Free, Open-Source & On-Device'),
      findsOneWidget,
    );
    expect(find.text('MORE BY KOSMORIC'), findsOneWidget);
    expect(find.text('Kynstel'), findsOneWidget);
    expect(find.text('Scankel'), findsOneWidget);
    expect(find.text('kosmoric.github.io/cutkel'), findsOneWidget);
    expect(find.text('github.com/kosmoric/cutkel'), findsOneWidget);
    expect(find.text('kosmoric.github.io/scankel'), findsOneWidget);
  });

  testWidgets('Pro Export Dialog fits cleanly on both desktop and mobile', (tester) async {
    final project = CutkelProject(
      id: 'p_exp',
      name: 'Export Layout Test',
      createdAtMs: 1,
      updatedAtMs: 1,
      assets: const <MediaAsset>[
        MediaAsset(
          id: 'v1',
          type: MediaAssetType.video,
          path: 'C:/fake/v.mp4',
          displayName: 'v.mp4',
          durationMs: 10000,
          hasAudio: true,
        ),
      ],
      videoClips: const <VideoClip>[
        VideoClip(id: 'vc1', assetId: 'v1', sourceInMs: 0, sourceOutMs: 10000),
      ],
    );

    for (final size in <Size>[const Size(1280, 720), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            projectRepositoryProvider.overrideWithValue(
              LocalProjectRepository(rootOverridePath: r'C:\Cutkel\build\test_tmp'),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () => showExportDialog(
                    context: ctx,
                    project: project,
                    projectDir: r'C:\Cutkel\build\test_tmp\p_exp',
                  ),
                  child: const Text('Open Export'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Export'));
      await tester.pumpAndSettle();

      expect(find.text('Export MP4'), findsWidgets);
      expect(find.text('2160p'), findsOneWidget);
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GIF'));
      await tester.pumpAndSettle();
      expect(find.text('Export GIF'), findsWidgets);
      await tester.tap(find.text('MP3'));
      await tester.pumpAndSettle();
      expect(find.text('Export MP3'), findsWidgets);
      await tester.tap(find.text('WAV'));
      await tester.pumpAndSettle();
      expect(find.text('Export WAV'), findsWidgets);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('New Project dialog shows 6 presets plus Custom W:H on mobile',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('New project').first);
    await tester.pumpAndSettle();

    for (final label in <String>['16:9', '9:16', '1:1', '4:5', '4:3', '21:9']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Custom Ratio (W : H)'));
    await tester.pumpAndSettle();

    final fields = find.descendant(
      of: find.byType(KosmoricGlassDialog),
      matching: find.byType(TextField),
    );
    // 0: project name, 1: width, 2: height
    expect(fields, findsNWidgets(3));
    await tester.enterText(fields.at(1), '3');
    await tester.enterText(fields.at(2), '2');
    await tester.pumpAndSettle();
    expect(find.text('3:2'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  test('AspectRatioPreset computes even dimensions for 4:5, 4:3, 21:9, and Custom',
      () {
    expect(AspectRatioPreset.portrait4x5.exportDimensions(1080), (width: 1080, height: 1350));
    expect(AspectRatioPreset.classic4x3.exportDimensions(1080), (width: 1440, height: 1080));
    expect(AspectRatioPreset.cinema21x9.exportDimensions(1080), (width: 2520, height: 1080));
    expect(
      AspectRatioPreset.custom.exportDimensions(1080, customWidth: 3, customHeight: 2),
      (width: 1620, height: 1080),
    );
    expect(
      AspectRatioPreset.custom.exportDimensions(1080, customWidth: 1080, customHeight: 1350),
      (width: 1080, height: 1350),
    );
    expect(
      AspectRatioPreset.custom.resolveLabel(customWidth: 1920, customHeight: 1080),
      '16:9',
    );
  });

  testWidgets('MobileBottomToolbar swaps cleanly between default and selected clip states',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: null,
            isReversed: false,
            canDetachAudio: false,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
    expect(find.text('Overlay'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: const SelectedClipRef(
              track: TrackKind.video,
              clipId: 'v1',
            ),
            isReversed: true,
            canDetachAudio: true,
            canReorderVideo: true,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.text('Split'), findsOneWidget);
    expect(find.text('Speed'), findsOneWidget);
    expect(find.text('Fade'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Reorder'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Reorder'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Reversed'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Reversed'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: const SelectedClipRef(
              track: TrackKind.text,
              clipId: 't1',
            ),
            isReversed: false,
            canDetachAudio: false,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('Font'), findsOneWidget);
    expect(find.text('Voice'), findsOneWidget);
    expect(find.text('Animate'), findsOneWidget);
  });

  test('TextClip persists rotationDeg in JSON and toExportKeyframes', () {
    const clip = TextClip(
      id: 'txt_rot',
      timelineStartMs: 500,
      durationMs: 3000,
      text: 'سڵاو کوردستان',
      rotationDeg: -30.0,
      enterAnimation: TextAnimationType.fade,
    );

    final roundTrip = TextClip.fromJson(clip.toJson());
    expect(roundTrip.rotationDeg, -30.0);

    final wrapped = clip.copyWith(rotationDeg: 270.0);
    expect(wrapped.rotationDeg, -90.0);

    final exportKfs = roundTrip.toExportKeyframes();
    expect(exportKfs, isNotEmpty);
    for (final kf in exportKfs) {
      expect(kf.rotationDeg, -30.0);
    }
  });

  testWidgets(
      'MobileTimeline keeps selection on re-tap, instant-drags selected text clip, and deselects on empty tap',
      (tester) async {
    tester.view.physicalSize = const Size(390, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final project = CutkelProject(
      id: 'p_tl',
      name: 'Timeline Test',
      createdAtMs: 1,
      updatedAtMs: 1,
      assets: const <MediaAsset>[
        MediaAsset(
          id: 'a1',
          type: MediaAssetType.video,
          path: 'C:/fake/a1.mp4',
          displayName: 'a1.mp4',
          durationMs: 6000,
        ),
      ],
      videoClips: const <VideoClip>[
        VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 6000),
      ],
      textClips: const <TextClip>[
        TextClip(
          id: 't1',
          timelineStartMs: 500,
          durationMs: 2500,
          text: 'Hello World',
        ),
      ],
    );

    const textRef = SelectedClipRef(track: TrackKind.text, clipId: 't1');
    final ctrl = _TestTimelineController(
      EditorState(
        project: project,
        projectDir: r'C:\Cutkel\build\test_tmp\p_tl',
        selection: textRef,
        pixelsPerSecond: 64,
        snapEnabled: false,
      ),
    );
    final playhead = ValueNotifier<int>(0);
    addTearDown(playhead.dispose);
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => MobileTimeline(
              controller: ctrl,
              editorState: ctrl.state!,
              playheadMs: playhead,
              onSeek: (ms, {exact = true}) => playhead.value = ms,
              onAddMedia: () {},
              onAddAudio: () {},
              onOpenTransition: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final textCenter = tester.getCenter(find.text('Hello World'));

    // 1) Tapping an already-selected clip keeps it selected (never deselects)
    await tester.tapAt(textCenter);
    await tester.pump();
    expect(ctrl.state!.selection, textRef);

    // 2) Immediate first drag on the selected text clip moves it cleanly
    final gesture = await tester.startGesture(textCenter);
    await tester.pump();
    await gesture.moveBy(const Offset(64, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(ctrl.state!.project.textClips.first.timelineStartMs, greaterThan(1200));

    // 3) Tapping empty timeline area deselects cleanly
    await tester.tapAt(const Offset(12, 12));
    await tester.pump();
    expect(ctrl.state!.selection, isNull);
  });

  testWidgets(
      'MobileTimeline enters compact square-thumbnail reorder mode on 220ms hold and reorders clips',
      (tester) async {
    tester.view.physicalSize = const Size(390, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final project = CutkelProject(
      id: 'p_reord',
      name: 'Reorder Test',
      createdAtMs: 1,
      updatedAtMs: 1,
      assets: const <MediaAsset>[
        MediaAsset(
          id: 'a1',
          type: MediaAssetType.video,
          path: 'C:/fake/a1.mp4',
          displayName: 'a1.mp4',
          durationMs: 20000,
        ),
        MediaAsset(
          id: 'a2',
          type: MediaAssetType.video,
          path: 'C:/fake/a2.mp4',
          displayName: 'a2.mp4',
          durationMs: 15000,
        ),
      ],
      videoClips: const <VideoClip>[
        VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 20000),
        VideoClip(id: 'v2', assetId: 'a2', sourceInMs: 0, sourceOutMs: 15000),
      ],
    );

    final ctrl = _TestTimelineController(
      EditorState(
        project: project,
        projectDir: r'C:\Cutkel\build\test_tmp\p_reord',
        pixelsPerSecond: 64,
      ),
    );
    final playhead = ValueNotifier<int>(0);
    addTearDown(playhead.dispose);
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => MobileTimeline(
              controller: ctrl,
              editorState: ctrl.state!,
              playheadMs: playhead,
              onSeek: (ms, {exact = true}) => playhead.value = ms,
              onAddMedia: () {},
              onAddAudio: () {},
              onOpenTransition: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Hold 250ms on first long video clip (starts at center playhead x=195)
    final clip1Point = Offset(230, tester.getCenter(find.byType(MobileTimeline)).dy);
    final hold = await tester.startGesture(clip1Point);
    await tester.pump(const Duration(milliseconds: 250));

    // Compact square-thumbnail reorder mode is active with both clips visible
    expect(find.text('Drag to reorder · 1 / 2'), findsOneWidget);
    expect(find.text('20.0s'), findsOneWidget);
    expect(find.text('15.0s'), findsOneWidget);

    // Drag right across clip 2's midpoint and drop
    await hold.moveBy(const Offset(90, 0));
    await tester.pump();
    expect(find.text('Drag to reorder · 2 / 2'), findsOneWidget);

    await hold.up();
    await tester.pumpAndSettle();

    expect(find.text('Drag to reorder · 2 / 2'), findsNothing);
    expect(ctrl.state!.project.videoClips.map((c) => c.id).toList(), <String>[
      'v2',
      'v1',
    ]);
  });

  testWidgets(
      'MobileBottomToolbar shows Opacity for overlays and hides Animate for subtitles',
      (tester) async {
    tester.view.physicalSize = const Size(390, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: const SelectedClipRef(
              track: TrackKind.overlay,
              clipId: 'ov1',
            ),
            isReversed: false,
            canDetachAudio: false,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Opacity'), findsOneWidget);
    expect(find.text('Volume'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: const SelectedClipRef(
              track: TrackKind.subtitle,
              clipId: 'sub1',
            ),
            isReversed: false,
            canDetachAudio: false,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('Font'), findsOneWidget);
    expect(find.text('Voice'), findsNothing);
    expect(find.text('Animate'), findsNothing);
    expect(find.text('Keyframe'), findsNothing);
  });

  testWidgets('MobileToolPanel keyframe mode adds and edits video keyframes',
      (tester) async {
    tester.view.physicalSize = const Size(390, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final project = CutkelProject(
      id: 'p_kf',
      name: 'KF Test',
      createdAtMs: 1,
      updatedAtMs: 1,
      assets: const <MediaAsset>[
        MediaAsset(
          id: 'a1',
          type: MediaAssetType.video,
          path: 'C:/fake/a1.mp4',
          displayName: 'a1.mp4',
          durationMs: 4000,
        ),
      ],
      videoClips: const <VideoClip>[
        VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 4000),
      ],
    );

    final ctrl = _TestTimelineController(
      EditorState(
        project: project,
        projectDir: r'C:\Cutkel\build\test_tmp\p_kf',
        selection: const SelectedClipRef(track: TrackKind.video, clipId: 'v1'),
      ),
    );
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => MobileToolPanel(
              kind: MobileToolKind.keyframe,
              controller: ctrl,
              editorState: ctrl.state!,
              playheadMs: 1000,
              onSeek: (_) {},
              onDone: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Keyframes'), findsOneWidget);
    expect(find.text('Add ◆'), findsOneWidget);

    await tester.tap(find.text('Add ◆'));
    await tester.pumpAndSettle();

    expect(ctrl.state!.project.videoClips.first.keyframes.length, 1);
    expect(find.text('Update ◆'), findsOneWidget);
    expect(find.text('Scale (Zoom)'), findsOneWidget);
    expect(find.text('Rotation'), findsOneWidget);
    expect(find.text('Opacity'), findsOneWidget);
  });

  testWidgets('ClipInspectorPanel displays and resets TextClip rotationDeg',
      (tester) async {
    tester.view.physicalSize = const Size(360, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final project = CutkelProject(
      id: 'p_rot_insp',
      name: 'Inspector Rot',
      createdAtMs: 1,
      updatedAtMs: 1,
      textClips: const <TextClip>[
        TextClip(
          id: 't1',
          timelineStartMs: 0,
          durationMs: 3000,
          text: 'Rotated',
          rotationDeg: 30.0,
        ),
      ],
    );

    final ctrl = _TestTimelineController(
      EditorState(
        project: project,
        projectDir: r'C:\Cutkel\build\test_tmp\p_rot_insp',
        selection: const SelectedClipRef(track: TrackKind.text, clipId: 't1'),
      ),
    );
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => ClipInspectorPanel(
              controller: ctrl,
              editorState: ctrl.state!,
              playheadMs: 500,
              fullWidth: true,
              onSeek: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('ROTATION (30°)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ROTATION (30°)'), findsOneWidget);
    expect(find.text('0° Reset'), findsOneWidget);

    await tester.tap(find.text('0° Reset'));
    await tester.pumpAndSettle();

    expect(ctrl.state!.project.textClips.first.rotationDeg, 0.0);
    expect(find.text('ROTATION (0°)'), findsOneWidget);
  });

  testWidgets(
      'KosmoricGlass, GlidingGlassSegmentedControl, and TactileScale animate cleanly',
      (tester) async {
    String selected = '16:9';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return Center(
                child: KosmoricGlass(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      GlidingGlassSegmentedControl<String>(
                        expanded: false,
                        segmentWidth: 64,
                        selectedValue: selected,
                        onSelected: (next) => setState(() => selected = next),
                        segments: const <GlidingSegment<String>>[
                          GlidingSegment<String>(value: '16:9', label: '16:9'),
                          GlidingSegment<String>(value: '9:16', label: '9:16'),
                          GlidingSegment<String>(value: '1:1', label: '1:1'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TactileScale(
                        child: FilledButton(
                          onPressed: () {},
                          child: const Text('Tactile Action'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(selected, '16:9');
    await tester.tap(find.text('9:16'));
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pumpAndSettle();
    expect(selected, '9:16');

    final g = await tester.startGesture(
      tester.getCenter(find.text('Tactile Action')),
    );
    await tester.pump(const Duration(milliseconds: 80));
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Mobile 4-tab shell switches forward and backward cleanly with zero frozen outgoing tabs',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
          projectRepositoryProvider.overrideWithValue(
            LocalProjectRepository(
              rootOverridePath: r'C:\Cutkel\build\test_tmp',
            ),
          ),
          ffmpegStatusProvider.overrideWith(
            (ref) async => const FfmpegToolStatus(
              isAvailable: true,
              sourceLabel: 'Bundled',
              hasLibx264: true,
              hasAac: true,
            ),
          ),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    void expectOnlyTabOpaque(int activeIdx) {
      for (var i = 0; i < 4; i++) {
        final opFinder = find.byKey(ValueKey<String>('cutkel_shell_tab_$i'));
        expect(opFinder, findsOneWidget);
        final opWidget = tester.widget<AnimatedOpacity>(opFinder);
        expect(
          opWidget.opacity,
          i == activeIdx ? 1.0 : 0.0,
          reason:
              'Tab $i AnimatedOpacity.opacity should be ${i == activeIdx ? 1.0 : 0.0} when active tab is $activeIdx',
        );
        // Also inspect underlying FadeTransition / RenderAnimatedOpacity to
        // guarantee outgoing higher-index tabs actually animated down to 0.0.
        final renderOp = tester.renderObject(opFinder);
        expect(
          (renderOp as dynamic).opacity.value,
          closeTo(i == activeIdx ? 1.0 : 0.0, 0.001),
          reason:
              'Tab $i rendered opacity froze instead of fading to ${i == activeIdx ? 1.0 : 0.0}',
        );
      }

      // FAB scales cleanly 1.0 on Home/Projects and shrinks all the way to 0.0 on Tools/Settings.
      final fabScaleWidget = tester.widget<AnimatedScale>(
        find.byKey(const ValueKey<String>('shell_fab_scale')),
      );
      final shouldShowFab = activeIdx == 0 || activeIdx == 1;
      expect(fabScaleWidget.scale, shouldShowFab ? 1.0 : 0.0);
    }

    expectOnlyTabOpaque(0);

    // Forward walk: 0 -> 1 -> 2 -> 3
    for (final next in const <int>[1, 2, 3]) {
      await tester.tap(find.byKey(ValueKey<String>('dock_tab_$next')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expectOnlyTabOpaque(next);
    }

    // Verify Projects tab layout at narrow 360px too (3 action cards + white pill)
    await tester.tap(find.byKey(const ValueKey<String>('dock_tab_1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expectOnlyTabOpaque(1);
    expect(find.text('All Projects'), findsOneWidget);
    expect(find.text('Import Media'), findsWidgets);
    expect(find.text('Text to Speech'), findsWidgets);

    // Rapid mid-flight hopping (1 -> 3 -> 2 -> 0) stays continuous with zero jump/freeze
    await tester.tap(find.byKey(const ValueKey<String>('dock_tab_3')));
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(find.byKey(const ValueKey<String>('dock_tab_2')));
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(find.byKey(const ValueKey<String>('dock_tab_0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expectOnlyTabOpaque(0);

    // Direct jump: 0 -> 3 -> 0
    await tester.tap(find.byKey(const ValueKey<String>('dock_tab_3')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expectOnlyTabOpaque(3);

    await tester.tap(find.byKey(const ValueKey<String>('dock_tab_0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expectOnlyTabOpaque(0);
  });

  testWidgets(
      'Tools Hub shows 4-column circular grid, expandable search, and scrolls smoothly across categories',
      (tester) async {
    tester.view.physicalSize = const Size(390, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ToolsHubView(isDesktop: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tools'), findsOneWidget);
    expect(find.text('Offline Tools'), findsNothing);
    expect(find.text('LOCAL FFMPEG'), findsNothing);
    // Search input is hidden by default until search icon is tapped.
    expect(
      find.byKey(const ValueKey<String>('tools_search_field')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('tools_search_toggle')),
      findsOneWidget,
    );

    final capsule = find.byKey(const ValueKey<String>('tools_category_capsule'));
    expect(capsule, findsOneWidget);
    expect(find.descendant(of: capsule, matching: find.text('Compress')), findsOneWidget);
    expect(find.descendant(of: capsule, matching: find.text('Edit')), findsOneWidget);
    expect(find.descendant(of: capsule, matching: find.text('Audio')), findsOneWidget);
    expect(find.descendant(of: capsule, matching: find.text('Convert')), findsOneWidget);

    expect(find.text('Compress Video'), findsOneWidget);
    expect(find.text('Compress Image'), findsOneWidget);
    expect(find.text('Quick Trim'), findsOneWidget);
    expect(find.text('Resize'), findsOneWidget);
    expect(find.text('Text to Speech'), findsOneWidget);
    expect(find.text('Remove Silence'), findsOneWidget);
    expect(find.text('Format Converter'), findsOneWidget);
    expect(find.text('Burn Subtitles'), findsOneWidget);
    expect(find.textContaining('Video to GIF'), findsNothing);
    expect(find.textContaining('GIF'), findsNothing);
    expect(MediaToolKind.values.length, 13);

    // Category capsule scrolls smoothly forward (Compress -> Convert) and back (Convert -> Compress).
    final scrollWidget = tester.widget<SingleChildScrollView>(
      find.byKey(const ValueKey<String>('tools_scroll_view')),
    );
    final scrollCtrl = scrollWidget.controller!;
    expect(scrollCtrl.offset, 0.0);

    await tester.tap(
      find.descendant(of: capsule, matching: find.text('Convert')),
    );
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, greaterThan(0.0));

    await tester.tap(
      find.descendant(of: capsule, matching: find.text('Compress')),
    );
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, closeTo(0.0, 1.0));

    // Expanding inline search filters tools cleanly.
    await tester.tap(find.byKey(const ValueKey<String>('tools_search_toggle')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('tools_search_field')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('tools_search_field')),
      'Speech',
    );
    await tester.pumpAndSettle();
    expect(find.text('Text to Speech'), findsOneWidget);
    expect(find.text('Compress Video'), findsNothing);
  });

  testWidgets('TextToSpeechScreen shows male-only Piper voice catalog cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(360, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectRepositoryProvider.overrideWithValue(
            LocalProjectRepository(
              rootOverridePath: r'C:\Cutkel\build\test_tmp\tts_ui_empty',
            ),
          ),
        ],
        child: const MaterialApp(
          home: TextToSpeechScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Text to Speech'), findsOneWidget);
    expect(find.text('MALE VOICES'), findsOneWidget);
    expect(find.text('Ryan'), findsOneWidget);
    expect(find.text('Joe'), findsOneWidget);
    expect(find.text('Alan'), findsOneWidget);
    expect(find.text('Kareem'), findsOneWidget);
    expect(find.text('US English · Natural'), findsOneWidget);
    expect(find.text('US English · Deep'), findsOneWidget);
    expect(find.text('UK English · Male'), findsOneWidget);
    expect(find.text('Arabic · Male'), findsOneWidget);
    expect(find.text('Download'), findsNWidgets(4));
    expect(find.textContaining('Female'), findsNothing);
  });

  testWidgets(
      'Deleting a downloaded TTS voice requires confirmation before removing files',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmp = Directory.systemTemp.createTempSync('cutkel_tts_confirm_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    final ryanDir = Directory(
      p.join(tmp.path, 'tts_voices', 'en_us_ryan', 'vits-piper-en_US-ryan-medium'),
    );
    ryanDir.createSync(recursive: true);
    File(p.join(ryanDir.path, 'en_US-ryan-medium.onnx'))
        .writeAsBytesSync(List<int>.filled(4096, 3));
    File(p.join(ryanDir.path, 'tokens.txt')).writeAsStringSync('a 0\n');
    final espeakDir = Directory(p.join(ryanDir.path, 'espeak-ng-data'));
    espeakDir.createSync(recursive: true);
    File(p.join(espeakDir.path, 'phontab')).writeAsBytesSync(const <int>[1, 2]);
    File(p.join(espeakDir.path, 'phonindex')).writeAsBytesSync(const <int>[3, 4]);
    File(p.join(espeakDir.path, 'phondata')).writeAsBytesSync(const <int>[5, 6]);

    final repo = LocalProjectRepository(rootOverridePath: tmp.path);
    final voiceManager = TtsVoiceManager(repository: repo);
    addTearDown(voiceManager.dispose);
    await tester.runAsync(() => voiceManager.initialize());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectRepositoryProvider.overrideWithValue(repo),
          ttsVoiceManagerProvider.overrideWithValue(voiceManager),
        ],
        child: const MaterialApp(
          home: TextToSpeechScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    expect(find.text('Download'), findsNWidgets(3));

    // 1) Tapping trash opens confirmation dialog; Cancel preserves voice files.
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(find.text('Delete Voice Pack?'), findsOneWidget);
    expect(
      find.textContaining('Are you sure you want to delete "Ryan"'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Voice Pack?'), findsNothing);
    expect(ryanDir.existsSync(), isTrue);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    // 2) Confirming Delete removes voice files cleanly.
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    for (var i = 0; i < 8 && ryanDir.existsSync(); i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
    }
    await tester.pumpAndSettle();

    expect(ryanDir.existsSync(), isFalse);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
    expect(find.text('Download'), findsNWidgets(4));
  });

  testWidgets(
      'SettingsScreen hides FFMPEG ENGINE card and bulky Open buttons on mobile',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectRepositoryProvider.overrideWithValue(
            LocalProjectRepository(
              rootOverridePath: r'C:\Cutkel\build\test_tmp',
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              embedded: true,
              bottomClearance: 116,
              showFfmpegEngineOverride: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('LOCAL STORAGE USED'), findsOneWidget);
    expect(find.text('ABOUT'), findsOneWidget);
    expect(find.text('MORE BY KOSMORIC'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('FFMPEG ENGINE'), findsNothing);
    expect(find.text('Select ffmpeg Binary'), findsNothing);
  });

  test('Image Compressor & Video Compressor tier and target-size logic are deterministic',
      () {
    // 4 graduated Image Compression tiers
    expect(ImageCompressionTier.light.maxLongEdgePx, isNull);
    expect(ImageCompressionTier.balanced.maxLongEdgePx, 2400);
    expect(ImageCompressionTier.high.maxLongEdgePx, 1600);
    expect(ImageCompressionTier.maximum.maxLongEdgePx, 1080);

    expect(
      MediaToolsLogic.jpgQscaleFromQuality(ImageCompressionTier.light.jpgQuality),
      lessThan(
        MediaToolsLogic.jpgQscaleFromQuality(
          ImageCompressionTier.maximum.jpgQuality,
        ),
      ),
    );

    final webpArgs = MediaToolsLogic.buildImageCompressArgs(
      inputPath: '/tmp/in.png',
      format: ImageOutputFormat.webp,
      qualityPercent: ImageCompressionTier.balanced.webpQuality,
      maxLongEdgePx: ImageCompressionTier.balanced.maxLongEdgePx,
    );
    expect(webpArgs, containsAllInOrder(<String>['-c:v', 'libwebp']));
    expect(webpArgs, containsAllInOrder(<String>['-map_metadata', '-1']));

    // 4 graduated Video Compression tiers
    expect(VideoCompressionTier.light.crf, 21);
    expect(VideoCompressionTier.balanced.crf, 25);
    expect(VideoCompressionTier.high.crf, 29);
    expect(VideoCompressionTier.maximum.crf, 34);
    expect(VideoCompressionTier.maximum.maxHeight, 480);
    expect(VideoCompressionTier.maximum.maxFps, 30);

    // Target Size (MB) bitrate calculation
    final plan25 = VideoTargetBitratePlan.calculate(
      targetMb: 25.0,
      durationMs: 60000,
      hasAudio: true,
    );
    expect(plan25.videoBitrateKbps, greaterThan(2500));
    expect(plan25.videoBitrateKbps, lessThan(3600));
    expect(plan25.audioBitrateKbps, 128);
    expect(plan25.wasClampedToMinimum, isFalse);

    final tinyPlan = VideoTargetBitratePlan.calculate(
      targetMb: 1.0,
      durationMs: 3600000, // 1 hour into 1 MB -> safe minimum clamp
      hasAudio: false,
    );
    expect(tinyPlan.videoBitrateKbps, VideoTargetBitratePlan.minVideoBitrateKbps);
    expect(tinyPlan.audioBitrateKbps, 0);
    expect(tinyPlan.wasClampedToMinimum, isTrue);

    expect(
      MediaToolsLogic.formatBeforeAfter(10 * 1024 * 1024, 2 * 1024 * 1024),
      '10.0 MB → 2.0 MB · -80%',
    );
    expect(
      MediaToolsLogic.canFastRemuxToMp4(videoCodec: 'h264', audioCodec: 'aac'),
      isTrue,
    );
    expect(
      MediaToolsLogic.canFastRemuxToMp4(videoCodec: 'vp9', audioCodec: 'opus'),
      isFalse,
    );
  });

  test('TimelineOps.duplicateClip duplicates across Video, Overlay, Text, Subtitle, and Audio',
      () {
    const project = CutkelProject(
      id: 'p_dup',
      name: 'Duplicate Test',
      createdAtMs: 1,
      updatedAtMs: 1,
      videoClips: <VideoClip>[
        VideoClip(
          id: 'v1',
          assetId: 'a1',
          sourceInMs: 500,
          sourceOutMs: 4500,
          speed: 1.5,
          transitionOut: ClipTransition(
            type: TransitionType.crossfade,
            durationMs: 500,
          ),
        ),
      ],
      overlayClips: <OverlayClip>[
        OverlayClip(
          id: 'ov1',
          assetId: 'a2',
          timelineStartMs: 1000,
          sourceInMs: 0,
          sourceOutMs: 2000,
          opacity: 0.7,
        ),
      ],
      textClips: <TextClip>[
        TextClip(
          id: 't1',
          timelineStartMs: 500,
          durationMs: 2000,
          text: 'سڵاو',
          rotationDeg: 15.0,
        ),
      ],
      subtitles: <SubtitleEntry>[
        SubtitleEntry(id: 's1', startMs: 0, endMs: 1500, text: 'Line 1'),
      ],
      audioClips: <AudioClip>[
        AudioClip(
          id: 'au1',
          assetId: 'a3',
          timelineStartMs: 200,
          sourceInMs: 0,
          sourceOutMs: 3000,
          volume: 0.8,
        ),
      ],
    );

    final vRes = TimelineOps.duplicateClip(
      project: project,
      target: const SelectedClipRef(track: TrackKind.video, clipId: 'v1'),
      newClipId: 'v2',
    )!;
    expect(vRes.project.videoClips.length, 2);
    expect(vRes.project.videoClips[1].id, 'v2');
    expect(vRes.project.videoClips[1].speed, 1.5);
    expect(vRes.project.videoClips[1].transitionOut.type, TransitionType.none);
    expect(vRes.newSelection.clipId, 'v2');

    final ovRes = TimelineOps.duplicateClip(
      project: vRes.project,
      target: const SelectedClipRef(track: TrackKind.overlay, clipId: 'ov1'),
      newClipId: 'ov2',
    )!;
    expect(ovRes.project.overlayClips.length, 2);
    expect(ovRes.project.overlayClips[1].timelineStartMs, 3000);
    expect(ovRes.project.overlayClips[1].opacity, 0.7);

    final tRes = TimelineOps.duplicateClip(
      project: ovRes.project,
      target: const SelectedClipRef(track: TrackKind.text, clipId: 't1'),
      newClipId: 't2',
    )!;
    expect(tRes.project.textClips.length, 2);
    expect(tRes.project.textClips[1].timelineStartMs, 2500);
    expect(tRes.project.textClips[1].rotationDeg, 15.0);
    expect(tRes.project.textClips[1].text, 'سڵاو');

    final sRes = TimelineOps.duplicateClip(
      project: tRes.project,
      target: const SelectedClipRef(track: TrackKind.subtitle, clipId: 's1'),
      newClipId: 's2',
    )!;
    expect(sRes.project.subtitles.length, 2);
    expect(sRes.project.subtitles[1].startMs, 1500);
    expect(sRes.project.subtitles[1].endMs, 3000);

    final aRes = TimelineOps.duplicateClip(
      project: sRes.project,
      target: const SelectedClipRef(track: TrackKind.audio, clipId: 'au1'),
      newClipId: 'au2',
    )!;
    expect(aRes.project.audioClips.length, 2);
    expect(aRes.project.audioClips[1].timelineStartMs, 3200);
    expect(aRes.project.audioClips[1].volume, 0.8);
  });
}
