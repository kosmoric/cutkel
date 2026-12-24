import 'dart:io';

import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/subtitle_entry.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/subtitles/srt_codec.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('SrtCodec (UTF-8, Kurdish Sorani, Arabic, English)', () {
    test('parses BOM + CRLF + multiline Kurdish/Arabic/English SRT and round-trips', () {
      const sample = '\uFEFF1\r\n'
          '00:00:00,500 --> 00:00:02,250\r\n'
          'سڵاو کوردستان — پ چ ژ گ ڕ ڵ ێ ۆ ە ھ\r\n'
          'Hello Cutkel\r\n'
          '\r\n'
          '2\r\n'
          '00:00:03,000 --> 00:00:05,100\n'
          'مرحبا بالعالم\n';

      final parsed = SrtCodec.parse(sample, idGenerator: () => 'id_${DateTime.now().microsecondsSinceEpoch}');
      expect(parsed.length, 2);
      expect(parsed[0].startMs, 500);
      expect(parsed[0].endMs, 2250);
      expect(parsed[0].text, 'سڵاو کوردستان — پ چ ژ گ ڕ ڵ ێ ۆ ە ھ\nHello Cutkel');
      expect(parsed[1].startMs, 3000);
      expect(parsed[1].endMs, 5100);
      expect(parsed[1].text, 'مرحبا بالعالم');

      final serialized = SrtCodec.serialize(parsed);
      expect(serialized, contains('00:00:00,500 --> 00:00:02,250'));
      expect(serialized, contains('سڵاو کوردستان — پ چ ژ گ ڕ ڵ ێ ۆ ە ھ'));
      expect(serialized, contains('مرحبا بالعالم'));

      var counter = 0;
      final reparsed = SrtCodec.parse(serialized, idGenerator: () => 'sub_${counter++}');
      expect(reparsed.length, 2);
      expect(reparsed[0].text, parsed[0].text);
      expect(reparsed[0].startMs, parsed[0].startMs);
      expect(reparsed[0].endMs, parsed[0].endMs);
      expect(reparsed[1].text, parsed[1].text);
    });
  });

  group('RTL Detection & Text Animations', () {
    test('containsRtlCharacters detects Kurdish Sorani, Arabic, Persian and ignores Latin', () {
      expect(containsRtlCharacters('سڵاو کوردستان'), isTrue);
      expect(containsRtlCharacters('پ چ ژ گ ڕ ڵ ێ ۆ ە ھ'), isTrue);
      expect(containsRtlCharacters('مرحبا'), isTrue);
      expect(containsRtlCharacters('سلام دنیا'), isTrue);
      expect(containsRtlCharacters('Hello Cutkel 123'), isFalse);

      const autoRtl = TextClip(
        id: 't1',
        timelineStartMs: 0,
        durationMs: 2000,
        text: 'سڵاو',
      );
      expect(autoRtl.effectiveIsRtl, isTrue);

      final forcedLtr = autoRtl.copyWith(isRtl: false);
      expect(forcedLtr.effectiveIsRtl, isFalse);

      final backToAuto = forcedLtr.copyWith(clearIsRtl: true);
      expect(backToAuto.isRtl, isNull);
      expect(backToAuto.effectiveIsRtl, isTrue);
    });

    test('evaluateAnimation and toExportKeyframes work for all entrance/exit modes', () {
      for (final mode in <TextAnimationType>[
        TextAnimationType.fade,
        TextAnimationType.slideUp,
        TextAnimationType.slideDown,
        TextAnimationType.scalePop,
      ]) {
        final clip = TextClip(
          id: 'anim_${mode.name}',
          timelineStartMs: 0,
          durationMs: 2000,
          text: 'Test',
          enterAnimation: mode,
          exitAnimation: mode,
          animationDurationMs: 400,
        );
        expect(clip.hasAnimation, isTrue);
        expect(clip.needsAnimatedExport, isTrue);

        final start = clip.evaluateAnimation(0);
        final mid = clip.evaluateAnimation(1000);
        final end = clip.evaluateAnimation(2000);

        expect(start.opacity, lessThan(mid.opacity));
        expect(mid.opacity, closeTo(1.0, 0.001));
        expect(end.opacity, lessThan(mid.opacity));

        if (mode == TextAnimationType.slideUp) {
          expect(start.offsetYFraction, greaterThan(0.0));
          expect(end.offsetYFraction, lessThan(0.0));
        } else if (mode == TextAnimationType.slideDown) {
          expect(start.offsetYFraction, lessThan(0.0));
          expect(end.offsetYFraction, greaterThan(0.0));
        } else if (mode == TextAnimationType.scalePop) {
          expect(start.scale, lessThan(1.0));
          expect(mid.scale, closeTo(1.0, 0.001));
          expect(end.scale, lessThan(1.0));
        }

        final kfs = clip.toExportKeyframes();
        expect(kfs.length, 4);
        expect(kfs.first.timeOffsetMs, 0);
        expect(kfs.last.timeOffsetMs, 2000);
      }
    });
  });

  group('Audio Fades & Detach Audio', () {
    test('fadeGainAt ramps cleanly at start and end for VideoClip and AudioClip', () {
      const vClip = VideoClip(
        id: 'v1',
        assetId: 'a1',
        sourceInMs: 0,
        sourceOutMs: 4000,
        fadeInMs: 1000,
        fadeOutMs: 1000,
      );
      expect(vClip.fadeGainAt(0), closeTo(0.0, 0.001));
      expect(vClip.fadeGainAt(500), closeTo(0.5, 0.001));
      expect(vClip.fadeGainAt(2000), closeTo(1.0, 0.001));
      expect(vClip.fadeGainAt(3500), closeTo(0.5, 0.001));
      expect(vClip.fadeGainAt(4000), closeTo(0.0, 0.001));

      const aClip = AudioClip(
        id: 'ac1',
        assetId: 'a2',
        timelineStartMs: 0,
        sourceInMs: 0,
        sourceOutMs: 4000,
        fadeInMs: 1000,
        fadeOutMs: 1000,
      );
      expect(aClip.fadeGainAt(0), closeTo(0.0, 0.001));
      expect(aClip.fadeGainAt(500), closeTo(0.5, 0.001));
      expect(aClip.fadeGainAt(2000), closeTo(1.0, 0.001));
      expect(aClip.fadeGainAt(3500), closeTo(0.5, 0.001));
      expect(aClip.fadeGainAt(4000), closeTo(0.0, 0.001));
    });

    test('detachAudioFromVideoClip extracts audio clip and mutes original video', () {
      const asset = MediaAsset(
        id: 'vid_a',
        path: 'C:/fake/video.mp4',
        displayName: 'video.mp4',
        type: MediaAssetType.video,
        durationMs: 5000,
        hasAudio: true,
        width: 1280,
        height: 720,
      );
      final project = CutkelProject(
        id: 'p1',
        name: 'Detach Test',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[asset],
        videoClips: const <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: 'vid_a',
            sourceInMs: 500,
            sourceOutMs: 3500,
            volume: 1.4,
            fadeInMs: 300,
            fadeOutMs: 400,
          ),
        ],
      );

      final res = TimelineOps.detachAudioFromVideoClip(
        project: project,
        videoClipId: 'vc1',
        newAudioClipId: 'detached_1',
      );
      expect(res, isNotNull);
      expect(res!.project.videoClips.single.isMuted, isTrue);
      expect(res.project.audioClips.length, 1);
      final detached = res.project.audioClips.single;
      expect(detached.id, 'detached_1');
      expect(detached.assetId, 'vid_a');
      expect(detached.sourceInMs, 500);
      expect(detached.sourceOutMs, 3500);
      expect(detached.volume, closeTo(1.4, 0.001));
      expect(detached.fadeInMs, 300);
      expect(detached.fadeOutMs, 400);
      expect(res.newSelection.track, TrackKind.audio);
      expect(res.newSelection.clipId, 'detached_1');
    });

    test('Subtitle JSON round-trip and filtergraph afade emission', () {
      const asset = MediaAsset(
        id: 'v1',
        path: 'C:/fake/v.mp4',
        displayName: 'v.mp4',
        type: MediaAssetType.video,
        durationMs: 4000,
        hasAudio: true,
        width: 1280,
        height: 720,
      );
      const sub = SubtitleEntry(
        id: 's1',
        startMs: 300,
        endMs: 2500,
        text: 'سڵاو جیهان',
      );
      final project = CutkelProject(
        id: 'p_sub',
        name: 'Phase B',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[asset],
        videoClips: const <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: 'v1',
            sourceInMs: 0,
            sourceOutMs: 3000,
            fadeInMs: 500,
            fadeOutMs: 600,
          ),
        ],
        audioClips: const <AudioClip>[
          AudioClip(
            id: 'ac1',
            assetId: 'v1',
            timelineStartMs: 200,
            sourceInMs: 0,
            sourceOutMs: 2000,
            fadeInMs: 400,
            fadeOutMs: 400,
          ),
        ],
        subtitles: const <SubtitleEntry>[sub],
        subtitleStyle: const SubtitleStyle(
          fontFamily: 'Inter',
          strokeWidthRatio: 0.04,
          isRtl: true,
        ),
      );

      final roundTripped = CutkelProject.fromJson(project.toJson());
      expect(roundTripped.subtitles.length, 1);
      expect(roundTripped.subtitles.single.text, 'سڵاو جیهان');
      expect(roundTripped.subtitleStyle.isRtl, isTrue);
      expect(roundTripped.subtitleStyle.strokeWidthRatio, closeTo(0.04, 0.001));
      expect(roundTripped.toSummary().clipCount, 3); // 1 video + 1 audio + 1 subtitle

      final plan = FfmpegFiltergraphBuilder.build(
        project: project,
        settings: const ExportSettings(
          resolution: ExportResolution.hd720,
          fps: 30,
        ),
      );
      expect(plan.filterComplexScript, contains('afade=t=in:st=0:d=0.500'));
      expect(plan.filterComplexScript, contains('afade=t=out:st=2.400:d=0.600'));
      expect(plan.filterComplexScript, contains('afade=t=in:st=0:d=0.400'));
      expect(plan.filterComplexScript, contains('afade=t=out:st=1.600:d=0.400'));
    });
  });

  test('End-to-end FFmpeg 9.1 Phase B: fade, detached audio, animated text, subtitle overlay',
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

    final tempDir = await Directory.systemTemp.createTemp('cutkel_phase_b_e2e_');
    try {
      final videoPath = p.join(tempDir.path, 'src.mp4');
      final animPngPath = p.join(tempDir.path, 'anim_text.png');
      final subPngPath = p.join(tempDir.path, 'sub_full.png');
      final outPath = p.join(tempDir.path, 'phase_b_out.mp4');

      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'testsrc=duration=3:size=640x360:rate=30',
          '-f', 'lavfi', '-i', 'sine=frequency=440:duration=3',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
          '-c:a', 'aac', '-shortest',
          videoPath,
        ])).exitCode,
        0,
      );
      // Tight-box PNG for animated text overlay (slideUp + fade).
      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'color=c=#FFFFFF@0.95:s=260x72,format=rgba',
          '-frames:v', '1',
          animPngPath,
        ])).exitCode,
        0,
      );
      // Full-frame transparent PNG simulating rasterized RTL subtitle overlay.
      expect(
        (await Process.run(status.ffmpegPath!, <String>[
          '-y',
          '-f', 'lavfi', '-i', 'color=c=#09090B@0.0:s=1280x720,format=rgba',
          '-frames:v', '1',
          subPngPath,
        ])).exitCode,
        0,
      );

      final vAsset =
          await executor.probeAsset(assetId: 'v1', filePath: videoPath);

      const animText = TextClip(
        id: 'tx_anim',
        timelineStartMs: 200,
        durationMs: 2000,
        text: 'سڵاو Cutkel',
        enterAnimation: TextAnimationType.slideUp,
        exitAnimation: TextAnimationType.fade,
        animationDurationMs: 400,
      );
      const subEntry = SubtitleEntry(
        id: 'sub1',
        startMs: 400,
        endMs: 2400,
        text: 'سڵاو کوردستان',
      );
      const style = SubtitleStyle();

      final baseProject = CutkelProject(
        id: 'p_phase_b',
        name: 'Phase B E2E',
        createdAtMs: 1,
        updatedAtMs: 1,
        aspectRatio: AspectRatioPreset.landscape16x9,
        assets: <MediaAsset>[vAsset],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: vAsset.id,
            sourceInMs: 0,
            sourceOutMs: 2600,
            fadeInMs: 500,
            fadeOutMs: 500,
          ),
        ],
        textClips: const <TextClip>[animText],
        subtitles: const <SubtitleEntry>[subEntry],
        subtitleStyle: style,
      );

      final detached = TimelineOps.detachAudioFromVideoClip(
        project: baseProject,
        videoClipId: 'vc1',
        newAudioClipId: 'ac_detached',
      )!;

      final res = await executor.exportProject(
        project: detached.project,
        settings: const ExportSettings(
          resolution: ExportResolution.hd720,
          fps: 30,
        ),
        outputPath: outPath,
        tempWorkDir: p.join(tempDir.path, 'work'),
        textOverlays: <RasterizedTextOverlay>[
          RasterizedTextOverlay(
            clip: animText,
            pngPath: animPngPath,
            isTightBox: true,
          ),
          RasterizedTextOverlay(
            clip: style.toTextClip(subEntry),
            pngPath: subPngPath,
            isTightBox: false,
          ),
        ],
      );

      expect(File(res.outputPath).existsSync(), isTrue);
      final probed =
          await executor.probeAsset(assetId: 'out', filePath: res.outputPath);
      expect(probed.width, 1280);
      expect(probed.height, 720);
      expect(probed.hasAudio, isTrue);
      expect(probed.durationMs, inInclusiveRange(2400, 2800));
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
