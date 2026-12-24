import 'dart:io';

import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/clip_transition.dart';
import 'package:cutkel/domain/models/color_adjustments.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('End-to-end FFmpeg 9.1 probe, thumbnail, waveform, and MP4 export',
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

    final tempDir = await Directory.systemTemp.createTemp('cutkel_e2e_');
    try {
      // Paths intentionally include spaces to verify Windows CLI safety.
      final srcDir = Directory(p.join(tempDir.path, 'media files'));
      await srcDir.create(recursive: true);

      final videoPath = p.join(srcDir.path, 'sample clip.mp4');
      final imagePath = p.join(srcDir.path, 'still card.png');
      final audioPath = p.join(srcDir.path, 'tone track.wav');
      final overlayPath = p.join(srcDir.path, 'text overlay.png');
      final outPath = p.join(tempDir.path, 'export out', 'cutkel test.mp4');

      // Generate synthetic offline test inputs using FFmpeg lavfi.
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
          '-f', 'lavfi', '-i', 'color=c=#1E222A:s=400x400',
          '-frames:v', '1',
          imagePath,
        ])).exitCode,
        0,
      );
      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'sine=frequency=660:duration=2',
          audioPath,
        ])).exitCode,
        0,
      );
      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'color=c=#2DD4BF@0.5:s=720x1280,format=rgba',
          '-frames:v', '1',
          overlayPath,
        ])).exitCode,
        0,
      );

      // 1. Probe metadata.
      final vAsset =
          await executor.probeAsset(assetId: 'v1', filePath: videoPath);
      final iAsset =
          await executor.probeAsset(assetId: 'i1', filePath: imagePath);
      final aAsset =
          await executor.probeAsset(assetId: 'a1', filePath: audioPath);

      expect(vAsset.type, MediaAssetType.video);
      expect(vAsset.hasAudio, isTrue);
      expect(vAsset.width, 640);
      expect(vAsset.height, 360);
      expect(iAsset.type, MediaAssetType.image);
      expect(aAsset.type, MediaAssetType.audio);

      // 2. Thumbnails & waveform peaks.
      final thumbs = await executor.extractThumbnails(
        sourcePath: videoPath,
        outputDir: p.join(tempDir.path, 'thumbs'),
        durationMs: vAsset.durationMs,
      );
      expect(thumbs, isNotEmpty);

      final peaks = await executor.extractWaveformPeaks(sourcePath: audioPath);
      expect(peaks, isNotEmpty);

      // 3. Export mixed video (0.5x, 180% vol) + image + audio (2x) + text PNG overlay to 9:16 720p 30fps.
      const textClip = TextClip(
        id: 't1',
        timelineStartMs: 500,
        durationMs: 1500,
        text: 'Cutkel E2E',
      );
      final project = CutkelProject(
        id: 'p_e2e',
        name: 'E2E',
        createdAtMs: 1,
        updatedAtMs: 1,
        aspectRatio: AspectRatioPreset.portrait9x16,
        assets: <MediaAsset>[vAsset, iAsset, aAsset],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: vAsset.id,
            sourceInMs: 0,
            sourceOutMs: 1000,
            speed: 0.5, // 2000 ms timeline
            volume: 1.8, // tests alimiter above 100%
            colorAdjustments: const ColorAdjustments(
              brightness: 0.08,
              contrast: 1.2,
              saturation: 0.0,
              exposure: 0.3,
            ),
            transitionOut: const ClipTransition(
              type: TransitionType.crossfade,
              durationMs: 400, // overlaps vc2 by 400 ms -> total = 2600 ms
            ),
          ),
          VideoClip(
            id: 'vc2',
            assetId: iAsset.id,
            sourceInMs: 0,
            sourceOutMs: 1000, // 1000 ms timeline
          ),
        ],
        overlayClips: <OverlayClip>[
          OverlayClip(
            id: 'ov1',
            assetId: vAsset.id,
            timelineStartMs: 300,
            sourceInMs: 0,
            sourceOutMs: 1200,
            positionX: 0.72,
            positionY: 0.25,
            scale: 0.35,
            opacity: 0.65,
          ),
        ],
        audioClips: <AudioClip>[
          AudioClip(
            id: 'ac1',
            assetId: aAsset.id,
            timelineStartMs: 500,
            sourceInMs: 0,
            sourceOutMs: 2000,
            speed: 2.0, // 1000 ms timeline
            volume: 1.5,
          ),
        ],
        textClips: const <TextClip>[textClip],
      );

      final percents = <int>[];
      final res = await executor.exportProject(
        project: project,
        settings: const ExportSettings(
          resolution: ExportResolution.hd720,
          fps: 30,
        ),
        outputPath: outPath,
        tempWorkDir: p.join(tempDir.path, 'work'),
        textOverlays: <RasterizedTextOverlay>[
          RasterizedTextOverlay(clip: textClip, pngPath: overlayPath),
        ],
        onProgress: (prog) => percents.add(prog.percent),
      );

      expect(File(res.outputPath).existsSync(), isTrue);
      expect(res.fileSizeBytes, greaterThan(1000));
      expect(percents, contains(100));

      // Verify output MP4 dimensions and audio presence with ffprobe.
      final probedOut =
          await executor.probeAsset(assetId: 'out', filePath: res.outputPath);
      expect(probedOut.width, 720);
      expect(probedOut.height, 1280);
      expect(probedOut.hasAudio, isTrue);
      expect(probedOut.durationMs, inInclusiveRange(2400, 2800));
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}
