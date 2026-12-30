import 'dart:io';

import 'package:cutkel/app.dart';
import 'package:cutkel/core/l10n/app_language.dart';
import 'package:cutkel/core/l10n/app_localizations.dart';
import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/color_adjustments.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/features/editor/editor_controller.dart';
import 'package:cutkel/features/editor/mobile/mobile_bottom_toolbar.dart';
import 'package:cutkel/features/editor/mobile/mobile_timeline.dart';
import 'package:cutkel/features/editor/mobile/mobile_tool_panel.dart';
import 'package:cutkel/features/projects/projects_controller.dart';
import 'package:cutkel/features/tools/image_compressor_screen.dart';
import 'package:cutkel/features/tools/media_tools_logic.dart';
import 'package:cutkel/features/tools/quick_tools_screens.dart';
import 'package:cutkel/features/tools/remove_silence_screen.dart';
import 'package:cutkel/features/tools/text_to_speech_screen.dart';
import 'package:cutkel/features/tools/video_compressor_screen.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/fonts/font_manager_service.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/providers.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _EmptyProjects extends ProjectListNotifier {
  @override
  Future<List<ProjectSummary>> build() async => const <ProjectSummary>[];
}

class _InMemorySettingsNotifier extends SettingsNotifier {
  _InMemorySettingsNotifier(this._initial);

  final CutkelSettings _initial;

  @override
  Future<CutkelSettings> build() async => _initial;

  @override
  Future<void> updateSettings(CutkelSettings next) async {
    state = AsyncData(next);
  }
}

class _FakeProController extends EditorSessionController {
  _FakeProController(EditorState initial)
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
    ColorAdjustments? colorAdjustments,
    dynamic visualEffects,
    dynamic transform,
    dynamic keyframes,
    dynamic transitionOut,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.videoClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        volume: volume ?? c.volume,
        isMuted: isMuted ?? c.isMuted,
        denoiseEnabled: denoiseEnabled ?? c.denoiseEnabled,
        normalizeAudio: normalizeAudio ?? c.normalizeAudio,
        colorAdjustments: colorAdjustments ?? c.colorAdjustments,
      );
    }).toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(videoClips: updated),
    );
    notifyListeners();
  }

  @override
  void updateOverlayClip(
    String clipId, {
    int? timelineStartMs,
    double? speed,
    double? positionX,
    double? positionY,
    double? scale,
    double? opacity,
    OverlayBlendMode? blendMode,
    bool? chromaKeyEnabled,
    int? chromaKeyColorArgb,
    double? chromaKeySimilarity,
    double? chromaKeyBlend,
    double? cornerRadiusRatio,
    ColorAdjustments? colorAdjustments,
    dynamic visualEffects,
    dynamic transform,
    dynamic keyframes,
    int? imageDurationMs,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.overlayClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        opacity: opacity ?? c.opacity,
        chromaKeyEnabled: chromaKeyEnabled ?? c.chromaKeyEnabled,
        chromaKeyColorArgb: chromaKeyColorArgb ?? c.chromaKeyColorArgb,
        chromaKeySimilarity: chromaKeySimilarity ?? c.chromaKeySimilarity,
        chromaKeyBlend: chromaKeyBlend ?? c.chromaKeyBlend,
        cornerRadiusRatio: cornerRadiusRatio ?? c.cornerRadiusRatio,
        colorAdjustments: colorAdjustments ?? c.colorAdjustments,
      );
    }).toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(overlayClips: updated),
    );
    notifyListeners();
  }
}

