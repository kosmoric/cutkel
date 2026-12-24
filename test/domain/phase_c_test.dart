import 'dart:io';

import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Pro Export Settings (4K, Bitrate, GIF, Audio)', () {
    test('AspectRatioPreset computes exact 720p, 1080p, 1440p, and 2160p dimensions', () {
      expect(AspectRatioPreset.landscape16x9.exportDimensions(720), (width: 1280, height: 720));
      expect(AspectRatioPreset.landscape16x9.exportDimensions(1080), (width: 1920, height: 1080));
      expect(AspectRatioPreset.landscape16x9.exportDimensions(1440), (width: 2560, height: 1440));
      expect(AspectRatioPreset.landscape16x9.exportDimensions(2160), (width: 3840, height: 2160));
      expect(AspectRatioPreset.portrait9x16.exportDimensions(2160), (width: 2160, height: 3840));
      expect(AspectRatioPreset.square1x1.exportDimensions(1440), (width: 1440, height: 1440));
    });

    test('Bitrate scaling and estimated file size respond to resolution, fps, quality, and format', () {
      const low = ExportSettings(resolution: ExportResolution.hd720, quality: ExportQuality.low);
      const high = ExportSettings(resolution: ExportResolution.uhd2160, fps: 60, quality: ExportQuality.high);
      const custom = ExportSettings(quality: ExportQuality.custom, customBitrateMbps: 25);

      expect(high.videoBitrateKbps, greaterThan(low.videoBitrateKbps));
      expect(custom.videoBitrateKbps, 25000);

      final lowBytes = low.estimateFileSizeBytes(durationMs: 10000, aspectRatio: AspectRatioPreset.landscape16x9);
      final highBytes = high.estimateFileSizeBytes(durationMs: 10000, aspectRatio: AspectRatioPreset.landscape16x9);
      expect(highBytes, greaterThan(lowBytes));

      const gif4k = ExportSettings(format: ExportFormat.gif, resolution: ExportResolution.uhd2160, gifFps: 15);
      final gifDims = gif4k.dimensionsFor(AspectRatioPreset.landscape16x9);
      expect(gifDims.width, lessThanOrEqualTo(800));
      expect(gifDims.height, lessThanOrEqualTo(800));

      const wav = ExportSettings(format: ExportFormat.wav);
      expect(
        wav.estimateFileSizeBytes(durationMs: 1000, aspectRatio: AspectRatioPreset.landscape16x9),
        48000 * 2 * 2,
      );
    });
  });

  group('Freeze Frame & VideoClip Reverse JSON', () {
    test('insertFreezeFrame splits clip when playhead is inside it', () {
      const vAsset = MediaAsset(
        id: 'v1',
        type: MediaAssetType.video,
        path: 'C:/fake/v.mp4',
        displayName: 'v.mp4',
        durationMs: 6000,
        hasAudio: true,
      );
      const fAsset = MediaAsset(
        id: 'f1',
        type: MediaAssetType.image,
        path: 'C:/fake/freeze.png',
        displayName: 'freeze.png',
        durationMs: 3000,
      );
      final project = CutkelProject(
        id: 'p1',
        name: 'Freeze Test',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[vAsset],
        videoClips: const <VideoClip>[
          VideoClip(id: 'vc1', assetId: 'v1', sourceInMs: 0, sourceOutMs: 6000),
        ],
      );

      final res = TimelineOps.insertFreezeFrame(
        project: project,
        freezeAsset: fAsset,
        playheadMs: 2000,
        freezeClipId: 'fc1',
        rightSplitClipId: 'vc_right',
        durationMs: 3000,
      );
      expect(res.project.videoClips.length, 3);
      expect(res.project.videoClips[0].sourceOutMs, 2000);
      expect(res.project.videoClips[1].id, 'fc1');
      expect(res.project.videoClips[1].timelineDurationMs, 3000);
      expect(res.project.videoClips[2].id, 'vc_right');
      expect(res.project.videoClips[2].sourceInMs, 2000);
      expect(res.newSelection.clipId, 'fc1');
    });

    test('VideoClip reverse fields round-trip JSON and emit inline reverse fallback', () {
      const asset = MediaAsset(
        id: 'v1',
        type: MediaAssetType.video,
        path: 'C:/fake/v.mp4',
        displayName: 'v.mp4',
        durationMs: 4000,
        hasAudio: true,
      );
      const clip = VideoClip(
        id: 'vc1',
        assetId: 'v1',
        sourceInMs: 0,
        sourceOutMs: 3000,
        isReversed: true,
        reversedCachePath: 'C:/nonexistent/rev.mp4',
        reversedInMs: 0,
        reversedOutMs: 3000,
      );
      final decoded = VideoClip.fromJson(clip.toJson());
      expect(decoded.isReversed, isTrue);
      expect(decoded.reversedCachePath, 'C:/nonexistent/rev.mp4');
      expect(decoded.hasValidReversedCache, isTrue);

      final project = CutkelProject(
        id: 'p_rev',
        name: 'Reverse',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[asset],
        videoClips: const <VideoClip>[clip],
      );
      final plan = FfmpegFiltergraphBuilder.build(
        project: project,
        settings: const ExportSettings(resolution: ExportResolution.hd720, fps: 24),
      );
      expect(plan.filterComplexScript, contains('reverse'));
      expect(plan.filterComplexScript, contains('areverse'));
      expect(plan.outputArgs, contains('-b:v'));
    });

    test('Audio-only export works with only AudioClips on timeline', () {
      const aAsset = MediaAsset(
        id: 'a1',
        type: MediaAssetType.audio,
        path: 'C:/fake/a.wav',
        displayName: 'a.wav',
        durationMs: 3000,
        hasAudio: true,
      );
      final project = CutkelProject(
        id: 'p_aud',
        name: 'Audio Only',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[aAsset],
        audioClips: const <AudioClip>[
          AudioClip(
            id: 'ac1',
            assetId: 'a1',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 3000,
          ),
        ],
      );
      final mp3Plan = FfmpegFiltergraphBuilder.build(
        project: project,
        settings: const ExportSettings(format: ExportFormat.mp3),
      );
      expect(mp3Plan.outputArgs, contains('libmp3lame'));
      expect(mp3Plan.buildCliArgs(filterScriptPath: 'f.txt', tempOutputPath: 'o.mp3'), isNot(contains('[vout]')));
    });
  });

  test('End-to-end FFmpeg 9.1 Phase C: snapshot, freeze, reverse cache, GIF, WAV, MP3, bitrate MP4',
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

    final tempDir = await Directory.systemTemp.createTemp('cutkel_phase_c_e2e_');
    try {
      final videoPath = p.join(tempDir.path, 'src.mp4');
      final freezePng = p.join(tempDir.path, 'freeze.png');
      final revMp4 = p.join(tempDir.path, 'rev.mp4');
      final gifOut = p.join(tempDir.path, 'out.gif');
      final wavOut = p.join(tempDir.path, 'out.wav');
      final mp3Out = p.join(tempDir.path, 'out.mp3');
      final mp4Out = p.join(tempDir.path, 'out_br.mp4');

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

      // 1. Freeze / Snapshot full-frame PNG
      await executor.extractFullFramePng(
        sourcePath: videoPath,
        outputPath: freezePng,
        isImage: false,
        seekMs: 500,
      );
      expect(File(freezePng).existsSync(), isTrue);
      expect(File(freezePng).lengthSync(), greaterThan(500));

      // 2. Render reversed cache clip (video + audio)
      final savedRev = await executor.renderReversedClip(
        sourcePath: videoPath,
        outputPath: revMp4,
        sourceInMs: 0,
        sourceOutMs: 1500,
        hasAudio: true,
      );
      expect(File(savedRev).existsSync(), isTrue);
      final revProbe = await executor.probeAsset(assetId: 'rev', filePath: savedRev);
      expect(revProbe.hasAudio, isTrue);
      expect(revProbe.durationMs, inInclusiveRange(1300, 1700));

      final vAsset = await executor.probeAsset(assetId: 'v1', filePath: videoPath);
      final fAsset = await executor.probeAsset(assetId: 'f1', filePath: freezePng);

      final project = CutkelProject(
        id: 'p_phase_c',
        name: 'Phase C E2E',
        createdAtMs: 1,
        updatedAtMs: 1,
        aspectRatio: AspectRatioPreset.landscape16x9,
        assets: <MediaAsset>[vAsset, fAsset],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: vAsset.id,
            sourceInMs: 0,
            sourceOutMs: 1500,
            isReversed: true,
            reversedCachePath: savedRev,
            reversedInMs: 0,
            reversedOutMs: 1500,
          ),
          VideoClip(
            id: 'fc1',
            assetId: fAsset.id,
            sourceInMs: 0,
            sourceOutMs: 1000,
          ),
        ],
      );

      // 3. Bitrate-targeted MP4 (24fps, custom 3 Mbps)
      final mp4Res = await executor.exportProject(
        project: project,
        settings: const ExportSettings(
          format: ExportFormat.mp4,
          resolution: ExportResolution.hd720,
          fps: 24,
          quality: ExportQuality.custom,
          customBitrateMbps: 3.0,
        ),
        outputPath: mp4Out,
        tempWorkDir: p.join(tempDir.path, 'w_mp4'),
        textOverlays: const <RasterizedTextOverlay>[],
      );
      expect(File(mp4Res.outputPath).existsSync(), isTrue);

      // 4. Palette-optimized GIF (10fps)
      final gifRes = await executor.exportProject(
        project: project,
        settings: const ExportSettings(
          format: ExportFormat.gif,
          resolution: ExportResolution.hd720,
          gifFps: 10,
        ),
        outputPath: gifOut,
        tempWorkDir: p.join(tempDir.path, 'w_gif'),
        textOverlays: const <RasterizedTextOverlay>[],
      );
      expect(File(gifRes.outputPath).existsSync(), isTrue);
      expect(gifRes.fileSizeBytes, greaterThan(1000));

      // 5. WAV audio-only export
      final wavRes = await executor.exportProject(
        project: project,
        settings: const ExportSettings(format: ExportFormat.wav),
        outputPath: wavOut,
        tempWorkDir: p.join(tempDir.path, 'w_wav'),
        textOverlays: const <RasterizedTextOverlay>[],
      );
      expect(File(wavRes.outputPath).existsSync(), isTrue);
      expect(wavRes.fileSizeBytes, greaterThan(10000));

      // 6. MP3 audio-only export
      final mp3Res = await executor.exportProject(
        project: project,
        settings: const ExportSettings(
          format: ExportFormat.mp3,
          quality: ExportQuality.balanced,
        ),
        outputPath: mp3Out,
        tempWorkDir: p.join(tempDir.path, 'w_mp3'),
        textOverlays: const <RasterizedTextOverlay>[],
      );
      expect(File(mp3Res.outputPath).existsSync(), isTrue);
      expect(mp3Res.fileSizeBytes, greaterThan(2000));
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
