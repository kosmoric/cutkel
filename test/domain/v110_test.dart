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

    // At 25% into easeInOut segment (1250ms), cubic Hermite u = 0.25^2 * (3 - 0.5) = 0.15625
    final easeQuarter = KeyframeEvaluator.evaluate(const [k1, k2, k3], 1250);
    expect(easeQuarter.scale, closeTo(2.0 - 0.15625, 0.001));

    final expr = KeyframeEvaluator.buildFfmpegExpr(
      keyframes: const [k1, k2, k3],
      pick: (k) => k.scale,
      fallbackValue: 1.0,
    );
    expect(expr, contains('if(lte(t,'));
    expect(expr, contains('pow('));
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
    expect(filter, contains('rotate='));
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
}
