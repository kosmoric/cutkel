import 'dart:io';

import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/canvas_background.dart';
import 'package:cutkel/domain/models/clip_transform.dart';
import 'package:cutkel/domain/models/clip_transition.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('KeyframeEvaluator interpolates linear and easeInOut accurately', () {
    const k1 = TransformKeyframe(
      id: 'k1',
      timeOffsetMs: 0,
      scale: 1.0,
      positionX: 0.2,
      opacity: 0.0,
      easing: KeyframeEasing.linear,
    );
    const k2 = TransformKeyframe(
      id: 'k2',
      timeOffsetMs: 1000,
      scale: 2.0,
      positionX: 0.8,
      opacity: 1.0,
      easing: KeyframeEasing.easeInOut,
    );
    const k3 = TransformKeyframe(
      id: 'k3',
      timeOffsetMs: 2000,
      scale: 1.0,
      positionX: 0.5,
      opacity: 0.5,
    );

    final midLinear = KeyframeEvaluator.evaluate(const [k1, k2, k3], 500);
    expect(midLinear.scale, closeTo(1.5, 0.001));
    expect(midLinear.positionX, closeTo(0.5, 0.001));
    expect(midLinear.opacity, closeTo(0.5, 0.001));

    // At 25% into cubic Bezier easeInOut (0.42, 0.0, 0.58, 1.0) at 1250ms:
    final expectedEaseU =
        KeyframeEasing.easeInOut.defaultCurve.evaluate(0.25);
    final easeQuarter = KeyframeEvaluator.evaluate(const [k1, k2, k3], 1250);
    expect(easeQuarter.scale, closeTo(2.0 - expectedEaseU, 0.001));

    final expr = KeyframeEvaluator.buildFfmpegExpr(
      keyframes: const [k1, k2, k3],
      pick: (k) => k.scale,
      fallbackValue: 1.0,
    );
    expect(expr, contains('if(lte(t,'));
    expect(expr, contains('1.125'));
  });

  test('ClipTransform handles crop ratios, flip, 90° transpose, and fine angle', () {
    final cropped = ClipTransform.none.withCropRatio(
      targetRatio: 1.0,
      sourceWidth: 1920,
      sourceHeight: 1080,
    );
    expect(cropped.cropLeft, closeTo(0.21875, 0.001));
    expect(cropped.cropRight, closeTo(0.21875, 0.001));
    expect(cropped.cropTop, 0.0);

    final full = cropped.copyWith(
      rotationSteps90: 1,
      fineRotationDeg: 10.0,
      flipHorizontal: true,
      flipVertical: true,
    );
    final filter = full.toFfmpegFilter();
    expect(filter, contains('crop=iw*'));
    expect(filter, contains('hflip'));
    expect(filter, contains('vflip'));
    expect(filter, contains('transpose=1'));
    expect(filter, contains('format=rgba,rotate='));
    expect(ClipTransform.fromJson(full.toJson()), full);
  });

  test('End-to-end FFmpeg 9.1 v1.1.0 keyframes, crop/rotate/flip, and blur bg',
      () async {
    const locator = FfmpegLocator();
    final status = await locator.inspect();
    if (!status.isAvailable || !status.hasLibx264 || !status.hasAac) {
      markTestSkipped('FFmpeg with libx264/aac is not installed locally.');
      return;
    }

    final executor = CliFfmpegExecutor(
      locator: locator,
      settingsReader: () => const CutkelSettings(),
    );

    final tempDir = await Directory.systemTemp.createTemp('cutkel_v110_e2e_');
    try {
      final videoPath = p.join(tempDir.path, 'src.mp4');
      final pngPath = p.join(tempDir.path, 'text_tight.png');
      final outPath = p.join(tempDir.path, 'v110_out.mp4');

      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'testsrc=duration=2:size=640x360:rate=30',
          '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
          '-c:a', 'aac', '-shortest',
          videoPath,
        ])).exitCode,
        0,
      );
      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'color=c=#FFFFFF@0.9:s=240x80,format=rgba',
          '-frames:v', '1',
          pngPath,
        ])).exitCode,
        0,
      );

      final vAsset =
          await executor.probeAsset(assetId: 'v1', filePath: videoPath);

      const textClip = TextClip(
        id: 't1',
        timelineStartMs: 200,
        durationMs: 1400,
        text: 'Animated',
        keyframes: <TransformKeyframe>[
          TransformKeyframe(
            id: 'tk1',
            timeOffsetMs: 0,
            scale: 0.8,
            positionX: 0.5,
            positionY: 0.75,
            opacity: 0.4,
            easing: KeyframeEasing.easeInOut,
          ),
          TransformKeyframe(
            id: 'tk2',
            timeOffsetMs: 1200,
            scale: 1.2,
            positionX: 0.5,
            positionY: 0.55,
            opacity: 1.0,
          ),
        ],
      );

      final project = CutkelProject(
        id: 'p_v110',
        name: 'v1.1.0 E2E',
        createdAtMs: 1,
        updatedAtMs: 1,
        aspectRatio: AspectRatioPreset.portrait9x16,
        canvasBackground: CanvasBackgroundMode.blurredVideo,
        assets: <MediaAsset>[vAsset],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: vAsset.id,
            sourceInMs: 0,
            sourceOutMs: 1400,
            transform: const ClipTransform(
              cropLeft: 0.1,
              cropRight: 0.1,
              rotationSteps90: 1,
              flipHorizontal: true,
            ),
            keyframes: const <TransformKeyframe>[
              TransformKeyframe(
                id: 'vk1',
                timeOffsetMs: 0,
                scale: 1.0,
                positionX: 0.5,
                positionY: 0.5,
                rotationDeg: 0.0,
                opacity: 0.8,
                easing: KeyframeEasing.easeInOut,
              ),
              TransformKeyframe(
                id: 'vk2',
                timeOffsetMs: 1200,
                scale: 1.25,
                positionX: 0.52,
                positionY: 0.48,
                rotationDeg: 8.0,
                opacity: 1.0,
              ),
            ],
            transitionOut: const ClipTransition(
              type: TransitionType.fadeToBlack,
              durationMs: 400,
            ),
          ),
          VideoClip(
            id: 'vc2',
            assetId: vAsset.id,
            sourceInMs: 400,
            sourceOutMs: 1400,
          ),
        ],
        overlayClips: <OverlayClip>[
          OverlayClip(
            id: 'ov1',
            assetId: vAsset.id,
            timelineStartMs: 200,
            sourceInMs: 0,
            sourceOutMs: 1000,
            scale: 0.32,
            transform: const ClipTransform(flipVertical: true),
            keyframes: const <TransformKeyframe>[
              TransformKeyframe(
                id: 'ok1',
                timeOffsetMs: 0,
                scale: 0.8,
                positionX: 0.25,
                positionY: 0.25,
                opacity: 0.5,
              ),
              TransformKeyframe(
                id: 'ok2',
                timeOffsetMs: 900,
                scale: 1.1,
                positionX: 0.72,
                positionY: 0.25,
                opacity: 0.9,
              ),
            ],
          ),
        ],
        textClips: const <TextClip>[textClip],
      );

      final res = await executor.exportProject(
        project: project,
        settings: const ExportSettings(
          resolution: ExportResolution.hd720,
          fps: 30,
        ),
        outputPath: outPath,
        tempWorkDir: p.join(tempDir.path, 'work'),
        textOverlays: <RasterizedTextOverlay>[
          RasterizedTextOverlay(
            clip: textClip,
            pngPath: pngPath,
            isTightBox: true,
          ),
        ],
      );

      expect(File(res.outputPath).existsSync(), isTrue);
      final probed =
          await executor.probeAsset(assetId: 'out', filePath: res.outputPath);
      expect(probed.width, 720);
      expect(probed.height, 1280);
      expect(probed.hasAudio, isTrue);
      expect(probed.durationMs, inInclusiveRange(1800, 2200));
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('CliFfmpegExecutor parses major versions and selects legacy vs modern filter script flag', () {
    expect(
      CliFfmpegExecutor.parseFfmpegMajorVersion('ffmpeg version 4.4.2-0ubuntu0.22.04.1'),
      4,
    );
    expect(
      CliFfmpegExecutor.parseFfmpegMajorVersion('ffmpeg version 6.1.1-3ubuntu5'),
      6,
    );
    expect(
      CliFfmpegExecutor.parseFfmpegMajorVersion('ffmpeg version n7.1-1-gabc123'),
      7,
    );
    expect(
      CliFfmpegExecutor.parseFfmpegMajorVersion('ffmpeg version 9.1-essentials'),
      9,
    );
    expect(
      CliFfmpegExecutor.parseFfmpegMajorVersion('ffmpeg version N-118000-gdeadbeef'),
      isNull,
    );

    const plan = FfmpegExportPlan(
      inputArgs: <String>['-i', 'in.mp4'],
      filterComplexScript: '[0:v]null[vout]',
      outputArgs: <String>[],
      totalDurationMs: 1000,
      outputWidth: 1280,
      outputHeight: 720,
      fps: 30,
    );
    final modern = plan.buildCliArgs(
      filterScriptPath: 'f.txt',
      tempOutputPath: 'o.mp4',
      useLegacyFilterScript: false,
    );
    final legacy = plan.buildCliArgs(
      filterScriptPath: 'f.txt',
      tempOutputPath: 'o.mp4',
      useLegacyFilterScript: true,
    );
    expect(modern, contains('-/filter_complex'));
    expect(modern, isNot(contains('-filter_complex_script')));
    expect(legacy, contains('-filter_complex_script'));
    expect(legacy, isNot(contains('-/filter_complex')));
  });

  test('Fine-rotated main clip uses overlay on solid bg, PiP preserves constant opacity, and text fade avoids geq', () {
    const asset = MediaAsset(
      id: 'a1',
      type: MediaAssetType.video,
      path: 'C:/fake/v.mp4',
      displayName: 'v.mp4',
      durationMs: 4000,
      hasAudio: true,
    );
    const fadedText = TextClip(
      id: 'txt_fade',
      timelineStartMs: 500,
      durationMs: 2500,
      text: 'Hello',
      enterAnimation: TextAnimationType.fade,
      exitAnimation: TextAnimationType.slideDown,
      animationDurationMs: 400,
    );
    final project = CutkelProject(
      id: 'p_v126',
      name: 'v1.2.6 Filtergraph',
      createdAtMs: 1,
      updatedAtMs: 1,
      canvasBackground: CanvasBackgroundMode.solidWhite,
      assets: const <MediaAsset>[asset],
      videoClips: const <VideoClip>[
        VideoClip(
          id: 'vc1',
          assetId: 'a1',
          sourceInMs: 0,
          sourceOutMs: 4000,
          transform: ClipTransform(fineRotationDeg: 12.0),
        ),
      ],
      overlayClips: const <OverlayClip>[
        OverlayClip(
          id: 'ov_const_op',
          assetId: 'a1',
          timelineStartMs: 0,
          sourceInMs: 0,
          sourceOutMs: 3000,
          opacity: 0.5,
          keyframes: <TransformKeyframe>[
            TransformKeyframe(
              id: 'k1',
              timeOffsetMs: 0,
              positionX: 0.2,
              positionY: 0.5,
              opacity: 0.5,
            ),
            TransformKeyframe(
              id: 'k2',
              timeOffsetMs: 2000,
              positionX: 0.8,
              positionY: 0.5,
              opacity: 0.5,
            ),
          ],
        ),
      ],
      textClips: const <TextClip>[fadedText],
    );

    final plan = FfmpegFiltergraphBuilder.build(
      project: project,
      settings: const ExportSettings(resolution: ExportResolution.hd720, fps: 30),
      textOverlays: const <RasterizedTextOverlay>[
        RasterizedTextOverlay(
          clip: fadedText,
          pngPath: 'C:/fake/t.png',
          isTightBox: true,
        ),
      ],
    );
    final fg = plan.filterComplexScript;

    // Item 3: alpha-safe rotation + overlay onto solidWhite instead of pad
    expect(fg, contains('format=rgba,rotate='));
    expect(fg, contains('color=c=white:'));
    expect(fg, contains('overlay=(W-w)/2:(H-h)/2:shortest=1'));
    expect(fg, isNot(contains('pad=1280:720')));

    // Item 7: constant 0.5 keyframed PiP opacity emits colorchannelmixer
    expect(fg, contains('colorchannelmixer=aa=0.5'));

    // Item 8: animated text uses C-native alpha fade instead of slow geq
    expect(fg, contains('fade=t=in:st=0.5:d=0.4:alpha=1'));
    expect(fg, contains('fade=t=out:st=2.6:d=0.4:alpha=1'));
    expect(fg, isNot(contains('geq=')));
  });

  test('CacheManager.clearAllCaches deletes temp/reversed/exports caches while preserving cover.jpg', () async {
    final root = await Directory.systemTemp.createTemp('cutkel_cache_test_');
    try {
      const cache = CacheManager();
      final projDir = p.join(root.path, 'proj1');
      final cover = File(cache.coverPath(projDir));
      final thumb = File(p.join(cache.thumbnailsDir(projDir, 'a1'), 'thumb_001.jpg'));
      final wave = File(cache.waveformPath(projDir, 'a1'));
      final rev = File(cache.reversedClipPath(projDir, 'a1', 0, 1000));
      final staged = File(p.join(cache.stagedExportsDir(projDir), 'out.mp4'));
      for (final f in <File>[cover, thumb, wave, rev, staged]) {
        await f.parent.create(recursive: true);
        await f.writeAsBytes(const <int>[1, 2, 3]);
      }

      await cache.clearAllCaches(root.path);

      expect(await cover.exists(), isTrue);
      expect(await thumb.exists(), isFalse);
      expect(await wave.exists(), isFalse);
      expect(await rev.exists(), isFalse);
      expect(await staged.exists(), isFalse);
    } finally {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    }
  });
}
