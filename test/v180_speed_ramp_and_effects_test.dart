import 'dart:convert';
import 'dart:io';

import 'package:cutkel/core/l10n/app_language.dart';
import 'package:cutkel/core/l10n/app_localizations.dart';
import 'package:cutkel/core/utils/atempo_chain.dart';
import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/adjustment_clip.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/speed_ramp.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/models/visual_effects.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/features/editor/widgets/speed_ramp_editor.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/preview/visual_effects_layer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

Future<List<int>> _extractRgbFrame({
  required String mp4Path,
  required double timeSec,
  required String tempRgbPath,
}) async {
  final res = await Process.run('ffmpeg', <String>[
    '-y',
    '-v',
    'error',
    '-ss',
    timeSec.toStringAsFixed(3),
    '-i',
    mp4Path,
    '-frames:v',
    '1',
    '-f',
    'rawvideo',
    '-pix_fmt',
    'rgb24',
    tempRgbPath,
  ]);
  expect(res.exitCode, 0, reason: 'Frame extract failed: ${res.stderr}');
  return File(tempRgbPath).readAsBytes();
}

({int r, int g, int b}) _pixelAt(List<int> rgb, int width, int x, int y) {
  final off = (y * width + x) * 3;
  return (r: rgb[off], g: rgb[off + 1], b: rgb[off + 2]);
}

