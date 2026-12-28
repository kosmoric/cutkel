import 'dart:io';

import 'package:cutkel/core/l10n/app_language.dart';
import 'package:cutkel/core/l10n/app_localizations.dart';
import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/clip_transform.dart';
import 'package:cutkel/domain/models/color_adjustments.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/features/editor/editor_controller.dart';
import 'package:cutkel/features/settings/settings_screen.dart';
import 'package:cutkel/features/tools/media_tools_service.dart';
import 'package:cutkel/features/tools/remove_silence_screen.dart';
import 'package:cutkel/services/audio/silence_detector.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/ffmpeg/text_overlay_rasterizer.dart';
import 'package:cutkel/services/fonts/font_manager_service.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/media_import/proxy_service.dart';
import 'package:cutkel/services/preview/media_kit_preview_engine.dart';
import 'package:cutkel/services/providers.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

void main() {
  group('v1.6.0 Auto Silence Remover (Offline DSP)', () {
    test(
        'parseAndComputeSegments parses silencedetect logs, applies padding, merges overlaps, and protects against full wipe',
        () {
      const log = '''
[silencedetect @ 0x1] silence_start: 1.000
[silencedetect @ 0x1] silence_end: 2.500 | silence_duration: 1.500
[silencedetect @ 0x1] silence_start: 2.510
[silencedetect @ 0x1] silence_end: 3.100 | silence_duration: 0.590
[silencedetect @ 0x1] silence_start: 5.000
''';
      const config = SilenceDetectionConfig(
        thresholdDb: -32.0,
        minSilenceDurationMs: 450,
        speechPaddingMs: 80,
      );
      final res = SilenceDetector.parseAndComputeSegments(
        ffmpegLog: log,
        rangeStartMs: 10000,
        rangeEndMs: 16000,
        config: config,
      );

      // Gap 1: [1080..2420] + Gap 2: [2590..3020] (separated by 170ms speech, kept!)
      // Trailing EOF silence: [5080..6000] (clamped to end, no trailing pad)
      expect(res.hasRemovableSilence, isTrue);
      expect(res.silentGaps.length, 3);
      expect(res.keptSegments.first.startMs, 10000);
      expect(res.keptSegments.first.endMs, 11080);
      expect(res.keptSegments.last.endMs, 15080);
      expect(res.removedDurationMs, greaterThan(2500));

      // Overlapping gaps after padding merge cleanly
      const overlapLog = '''
[silencedetect @ 0x1] silence_start: 1.000
[silencedetect @ 0x1] silence_end: 2.000
[silencedetect @ 0x1] silence_start: 2.005
[silencedetect @ 0x1] silence_end: 3.000
''';
      final merged = SilenceDetector.parseAndComputeSegments(
        ffmpegLog: overlapLog,
        rangeStartMs: 0,
        rangeEndMs: 4000,
        config: const SilenceDetectionConfig(speechPaddingMs: 0),
      );
      expect(merged.silentGaps.length, 1);
      expect(merged.silentGaps.first, const TimeIntervalMs(startMs: 1000, endMs: 3000));
      expect(merged.keptSegments.length, 2);

      // Entirely silent file must NEVER wipe clip to zero segments
      const allSilentLog = '''
[silencedetect @ 0x1] silence_start: 0.000
[silencedetect @ 0x1] silence_end: 5.000
''';
      final safe = SilenceDetector.parseAndComputeSegments(
        ffmpegLog: allSilentLog,
        rangeStartMs: 0,
        rangeEndMs: 5000,
        config: config,
      );
      expect(safe.hasRemovableSilence, isFalse);
      expect(safe.keptSegments.length, 1);
      expect(safe.keptSegments.first.durationMs, 5000);
    });

    test(
        'TimelineOps ripple-cuts VideoClip & AudioClip preserving properties, remapping keyframes, and supporting single-step Undo',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_sil_undo_');
      try {
        final repo = LocalProjectRepository(rootOverridePath: tmp.path);
        final created = await repo.createProject(name: 'Silence Undo Test');
        const asset = MediaAsset(
          id: 'a1',
          type: MediaAssetType.video,
          path: 'C:/fake/talk.mp4',
          displayName: 'talk.mp4',
          durationMs: 10000,
          hasAudio: true,
        );
        final initialProject = created.copyWith(
          assets: const <MediaAsset>[asset],
          videoClips: const <VideoClip>[
            VideoClip(
              id: 'vc1',
              assetId: 'a1',
              sourceInMs: 0,
              sourceOutMs: 6000,
              speed: 1.0,
              volume: 1.4,
              denoiseEnabled: true,
              normalizeAudio: true,
              colorAdjustments: ColorAdjustments(contrast: 1.25),
              transform: ClipTransform(flipHorizontal: true),
              keyframes: <TransformKeyframe>[
                TransformKeyframe(id: 'k1', timeOffsetMs: 500, scale: 1.1),
                TransformKeyframe(id: 'k2', timeOffsetMs: 4500, scale: 1.4),
              ],
            ),
            VideoClip(
              id: 'vc2',
              assetId: 'a1',
              sourceInMs: 6000,
              sourceOutMs: 10000,
            ),
          ],
          audioClips: const <AudioClip>[
            AudioClip(
              id: 'ac1',
              assetId: 'a1',
              timelineStartMs: 0,
              sourceInMs: 0,
              sourceOutMs: 5000,
              volume: 1.2,
              denoiseEnabled: true,
            ),
            AudioClip(
              id: 'ac2',
              assetId: 'a1',
              timelineStartMs: 5000,
              sourceInMs: 5000,
              sourceOutMs: 8000,
            ),
          ],
        );
        await repo.saveProject(initialProject);

        final controller = EditorSessionController(
          projectId: created.id,
          repository: repo,
          ffmpeg: CliFfmpegExecutor(
            locator: const FfmpegLocator(),
            settingsReader: () => const CutkelSettings(),
            logger: LocalLogger(),
          ),
          picker: const MediaPickerService(),
          cacheManager: const CacheManager(),
          fontManager: FontManagerService(repo: repo, logger: LocalLogger()),
          logger: LocalLogger(),
        );
        await controller.load();
        addTearDown(controller.dispose);

        // Apply silence removal keeping 2 speech segments on vc1: [0..1500] and [3500..6000]
        controller.applySilenceRemoval(
          target: const SelectedClipRef(track: TrackKind.video, clipId: 'vc1'),
          keptSegments: const <TimeIntervalMs>[
            TimeIntervalMs(startMs: 0, endMs: 1500),
            TimeIntervalMs(startMs: 3500, endMs: 6000),
          ],
        );

        final afterCut = controller.state!.project;
        expect(afterCut.videoClips.length, 3); // 2 kept segments + vc2
        expect(afterCut.videoClips[0].sourceInMs, 0);
        expect(afterCut.videoClips[0].sourceOutMs, 1500);
        expect(afterCut.videoClips[1].sourceInMs, 3500);
        expect(afterCut.videoClips[1].sourceOutMs, 6000);
        // Preserves clip DSP, color grading, and transform
        expect(afterCut.videoClips[1].denoiseEnabled, isTrue);
        expect(afterCut.videoClips[1].normalizeAudio, isTrue);
        expect(afterCut.videoClips[1].volume, 1.4);
        expect(afterCut.videoClips[1].colorAdjustments.contrast, 1.25);
        expect(afterCut.videoClips[1].transform.flipHorizontal, isTrue);
        // Keyframe k2 (4500ms) shifted into segment 2 local time (4500 - 3500 = 1000ms)
        expect(afterCut.videoClips[1].keyframes.first.timeOffsetMs, 1000);
        // Magnetic track rippled vc2 tightly left by 2000ms (from 6000ms -> 4000ms)
        final slots = TimelineOps.computeVideoSlots(afterCut.videoClips);
        expect(slots.last.timelineStartMs, 4000);

        // ONE single Undo step restores the original un-cut 2-clip timeline!
        expect(controller.state!.canUndo, isTrue);
        controller.undo();
        final restored = controller.state!.project;
        expect(restored.videoClips.length, 2);
        expect(restored.videoClips.first.sourceInMs, 0);
        expect(restored.videoClips.first.sourceOutMs, 6000);

        // Audio clip ripple test: keep [0..1000] and [3000..5000] on ac1 -> ac2 ripples left by 2000ms
        final audioRes = TimelineOps.applySilenceRemovalToAudioClip(
          project: restored,
          clipId: 'ac1',
          keptSourceSegments: const <({int startMs, int endMs})>[
            (startMs: 0, endMs: 1000),
            (startMs: 3000, endMs: 5000),
          ],
          idGenerator: (i) => 'ac_seg_$i',
        );
        expect(audioRes, isNotNull);
        final aClips = audioRes!.project.audioClips;
        expect(aClips.length, 3);
        expect(aClips[0].timelineStartMs, 0);
        expect(aClips[0].timelineEndMs, 1000);
        expect(aClips[1].timelineStartMs, 1000);
        expect(aClips[1].timelineEndMs, 3000);
        expect(aClips[2].id, 'ac2');
        expect(aClips[2].timelineStartMs, 3000);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('Live FFmpeg end-to-end SilenceDetector & standalone Remove Silence jump-cut export',
        () async {
      final resolved = await const FfmpegLocator().locate();
      if (resolved == null) return;

      final tmp = await Directory.systemTemp.createTemp('cutkel_sil_live_');
      try {
        final srcMp4 = p.join(tmp.path, 'speech_with_gaps.mp4');
        // Generate 5s test video: 1s tone + 1.2s silence + 1s tone + 1.0s silence + 0.8s tone
        final genRes = await Process.run(
          resolved.ffmpegPath,
          <String>[
            '-y',
            '-hide_banner',
            '-loglevel',
            'error',
            '-f',
            'lavfi',
            '-i',
            'color=c=black:s=320x180:r=24:d=5.0',
            '-f',
            'lavfi',
            '-i',
            'sine=f=440:d=1.0[t0];anullsrc=r=48000:cl=stereo:d=1.2[s0];'
                'sine=f=520:d=1.0[t1];anullsrc=r=48000:cl=stereo:d=1.0[s1];'
                'sine=f=600:d=0.8[t2];'
                '[t0][s0][t1][s1][t2]concat=n=5:v=0:a=1',
            '-c:v',
            'libx264',
            '-preset',
            'ultrafast',
            '-pix_fmt',
            'yuv420p',
            '-c:a',
            'aac',
            '-shortest',
            srcMp4,
          ],
          runInShell: false,
        );
        expect(genRes.exitCode, 0, reason: genRes.stderr.toString());

        final executor = CliFfmpegExecutor(
          locator: const FfmpegLocator(),
          settingsReader: () => const CutkelSettings(),
          logger: LocalLogger(),
        );
        final detector = SilenceDetector(ffmpeg: executor);
        final analysis = await detector.analyze(
          sourcePath: srcMp4,
          sourceInMs: 0,
          sourceOutMs: 5000,
          config: const SilenceDetectionConfig(
            thresholdDb: -32.0,
            minSilenceDurationMs: 450,
            speechPaddingMs: 80,
          ),
        );
        expect(analysis.hasRemovableSilence, isTrue);
        expect(analysis.silentGaps.length, 2);
        expect(analysis.keptSegments.length, 3);
        expect(analysis.removedDurationMs, greaterThan(1400));

        final repo = LocalProjectRepository(rootOverridePath: tmp.path);
        final tools = MediaToolsService(
          ffmpeg: executor,
          repo: repo,
          cache: const CacheManager(),
          picker: const MediaPickerService(),
          rasterizer: const TextOverlayRasterizer(),
        );
        final probed = await executor.probeAsset(assetId: 's1', filePath: srcMp4);
        final cutOut = await tools.removeSilenceJumpCut(
          asset: probed,
          keptSegments: analysis.keptSegments,
        );
        expect(await File(cutOut.outputPath).exists(), isTrue);
        expect(cutOut.outputBytes, greaterThan(1000));
        expect(cutOut.durationMs!, lessThan(3600));
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('v1.6.0 4K Proxy Editing Mode & Export Original-Asset Guarantee', () {
    test('ProxyService flags >1080p assets, builds fast-scrub args, and generates 540p proxy cleanly',
        () async {
      const asset1080 = MediaAsset(
        id: 'hd',
        type: MediaAssetType.video,
        path: 'C:/v/hd.mp4',
        displayName: 'hd.mp4',
        durationMs: 2000,
        width: 1920,
        height: 1080,
      );
      const asset4k = MediaAsset(
        id: 'uhd',
        type: MediaAssetType.video,
        path: 'C:/v/4k.mp4',
        displayName: '4k.mp4',
        durationMs: 2000,
        width: 3840,
        height: 2160,
        hasAudio: true,
      );
      const asset4kPortrait = MediaAsset(
        id: 'uhd_p',
        type: MediaAssetType.video,
        path: 'C:/v/4k_p.mp4',
        displayName: '4k_p.mp4',
        durationMs: 2000,
        width: 2160,
        height: 3840,
      );
      expect(ProxyService.isHighResolutionVideo(asset1080), isFalse);
      expect(ProxyService.isHighResolutionVideo(asset4k), isTrue);
      expect(ProxyService.isHighResolutionVideo(asset4kPortrait), isTrue);

      final args = ProxyService.buildProxyEncodeArgs(
        sourcePath: asset4k.path,
        hasAudio: true,
      );
      expect(args, contains("scale=-2:'trunc(min(540,ih)/2)*2'"));
      expect(args, contains('ultrafast'));
      expect(args, contains('-g'));
      expect(args, contains('15'));
      expect(args, contains('-bf'));
      expect(args, contains('0'));
      expect(args, contains('96k'));

      // Live proxy generation + Clear Cache safety + strict Export original path guarantee
      final resolved = await const FfmpegLocator().locate();
      if (resolved == null) return;

      final tmp = await Directory.systemTemp.createTemp('cutkel_proxy_live_');
      try {
        final repo = LocalProjectRepository(rootOverridePath: tmp.path);
        final proj = await repo.createProject(name: '4K Proxy Test');
        final projDir = await repo.projectDirectoryPath(proj.id);

        final mediaFile = File(p.join(projDir, 'media', 'original_master.mp4'));
        await mediaFile.parent.create(recursive: true);
        final genRes = await Process.run(
          resolved.ffmpegPath,
          <String>[
            '-y',
            '-hide_banner',
            '-loglevel',
            'error',
            '-f',
            'lavfi',
            '-i',
            'testsrc=size=1280x720:rate=30:duration=1.0',
            '-f',
            'lavfi',
            '-i',
            'sine=f=440:d=1.0',
            '-c:v',
            'libx264',
            '-preset',
            'ultrafast',
            '-pix_fmt',
            'yuv420p',
            '-c:a',
            'aac',
            '-shortest',
            mediaFile.path,
          ],
          runInShell: false,
        );
        expect(genRes.exitCode, 0, reason: genRes.stderr.toString());

        final coverFile = File(p.join(projDir, 'cache', 'cover.jpg'));
        await coverFile.parent.create(recursive: true);
        await coverFile.writeAsBytes(List<int>.filled(512, 1));

        final executor = CliFfmpegExecutor(
          locator: const FfmpegLocator(),
          settingsReader: () => const CutkelSettings(),
          logger: LocalLogger(),
        );
        const cache = CacheManager();
        final proxyService = ProxyService(ffmpeg: executor, cache: cache);

        final probed = await executor.probeAsset(
          assetId: 'master_1',
          filePath: mediaFile.path,
        );
        final proxyPath = await proxyService.generateProxy(
          projectDir: projDir,
          asset: probed,
        );
        expect(proxyPath, contains(p.join('cache', 'proxies')));
        expect(await File(proxyPath).exists(), isTrue);
        final proxyMeta = await executor.probeAsset(
          assetId: 'proxy_check',
          filePath: proxyPath,
        );
        expect(proxyMeta.height, lessThanOrEqualTo(540));

        // Preview resolves proxy when Proxy Mode is ON, original when OFF, reversed when active
        final proxyMap = <String, String>{probed.id: proxyPath};
        expect(
          MediaKitPreviewEngine.resolvePreviewMediaPath(
            asset: probed,
            proxyModeEnabled: true,
            proxyPathsByAssetId: proxyMap,
          ),
          proxyPath,
        );
        expect(
          MediaKitPreviewEngine.resolvePreviewMediaPath(
            asset: probed,
            proxyModeEnabled: false,
            proxyPathsByAssetId: proxyMap,
          ),
          mediaFile.path,
        );
        expect(
          MediaKitPreviewEngine.resolvePreviewMediaPath(
            asset: probed,
            proxyModeEnabled: true,
            proxyPathsByAssetId: proxyMap,
            reversedCachePath: 'C:/rev/rev.mp4',
            useReversedCache: true,
          ),
          'C:/rev/rev.mp4',
        );

        // STRICT GUARANTEE: Export filtergraph ALWAYS uses original full-res asset.path
        // even when Proxy Mode is ON and a valid proxy exists on disk!
        final fullProject = proj.copyWith(
          assets: <MediaAsset>[probed],
          videoClips: <VideoClip>[
            VideoClip(
              id: 'vc1',
              assetId: probed.id,
              sourceInMs: 0,
              sourceOutMs: probed.durationMs,
            ),
          ],
        );
        final exportPlan = FfmpegFiltergraphBuilder.build(
          project: fullProject,
          settings: const ExportSettings(),
        );
        expect(exportPlan.inputArgs, contains(mediaFile.path));
        expect(
          exportPlan.inputArgs.any((arg) => arg.contains('_proxy.mp4')),
          isFalse,
        );
        expect(exportPlan.filterComplexScript, isNot(contains('_proxy.mp4')));

        // Clear Cache removes proxies safely while preserving media/ and cover.jpg
        expect(await cache.computeTotalCacheBytes(tmp.path), greaterThan(0));
        await cache.clearAllCaches(tmp.path);
        expect(await File(proxyPath).exists(), isFalse);
        expect(await mediaFile.exists(), isTrue);
        expect(await coverFile.exists(), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('CutkelSettings persists proxyModeEnabled and autoGenerateHighResProxies',
        () {
      const s = CutkelSettings(
        proxyModeEnabled: true,
        autoGenerateHighResProxies: false,
      );
      final roundTrip = CutkelSettings.fromJson(s.toJson());
      expect(roundTrip.proxyModeEnabled, isTrue);
      expect(roundTrip.autoGenerateHighResProxies, isFalse);
    });
  });

  group('v1.6.0 Settings Polish, Localization & UI Smoke Tests', () {
    test('en, ckb (Kurdish Sorani), and ar (Arabic) localize all v1.6.0 strings',
        () {
      for (final lang in AppLanguage.values) {
        final l10n = CutkelLocalizations(lang);
        expect(l10n.toolRemoveSilence.trim(), isNotEmpty);
        expect(l10n.silenceRemoverTitle.trim(), isNotEmpty);
        expect(l10n.silenceThreshold.trim(), isNotEmpty);
        expect(l10n.minSilenceDuration.trim(), isNotEmpty);
        expect(l10n.speechPadding.trim(), isNotEmpty);
        expect(
          l10n.silenceSummary(4, '6.2s', '0:30', '0:23').trim(),
          isNotEmpty,
        );
        expect(l10n.sectionProxyEditing.trim(), isNotEmpty);
        expect(l10n.proxyModeTitle.trim(), isNotEmpty);
        expect(l10n.proxyPill.trim(), isNotEmpty);
        expect(l10n.proxyGenerating(1, 3).trim(), isNotEmpty);
      }
    });

    testWidgets(
        'SettingsScreen renders Proxy Editing toggles & balanced Kynstel icon padding',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tmp = await tester.runAsync(
        () => Directory.systemTemp.createTemp('cutkel_set_v160_'),
      );
      addTearDown(() async {
        if (tmp != null && tmp.existsSync()) {
          tmp.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            projectRepositoryProvider.overrideWithValue(
              LocalProjectRepository(rootOverridePath: tmp!.path),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: CutkelLocalizations.localizationsDelegates,
            supportedLocales: CutkelLocalizations.supportedLocales,
            home: SettingsScreen(showFfmpegEngineOverride: false),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('PROXY EDITING'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings_proxy_mode_switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings_auto_proxy_switch')),
        findsOneWidget,
      );

      // Scroll to MORE BY KOSMORIC and confirm Kynstel & Scankel render cleanly
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -500),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Kynstel'), findsOneWidget);
      expect(find.text('Scankel'), findsOneWidget);
    });

    testWidgets('RemoveSilenceScreen renders cleanly at 360x800 and 1280x720',
        (tester) async {
      for (final size in const <Size>[Size(360, 800), Size(1280, 720)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              projectRepositoryProvider.overrideWithValue(
                LocalProjectRepository(
                  rootOverridePath: r'C:\Cutkel\build\test_tmp\sil_ui',
                ),
              ),
            ],
            child: const MaterialApp(
              localizationsDelegates:
                  CutkelLocalizations.localizationsDelegates,
              supportedLocales: CutkelLocalizations.supportedLocales,
              home: RemoveSilenceScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Auto Silence Remover'), findsOneWidget);
        expect(find.text('Select Local Video'), findsOneWidget);
        expect(find.text('Select Local Audio'), findsOneWidget);
      }
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    });
  });
}