void main() {
  group('v1.5.0 Models & FFmpeg Filtergraph (Unit)', () {
    test('CutkelSettings persists languageCode cleanly with safe fallback', () {
      const en = CutkelSettings();
      expect(en.languageCode, 'en');

      final ckb = CutkelSettings.fromJson(
        en.copyWith(languageCode: 'ckb').toJson(),
      );
      expect(ckb.languageCode, 'ckb');
      expect(AppLanguage.fromCode(ckb.languageCode), AppLanguage.ckb);
      expect(AppLanguage.ckb.isRtl, isTrue);

      final ar = CutkelSettings.fromJson(
        en.copyWith(languageCode: 'ar').toJson(),
      );
      expect(ar.languageCode, 'ar');
      expect(AppLanguage.fromCode(ar.languageCode), AppLanguage.ar);

      final fallback = CutkelSettings.fromJson(
        const <String, dynamic>{'languageCode': 'xx'},
      );
      expect(fallback.languageCode, 'en');
    });

    test('OverlayClip persists Chroma Key and Corner Radius mask fields', () {
      const overlay = OverlayClip(
        id: 'ov_pro',
        assetId: 'a_ov',
        timelineStartMs: 500,
        sourceInMs: 0,
        sourceOutMs: 4000,
        chromaKeyEnabled: true,
        chromaKeyColorArgb: 0xFF0000FF,
        chromaKeySimilarity: 0.24,
        chromaKeyBlend: 0.12,
        cornerRadiusRatio: 0.5,
      );

      final roundTrip = OverlayClip.fromJson(overlay.toJson());
      expect(roundTrip.chromaKeyEnabled, isTrue);
      expect(roundTrip.chromaKeyColorArgb, 0xFF0000FF);
      expect(roundTrip.chromaKeyHexRgb, '0x0000FF');
      expect(roundTrip.chromaKeySimilarity, closeTo(0.24, 0.0001));
      expect(roundTrip.chromaKeyBlend, closeTo(0.12, 0.0001));
      expect(roundTrip.cornerRadiusRatio, closeTo(0.5, 0.0001));
      expect(roundTrip.hasCornerMask, isTrue);

      // Backward compatibility with legacy project.json omitting new fields
      final legacy = OverlayClip.fromJson(const <String, dynamic>{
        'id': 'ov_old',
        'assetId': 'a_ov',
        'timelineStartMs': 0,
        'sourceInMs': 0,
        'sourceOutMs': 2000,
      });
      expect(legacy.chromaKeyEnabled, isFalse);
      expect(legacy.chromaKeyColorArgb, 0xFF00FF00);
      expect(legacy.cornerRadiusRatio, 0.0);
    });

    test('ColorAdjustments supports temperature, vignette, sharpen, and .cube LUT', () {
      const adj = ColorAdjustments(
        brightness: 0.1,
        contrast: 1.2,
        saturation: 1.15,
        exposure: 0.25,
        temperature: 0.6,
        vignette: 0.5,
        sharpen: 0.4,
        lutPath: r'C:\Cutkel\luts\cinema.cube',
      );

      final roundTrip = ColorAdjustments.fromJson(adj.toJson());
      expect(roundTrip, adj);
      expect(roundTrip.isNeutral, isFalse);
      expect(roundTrip.hasLut, isTrue);

      final filter = roundTrip.toFfmpegFilter();
      expect(filter, contains('eq=brightness='));
      expect(filter, contains('exposure=exposure=0.25'));
      expect(filter, contains('colorbalance='));
      expect(filter, contains("lut3d=file='C\\:/Cutkel/luts/cinema.cube'"));
      expect(filter, contains('unsharp=5:5:0.6:5:5:0'));
      expect(filter, contains('vignette=angle='));

      final matrix = roundTrip.toColorMatrix();
      expect(matrix.length, 20);
      // Warm temperature boosts Red diagonal gain relative to Blue diagonal gain.
      expect(matrix[0], greaterThan(matrix[12]));

      final cleared = roundTrip.copyWith(clearLutPath: true);
      expect(cleared.hasLut, isFalse);
    });

    test('VideoClip, AudioClip & FfmpegFiltergraphBuilder emit DSP, Chroma Key, and fast alphamerge mask (zero geq)', () {
      const project = CutkelProject(
        id: 'p_v150',
        name: 'Pro Export Graph',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: <MediaAsset>[
          MediaAsset(
            id: 'v_main',
            type: MediaAssetType.video,
            path: '/tmp/main.mp4',
            displayName: 'main.mp4',
            durationMs: 4000,
            width: 1280,
            height: 720,
            hasAudio: true,
          ),
          MediaAsset(
            id: 'v_green',
            type: MediaAssetType.video,
            path: '/tmp/green.mp4',
            displayName: 'green.mp4',
            durationMs: 3000,
            width: 640,
            height: 360,
            hasAudio: false,
          ),
          MediaAsset(
            id: 'a_voice',
            type: MediaAssetType.audio,
            path: '/tmp/voice.wav',
            displayName: 'voice.wav',
            durationMs: 3000,
            hasAudio: true,
          ),
        ],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: 'v_main',
            sourceInMs: 0,
            sourceOutMs: 4000,
            denoiseEnabled: true,
            normalizeAudio: true,
            colorAdjustments: ColorAdjustments(
              temperature: -0.4,
              vignette: 0.35,
              sharpen: 0.5,
            ),
          ),
        ],
        overlayClips: <OverlayClip>[
          OverlayClip(
            id: 'ov1',
            assetId: 'v_green',
            timelineStartMs: 200,
            sourceInMs: 0,
            sourceOutMs: 2500,
            chromaKeyEnabled: true,
            chromaKeyColorArgb: 0xFF00FF00,
            chromaKeySimilarity: 0.20,
            chromaKeyBlend: 0.10,
            cornerRadiusRatio: 0.5,
          ),
        ],
        audioClips: <AudioClip>[
          AudioClip(
            id: 'ac1',
            assetId: 'a_voice',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 3000,
            denoiseEnabled: true,
            normalizeAudio: true,
          ),
        ],
      );

      // Verify JSON round-trip preserves VideoClip & AudioClip DSP flags
      final reloaded = CutkelProject.fromJson(project.toJson());
      expect(reloaded.videoClips.first.denoiseEnabled, isTrue);
      expect(reloaded.videoClips.first.normalizeAudio, isTrue);
      expect(reloaded.audioClips.first.denoiseEnabled, isTrue);
      expect(reloaded.audioClips.first.normalizeAudio, isTrue);

      final plan = FfmpegFiltergraphBuilder.build(
        project: reloaded,
        settings: const ExportSettings(
          resolution: ExportResolution.hd720,
          fps: 30,
        ),
        overlayMasks: const <RasterizedOverlayMask>[
          RasterizedOverlayMask(
            overlayClipId: 'ov1',
            pngPath: '/tmp/overlay_mask_0.png',
          ),
        ],
      );

      final graph = plan.filterComplexScript;
      expect(graph, contains('highpass=f=80,afftdn=nf=-25'));
      expect(graph, contains('dynaudnorm=f=150:g=15'));
      expect(graph, contains('colorkey=0x00FF00:0.2:0.1'));
      expect(graph, contains('scale2ref'));
      expect(graph, contains('alphaextract'));
      expect(graph, contains('blend=all_mode=multiply'));
      expect(graph, contains('alphamerge'));
      expect(graph, contains('colorbalance='));
      expect(graph, contains('unsharp='));
      expect(graph, contains('vignette=angle='));
      expect(graph, isNot(contains('geq=')));
    });

    test('End-to-end FFmpeg execution with Chroma Key, Circle Mask, Color/LUT, and Audio DSP', () async {
      final locator = const FfmpegLocator();
      final resolved = await locator.locate();
      if (resolved == null) return; // Skip cleanly if host has no CLI ffmpeg

      final tmp = Directory.systemTemp.createTempSync('cutkel_v150_e2e_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final mainMp4 = p.join(tmp.path, 'main.mp4');
      final greenMp4 = p.join(tmp.path, 'green.mp4');
      final lutFile = p.join(tmp.path, 'warm.cube');
      final maskPng = p.join(tmp.path, 'mask.png');
      final outMp4 = p.join(tmp.path, 'out.mp4');

      // Generate tiny 1s synthetic main video with sine audio
      final mkMain = await Process.run(resolved.ffmpegPath, <String>[
        '-y',
        '-f', 'lavfi', '-i', 'color=c=0x202030:s=320x180:r=15:d=1',
        '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000:duration=1',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
        '-c:a', 'aac',
        mainMp4,
      ]);
      expect(mkMain.exitCode, 0, reason: mkMain.stderr.toString());

      // Generate tiny 1s green-screen overlay video
      final mkGreen = await Process.run(resolved.ffmpegPath, <String>[
        '-y',
        '-f', 'lavfi', '-i', 'color=c=0x00FF00:s=160x160:r=15:d=1',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
        greenMp4,
      ]);
      expect(mkGreen.exitCode, 0, reason: mkGreen.stderr.toString());

      // Generate valid minimal 2x2x2 identity+warm .cube 3D LUT
      File(lutFile).writeAsStringSync('''
TITLE "Cutkel Test Warm"
LUT_3D_SIZE 2
0.0 0.0 0.0
1.0 0.0 0.0
0.0 1.0 0.0
1.0 1.0 0.0
0.0 0.0 0.9
1.0 0.0 0.9
0.0 1.0 0.9
1.0 1.0 0.9
''');

      // Generate solid white-on-black mask PNG via FFmpeg for pure Dart VM test
      final mkMask = await Process.run(resolved.ffmpegPath, <String>[
        '-y',
        '-f', 'lavfi', '-i', 'color=c=white:s=160x160:d=0.1',
        '-frames:v', '1',
        maskPng,
      ]);
      expect(mkMask.exitCode, 0, reason: mkMask.stderr.toString());

      final project = CutkelProject(
        id: 'p_e2e_150',
        name: 'E2E Pro',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: mainMp4,
            displayName: 'main.mp4',
            durationMs: 1000,
            width: 320,
            height: 180,
            hasAudio: true,
          ),
          MediaAsset(
            id: 'a2',
            type: MediaAssetType.video,
            path: greenMp4,
            displayName: 'green.mp4',
            durationMs: 1000,
            width: 160,
            height: 160,
            hasAudio: false,
          ),
        ],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: 'a1',
            sourceInMs: 0,
            sourceOutMs: 1000,
            denoiseEnabled: true,
            normalizeAudio: true,
            colorAdjustments: ColorAdjustments(
              temperature: 0.35,
              vignette: 0.3,
              sharpen: 0.4,
              lutPath: lutFile,
            ),
          ),
        ],
        overlayClips: const <OverlayClip>[
          OverlayClip(
            id: 'ov1',
            assetId: 'a2',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 1000,
            chromaKeyEnabled: true,
            chromaKeyColorArgb: 0xFF00FF00,
            chromaKeySimilarity: 0.2,
            chromaKeyBlend: 0.08,
            cornerRadiusRatio: 0.5,
          ),
        ],
      );

      final executor = CliFfmpegExecutor(
        locator: locator,
        settingsReader: () => const CutkelSettings(),
      );
      final result = await executor.exportProject(
        project: project,
        settings: const ExportSettings(
          resolution: ExportResolution.hd720,
          fps: 15,
        ),
        outputPath: outMp4,
        tempWorkDir: p.join(tmp.path, 'work'),
        textOverlays: const <RasterizedTextOverlay>[],
        overlayMasks: <RasterizedOverlayMask>[
          RasterizedOverlayMask(overlayClipId: 'ov1', pngPath: maskPng),
        ],
      );

      expect(File(result.outputPath).existsSync(), isTrue);
      expect(result.fileSizeBytes, greaterThan(1000));
    });
  });

  group('v1.5.0 Localization (en, ckb RTL, ar RTL) & Dialog Safety', () {
    testWidgets(
      'Switches cleanly across English, Kurdish Sorani (RTL), and Arabic (RTL) across all 4 tabs and opens dialogs without MaterialLocalizations error',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              projectListProvider.overrideWith(_EmptyProjects.new),
              settingsProvider.overrideWith(
                () => _InMemorySettingsNotifier(const CutkelSettings()),
              ),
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
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Starts in English LTR
        expect(find.text('Home'), findsOneWidget);
        expect(find.text('Recents'), findsOneWidget);

        // Open Settings tab and switch to Kurdish Sorani (ckb, RTL)
        await tester.tap(find.byKey(const ValueKey<String>('dock_tab_3')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('LANGUAGE'), findsOneWidget);
        expect(find.text('کوردی (سۆرانی)'), findsOneWidget);
        expect(find.text('العربية'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey<String>('lang_option_ckb')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Verify Kurdish Sorani strings + RTL directionality across all 4 tabs
        expect(find.text('ڕێکخستنەکان'), findsWidgets);
        final dirCkb = Directionality.of(
          tester.element(find.byKey(const ValueKey<String>('dock_tab_3'))),
        );
        expect(dirCkb, TextDirection.rtl);

        // Visit Tools, Projects, and Home in Kurdish Sorani
        for (final tab in const <int>[2, 1, 0]) {
          await tester.tap(find.byKey(ValueKey<String>('dock_tab_$tab')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }
        expect(find.text('سەرەکی'), findsOneWidget);
        expect(find.text('دوایینەکان'), findsOneWidget);

        // Critical ckb safety: open New Project dialog + TextField inside Locale('ckb')
        await tester.tap(find.text('پڕۆژەی نوێ').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('پاشگەزبوونەوە'), findsOneWidget);
        await tester.tap(find.text('پاشگەزبوونەوە'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Switch to Arabic (ar, RTL)
        await tester.tap(find.byKey(const ValueKey<String>('dock_tab_3')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(const ValueKey<String>('lang_option_ar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('الإعدادات'), findsWidgets);
        await tester.tap(find.byKey(const ValueKey<String>('dock_tab_0')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('الرئيسية'), findsOneWidget);
        expect(find.text('الأخيرة'), findsOneWidget);
      },
    );

    testWidgets(
      'MobileTimeline enforces LTR time progression even under Kurdish Sorani RTL locale',
      (tester) async {
        tester.view.physicalSize = const Size(390, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ctrl = _FakeProController(
          const EditorState(
            project: CutkelProject(
              id: 'p_rtl_tl',
              name: 'RTL TL',
              createdAtMs: 1,
              updatedAtMs: 1,
            ),
            projectDir: r'C:\Cutkel\build\test_tmp\p_rtl_tl',
          ),
        );
        final playhead = ValueNotifier<int>(0);
        addTearDown(ctrl.dispose);
        addTearDown(playhead.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ckb'),
            supportedLocales: CutkelLocalizations.supportedLocales,
            localizationsDelegates: CutkelLocalizations.localizationsDelegates,
            builder: (_, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
            home: Scaffold(
              body: MobileTimeline(
                controller: ctrl,
                editorState: ctrl.state!,
                playheadMs: playhead,
                onSeek: (_, {exact = true}) {},
                onAddMedia: () {},
                onAddAudio: () {},
                onOpenTransition: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tlChild = find.descendant(
          of: find.byType(MobileTimeline),
          matching: find.byType(LayoutBuilder),
        );
        expect(
          Directionality.of(tester.element(tlChild.first)),
          TextDirection.ltr,
        );
      },
    );
  });

  group('v1.5.0 Pro Editor UI & All 12 Tools Smoke Tests', () {
    testWidgets(
      'MobileBottomToolbar & MobileToolPanel expose Chroma Key, Mask, Audio DSP, and Extended Color/LUT controls',
      (tester) async {
        tester.view.physicalSize = const Size(390, 460);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1) Overlay toolbar exposes Chroma and Mask
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: MobileBottomToolbar(
                selection: SelectedClipRef(
                  track: TrackKind.overlay,
                  clipId: 'ov1',
                ),
                isReversed: false,
                canDetachAudio: false,
                onDeselect: _noop,
                onAction: _noopStr,
              ),
            ),
          ),
        );
        expect(find.text('Opacity'), findsOneWidget);
        expect(find.text('Chroma'), findsOneWidget);
        expect(find.text('Mask'), findsOneWidget);

        // 2) MobileToolPanel toggles Chroma Key, Mask, Audio DSP, and Extended Adjust
        const project = CutkelProject(
          id: 'p_pro_ui',
          name: 'Pro UI',
          createdAtMs: 1,
          updatedAtMs: 1,
          videoClips: <VideoClip>[
            VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 4000),
          ],
          overlayClips: <OverlayClip>[
            OverlayClip(
              id: 'ov1',
              assetId: 'a2',
              timelineStartMs: 0,
              sourceInMs: 0,
              sourceOutMs: 3000,
            ),
          ],
        );

        final ctrl = _FakeProController(
          const EditorState(
            project: project,
            projectDir: r'C:\Cutkel\build\test_tmp\p_pro_ui',
            selection: SelectedClipRef(track: TrackKind.overlay, clipId: 'ov1'),
          ),
        );
        addTearDown(ctrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) => MobileToolPanel(
                  kind: MobileToolKind.chromaKey,
                  controller: ctrl,
                  editorState: ctrl.state!,
                  playheadMs: 0,
                  onDone: _noop,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Chroma Key'), findsWidgets);
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(ctrl.state!.project.overlayClips.first.chromaKeyEnabled, isTrue);
        expect(find.text('Green'), findsOneWidget);
        expect(find.text('Blue'), findsOneWidget);
        expect(find.text('Black'), findsOneWidget);

        // Mask panel
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) => MobileToolPanel(
                  kind: MobileToolKind.mask,
                  controller: ctrl,
                  editorState: ctrl.state!,
                  playheadMs: 0,
                  onDone: _noop,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Circle'));
        await tester.pumpAndSettle();
        expect(ctrl.state!.project.overlayClips.first.cornerRadiusRatio, 0.5);

        // Video Volume panel with Denoise & Normalize
        final videoCtrl = _FakeProController(
          const EditorState(
            project: project,
            projectDir: r'C:\Cutkel\build\test_tmp\p_pro_ui',
            selection: SelectedClipRef(track: TrackKind.video, clipId: 'v1'),
          ),
        );
        addTearDown(videoCtrl.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListenableBuilder(
                listenable: videoCtrl,
                builder: (_, _) => MobileToolPanel(
                  kind: MobileToolKind.volume,
                  controller: videoCtrl,
                  editorState: videoCtrl.state!,
                  playheadMs: 0,
                  onDone: _noop,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Denoise'));
        await tester.tap(find.text('Normalize'));
        await tester.pumpAndSettle();
        expect(videoCtrl.state!.project.videoClips.first.denoiseEnabled, isTrue);
        expect(videoCtrl.state!.project.videoClips.first.normalizeAudio, isTrue);

        // Adjust panel exposes Temperature, Vignette, Sharpen, and Import .cube LUT
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListenableBuilder(
                listenable: videoCtrl,
                builder: (_, _) => MobileToolPanel(
                  kind: MobileToolKind.adjust,
                  controller: videoCtrl,
                  editorState: videoCtrl.state!,
                  playheadMs: 0,
                  onDone: _noop,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Temperature'), findsOneWidget);
        expect(find.text('Vignette'), findsOneWidget);
        expect(find.text('Sharpen'), findsOneWidget);
        expect(find.text('Import .cube LUT'), findsOneWidget);
      },
    );

    testWidgets(
      'All 13 standalone Tools screens render cleanly at 390x844 (mobile) and 1280x720 (desktop)',
      (tester) async {
        final toolScreens = <MediaToolKind, Widget Function()>{
          MediaToolKind.compressVideo: () => const VideoCompressorScreen(),
          MediaToolKind.compressImage: () => const ImageCompressorScreen(),
          MediaToolKind.quickTrim: () => const QuickTrimScreen(),
          MediaToolKind.videoToAudio: () => const VideoToAudioScreen(),
          MediaToolKind.textToSpeech: () => const TextToSpeechScreen(),
          MediaToolKind.mergeVideos: () => const MergeVideosScreen(),
          MediaToolKind.muteVideo: () => const MuteVideoScreen(),
          MediaToolKind.removeSilence: () => const RemoveSilenceScreen(),
          MediaToolKind.speedReverse: () => const SpeedReverseScreen(),
          MediaToolKind.resizeRatio: () => const ResizeAspectScreen(),
          MediaToolKind.formatConverter: () => const FormatConverterScreen(),
          MediaToolKind.extractFrame: () => const ExtractFrameScreen(),
          MediaToolKind.burnSubtitles: () => const BurnSubtitlesScreen(),
        };

        expect(toolScreens.length, MediaToolKind.values.length);

        for (final viewport in const <Size>[
          Size(390, 844),
          Size(1280, 720),
        ]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          for (final entry in toolScreens.entries) {
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  projectRepositoryProvider.overrideWithValue(
                    LocalProjectRepository(
                      rootOverridePath: r'C:\Cutkel\build\test_tmp\smoke_tools',
                    ),
                  ),
                ],
                child: MaterialApp(
                  supportedLocales: CutkelLocalizations.supportedLocales,
                  localizationsDelegates:
                      CutkelLocalizations.localizationsDelegates,
                  home: entry.value(),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 150));

            expect(
              tester.takeException(),
              isNull,
              reason:
                  '${entry.key.name} threw an exception at ${viewport.width}x${viewport.height}',
            );
          }
        }

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );
  });
}

void _noop() {}
void _noopStr(String _) {}