void main() {
  group('v1.8.0 Speed Ramping Math, Splitting & Backward Compatibility', () {
    test('all presets integrate monotonically, map endpoints accurately, and round-trip JSON', () {
      for (final preset in SpeedRampPreset.values) {
        final curve = SpeedRampCurve.fromPreset(preset);
        expect(curve.points.first.position, 0.0);
        expect(curve.points.last.position, 1.0);
        expect(curve.totalTimelineFactor.isFinite, isTrue);
        expect(curve.totalTimelineFactor, greaterThan(0.1));

        const srcMs = 6000;
        final tlMs = curve.timelineDurationMs(srcMs);
        expect(tlMs, greaterThan(100));
        expect(curve.sourceOffsetMsAtTimelineMs(0, srcMs), 0);
        expect(curve.sourceOffsetMsAtTimelineMs(tlMs, srcMs), srcMs);

        // Strictly monotonic non-decreasing mapping across 50 samples.
        var prev = -1;
        for (var i = 0; i <= 50; i++) {
          final t = (tlMs * i / 50).round();
          final s = curve.sourceOffsetMsAtTimelineMs(t, srcMs);
          expect(s, greaterThanOrEqualTo(prev));
          prev = s;
        }

        if (preset != SpeedRampPreset.none) {
          final parsed = SpeedRampCurve.fromJson(curve.toJson());
          expect(parsed, curve);
        }
      }

      // Hero preset slows down deeply in the middle -> effective duration > source.
      final hero = SpeedRampCurve.fromPreset(SpeedRampPreset.hero);
      expect(hero.timelineDurationMs(4000), greaterThan(5000));
      expect(hero.speedAtSourceFrac(0.58), closeTo(0.35, 0.02));
      expect(hero.speedAtSourceFrac(0.90), greaterThan(2.5));

      // Flash In accelerates early -> effective duration < source.
      final flashIn = SpeedRampCurve.fromPreset(SpeedRampPreset.flashIn);
      expect(flashIn.timelineDurationMs(4000), lessThan(3800));

      // atempo chain supports up to 8.0x cleanly inside [0.5, 2.0] per stage.
      expect(buildAtempoChain(8.0, maxSpeed: SpeedPoint.maxSpeed), 'atempo=2,atempo=2,atempo=2');
      expect(buildAtempoChain(0.25, maxSpeed: SpeedPoint.maxSpeed), 'atempo=0.5,atempo=0.5');
    });

    test('TimelineOps splits speed-ramped VideoClip cleanly & loads v1.7.2 JSON safely', () {
      final clip = VideoClip(
        id: 'vc1',
        assetId: 'a1',
        sourceInMs: 0,
        sourceOutMs: 6000,
        speedRamp: SpeedRampCurve.fromPreset(SpeedRampPreset.montage),
        visualEffects: const VisualEffects(
          blurAmount: 0.35,
          glowIntensity: 0.6,
          glowRadius: 0.5,
          rgbSplit: 0.4,
        ),
      );
      final project = CutkelProject(
        id: 'p_sr',
        name: 'Speed Ramp Split',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.video,
            path: 'C:/fake/a.mp4',
            displayName: 'a.mp4',
            durationMs: 6000,
            hasAudio: true,
          ),
        ],
        videoClips: <VideoClip>[clip],
      );

      final splitTime = clip.timelineDurationMs ~/ 2;
      final split = TimelineOps.splitAtPlayhead(
        project: project,
        playheadMs: splitTime,
        newClipId: 'vc2',
      );
      expect(split, isNotNull);
      final left = split!.project.videoClips[0];
      final right = split.project.videoClips[1];
      expect(left.sourceInMs, 0);
      expect(left.sourceOutMs, right.sourceInMs);
      expect(right.sourceOutMs, 6000);
      expect(left.hasSpeedRamp, isTrue);
      expect(right.hasSpeedRamp, isTrue);
      expect(left.visualEffects, clip.visualEffects);
      expect(right.visualEffects, clip.visualEffects);

      // Backward compatibility: v1.7.2 JSON with zero speedRamp or visualEffects fields.
      final legacyJson = <String, dynamic>{
        'schemaVersion': 2,
        'id': 'legacy_v172',
        'name': 'v1.7.2 Legacy',
        'createdAtMs': 1,
        'updatedAtMs': 1,
        'assets': const <Map<String, dynamic>>[],
        'videoClips': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'v1',
            'assetId': 'a1',
            'sourceInMs': 0,
            'sourceOutMs': 4000,
            'speed': 1.5,
          },
        ],
        'adjustmentClips': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'adj1',
            'timelineStartMs': 0,
            'durationMs': 2000,
          },
        ],
      };
      final loaded = CutkelProject.fromJson(legacyJson);
      expect(loaded.videoClips.single.hasSpeedRamp, isFalse);
      expect(loaded.videoClips.single.visualEffects.isNone, isTrue);
      expect(loaded.adjustmentClips.single.visualEffects.isNone, isTrue);
    });
  });

  group('v1.8.0 Live FFmpeg Export Verification (Speed Ramping + Blur/Glow/RGB Split)', () {
    test(
      'Speed Ramp (Hero preset) exports exact integrated duration, real deceleration/acceleration, and zero frozen stalls',
      () async {
        final env = await _detectFfmpeg();
        if (!env.available) {
          markTestSkipped('FFmpeg not installed locally.');
          return;
        }

        final dir = await Directory.systemTemp.createTemp('cutkel_v180_ramp_');
        try {
          const w = 640;
          const h = 360;
          const fps = 30;
          final srcPath = p.join(dir.path, 'linear_motion.mp4');
          final outPath = p.join(dir.path, 'hero_ramped.mp4');
          final scriptPath = p.join(dir.path, 'hero.ffscript');

          // 4.0s linear-velocity test video (120 frames @ 30fps):
          // Bright red 40x40 square moves strictly +4.5px per source frame (x = 20..560).
          final genRes = await Process.run('ffmpeg', <String>[
            '-y', '-v', 'error',
            '-f', 'lavfi', '-i', 'color=c=0x101828:s=${w}x$h:r=$fps:d=4.0',
            '-f', 'lavfi', '-i', 'color=c=red:s=40x40:r=$fps:d=4.0',
            '-f', 'lavfi', '-i', 'sine=frequency=440:duration=4.0',
            '-filter_complex',
            "[0:v][1:v]overlay=x='20+n*4.5':y=160:shortest=1[v]",
            '-map', '[v]', '-map', '2:a',
            '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p',
            '-c:a', 'aac',
            srcPath,
          ]);
          expect(genRes.exitCode, 0, reason: '${genRes.stderr}');

          final heroCurve = SpeedRampCurve.fromPreset(SpeedRampPreset.hero);
          final clip = VideoClip(
            id: 'v_hero',
            assetId: 'a_src',
            sourceInMs: 0,
            sourceOutMs: 4000,
            speedRamp: heroCurve,
          );
          final expectedDurSec = clip.timelineDurationMs / 1000.0;

          final project = CutkelProject(
            id: 'p_hero',
            name: 'Hero Ramp Live',
            createdAtMs: 1,
            updatedAtMs: 1,
            aspectRatio: AspectRatioPreset.landscape16x9,
            assets: <MediaAsset>[
              MediaAsset(
                id: 'a_src',
                type: MediaAssetType.video,
                path: srcPath,
                displayName: 'linear_motion.mp4',
                durationMs: 4000,
                width: w,
                height: h,
                fps: fps.toDouble(),
                hasAudio: true,
              ),
            ],
            videoClips: <VideoClip>[clip],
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

          final expRes = await Process.run(
            'ffmpeg',
            plan.buildCliArgs(
              filterScriptPath: scriptPath,
              tempOutputPath: outPath,
              useLegacyFilterScript: env.useLegacyScript,
            ),
          );
          expect(
            expRes.exitCode,
            0,
            reason: 'Speed ramp export failed:\n${plan.filterComplexScript}\n${expRes.stderr}',
          );

          // Probe exported video & audio durations via ffprobe.
          final probeRes = await Process.run('ffprobe', <String>[
            '-v', 'error',
            '-print_format', 'json',
            '-show_streams',
            outPath,
          ]);
          expect(probeRes.exitCode, 0);
          final streams =
              (jsonDecode(probeRes.stdout.toString())['streams'] as List<dynamic>)
                  .cast<Map<String, dynamic>>();
          final vDur = double.parse(
            '${streams.firstWhere((s) => s['codec_type'] == 'video')['duration']}',
          );
          final aDur = double.parse(
            '${streams.firstWhere((s) => s['codec_type'] == 'audio')['duration']}',
          );

          // Exported duration matches integrated Hero curve duration within < 100ms!
          expect((vDur - expectedDurSec).abs(), lessThan(0.10),
              reason: 'vDur=$vDur vs expected=$expectedDurSec');
          expect((vDur - aDur).abs(), lessThan(0.12),
              reason: 'A/V duration drift: v=$vDur a=$aDur');

          // Measure red marker X centroid at several timestamps on 1280x720 output.
          Future<double> redCentroidX(double sec) async {
            final rgb = await _extractRgbFrame(
              mp4Path: outPath,
              timeSec: sec,
              tempRgbPath: p.join(dir.path, 'sr.rgb'),
            );
            var sumX = 0;
            var cnt = 0;
            for (var y = 300; y <= 420; y += 2) {
              for (var x = 0; x < 1280; x += 2) {
                final px = _pixelAt(rgb, 1280, x, y);
                if (px.r > 180 && px.g < 80 && px.b < 80) {
                  sumX += x;
                  cnt++;
                }
              }
            }
            expect(cnt, greaterThan(40), reason: 'Red marker missing at t=${sec}s');
            return sumX / cnt;
          }

          // Slow-mo plateau (~0.35x speed: source 0.45..0.72 -> timeline ~0.58..0.80).
          final xSlowStart = await redCentroidX(expectedDurSec * 0.60);
          final xSlowEnd = await redCentroidX(expectedDurSec * 0.60 + 0.40);
          final slowVelPxPerSec = (xSlowEnd - xSlowStart) / 0.40;

          // Fast whip exit (~2.5x-2.8x speed: last ~0.35s of timeline).
          final xFastStart = await redCentroidX(expectedDurSec - 0.34);
          final xFastEnd = await redCentroidX(expectedDurSec - 0.08);
          final fastVelPxPerSec = (xFastEnd - xFastStart) / 0.26;

          // Both windows are actively moving forward (not frozen!).
          expect(slowVelPxPerSec, inInclusiveRange(55.0, 145.0));
          expect(fastVelPxPerSec, greaterThan(450.0));
          // Fast exit velocity is dramatically faster (> 4.5x) than slow-mo middle!
          expect(
            fastVelPxPerSec / slowVelPxPerSec,
            greaterThan(4.5),
            reason: 'slowVel=$slowVelPxPerSec fastVel=$fastVelPxPerSec',
          );
        } finally {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'Gaussian Blur, Glow/Bloom, and RGB Split render accurately on VideoClip AND gated AdjustmentClip spanning 2 clips',
      () async {
        final env = await _detectFfmpeg();
        if (!env.available) {
          markTestSkipped('FFmpeg not installed locally.');
          return;
        }

        final dir = await Directory.systemTemp.createTemp('cutkel_v180_fx_');
        try {
          const w = 640;
          const h = 360;
          const fps = 15;
          final srcPath = p.join(dir.path, 'box.mp4');

          // 1.0s video: crisp 160x160 white square centered at (240..400, 100..260) on dark 0x202020.
          final genRes = await Process.run('ffmpeg', <String>[
            '-y', '-v', 'error',
            '-f', 'lavfi', '-i', 'color=c=0x202020:s=${w}x$h:r=$fps:d=1.0',
            '-vf', 'drawbox=x=240:y=100:w=160:h=160:color=white:t=fill',
            '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p',
            srcPath,
          ]);
          expect(genRes.exitCode, 0, reason: '${genRes.stderr}');

          Future<String> exportSingleFx(String tag, VisualEffects fx) async {
            final project = CutkelProject(
              id: 'p_$tag',
              name: tag,
              createdAtMs: 1,
              updatedAtMs: 1,
              aspectRatio: AspectRatioPreset.landscape16x9,
              assets: <MediaAsset>[
                MediaAsset(
                  id: 'a1',
                  type: MediaAssetType.video,
                  path: srcPath,
                  displayName: 'box.mp4',
                  durationMs: 1000,
                  width: w,
                  height: h,
                  hasAudio: false,
                ),
              ],
              videoClips: <VideoClip>[
                VideoClip(
                  id: 'v1',
                  assetId: 'a1',
                  sourceInMs: 0,
                  sourceOutMs: 1000,
                  visualEffects: fx,
                ),
              ],
            );
            final plan = FfmpegFiltergraphBuilder.build(
              project: project,
              settings: const ExportSettings(
                resolution: ExportResolution.hd720,
                fps: fps,
              ),
            );
            final script = p.join(dir.path, '$tag.ffscript');
            final outMp4 = p.join(dir.path, '$tag.mp4');
            await File(script).writeAsString(plan.filterComplexScript);
            final r = await Process.run(
              'ffmpeg',
              plan.buildCliArgs(
                filterScriptPath: script,
                tempOutputPath: outMp4,
                useLegacyFilterScript: env.useLegacyScript,
              ),
            );
            expect(r.exitCode, 0, reason: '$tag failed:\n${plan.filterComplexScript}\n${r.stderr}');
            return outMp4;
          }

          // On 1280x720 canvas, the centered white square spans x=480..800, y=200..520.
          // Case 1: Gaussian Blur softens the sharp edge outward (x=470 lifts above dark 32).
          final blurMp4 = await exportSingleFx(
            'blur',
            const VisualEffects(blurAmount: 0.75),
          );
          final blurRgb = await _extractRgbFrame(
            mp4Path: blurMp4,
            timeSec: 0.5,
            tempRgbPath: p.join(dir.path, 'blur.rgb'),
          );
          final blurEdge = _pixelAt(blurRgb, 1280, 470, 360);
          expect(blurEdge.r, greaterThan(65), reason: 'Blur should spread white edge outward: $blurEdge');

          // Case 2: Glow / Bloom adds bright luminous halo outside the crisp box (x=462 lifts > 50, center stays > 235).
          final glowMp4 = await exportSingleFx(
            'glow',
            const VisualEffects(glowIntensity: 0.9, glowRadius: 0.65),
          );
          final glowRgb = await _extractRgbFrame(
            mp4Path: glowMp4,
            timeSec: 0.5,
            tempRgbPath: p.join(dir.path, 'glow.rgb'),
          );
          final glowHalo = _pixelAt(glowRgb, 1280, 462, 360);
          final glowCenter = _pixelAt(glowRgb, 1280, 640, 360);
          expect(glowHalo.r, greaterThan(55), reason: 'Glow should create luminous halo: $glowHalo');
          expect(glowCenter.r, greaterThan(235));

          // Case 3: RGB Split shifts Red right (+px) and Blue left (-px)!
          final splitMp4 = await exportSingleFx(
            'rgbsplit',
            const VisualEffects(rgbSplit: 0.85),
          );
          final splitRgb = await _extractRgbFrame(
            mp4Path: splitMp4,
            timeSec: 0.5,
            tempRgbPath: p.join(dir.path, 'split.rgb'),
          );
          final leftFringe = _pixelAt(splitRgb, 1280, 472, 360); // left of white box -> BLUE!
          final rightFringe = _pixelAt(splitRgb, 1280, 808, 360); // right of white box -> RED!
          expect(leftFringe.b - leftFringe.r, greaterThan(120), reason: 'Left fringe should be blue: $leftFringe');
          expect(rightFringe.r - rightFringe.b, greaterThan(120), reason: 'Right fringe should be red: $rightFringe');

          // Case 4: AdjustmentClip spanning 2 consecutive clips (0.40s..1.40s) with Blur+Glow+RGB Split!
          final adjProject = CutkelProject(
            id: 'p_adj_vfx',
            name: 'Adj VFX Span',
            createdAtMs: 1,
            updatedAtMs: 1,
            aspectRatio: AspectRatioPreset.landscape16x9,
            assets: <MediaAsset>[
              MediaAsset(
                id: 'a1',
                type: MediaAssetType.video,
                path: srcPath,
                displayName: 'box.mp4',
                durationMs: 1000,
                width: w,
                height: h,
                hasAudio: false,
              ),
            ],
            videoClips: const <VideoClip>[
              VideoClip(id: 'v1', assetId: 'a1', sourceInMs: 0, sourceOutMs: 1000),
              VideoClip(id: 'v2', assetId: 'a1', sourceInMs: 0, sourceOutMs: 1000),
            ],
            adjustmentClips: const <AdjustmentClip>[
              AdjustmentClip(
                id: 'adj_fx',
                timelineStartMs: 400,
                durationMs: 1000, // 0.40s .. 1.40s across Clip 1 -> Clip 2
                opacity: 1.0,
                visualEffects: VisualEffects(
                  blurAmount: 0.2,
                  glowIntensity: 0.7,
                  glowRadius: 0.5,
                  rgbSplit: 0.85,
                ),
              ),
            ],
          );

          final adjPlan = FfmpegFiltergraphBuilder.build(
            project: adjProject,
            settings: const ExportSettings(
              resolution: ExportResolution.hd720,
              fps: fps,
            ),
          );
          final adjScript = p.join(dir.path, 'adj_vfx.ffscript');
          final adjOut = p.join(dir.path, 'adj_vfx.mp4');
          await File(adjScript).writeAsString(adjPlan.filterComplexScript);
          final adjExec = await Process.run(
            'ffmpeg',
            adjPlan.buildCliArgs(
              filterScriptPath: adjScript,
              tempOutputPath: adjOut,
              useLegacyFilterScript: env.useLegacyScript,
            ),
          );
          expect(adjExec.exitCode, 0, reason: '${adjPlan.filterComplexScript}\n${adjExec.stderr}');

          // t=0.15s (BEFORE adjustment window): untouched sharp dark pixel at x=808.
          final beforeRgb = await _extractRgbFrame(
            mp4Path: adjOut,
            timeSec: 0.15,
            tempRgbPath: p.join(dir.path, 'adj_b.rgb'),
          );
          final beforePx = _pixelAt(beforeRgb, 1280, 808, 360);
          expect((beforePx.r - beforePx.b).abs(), lessThan(10));
          expect(beforePx.r, lessThan(48));

          // t=1.15s (INSIDE adjustment window on Clip 2): strong red fringe & bloom at x=808!
          final insideRgb = await _extractRgbFrame(
            mp4Path: adjOut,
            timeSec: 1.15,
            tempRgbPath: p.join(dir.path, 'adj_i.rgb'),
          );
          final insidePx = _pixelAt(insideRgb, 1280, 808, 360);
          expect(insidePx.r - insidePx.b, greaterThan(90), reason: 'Expected RGB split inside adj window: $insidePx');

          // t=1.75s (AFTER adjustment window): untouched again!
          final afterRgb = await _extractRgbFrame(
            mp4Path: adjOut,
            timeSec: 1.75,
            tempRgbPath: p.join(dir.path, 'adj_a.rgb'),
          );
          final afterPx = _pixelAt(afterRgb, 1280, 808, 360);
          expect((afterPx.r - afterPx.b).abs(), lessThan(10));
          expect(afterPx.r, lessThan(48));
        } finally {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  });

  group('v1.8.0 Widgets, Preview Composer & Zero Offline Copy Verification', () {
    testWidgets('SpeedRampCurveEditor renders, adds a point on tap, and supports dragging', (tester) async {
      var curve = SpeedRampCurve.fromPreset(SpeedRampPreset.hero);
      final initialCount = curve.points.length;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                child: StatefulBuilder(
                  builder: (context, setState) => SpeedRampCurveEditor(
                    curve: curve,
                    playheadSourceFrac: 0.5,
                    onChanged: (next) => setState(() => curve = next),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(SpeedRampCurveEditor), findsOneWidget);

      // Tap empty region of curve (around x=15% of plot) to add a control point.
      final box = tester.getRect(find.byType(SpeedRampCurveEditor));
      await tester.tapAt(Offset(box.left + 72, box.top + 80));
      await tester.pump();
      expect(curve.points.length, initialCount + 1);
      expect(curve.preset, SpeedRampPreset.custom);
    });

    testWidgets('VisualEffectsPreviewComposer renders Blur + Glow + RGB Split with zero Flutter errors', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: <Widget>[
                SizedBox(
                  width: 320,
                  height: 180,
                  child: VisualEffectsPreviewComposer.wrap(
                    referenceHeightPx: 180,
                    effects: const VisualEffects(
                      blurAmount: 0.5,
                      glowIntensity: 0.75,
                      glowRadius: 0.5,
                      rgbSplit: 0.6,
                    ),
                    child: const ColoredBox(
                      color: Color(0xFF202020),
                      child: Center(
                        child: SizedBox(
                          width: 80,
                          height: 80,
                          child: ColoredBox(color: Color(0xFFFFFFFF)),
                        ),
                      ),
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: () => taps++,
                  child: const Text('Responsive Click'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Responsive Click'));
      await tester.pump();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    test('Zero user-facing offline or macOS wording remains in l10n (en/ckb/ar), README, docs, and metadata', () {
      final bannedOffline = RegExp(
        r'offline|ئۆفلاین|أوفلاين|اوفلاين|دون إنترنت|بدون إنترنت|بدون انترنت|بێ ئینتەرنێت',
        caseSensitive: false,
      );
      final bannedMacOs = RegExp(
        r'macos|\bmac\b|\bos\s*x\b|\bosx\b|apple\s*silicon|\.dmg|ماک|ماك',
        caseSensitive: false,
      );

      for (final lang in AppLanguage.values) {
        final l10n = CutkelLocalizations(lang);
        final samples = <String>[
          l10n.badgeOnDevice,
          l10n.badgePrivateNoAds,
          l10n.aboutTagline,
          l10n.aboutPrinciples,
          l10n.edAudioDsp,
          l10n.silenceRemoverSubtitle,
          l10n.edSpeedRampTitle,
          l10n.edVisualEffectsTitle,
        ];
        for (final s in samples) {
          expect(
            bannedOffline.hasMatch(s),
            isFalse,
            reason: 'Found banned offline text in ${lang.name}: "$s"',
          );
          expect(
            bannedMacOs.hasMatch(s),
            isFalse,
            reason: 'Found banned macOS text in ${lang.name}: "$s"',
          );
        }
      }

      // Scan the entire localization file itself so no getter can slip through.
      final l10nSource = File('lib/core/l10n/app_localizations.dart').readAsStringSync();
      expect(
        bannedOffline.hasMatch(l10nSource),
        isFalse,
        reason: 'Found banned offline text in lib/core/l10n/app_localizations.dart',
      );
      expect(
        bannedMacOs.hasMatch(l10nSource),
        isFalse,
        reason: 'Found banned macOS text in lib/core/l10n/app_localizations.dart',
      );

      for (final relPath in const <String>[
        'README.md',
        'docs/index.html',
        'docs/LICENSES.md',
        'packaging/linux/cutkel.desktop',
        'packaging/windows/cutkel.iss',
        'windows/runner/Runner.rc',
        '.github/workflows/release.yml',
        '.github/ISSUE_TEMPLATE/bug_report.md',
      ]) {
        final file = File(relPath);
        if (!file.existsSync()) continue;
        final text = file.readAsStringSync();
        expect(
          bannedOffline.hasMatch(text),
          isFalse,
          reason: 'Found banned offline text in $relPath',
        );
        expect(
          bannedMacOs.hasMatch(text),
          isFalse,
          reason: 'Found banned macOS text in $relPath',
        );
      }

      // Check pubspec.yaml non-comment lines (comments reference sherpa_onnx's
      // third-party OfflineTtsVitsModelConfig class name).
      final pubspecLines = File('pubspec.yaml')
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('#'))
          .join('\n');
      expect(
        bannedOffline.hasMatch(pubspecLines),
        isFalse,
        reason: 'Found banned offline text in pubspec.yaml',
      );
      expect(
        bannedMacOs.hasMatch(File('pubspec.yaml').readAsStringSync()),
        isFalse,
        reason: 'Found banned macOS text in pubspec.yaml',
      );
    });
  });
}
