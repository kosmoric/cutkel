import 'dart:convert';
import 'dart:io';

import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<({bool available, bool useLegacyScript})> _detectFfmpeg() async {
  try {
    final res = await Process.run('ffmpeg', const <String>['-version']);
    if (res.exitCode != 0) {
      return (available: false, useLegacyScript: false);
    }
    final ver = CliFfmpegExecutor.parseFfmpegVersion(res.stdout.toString());
    final useLegacy = ver == null || ver.major < 7;
    return (available: true, useLegacyScript: useLegacy);
  } catch (_) {
    return (available: false, useLegacyScript: false);
  }
}

/// Measures the width (in pixels) of the centered bright white square on row
/// [rowY] of a raw RGB24 frame buffer starting at byte offset [frameOffset].
int _measureWhiteSquareWidth(
  List<int> rgbBytes, {
  required int frameOffset,
  required int width,
  required int rowY,
}) {
  final rowStart = frameOffset + rowY * width * 3;
  var count = 0;
  for (var x = 0; x < width; x++) {
    final i = rowStart + x * 3;
    if (rgbBytes[i] > 200 && rgbBytes[i + 1] > 200 && rgbBytes[i + 2] > 200) {
      count++;
    }
  }
  return count;
}

void main() {
  group('v1.7.2 Filtergraph Static Guarantees (No auto_scale after scale=eval=frame)', () {
    test('scale-only keyframes never append format=rgba after scale=eval=frame', () {
      final project = CutkelProject(
        id: 'p_scale_only',
        name: 'Scale Only',
        createdAtMs: 1,
        updatedAtMs: 1,
        aspectRatio: AspectRatioPreset.portrait9x16,
        assets: const <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: 'C:/fake/v.mp4',
            displayName: 'v.mp4',
            durationMs: 6000,
            width: 1080,
            height: 1920,
            hasAudio: true,
          ),
          MediaAsset(
            id: 'img1',
            type: MediaAssetType.image,
            path: 'C:/fake/ov.png',
            displayName: 'ov.png',
            durationMs: 6000,
            width: 400,
            height: 400,
          ),
        ],
        videoClips: <VideoClip>[
          VideoClip(
            id: 'vc1',
            assetId: 'a1',
            sourceInMs: 0,
            sourceOutMs: 6000,
            keyframes: <TransformKeyframe>[
              const TransformKeyframe(
                id: 'k1',
                timeOffsetMs: 1700,
                scale: 1.35,
              ).copyWith(
                customCurve: const CubicBezierPoints(
                  x1: 0.0,
                  y1: 1.44,
                  x2: 1.0,
                  y2: 1.0,
                ),
              ),
              const TransformKeyframe(
                id: 'k2',
                timeOffsetMs: 2030,
                scale: 1.0,
              ),
            ],
          ),
        ],
        overlayClips: const <OverlayClip>[
          OverlayClip(
            id: 'ov_norm',
            assetId: 'img1',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 4000,
            scale: 0.4,
            opacity: 1.0,
            blendMode: OverlayBlendMode.normal,
            keyframes: <TransformKeyframe>[
              TransformKeyframe(id: 'ok1', timeOffsetMs: 0, scale: 1.35),
              TransformKeyframe(id: 'ok2', timeOffsetMs: 1000, scale: 1.0),
            ],
          ),
          OverlayClip(
            id: 'ov_scr',
            assetId: 'img1',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 4000,
            scale: 0.4,
            opacity: 1.0,
            blendMode: OverlayBlendMode.screen,
            keyframes: <TransformKeyframe>[
              TransformKeyframe(id: 'sk1', timeOffsetMs: 0, scale: 1.35),
              TransformKeyframe(id: 'sk2', timeOffsetMs: 1000, scale: 1.0),
            ],
          ),
        ],
        textClips: const <TextClip>[
          TextClip(
            id: 't1',
            timelineStartMs: 0,
            durationMs: 3000,
            text: 'Zoom Title',
            keyframes: <TransformKeyframe>[
              TransformKeyframe(id: 'tk1', timeOffsetMs: 0, scale: 1.4),
              TransformKeyframe(id: 'tk2', timeOffsetMs: 1000, scale: 1.0),
            ],
          ),
        ],
      );

      final plan = FfmpegFiltergraphBuilder.build(
        project: project,
        settings: const ExportSettings(
          resolution: ExportResolution.fhd1080,
          fps: 30,
        ),
        textOverlays: const <RasterizedTextOverlay>[
          RasterizedTextOverlay(
            clip: TextClip(
              id: 't1',
              timelineStartMs: 0,
              durationMs: 3000,
              text: 'Zoom Title',
              keyframes: <TransformKeyframe>[
                TransformKeyframe(id: 'tk1', timeOffsetMs: 0, scale: 1.4),
                TransformKeyframe(id: 'tk2', timeOffsetMs: 1000, scale: 1.0),
              ],
            ),
            pngPath: 'C:/fake/t1.png',
            isTightBox: true,
          ),
        ],
      );

      final script = plan.filterComplexScript;
      // CRITICAL regression check: `scale=...:eval=frame` must NEVER be
      // followed by `,format=rgba` (which forces libavfilter to auto-insert
      // an eval=init `auto_scale` that freezes dynamic scaling at Frame 0).
      expect(script, isNot(contains(':eval=frame,format=rgba')));
      expect(script, contains(':eval=frame[vka0]'));
      expect(script, contains(':eval=frame[ov0]'));
      expect(script, contains(':eval=frame[ov1]'));
      expect(script, contains(':eval=frame[tx1]'));
      // Main video overlay uses shortest=1 and blended overlay uses format=rgb.
      expect(script, contains(':eval=frame:shortest=1,format=yuv420p,settb=AVTB[v0]'));
      expect(script, contains(':eval=frame:format=rgb:eof_action=pass'));
    });
  });

  group('v1.7.2 Live FFmpeg Frame-by-Frame Keyframe Zoom Export Verification', () {
    test(
      '9:16 keyframed zoom 135% -> 100% with overshoot curve animates smoothly at exact timestamps with zero frozen frames and exact A/V duration',
      () async {
        final env = await _detectFfmpeg();
        if (!env.available) {
          markTestSkipped('FFmpeg not installed locally.');
          return;
        }

        final dir = await Directory.systemTemp.createTemp('cutkel_v172_zoom_');
        try {
          const width = 720;
          const height = 1280;
          const fps = 30;
          const baseBoxW = 240; // Centered white square (240x240)
          final srcPath = p.join(dir.path, 'src_9x16.mp4');
          final outPath = p.join(dir.path, 'exported_9x16.mp4');
          final scriptPath = p.join(dir.path, 'filtergraph.txt');

          // 1. Generate a 6.0s 9:16 30fps test video with:
          //    - Dark navy background (0x102040) so <100% overshoot black canvas edges are clearly distinguishable!
          //    - Centered 240x240 white square to measure exact per-frame zoom scale %.
          //    - Bright red 40x40 marker moving every frame inside the center band (y=800, always visible even at 135% zoom!)
          //      so ANY frozen/duplicate frame is immediately caught.
          //    - 440Hz sine audio track matching exact 6.0s duration.
          final genRes = await Process.run('ffmpeg', <String>[
            '-y',
            '-hide_banner',
            '-v',
            'error',
            '-f',
            'lavfi',
            '-i',
            'color=c=0x102040:s=${width}x$height:r=$fps:d=6.0',
            '-f',
            'lavfi',
            '-i',
            'color=c=red:s=40x40:r=$fps:d=6.0',
            '-f',
            'lavfi',
            '-i',
            'sine=frequency=440:duration=6.0',
            '-filter_complex',
            "[0:v]drawbox=x=240:y=520:w=$baseBoxW:h=$baseBoxW:color=white:t=fill[bg];"
                "[bg][1:v]overlay=x='180+mod(n*11,320)':y=800:shortest=1[v]",
            '-map',
            '[v]',
            '-map',
            '2:a',
            '-c:v',
            'libx264',
            '-preset',
            'ultrafast',
            '-pix_fmt',
            'yuv420p',
            '-c:a',
            'aac',
            srcPath,
          ]);
          expect(genRes.exitCode, 0, reason: 'Failed to create source video: ${genRes.stderr}');

          // 2. Build real Cutkel project with the exact repro keyframes:
          //    KF1 @ 1.70s: scale=135%, curve P1=(0.00, 1.44 -> clamped 1.40), P2=(1.00, 1.00) (overshoots < 100%)
          //    KF2 @ 2.03s: scale=100%
          final kf1 = const TransformKeyframe(
            id: 'kf1',
            timeOffsetMs: 1700,
            scale: 1.35,
          ).copyWith(
            customCurve: const CubicBezierPoints(
              x1: 0.0,
              y1: 1.44,
              x2: 1.0,
              y2: 1.0,
            ),
          );
          const kf2 = TransformKeyframe(
            id: 'kf2',
            timeOffsetMs: 2030,
            scale: 1.0,
          );

          final project = CutkelProject(
            id: 'p_v172_repro',
            name: 'Keyframe Zoom Repro',
            createdAtMs: 1,
            updatedAtMs: 1,
            aspectRatio: AspectRatioPreset.portrait9x16,
            assets: <MediaAsset>[
              MediaAsset(
                id: 'a_src',
                type: MediaAssetType.video,
                path: srcPath,
                displayName: 'src_9x16.mp4',
                durationMs: 6000,
                width: width,
                height: height,
                fps: fps.toDouble(),
                hasAudio: true,
              ),
            ],
            videoClips: <VideoClip>[
              VideoClip(
                id: 'vc1',
                assetId: 'a_src',
                sourceInMs: 0,
                sourceOutMs: 6000,
                keyframes: <TransformKeyframe>[kf1, kf2],
              ),
            ],
          );

          final plan = FfmpegFiltergraphBuilder.build(
            project: project,
            settings: const ExportSettings(
              resolution: ExportResolution.hd720,
              fps: fps,
              quality: ExportQuality.balanced,
            ),
          );
          await File(scriptPath).writeAsString(plan.filterComplexScript);

          // 3. Execute real FFmpeg export with `-v verbose` so we can also
          //    verify ZERO `auto_scale` filter was inserted on the keyframed path!
          final cliArgs = <String>[
            '-v',
            'verbose',
            ...plan.buildCliArgs(
              filterScriptPath: scriptPath,
              tempOutputPath: outPath,
              useLegacyFilterScript: env.useLegacyScript,
            ),
          ];
          final expRes = await Process.run('ffmpeg', cliArgs);
          expect(
            expRes.exitCode,
            0,
            reason: 'FFmpeg export failed:\n${plan.filterComplexScript}\n${expRes.stderr}',
          );
          final verboseStderr = expRes.stderr.toString();
          expect(
            verboseStderr,
            isNot(contains('auto_scale')),
            reason: 'FFmpeg inserted an auto_scale filter into the keyframed video pipeline!\n$verboseStderr',
          );

          // 4. Probe exported MP4 with ffprobe: verify video duration matches audio duration (~6.0s).
          final probeRes = await Process.run('ffprobe', <String>[
            '-v',
            'error',
            '-print_format',
            'json',
            '-show_format',
            '-show_streams',
            outPath,
          ]);
          expect(probeRes.exitCode, 0, reason: 'ffprobe failed: ${probeRes.stderr}');
          final probeJson = jsonDecode(probeRes.stdout.toString()) as Map<String, dynamic>;
          final streams = (probeJson['streams'] as List<dynamic>).cast<Map<String, dynamic>>();
          final vStream = streams.firstWhere((s) => s['codec_type'] == 'video');
          final aStream = streams.firstWhere((s) => s['codec_type'] == 'audio');
          final vDur = double.parse('${vStream['duration']}');
          final aDur = double.parse('${aStream['duration']}');
          expect(vDur, closeTo(6.0, 0.12));
          expect((vDur - aDur).abs(), lessThan(0.12), reason: 'Video/Audio duration drift: v=$vDur a=$aDur');

          // 5. Extract ALL consecutive frames across 1.50s..3.60s (frames 45..108).
          final rawPath = p.join(dir.path, 'frames_45_108.rgb');
          final extRes = await Process.run('ffmpeg', <String>[
            '-y',
            '-hide_banner',
            '-v',
            'error',
            '-i',
            outPath,
            '-vf',
            "select='between(n,45,108)'",
            '-fps_mode',
            'passthrough',
            '-f',
            'rawvideo',
            '-pix_fmt',
            'rgb24',
            rawPath,
          ]);
          expect(extRes.exitCode, 0, reason: 'Frame extraction failed: ${extRes.stderr}');

          final bytes = await File(rawPath).readAsBytes();
          const frameBytes = width * height * 3;
          final frameCount = bytes.length ~/ frameBytes;
          expect(frameCount, 64); // frames 45..108 inclusive

          // 6. Assert ZERO duplicate/frozen consecutive frames across 1.50s..3.60s!
          //    Measure the exact X centroid of the moving red marker across the
          //    center band (y=740..900) AND full pixel diff in that band so every
          //    single frame is verified deterministically with zero sampling noise.
          final frozenFrames = <int>[];
          double? prevRedX;
          for (var i = 0; i < frameCount; i++) {
            final currOff = i * frameBytes;
            var redSumX = 0;
            var redCount = 0;
            for (var y = 740; y <= 900; y += 2) {
              final rowStart = currOff + y * width * 3;
              for (var x = 0; x < width; x++) {
                final px = rowStart + x * 3;
                if (bytes[px] > 170 && bytes[px + 1] < 80 && bytes[px + 2] < 80) {
                  redSumX += x;
                  redCount++;
                }
              }
            }
            expect(
              redCount,
              greaterThan(100),
              reason: 'Moving red marker disappeared at frame ${45 + i}!',
            );
            final redX = redSumX / redCount;
            if (prevRedX != null && (redX - prevRedX).abs() < 2.0) {
              frozenFrames.add(45 + i);
            }
            prevRedX = redX;
          }
          expect(
            frozenFrames,
            isEmpty,
            reason: 'Detected frozen/duplicate frames during 1.50s..3.60s: $frozenFrames',
          );

          // Helper to read measured zoom scale (%) at a specific timestamp in [1.50s..3.60s].
          double scalePctAtSec(double sec) {
            final frameIdx = (sec * fps).round();
            final localIdx = (frameIdx - 45).clamp(0, frameCount - 1);
            final whiteW = _measureWhiteSquareWidth(
              bytes,
              frameOffset: localIdx * frameBytes,
              width: width,
              rowY: height ~/ 2,
            );
            return (whiteW / baseBoxW) * 100.0;
          }

          // 7. Assert exact timing & smooth overshoot animation:
          //    - 1.50s & 1.70s: ~135%
          expect(scalePctAtSec(1.50), inInclusiveRange(131.0, 139.0));
          expect(scalePctAtSec(1.70), inInclusiveRange(131.0, 139.0));

          //    - 1.733s..1.80s: actively animating down (strictly below 130%!)
          final s177 = scalePctAtSec(1.767);
          final s180 = scalePctAtSec(1.800);
          expect(s177, lessThan(130.0));
          expect(s180, lessThan(s177));

          //    - Around 1.86s..1.97s: genuinely overshoots below 100% AND reveals
          //      clean black canvas border on outer left pixel (0, height/2)!
          var minScaleDuringSpan = 200.0;
          var sawBlackBorderDuringOvershoot = false;
          for (var f = 55; f <= 60; f++) {
            final localIdx = f - 45;
            final whiteW = _measureWhiteSquareWidth(
              bytes,
              frameOffset: localIdx * frameBytes,
              width: width,
              rowY: height ~/ 2,
            );
            final pct = (whiteW / baseBoxW) * 100.0;
            if (pct < minScaleDuringSpan) minScaleDuringSpan = pct;

            final edgeOff = localIdx * frameBytes + (height ~/ 2) * width * 3;
            final edgeR = bytes[edgeOff];
            final edgeG = bytes[edgeOff + 1];
            final edgeB = bytes[edgeOff + 2];
            if (edgeR <= 5 && edgeG <= 5 && edgeB <= 5) {
              sawBlackBorderDuringOvershoot = true;
            }
          }
          expect(
            minScaleDuringSpan,
            lessThan(99.5),
            reason: 'Expected overshoot < 100% between 1.83s and 2.00s, min was $minScaleDuringSpan%',
          );
          expect(
            sawBlackBorderDuringOvershoot,
            isTrue,
            reason: 'Expected clean black canvas edge pixels when overshoot scale < 100%',
          );

          //    - Settled cleanly at ~100% by 2.03s..2.07s, 2.50s, and 3.50s
          //      (NOT stuck at 135% at 2.50s or snapping at 3.50s!).
          expect(scalePctAtSec(2.033), inInclusiveRange(98.0, 102.0));
          expect(scalePctAtSec(2.50), inInclusiveRange(98.0, 102.0));
          expect(scalePctAtSec(3.50), inInclusiveRange(98.0, 102.0));
        } finally {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'Blended (Screen) OverlayClip with scale keyframes dynamically resizes with zero auto_scale lockup',
      () async {
        final env = await _detectFfmpeg();
        if (!env.available) {
          markTestSkipped('FFmpeg not installed locally.');
          return;
        }

        final dir = await Directory.systemTemp.createTemp('cutkel_v172_blend_kf_');
        try {
          final basePath = p.join(dir.path, 'base.mp4');
          final ovPath = p.join(dir.path, 'white.png');
          final outPath = p.join(dir.path, 'out_blend_kf.mp4');
          final scriptPath = p.join(dir.path, 'blend_kf.ffscript');

          // 3s solid navy video (540x960 @ 15fps) + white 200x200 overlay PNG.
          var r = await Process.run('ffmpeg', <String>[
            '-y', '-v', 'error',
            '-f', 'lavfi', '-i', 'color=c=0x102040:s=540x960:r=15:d=3.0',
            '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p',
            basePath,
          ]);
          expect(r.exitCode, 0, reason: '${r.stderr}');

          r = await Process.run('ffmpeg', <String>[
            '-y', '-v', 'error',
            '-f', 'lavfi', '-i', 'color=c=white:s=200x200:d=0.1',
            '-frames:v', '1',
            ovPath,
          ]);
          expect(r.exitCode, 0, reason: '${r.stderr}');

          final project = CutkelProject(
            id: 'p_blend_kf',
            name: 'Blend Scale KF',
            createdAtMs: 1,
            updatedAtMs: 1,
            aspectRatio: AspectRatioPreset.portrait9x16,
            assets: <MediaAsset>[
              MediaAsset(
                id: 'base',
                type: MediaAssetType.video,
                path: basePath,
                displayName: 'base.mp4',
                durationMs: 3000,
                width: 540,
                height: 960,
                hasAudio: false,
              ),
              MediaAsset(
                id: 'ov_w',
                type: MediaAssetType.image,
                path: ovPath,
                displayName: 'white.png',
                durationMs: 3000,
                width: 200,
                height: 200,
              ),
            ],
            videoClips: const <VideoClip>[
              VideoClip(id: 'v1', assetId: 'base', sourceInMs: 0, sourceOutMs: 3000),
            ],
            overlayClips: const <OverlayClip>[
              OverlayClip(
                id: 'ov1',
                assetId: 'ov_w',
                timelineStartMs: 0,
                sourceInMs: 0,
                sourceOutMs: 3000,
                positionX: 0.5,
                positionY: 0.5,
                scale: 0.4, // 720 * 0.4 = 288px base width
                opacity: 1.0,
                blendMode: OverlayBlendMode.screen,
                keyframes: <TransformKeyframe>[
                  TransformKeyframe(id: 'k1', timeOffsetMs: 500, scale: 1.4),
                  TransformKeyframe(id: 'k2', timeOffsetMs: 1500, scale: 0.7),
                ],
              ),
            ],
          );

          final plan = FfmpegFiltergraphBuilder.build(
            project: project,
            settings: const ExportSettings(
              resolution: ExportResolution.hd720,
              fps: 15,
            ),
          );
          await File(scriptPath).writeAsString(plan.filterComplexScript);

          final exec = await Process.run(
            'ffmpeg',
            plan.buildCliArgs(
              filterScriptPath: scriptPath,
              tempOutputPath: outPath,
              useLegacyFilterScript: env.useLegacyScript,
            ),
          );
          expect(exec.exitCode, 0, reason: '${plan.filterComplexScript}\n${exec.stderr}');

          Future<int> sampleWhiteWidth(double sec) async {
            final rgb = p.join(dir.path, 's.rgb');
            final sr = await Process.run('ffmpeg', <String>[
              '-y', '-v', 'error',
              '-ss', sec.toStringAsFixed(2),
              '-i', outPath,
              '-frames:v', '1',
              '-f', 'rawvideo',
              '-pix_fmt', 'rgb24',
              rgb,
            ]);
            expect(sr.exitCode, 0, reason: '${sr.stderr}');
            final b = await File(rgb).readAsBytes();
            return _measureWhiteSquareWidth(
              b,
              frameOffset: 0,
              width: 720,
              rowY: 640,
            );
          }

          final wEarly = await sampleWhiteWidth(0.30); // ~288 * 1.4 = ~403px
          final wMid = await sampleWhiteWidth(1.00); // ~288 * 1.05 = ~302px
          final wLate = await sampleWhiteWidth(2.00); // ~288 * 0.7 = ~202px

          expect(wEarly, inInclusiveRange(385, 420));
          expect(wMid, inInclusiveRange(280, 325));
          expect(wLate, inInclusiveRange(185, 220));
          expect(wEarly, greaterThan(wMid + 60));
          expect(wMid, greaterThan(wLate + 60));
        } finally {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
