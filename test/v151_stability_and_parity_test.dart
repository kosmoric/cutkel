import 'dart:io';

import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/core/utils/atomic_file_writer.dart';
import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/canvas_background.dart';
import 'package:cutkel/domain/models/clip_transform.dart';
import 'package:cutkel/domain/models/color_adjustments.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/features/editor/editor_controller.dart';
import 'package:cutkel/features/editor/mobile/mobile_tool_panel.dart';
import 'package:cutkel/features/editor/widgets/media_bin_panel.dart';
import 'package:cutkel/features/export/export_dialog.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/fonts/font_manager_service.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/preview/media_kit_preview_engine.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _StubEditorController extends EditorSessionController {
  _StubEditorController(EditorState initial)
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
  String? lastUpdatedVideoClipId;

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
    ClipTransform? transform,
    List<TransformKeyframe>? keyframes,
    dynamic transitionOut,
    bool recordUndo = true,
  }) {
    lastUpdatedVideoClipId = clipId;
    final updated = _fakeState.project.videoClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(colorAdjustments: colorAdjustments ?? c.colorAdjustments);
    }).toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(videoClips: updated),
    );
    notifyListeners();
  }
}

void main() {
  group('v1.5.1 Stability & Parity Regression Tests', () {
    test('ColorAdjustments escapes apostrophes for two-pass FFmpeg lavfi lut3d',
        () {
      const raw = r"C:\Users\O'Brien\My LUTs\Director's Cut.cube";
      final escaped = ColorAdjustments.escapeFfmpegFilterPath(raw);
      expect(escaped, contains(r"C\:/Users/"));
      expect(escaped, contains(r"'\\\''"));
      final filter = const ColorAdjustments(lutPath: raw).toFfmpegFilter();
      expect(filter, "lut3d=file='$escaped'");
    });

    test('Live FFmpeg lut3d succeeds with path containing spaces and apostrophes',
        () async {
      final resolved = await const FfmpegLocator().locate();
      if (resolved == null) return;

      final tmp = await Directory.systemTemp.createTemp('cutkel_lut_quote_');
      try {
        final nested = Directory(p.join(tmp.path, "O'Brien's Folder"));
        await nested.create(recursive: true);
        final lutPath = p.join(nested.path, "Director's Look.cube");
        await File(lutPath).writeAsString(
          'LUT_3D_SIZE 2\n'
          '0.0 0.0 0.0\n'
          '1.0 0.0 0.0\n'
          '0.0 1.0 0.0\n'
          '1.0 1.0 0.0\n'
          '0.0 0.0 1.0\n'
          '1.0 0.0 1.0\n'
          '0.0 1.0 1.0\n'
          '1.0 1.0 1.0\n',
        );
        final lutFilter = ColorAdjustments(lutPath: lutPath).toFfmpegFilter();
        final fgFile = File(p.join(tmp.path, 'fg.txt'));
        await fgFile.writeAsString('[0:v]$lutFilter[vout]');

        final major = CliFfmpegExecutor.parseFfmpegMajorVersion(
          (await Process.run(resolved.ffmpegPath, const <String>['-version']))
              .stdout
              .toString(),
        );
        final flag =
            (major == null || major < 7) ? '-filter_complex_script' : '-/filter_complex';

        final res = await Process.run(
          resolved.ffmpegPath,
          <String>[
            '-y',
            '-hide_banner',
            '-loglevel',
            'error',
            '-f',
            'lavfi',
            '-i',
            'color=c=blue:s=64x64:d=0.1',
            flag,
            fgFile.path,
            '-map',
            '[vout]',
            '-f',
            'null',
            '-',
          ],
          runInShell: false,
        );
        expect(res.exitCode, 0, reason: res.stderr.toString());
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('parseCubeLutLines samples true 3D neutral diagonal & detects B&W LUT',
        () {
      // Identity 2x2x2 cube
      final identity = ColorAdjustments.parseCubeLutLines(const <String>[
        'LUT_3D_SIZE 2',
        '0.0 0.0 0.0',
        '1.0 0.0 0.0',
        '0.0 1.0 0.0',
        '1.0 1.0 0.0',
        '0.0 0.0 1.0',
        '1.0 0.0 1.0',
        '0.0 1.0 1.0',
        '1.0 1.0 1.0',
      ]);
      expect(identity, isNotNull);
      expect(identity!.rGain, closeTo(1.0, 0.01));
      expect(identity.gGain, closeTo(1.0, 0.01));
      expect(identity.bGain, closeTo(1.0, 0.01));
      expect(identity.contrast, closeTo(1.0, 0.01));
      expect(identity.saturation, closeTo(1.0, 0.01));

      // Monochrome B&W 2x2x2 cube (all primaries collapse to Rec.709 gray)
      final bw = ColorAdjustments.parseCubeLutLines(const <String>[
        'LUT_3D_SIZE 2',
        '0.0 0.0 0.0',
        '0.21 0.21 0.21',
        '0.72 0.72 0.72',
        '0.93 0.93 0.93',
        '0.07 0.07 0.07',
        '0.28 0.28 0.28',
        '0.79 0.79 0.79',
        '1.0 1.0 1.0',
      ]);
      expect(bw, isNotNull);
      expect(bw!.saturation, closeTo(0.0, 0.01));
    });

    test(
        'Filtergraph runs vignette BEFORE fine rotation and preserves alpha on all overlay masks',
        () {
      final project = CutkelProject(
        id: 'p_alpha',
        name: 'Alpha Parity',
        createdAtMs: 1,
        updatedAtMs: 1,
        canvasBackground: CanvasBackgroundMode.solidWhite,
        assets: const <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: 'C:/media/clip.mp4',
            displayName: 'clip.mp4',
            durationMs: 4000,
            width: 1920,
            height: 1080,
            hasAudio: false,
          ),
          MediaAsset(
            id: 'ov_png',
            type: MediaAssetType.image,
            path: 'C:/media/sticker.png',
            displayName: 'sticker.png',
            durationMs: 4000,
            width: 800,
            height: 400,
            hasAudio: false,
          ),
        ],
        videoClips: const <VideoClip>[
          VideoClip(
            id: 'v1',
            assetId: 'a1',
            sourceInMs: 0,
            sourceOutMs: 4000,
            colorAdjustments: ColorAdjustments(vignette: 0.6),
            transform: ClipTransform(fineRotationDeg: 14.0),
          ),
        ],
        overlayClips: const <OverlayClip>[
          OverlayClip(
            id: 'ov1',
            assetId: 'ov_png',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 3000,
            chromaKeyEnabled: false,
            cornerRadiusRatio: 0.5,
            transform: ClipTransform(
              cropLeft: 0.1,
              cropRight: 0.1,
              rotationSteps90: 1,
              fineRotationDeg: 10.0,
            ),
            keyframes: <TransformKeyframe>[
              TransformKeyframe(id: 'k1', timeOffsetMs: 0, rotationDeg: 0),
              TransformKeyframe(id: 'k2', timeOffsetMs: 2000, rotationDeg: 45),
            ],
          ),
        ],
      );

      final masks = const <RasterizedOverlayMask>[
        RasterizedOverlayMask(
          overlayClipId: 'ov1',
          pngPath: 'C:/tmp/mask_0.png',
        ),
      ];

      final legacyPlan = FfmpegFiltergraphBuilder.build(
        project: project,
        settings: const ExportSettings(),
        overlayMasks: masks,
        useScaleRef: false,
      );
      final g = legacyPlan.filterComplexScript;

      // 1) Main clip: vignette appears BEFORE rotate(...fillcolor=none)
      final vigIdx = g.indexOf('vignette=angle=');
      final rotIdx = g.indexOf('fillcolor=none');
      expect(vigIdx, greaterThanOrEqualTo(0));
      expect(rotIdx, greaterThan(vigIdx));

      // 2) Overlay mask preserves alpha even with chromaKeyEnabled == false
      expect(g, contains('scale2ref'));
      expect(g, contains('alphaextract'));
      expect(g, contains('blend=all_mode=multiply'));
      expect(g, contains('alphamerge'));

      // 3) Keyframed rotation expands bounds to diagonal so corners aren't clipped
      expect(g, contains("ow='ceil(hypot(iw,ih)/2)*2':oh='ceil(hypot(iw,ih)/2)*2'"));

      // 4) Modern FFmpeg >= 7.1 plan uses scale=rw:rh instead of deprecated scale2ref
      final modernPlan = FfmpegFiltergraphBuilder.build(
        project: project,
        settings: const ExportSettings(),
        overlayMasks: masks,
        useScaleRef: true,
      );
      expect(modernPlan.filterComplexScript, contains('scale=rw:rh'));
      expect(modernPlan.filterComplexScript, isNot(contains('scale2ref')));

      // 5) Post-transform aspect ratio reflects crop + 90° transpose
      const tr = ClipTransform(
        cropLeft: 0.25,
        cropRight: 0.25,
        rotationSteps90: 1,
      );
      // 1600x800 cropped to 800x800 then transposed 90° => 1.0
      expect(tr.postTransformAspectRatio(1600, 800), closeTo(1.0, 0.001));
    });

    test('FontManagerService preserves Kurdish/Arabic Unicode font names & allows re-import',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      expect(FontManagerService.sanitizeFontFamilyName('نالی'), 'نالی');
      expect(FontManagerService.sanitizeFontFamilyName('روداو Bold'), 'روداو Bold');
      expect(FontManagerService.sanitizeFontFamilyName('   '), 'CustomFont');

      final tmp = await Directory.systemTemp.createTemp('cutkel_fonts_');
      try {
        final repo = LocalProjectRepository(rootOverridePath: tmp.path);
        final fm = FontManagerService(repo: repo);
        // Copy bundled Inter font under Kurdish & Arabic filenames
        final srcFont = File(p.join(Directory.current.path, 'assets', 'fonts', 'Inter-Regular.ttf'));
        if (!await srcFont.exists()) return;

        final kurdishSrc = p.join(tmp.path, 'نالی.ttf');
        final arabicSrc = p.join(tmp.path, 'روداو.ttf');
        await srcFont.copy(kurdishSrc);
        await srcFont.copy(arabicSrc);

        final f1 = await fm.importFont(kurdishSrc);
        final f2 = await fm.importFont(arabicSrc);
        expect(f1.familyName, 'نالی');
        expect(f2.familyName, 'روداو');
        expect(f1.filePath, isNot(equals(f2.filePath)));

        // Remove and re-import same Kurdish font cleanly
        await fm.removeFont('نالی');
        expect(fm.availableFonts.any((f) => f.familyName == 'نالی'), isFalse);
        final f1Again = await fm.importFont(kurdishSrc);
        expect(f1Again.familyName, 'نالی');
        expect(fm.availableFonts.any((f) => f.familyName == 'نالی'), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('Audio-only preview duration and libmpv DSP af string work cleanly', () {
      final audioOnlyProject = CutkelProject(
        id: 'p_audio',
        name: 'Podcast Mix',
        createdAtMs: 1,
        updatedAtMs: 1,
        audioClips: const <AudioClip>[
          AudioClip(
            id: 'ac1',
            assetId: 'a1',
            timelineStartMs: 500,
            sourceInMs: 0,
            sourceOutMs: 12000,
          ),
        ],
      );
      expect(audioOnlyProject.videoDurationMs, 0);
      expect(MediaKitPreviewEngine.effectiveDurationMs(audioOnlyProject), 12500);

      expect(
        MediaKitPreviewEngine.buildPreviewAudioFilter(
          denoiseEnabled: false,
          normalizeAudio: false,
        ),
        '',
      );
      expect(
        MediaKitPreviewEngine.buildPreviewAudioFilter(
          denoiseEnabled: true,
          normalizeAudio: false,
        ),
        'lavfi=[highpass=f=80,afftdn=nf=-25]',
      );
      expect(
        MediaKitPreviewEngine.buildPreviewAudioFilter(
          denoiseEnabled: true,
          normalizeAudio: true,
        ),
        'lavfi=[highpass=f=80,afftdn=nf=-25],lavfi=[dynaudnorm=f=150:g=15]',
      );
    });

    test('Export filename sanitization strips path separators & reserved chars',
        () {
      expect(sanitizeExportFileBaseName('my/bad:name*?.mp4'), 'my_bad_name__');
      expect(sanitizeExportFileBaseName('  ...  '), 'cutkel_export');
      expect(sanitizeExportFileBaseName('final_cut.WAV'), 'final_cut');
      expect(sanitizeExportFileBaseName('کلیپی نوێ'), 'کلیپی نوێ');
    });

    test('Concurrent writeFileAtomic calls and streamCopyFile are race-free',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_atomic_');
      try {
        final target = p.join(tmp.path, 'project.json');
        await Future.wait(
          List<Future<void>>.generate(
            12,
            (i) => writeFileAtomic(target, '{"rev": $i}'),
          ),
        );
        final finalContent = await File(target).readAsString();
        expect(finalContent, startsWith('{"rev": '));

        final entries = await tmp.list().toList();
        expect(
          entries.where((e) => e.path.endsWith('.tmp') || e.path.endsWith('.bak')),
          isEmpty,
        );

        final copied = p.join(tmp.path, 'sub', 'copied.json');
        await MediaPickerService.streamCopyFile(target, copied);
        expect(await File(copied).readAsString(), finalContent);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('duplicateProject copies luts/ & rewrites lutPath; CacheManager excludes cover.jpg',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_dup_');
      try {
        final repo = LocalProjectRepository(rootOverridePath: tmp.path);
        final created = await repo.createProject(name: 'Graded Project');
        final srcDir = await repo.projectDirectoryPath(created.id);

        final lutFile = File(p.join(srcDir, 'luts', 'abc_cinema.cube'));
        await lutFile.parent.create(recursive: true);
        await lutFile.writeAsString('LUT_3D_SIZE 2\n');

        final coverFile = File(p.join(srcDir, 'cache', 'cover.jpg'));
        await coverFile.parent.create(recursive: true);
        await coverFile.writeAsBytes(List<int>.filled(2048, 7));

        final thumbFile = File(p.join(srcDir, 'cache', 'thumbnails', 't1.jpg'));
        await thumbFile.parent.create(recursive: true);
        await thumbFile.writeAsBytes(List<int>.filled(4096, 9));

        const cache = CacheManager();
        expect(await cache.computeTotalCacheBytes(tmp.path), 4096);
        await cache.clearAllCaches(tmp.path);
        expect(await cache.computeTotalCacheBytes(tmp.path), 0);
        expect(await coverFile.exists(), isTrue);

        final graded = created.copyWith(
          videoClips: <VideoClip>[
            VideoClip(
              id: 'vc1',
              assetId: 'a1',
              sourceInMs: 0,
              sourceOutMs: 2000,
              colorAdjustments: ColorAdjustments(lutPath: lutFile.path),
            ),
          ],
          overlayClips: <OverlayClip>[
            OverlayClip(
              id: 'ov1',
              assetId: 'a1',
              timelineStartMs: 0,
              sourceInMs: 0,
              sourceOutMs: 2000,
              colorAdjustments: ColorAdjustments(lutPath: lutFile.path),
            ),
          ],
        );
        await repo.saveProject(graded);

        final dup = await repo.duplicateProject(created.id);
        final dupLutVideo = dup.videoClips.first.colorAdjustments.lutPath!;
        final dupLutOverlay = dup.overlayClips.first.colorAdjustments.lutPath!;
        expect(dupLutVideo, isNot(equals(lutFile.path)));
        expect(dupLutOverlay, equals(dupLutVideo));
        expect(await File(dupLutVideo).exists(), isTrue);

        // Deleting original must leave duplicate's LUT intact.
        await repo.deleteProject(created.id);
        expect(await File(dupLutVideo).exists(), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    testWidgets('MediaBinPanel Text tab scrolls cleanly at 1280x720 without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final project = CutkelProject(
        id: 'p_bin',
        name: 'Bin Test',
        createdAtMs: 1,
        updatedAtMs: 1,
      );
      final ctrl = _StubEditorController(
        EditorState(
          project: project,
          projectDir: r'C:\Cutkel\build\test_tmp\p_bin',
        ),
      );
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              height: 320,
              child: MediaBinPanel(
                activeTab: 1,
                controller: ctrl,
                editorState: ctrl.state!,
                onAddText: () {},
                onOpenVoiceover: () {},
                currentPlayheadMs: () => 0,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Import .srt'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Import .srt'), findsOneWidget);
      expect(find.text('Export .srt'), findsOneWidget);
    });

    testWidgets('MobileToolPanel Adjust targets clip under playhead when unselected',
        (tester) async {
      tester.view.physicalSize = const Size(390, 420);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final project = CutkelProject(
        id: 'p_adj',
        name: 'Adjust Test',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: 'C:/fake/1.mp4',
            displayName: '1.mp4',
            durationMs: 3000,
          ),
          MediaAsset(
            id: 'a2',
            type: MediaAssetType.video,
            path: 'C:/fake/2.mp4',
            displayName: '2.mp4',
            durationMs: 3000,
          ),
        ],
        videoClips: const <VideoClip>[
          VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 3000),
          VideoClip(id: 'v2', assetId: 'a2', sourceInMs: 0, sourceOutMs: 3000),
        ],
      );
      final ctrl = _StubEditorController(
        EditorState(
          project: project,
          projectDir: r'C:\Cutkel\build\test_tmp\p_adj',
        ),
      );
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobileToolPanel(
              kind: MobileToolKind.adjust,
              controller: ctrl,
              editorState: ctrl.state!,
              // Playhead at 4500ms is inside clip v2 (3000..6000ms)
              playheadMs: 4500,
              onDone: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Drag first slider (Brightness) slightly to trigger update
      final slider = find.byType(Slider).first;
      await tester.drag(slider, const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(ctrl.lastUpdatedVideoClipId, 'v2');
    });
  });
}
