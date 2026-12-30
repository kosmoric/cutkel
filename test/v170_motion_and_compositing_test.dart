import 'dart:io';

import 'package:cutkel/core/l10n/app_language.dart';
import 'package:cutkel/core/l10n/app_localizations.dart';
import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/adjustment_clip.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/clip_transition.dart';
import 'package:cutkel/domain/models/color_adjustments.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/overlay_clip.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/speed_ramp.dart';
import 'package:cutkel/domain/models/transform_keyframe.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/domain/models/visual_effects.dart';
import 'package:cutkel/domain/timeline/timeline_ops.dart';
import 'package:cutkel/features/editor/editor_controller.dart';
import 'package:cutkel/features/editor/widgets/bezier_graph_editor.dart';
import 'package:cutkel/features/editor/widgets/clip_inspector.dart';
import 'package:cutkel/features/editor/widgets/media_bin_panel.dart';
import 'package:cutkel/features/editor/widgets/preview_stage.dart';
import 'package:cutkel/features/timeline/timeline_panel.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/fonts/font_manager_service.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/preview/media_kit_preview_engine.dart';
import 'package:cutkel/services/preview/preview_engine.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Future<bool> _hasFfmpeg() async {
  try {
    final res = await Process.run('ffmpeg', const <String>['-version']);
    return res.exitCode == 0;
  } catch (_) {
    return false;
  }
}

Future<({int r, int g, int b})> _sampleMp4Pixel({
  required String mp4Path,
  required double timeSec,
  required int width,
  required int height,
  required int x,
  required int y,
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
  expect(res.exitCode, 0, reason: 'Failed to sample frame: ${res.stderr}');
  final bytes = await File(tempRgbPath).readAsBytes();
  expect(bytes.length, greaterThanOrEqualTo(width * height * 3));
  final off = (y * width + x) * 3;
  return (r: bytes[off], g: bytes[off + 1], b: bytes[off + 2]);
}

class _FakeV170Controller extends EditorSessionController {
  _FakeV170Controller(EditorState initial)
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

  int importMediaCalls = 0;

  @override
  Future<void> importMedia({
    MediaImportFilter filter = MediaImportFilter.all,
    bool autoAddToTimeline = false,
    bool addAsOverlay = false,
    int playheadMs = 0,
  }) async {
    importMediaCalls++;
  }

  @override
  void addAdjustmentLayer({
    required int atMs,
    int? durationMs,
    String? name,
  }) {
    final adj = AdjustmentClip(
      id: 'adj_${_fakeState.project.adjustmentClips.length + 1}',
      timelineStartMs: atMs < 0 ? 0 : atMs,
      durationMs: durationMs ?? 4000,
      name: name ?? 'Adjustment ${_fakeState.project.adjustmentClips.length + 1}',
    );
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(
        adjustmentClips: <AdjustmentClip>[
          ..._fakeState.project.adjustmentClips,
          adj,
        ],
      ),
      selection: SelectedClipRef(track: TrackKind.adjustment, clipId: adj.id),
    );
    notifyListeners();
  }

  @override
  void selectClip(SelectedClipRef? ref) {
    _fakeState = _fakeState.copyWith(
      selection: ref,
      clearSelection: ref == null,
    );
    notifyListeners();
  }

  @override
  void updateVideoClip(
    String clipId, {
    double? speed,
    SpeedRampCurve? speedRamp,
    bool clearSpeedRamp = false,
    double? volume,
    bool? isMuted,
    int? fadeInMs,
    int? fadeOutMs,
    bool? denoiseEnabled,
    bool? normalizeAudio,
    int? imageDurationMs,
    ColorAdjustments? colorAdjustments,
    VisualEffects? visualEffects,
    dynamic transform,
    List<TransformKeyframe>? keyframes,
    ClipTransition? transitionOut,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.videoClips
        .map((c) => c.id == clipId
            ? c.copyWith(
                speedRamp: speedRamp,
                clearSpeedRamp: clearSpeedRamp,
                visualEffects: visualEffects,
                keyframes: keyframes ?? c.keyframes,
                transitionOut: transitionOut ?? c.transitionOut,
              )
            : c)
        .toList();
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
    VisualEffects? visualEffects,
    dynamic transform,
    List<TransformKeyframe>? keyframes,
    int? imageDurationMs,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.overlayClips
        .map((c) => c.id == clipId
            ? c.copyWith(
                blendMode: blendMode ?? c.blendMode,
                opacity: opacity ?? c.opacity,
                visualEffects: visualEffects,
                keyframes: keyframes ?? c.keyframes,
              )
            : c)
        .toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(overlayClips: updated),
    );
    notifyListeners();
  }

  @override
  void updateAdjustmentClip(
    String clipId, {
    int? timelineStartMs,
    int? durationMs,
    String? name,
    double? opacity,
    ColorAdjustments? colorAdjustments,
    VisualEffects? visualEffects,
    double? shakeIntensity,
    double? shakeFrequencyHz,
    double? shakeRotationDeg,
    bool recordUndo = true,
  }) {
    final updated = _fakeState.project.adjustmentClips
        .map((c) => c.id == clipId
            ? c.copyWith(
                timelineStartMs: timelineStartMs ?? c.timelineStartMs,
                durationMs: durationMs ?? c.durationMs,
                name: name ?? c.name,
                opacity: opacity ?? c.opacity,
                colorAdjustments: colorAdjustments ?? c.colorAdjustments,
                visualEffects: visualEffects ?? c.visualEffects,
                shakeIntensity: shakeIntensity ?? c.shakeIntensity,
                shakeFrequencyHz: shakeFrequencyHz ?? c.shakeFrequencyHz,
                shakeRotationDeg: shakeRotationDeg ?? c.shakeRotationDeg,
              )
            : c)
        .toList();
    _fakeState = _fakeState.copyWith(
      project: _fakeState.project.copyWith(adjustmentClips: updated),
    );
    notifyListeners();
  }
}

void main() {
  group('v1.7.0 Cubic Bezier Keyframe Easing', () {
    test('exact boundaries, presets, overshoot (>1.0), and custom JSON round-trip', () {
      for (final preset in KeyframeEasing.values) {
        final curve = preset.defaultCurve;
        expect(curve.evaluate(0.0), closeTo(0.0, 1e-6));
        expect(curve.evaluate(1.0), closeTo(1.0, 1e-6));
      }

      // Linear stays exact identity.
      expect(KeyframeEasing.linear.defaultCurve.evaluate(0.25), closeTo(0.25, 1e-5));
      expect(KeyframeEasing.linear.defaultCurve.evaluate(0.75), closeTo(0.75, 1e-5));

      // Ease Out Expo accelerates steeply early (> 0.7 at t = 0.25).
      expect(KeyframeEasing.easeOutExpo.defaultCurve.evaluate(0.25), greaterThan(0.7));

      // Ease In starts slow (< 0.15 at t = 0.25).
      expect(KeyframeEasing.easeIn.defaultCurve.evaluate(0.25), lessThan(0.15));

      // Overshoot genuinely exceeds 1.0 past midpoint!
      final overshootPeak = KeyframeEasing.overshoot.defaultCurve.evaluate(0.65);
      expect(overshootPeak, greaterThan(1.04));

      // Custom Bezier curve supports negative anticipation (y1 < 0) and overshoot (y2 > 1).
      const custom = CubicBezierPoints(x1: 0.25, y1: -0.35, x2: 0.65, y2: 1.35);
      expect(custom.evaluate(0.0), 0.0);
      expect(custom.evaluate(1.0), 1.0);
      expect(custom.evaluate(0.12), lessThan(0.0));
      expect(custom.evaluate(0.82), greaterThan(1.0));

      // Evaluator applies overshoot on scale/position while safely clamping opacity to [0, 1].
      final kfs = <TransformKeyframe>[
        const TransformKeyframe(
          id: 'k0',
          timeOffsetMs: 0,
          scale: 1.0,
          positionX: 0.2,
          opacity: 0.0,
          easing: KeyframeEasing.overshoot,
        ),
        const TransformKeyframe(
          id: 'k1',
          timeOffsetMs: 1000,
          scale: 2.0,
          positionX: 0.8,
          opacity: 1.0,
        ),
      ];
      final mid = KeyframeEvaluator.evaluate(kfs, 650);
      expect(mid.scale, greaterThan(2.04));
      expect(mid.positionX, greaterThan(0.82));
      expect(mid.opacity, inInclusiveRange(0.0, 1.0));

      // Custom keyframe JSON round-trip.
      final customKf = const TransformKeyframe(
        id: 'kc',
        timeOffsetMs: 500,
        scale: 1.5,
      ).copyWith(customCurve: custom);
      expect(customKf.easing, KeyframeEasing.custom);
      final parsed = TransformKeyframe.fromJson(customKf.toJson());
      expect(parsed.easing, KeyframeEasing.custom);
      expect(parsed.resolvedCurve, custom);
    });

    test('buildFfmpegExpr emits 8 piecewise-linear segments for non-linear Bezier curves', () {
      final kfs = <TransformKeyframe>[
        const TransformKeyframe(
          id: 'k0',
          timeOffsetMs: 0,
          scale: 1.0,
          easing: KeyframeEasing.overshoot,
        ),
        const TransformKeyframe(
          id: 'k1',
          timeOffsetMs: 1000,
          scale: 2.0,
        ),
      ];
      final expr = KeyframeEvaluator.buildFfmpegExpr(
        keyframes: kfs,
        pick: (k) => k.scale,
        fallbackValue: 1.0,
        clampMin: 0.05,
        clampMax: 6.0,
      );
      // 1 leading guard (`<=0`) + 8 Bezier micro-segment guards (`<=0.125 .. <=1`).
      final ifMatches = RegExp(r'if\(lte\(').allMatches(expr).length;
      expect(ifMatches, 9);
      // Confirm overshoot value > 2.0 is baked directly into the micro-segments.
      expect(expr, contains('2.0'));
      expect(expr, contains('0.125'));
      expect(expr, contains('0.875'));
    });
  });

  group('v1.7.0 Backward Compatibility, Adjustment Layers & TimelineOps', () {
    test('loads v1.6.0 project JSON with zero adjustmentClips, no blendMode, legacy easing', () {
      final v160Json = <String, dynamic>{
        'schemaVersion': 2,
        'id': 'legacy_v160',
        'name': 'Legacy Project',
        'createdAtMs': 1000,
        'updatedAtMs': 2000,
        'aspectRatio': '16:9',
        'assets': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'a1',
            'type': 'video',
            'path': 'C:/fake/v.mp4',
            'displayName': 'v.mp4',
            'durationMs': 4000,
          },
        ],
        'videoClips': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'vc1',
            'assetId': 'a1',
            'sourceInMs': 0,
            'sourceOutMs': 4000,
            'keyframes': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'k1',
                'timeOffsetMs': 0,
                'scale': 1.0,
                'easing': 'easeInOut',
              },
              <String, dynamic>{
                'id': 'k2',
                'timeOffsetMs': 2000,
                'scale': 1.5,
                'easing': 'linear',
              },
            ],
          },
        ],
        'overlayClips': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'ov1',
            'assetId': 'a1',
            'timelineStartMs': 0,
            'sourceInMs': 0,
            'sourceOutMs': 2000,
          },
        ],
        'textClips': const <Map<String, dynamic>>[],
        'subtitles': const <Map<String, dynamic>>[],
        'audioClips': const <Map<String, dynamic>>[],
      };

      final project = CutkelProject.fromJson(v160Json);
      expect(project.adjustmentClips, isEmpty);
      expect(project.overlayClips.single.blendMode, OverlayBlendMode.normal);
      expect(project.videoClips.single.keyframes.first.easing, KeyframeEasing.easeInOut);
      expect(
        project.videoClips.single.keyframes.first.resolvedCurve,
        KeyframeEasing.easeInOut.defaultCurve,
      );
    });

    test('AdjustmentClip JSON round-trip, deterministic shake & TimelineOps split/duplicate/delete', () {
      const adj = AdjustmentClip(
        id: 'adj1',
        timelineStartMs: 500,
        durationMs: 3000,
        name: 'Handheld Look',
        opacity: 0.85,
        colorAdjustments: ColorAdjustments(
          brightness: 0.12,
          contrast: 1.2,
          vignette: 0.3,
        ),
        shakeIntensity: 0.5,
        shakeFrequencyHz: 7.5,
        shakeRotationDeg: 2.0,
      );

      final roundTrip = AdjustmentClip.fromJson(adj.toJson());
      expect(roundTrip.name, 'Handheld Look');
      expect(roundTrip.opacity, closeTo(0.85, 1e-4));
      expect(roundTrip.shakeIntensity, closeTo(0.5, 1e-4));
      expect(roundTrip.shakeFrequencyHz, closeTo(7.5, 1e-4));
      expect(roundTrip.shakeRotationDeg, closeTo(2.0, 1e-4));
      expect(roundTrip.overscanScale, greaterThan(1.08));

      // Deterministic shake returns identical values for same timestamp.
      final s1 = roundTrip.evaluateShakeAtTimelineMs(1234);
      final s2 = roundTrip.evaluateShakeAtTimelineMs(1234);
      expect(s1.offsetXNorm, s2.offsetXNorm);
      expect(s1.offsetYNorm, s2.offsetYNorm);
      expect(s1.rotationRad, s2.rotationRad);
      expect(s1.isIdentity, isFalse);

      // TimelineOps integration.
      final project = CutkelProject(
        id: 'p_adj',
        name: 'Adj Ops',
        createdAtMs: 1,
        updatedAtMs: 1,
        adjustmentClips: const <AdjustmentClip>[adj],
      );
      expect(TimelineOps.resolveAt(project, 499).activeAdjustments, isEmpty);
      expect(TimelineOps.resolveAt(project, 1500).activeAdjustments.single.id, 'adj1');
      expect(TimelineOps.resolveAt(project, 3500).activeAdjustments, isEmpty);

      final split = TimelineOps.splitAtPlayhead(
        project: project,
        playheadMs: 2000,
        newClipId: 'adj2',
        selected: const SelectedClipRef(track: TrackKind.adjustment, clipId: 'adj1'),
      );
      expect(split, isNotNull);
      expect(split!.project.adjustmentClips.length, 2);
      expect(split.project.adjustmentClips[0].durationMs, 1500);
      expect(split.project.adjustmentClips[1].timelineStartMs, 2000);
      expect(split.project.adjustmentClips[1].durationMs, 1500);

      final dup = TimelineOps.duplicateClip(
        project: split.project,
        target: const SelectedClipRef(track: TrackKind.adjustment, clipId: 'adj2'),
        newClipId: 'adj3',
      );
      expect(dup, isNotNull);
      expect(dup!.project.adjustmentClips.length, 3);

      final deleted = TimelineOps.deleteClip(
        project: dup.project,
        target: const SelectedClipRef(track: TrackKind.adjustment, clipId: 'adj3'),
      );
      expect(deleted.adjustmentClips.length, 2);
    });

    test('PreviewVisualState dual-transition flag and Fade to White enum', () {
      expect(TransitionType.fromName('fadeToWhite'), TransitionType.fadeToWhite);
      expect(TransitionType.fadeToWhite.ffmpegName, 'fadewhite');

      const state = PreviewVisualState(
        hasContent: true,
        transitionType: TransitionType.crossfade,
        transitionProgress: 0.5,
        transitionFromLayer: PreviewLayerState(hasContent: true, slotIndex: 0),
        transitionToLayer: PreviewLayerState(hasContent: true, slotIndex: 1),
      );
      expect(state.isDualTransition, isTrue);
    });
  });

  group('v1.7.0 Live FFmpeg Export Verification', () {
    test('Overlay Screen & Add blend modes preserve outer canvas and blend accurately', () async {
      if (!await _hasFfmpeg()) return;
      final dir = await Directory.systemTemp.createTemp('cutkel_v170_blend_');
      try {
        final basePath = p.join(dir.path, 'base.mp4');
        final blackOvPath = p.join(dir.path, 'black.png');
        final whiteOvPath = p.join(dir.path, 'white.png');
        final grayOvPath = p.join(dir.path, 'gray.png');

        // 1) Base solid color video: RGB(64, 128, 192), 1s @ 10fps, 320x180.
        var r = await Process.run('ffmpeg', <String>[
          '-y', '-v', 'error',
          '-f', 'lavfi', '-i', 'color=c=0x4080C0:s=320x180:r=10:d=1.0',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
          basePath,
        ]);
        expect(r.exitCode, 0, reason: '${r.stderr}');

        // 2) Overlay images: pure black, pure white, and 0x404040 gray.
        for (final pair in <(String, String)>[
          ('0x000000', blackOvPath),
          ('0xFFFFFF', whiteOvPath),
          ('0x404040', grayOvPath),
        ]) {
          r = await Process.run('ffmpeg', <String>[
            '-y', '-v', 'error',
            '-f', 'lavfi', '-i', 'color=c=${pair.$1}:s=160x90:d=0.1',
            '-frames:v', '1',
            pair.$2,
          ]);
          expect(r.exitCode, 0, reason: '${r.stderr}');
        }

        // Helper to execute a real FfmpegFiltergraphBuilder export plan.
        Future<String> runBlendExport(String tag, OverlayClip ov, MediaAsset ovAsset) async {
          final project = CutkelProject(
            id: 'p_$tag',
            name: 'Blend $tag',
            createdAtMs: 1,
            updatedAtMs: 1,
            aspectRatio: AspectRatioPreset.landscape16x9,
            assets: <MediaAsset>[
              MediaAsset(
                id: 'base',
                type: MediaAssetType.video,
                path: basePath,
                displayName: 'base.mp4',
                durationMs: 1000,
                width: 320,
                height: 180,
                hasAudio: false,
              ),
              ovAsset,
            ],
            videoClips: const <VideoClip>[
              VideoClip(id: 'v1', assetId: 'base', sourceInMs: 0, sourceOutMs: 1000),
            ],
            overlayClips: <OverlayClip>[ov],
          );

          final plan = FfmpegFiltergraphBuilder.build(
            project: project,
            settings: const ExportSettings(
              resolution: ExportResolution.hd720,
              fps: 10,
              quality: ExportQuality.high,
            ),
          );
          final scriptPath = p.join(dir.path, '$tag.ffscript');
          final outMp4 = p.join(dir.path, '$tag.mp4');
          await File(scriptPath).writeAsString(plan.filterComplexScript);

          final exec = await Process.run(
            'ffmpeg',
            plan.buildCliArgs(
              filterScriptPath: scriptPath,
              tempOutputPath: outMp4,
              useLegacyFilterScript: false,
            ),
          );
          expect(
            exec.exitCode,
            0,
            reason: 'FFmpeg $tag failed:\n${plan.filterComplexScript}\n${exec.stderr}',
          );
          return outMp4;
        }

        // Case A: Screen + pure BLACK centered overlay -> black becomes invisible!
        final screenBlackMp4 = await runBlendExport(
          'screen_black',
          const OverlayClip(
            id: 'ov_sb',
            assetId: 'ov_black',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 1000,
            positionX: 0.5,
            positionY: 0.5,
            scale: 0.5,
            opacity: 1.0,
            blendMode: OverlayBlendMode.screen,
          ),
          MediaAsset(
            id: 'ov_black',
            type: MediaAssetType.image,
            path: blackOvPath,
            displayName: 'black.png',
            durationMs: 1000,
            width: 160,
            height: 90,
          ),
        );
        final sbCorner = await _sampleMp4Pixel(
          mp4Path: screenBlackMp4,
          timeSec: 0.5,
          width: 1280,
          height: 720,
          x: 20,
          y: 20,
          tempRgbPath: p.join(dir.path, 'sb.rgb'),
        );
        final sbCenter = await _sampleMp4Pixel(
          mp4Path: screenBlackMp4,
          timeSec: 0.5,
          width: 1280,
          height: 720,
          x: 640,
          y: 360,
          tempRgbPath: p.join(dir.path, 'sb.rgb'),
        );
        // Base is ~(64, 128, 192); black screen overlay MUST NOT darken center!
        expect((sbCenter.r - sbCorner.r).abs(), lessThanOrEqualTo(6));
        expect((sbCenter.g - sbCorner.g).abs(), lessThanOrEqualTo(6));
        expect((sbCenter.b - sbCorner.b).abs(), lessThanOrEqualTo(6));

        // Case B: Screen + pure WHITE centered overlay -> center brightens to white,
        // while outer corner remains untouched blue-gray ~(64, 128, 192)!
        final screenWhiteMp4 = await runBlendExport(
          'screen_white',
          const OverlayClip(
            id: 'ov_sw',
            assetId: 'ov_white',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 1000,
            positionX: 0.5,
            positionY: 0.5,
            scale: 0.5,
            opacity: 1.0,
            blendMode: OverlayBlendMode.screen,
          ),
          MediaAsset(
            id: 'ov_white',
            type: MediaAssetType.image,
            path: whiteOvPath,
            displayName: 'white.png',
            durationMs: 1000,
            width: 160,
            height: 90,
          ),
        );
        final swCorner = await _sampleMp4Pixel(
          mp4Path: screenWhiteMp4,
          timeSec: 0.5,
          width: 1280,
          height: 720,
          x: 20,
          y: 20,
          tempRgbPath: p.join(dir.path, 'sw.rgb'),
        );
        final swCenter = await _sampleMp4Pixel(
          mp4Path: screenWhiteMp4,
          timeSec: 0.5,
          width: 1280,
          height: 720,
          x: 640,
          y: 360,
          tempRgbPath: p.join(dir.path, 'sw.rgb'),
        );
        expect(swCorner.r, inInclusiveRange(52, 76));
        expect(swCorner.g, inInclusiveRange(116, 140));
        expect(swCorner.b, inInclusiveRange(180, 204));
        expect(swCenter.r, greaterThan(240));
        expect(swCenter.g, greaterThan(240));
        expect(swCenter.b, greaterThan(240));

        // Case C: Add + 0x404040 gray overlay -> center brightens by ~+64, outer untouched!
        final addGrayMp4 = await runBlendExport(
          'add_gray',
          const OverlayClip(
            id: 'ov_ag',
            assetId: 'ov_gray',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 1000,
            positionX: 0.5,
            positionY: 0.5,
            scale: 0.5,
            opacity: 1.0,
            blendMode: OverlayBlendMode.add,
          ),
          MediaAsset(
            id: 'ov_gray',
            type: MediaAssetType.image,
            path: grayOvPath,
            displayName: 'gray.png',
            durationMs: 1000,
            width: 160,
            height: 90,
          ),
        );
        final agCorner = await _sampleMp4Pixel(
          mp4Path: addGrayMp4,
          timeSec: 0.5,
          width: 1280,
          height: 720,
          x: 20,
          y: 20,
          tempRgbPath: p.join(dir.path, 'ag.rgb'),
        );
        final agCenter = await _sampleMp4Pixel(
          mp4Path: addGrayMp4,
          timeSec: 0.5,
          width: 1280,
          height: 720,
          x: 640,
          y: 360,
          tempRgbPath: p.join(dir.path, 'ag.rgb'),
        );
        expect(agCorner.r, inInclusiveRange(52, 76));
        expect(agCenter.r, greaterThan(agCorner.r + 45));
        expect(agCenter.g, greaterThan(agCorner.g + 45));
        expect(agCenter.b, greaterThan(agCorner.b + 45));
      } finally {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      }
    });

    test('AdjustmentClip (Color Grade + Camera Shake) + Fade to White export cleanly across 2 clips', () async {
      if (!await _hasFfmpeg()) return;
      final dir = await Directory.systemTemp.createTemp('cutkel_v170_adj_');
      try {
        final clipAPath = p.join(dir.path, 'clipA.mp4');
        final clipBPath = p.join(dir.path, 'clipB.mp4');

        // Clip A (1.0s dark gray) & Clip B (1.0s test pattern).
        var r = await Process.run('ffmpeg', <String>[
          '-y', '-v', 'error',
          '-f', 'lavfi', '-i', 'color=c=0x404040:s=320x180:r=15:d=1.0',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
          clipAPath,
        ]);
        expect(r.exitCode, 0, reason: '${r.stderr}');

        r = await Process.run('ffmpeg', <String>[
          '-y', '-v', 'error',
          '-f', 'lavfi', '-i', 'color=c=0x404040:s=320x180:r=15:d=1.0',
          '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
          clipBPath,
        ]);
        expect(r.exitCode, 0, reason: '${r.stderr}');

        final project = CutkelProject(
          id: 'p_adj_live',
          name: 'Adjustment + FadeWhite',
          createdAtMs: 1,
          updatedAtMs: 1,
          aspectRatio: AspectRatioPreset.landscape16x9,
          assets: <MediaAsset>[
            MediaAsset(
              id: 'aA',
              type: MediaAssetType.video,
              path: clipAPath,
              displayName: 'clipA.mp4',
              durationMs: 1000,
              width: 320,
              height: 180,
              hasAudio: false,
            ),
            MediaAsset(
              id: 'aB',
              type: MediaAssetType.video,
              path: clipBPath,
              displayName: 'clipB.mp4',
              durationMs: 1000,
              width: 320,
              height: 180,
              hasAudio: false,
            ),
          ],
          videoClips: const <VideoClip>[
            VideoClip(
              id: 'vA',
              assetId: 'aA',
              sourceInMs: 0,
              sourceOutMs: 1000,
              transitionOut: ClipTransition(
                type: TransitionType.fadeToWhite,
                durationMs: 300,
              ),
            ),
            VideoClip(
              id: 'vB',
              assetId: 'aB',
              sourceInMs: 0,
              sourceOutMs: 1000,
            ),
          ],
          adjustmentClips: const <AdjustmentClip>[
            AdjustmentClip(
              id: 'adj_span',
              timelineStartMs: 400,
              durationMs: 1100, // spans across Clip A -> FadeWhite -> Clip B
              opacity: 1.0,
              colorAdjustments: ColorAdjustments(brightness: 0.35),
              shakeIntensity: 0.6,
              shakeFrequencyHz: 8.0,
              shakeRotationDeg: 2.5,
            ),
          ],
        );

        final plan = FfmpegFiltergraphBuilder.build(
          project: project,
          settings: const ExportSettings(
            resolution: ExportResolution.hd720,
            fps: 15,
            quality: ExportQuality.high,
          ),
        );
        expect(plan.filterComplexScript, contains('xfade=transition=fadewhite'));
        expect(plan.filterComplexScript, contains('crop=w=1280:h=720'));

        final scriptPath = p.join(dir.path, 'adj.ffscript');
        final outMp4 = p.join(dir.path, 'adj_out.mp4');
        await File(scriptPath).writeAsString(plan.filterComplexScript);

        final exec = await Process.run(
          'ffmpeg',
          plan.buildCliArgs(
            filterScriptPath: scriptPath,
            tempOutputPath: outMp4,
            useLegacyFilterScript: false,
          ),
        );
        expect(
          exec.exitCode,
          0,
          reason: 'FFmpeg Adjustment+Shake failed:\n${plan.filterComplexScript}\n${exec.stderr}',
        );
        expect(await File(outMp4).length(), greaterThan(1024));

        // Sample t=0.15s (before Adjustment Layer) vs t=1.30s (inside Adjustment Layer on Clip B).
        final beforePx = await _sampleMp4Pixel(
          mp4Path: outMp4,
          timeSec: 0.15,
          width: 1280,
          height: 720,
          x: 640,
          y: 360,
          tempRgbPath: p.join(dir.path, 'before.rgb'),
        );
        final insidePx = await _sampleMp4Pixel(
          mp4Path: outMp4,
          timeSec: 1.30,
          width: 1280,
          height: 720,
          x: 640,
          y: 360,
          tempRgbPath: p.join(dir.path, 'inside.rgb'),
        );
        // Brightness +0.35 clearly lifts the dark gray frame on Clip B!
        expect(insidePx.r, greaterThan(beforePx.r + 50));
      } finally {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      }
    });
  });

  group('v1.7.0 Widgets & Localization', () {
    testWidgets('CubicBezierGraphEditor renders handles and fires drag callbacks', (tester) async {
      var curve = KeyframeEasing.easeInOut.defaultCurve;
      var started = false;
      var ended = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 260,
              child: StatefulBuilder(
                builder: (context, setState) => CubicBezierGraphEditor(
                  curve: curve,
                  onDragStart: () => started = true,
                  onChanged: (next) => setState(() => curve = next),
                  onDragEnd: () => ended = true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('P1 (0.42, 0.00)'), findsOneWidget);
      expect(find.textContaining('P2 (0.58, 1.00)'), findsOneWidget);

      final graphBox = find.byType(CubicBezierGraphEditor);
      await tester.drag(graphBox, const Offset(24, -24));
      await tester.pumpAndSettle();

      expect(started, isTrue);
      expect(ended, isTrue);
      expect(curve, isNot(KeyframeEasing.easeInOut.defaultCurve));
    });

    testWidgets('BlendModeLayer paints child cleanly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BlendModeLayer(
              blendMode: BlendMode.screen,
              opacity: 0.75,
              child: SizedBox(width: 80, height: 80, child: ColoredBox(color: Colors.white)),
            ),
          ),
        ),
      );
      expect(find.byType(BlendModeLayer), findsOneWidget);
    });

    testWidgets('ClipInspectorPanel renders Blend Modes, Graph Editor, and Adjustment Layer Camera Shake',
        (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final project = CutkelProject(
        id: 'p_insp',
        name: 'Inspector Test',
        createdAtMs: 1,
        updatedAtMs: 1,
        assets: const <MediaAsset>[
          MediaAsset(
            id: 'a1',
            type: MediaAssetType.image,
            path: 'C:/fake/a1.png',
            displayName: 'flare.png',
            durationMs: 4000,
          ),
        ],
        overlayClips: const <OverlayClip>[
          OverlayClip(
            id: 'ov1',
            assetId: 'a1',
            timelineStartMs: 0,
            sourceInMs: 0,
            sourceOutMs: 4000,
            keyframes: <TransformKeyframe>[
              TransformKeyframe(id: 'k0', timeOffsetMs: 0, scale: 1.0),
              TransformKeyframe(id: 'k1', timeOffsetMs: 2000, scale: 1.5),
            ],
          ),
        ],
        adjustmentClips: const <AdjustmentClip>[
          AdjustmentClip(
            id: 'adj1',
            timelineStartMs: 0,
            durationMs: 4000,
            name: 'Master Look',
          ),
        ],
      );

      final ctrl = _FakeV170Controller(
        EditorState(
          project: project,
          projectDir: r'C:\Cutkel\build\test_tmp\p_insp',
          selection: const SelectedClipRef(track: TrackKind.overlay, clipId: 'ov1'),
        ),
      );
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: ctrl,
              builder: (_, _) => ClipInspectorPanel(
                controller: ctrl,
                editorState: ctrl.state!,
                playheadMs: 500,
                onSeek: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Blend mode selector visible and interactive.
      expect(find.text('BLEND MODE'), findsOneWidget);
      await tester.tap(find.text('Screen'));
      await tester.pumpAndSettle();
      expect(ctrl.state!.project.overlayClips.single.blendMode, OverlayBlendMode.screen);

      // Scroll down to Graph Editor and tap Overshoot preset.
      await tester.scrollUntilVisible(
        find.byType(CubicBezierGraphEditor),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(CubicBezierGraphEditor), findsOneWidget);
      await tester.ensureVisible(find.text('Overshoot'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overshoot'));
      await tester.pumpAndSettle();
      expect(
        ctrl.state!.project.overlayClips.single.keyframes.first.easing,
        KeyframeEasing.overshoot,
      );

      // Switch to Adjustment Layer selection and confirm Camera Shake controls.
      ctrl._fakeState = ctrl.state!.copyWith(
        selection: const SelectedClipRef(track: TrackKind.adjustment, clipId: 'adj1'),
      );
      ctrl.notifyListeners();
      await tester.pumpAndSettle();

      expect(find.text('Adjustment Layer'), findsOneWidget);
      expect(find.text('CAMERA SHAKE'), findsOneWidget);
      expect(find.text('Intensity'), findsOneWidget);
      expect(find.text('Frequency'), findsOneWidget);
      expect(find.text('Rotation'), findsOneWidget);
    });

    test('Kurdish (ckb) and Arabic (ar) localizations provide all v1.7.0 strings', () {
      for (final lang in AppLanguage.values) {
        final l = CutkelLocalizations(lang);
        expect(l.edGraphEditor, isNotEmpty);
        expect(l.edEasingOvershoot, isNotEmpty);
        expect(l.edBlendModeTitle, isNotEmpty);
        expect(l.edBlendScreen, isNotEmpty);
        expect(l.edAdjustmentLayer, isNotEmpty);
        expect(l.edCameraShakeTitle, isNotEmpty);
        expect(l.edShakeIntensity, isNotEmpty);
        expect(l.edTransitionFadeWhite, isNotEmpty);
      }
    });
  });

  group('v1.7.1 Desktop Keyframe Playback & Click Responsiveness Regressions', () {
    test('CubicBezierPoints and KeyframeEvaluator never produce NaN/Infinity on extreme or duplicate inputs', () {
      // Extreme vertical / degenerate control points + NaN/Infinity t values.
      const extremeCurves = <CubicBezierPoints>[
        CubicBezierPoints(x1: 0.0, y1: 1.4, x2: 0.0, y2: -0.4),
        CubicBezierPoints(x1: 1.0, y1: -0.4, x2: 1.0, y2: 1.4),
        CubicBezierPoints(x1: 0.0, y1: 0.0, x2: 0.0, y2: 0.0),
        CubicBezierPoints(x1: 1.0, y1: 1.0, x2: 1.0, y2: 1.0),
        CubicBezierPoints(x1: double.nan, y1: double.infinity, x2: double.negativeInfinity, y2: double.nan),
      ];
      for (final curve in extremeCurves) {
        final clamped = curve.clamped();
        expect(clamped.x1.isFinite, isTrue);
        expect(clamped.y1.isFinite, isTrue);
        expect(clamped.x2.isFinite, isTrue);
        expect(clamped.y2.isFinite, isTrue);
        for (final t in <double>[-1.0, 0.0, 0.0001, 0.25, 0.5, 0.75, 0.9999, 1.0, 2.0, double.nan, double.infinity, double.negativeInfinity]) {
          final y = curve.evaluate(t);
          expect(y.isFinite, isTrue, reason: 'curve=$curve t=$t produced $y');
        }
      }

      // Duplicate timestamps & extreme negative overshoot stay safely clamped & finite.
      final dupKfs = <TransformKeyframe>[
        const TransformKeyframe(
          id: 'k0',
          timeOffsetMs: 1000,
          scale: 0.2,
          opacity: 0.0,
          easing: KeyframeEasing.overshoot,
        ),
        const TransformKeyframe(
          id: 'k1',
          timeOffsetMs: 1000,
          scale: 3.0,
          opacity: 1.0,
        ),
        const TransformKeyframe(
          id: 'k2',
          timeOffsetMs: 2000,
          scale: 0.1,
          opacity: 0.0,
          easing: KeyframeEasing.custom,
          bezierX1: 0.2,
          bezierY1: -0.4,
          bezierX2: 0.8,
          bezierY2: 1.4,
        ),
      ];
      for (var ms = 0; ms <= 2500; ms += 50) {
        final ev = KeyframeEvaluator.evaluate(dupKfs, ms);
        expect(ev.scale.isFinite, isTrue);
        expect(ev.scale, inInclusiveRange(0.05, 6.0));
        expect(ev.positionX.isFinite, isTrue);
        expect(ev.positionY.isFinite, isTrue);
        expect(ev.rotationDeg.isFinite, isTrue);
        expect(ev.opacity.isFinite, isTrue);
        expect(ev.opacity, inInclusiveRange(0.0, 1.0));
      }

      // Upsert near an existing keyframe updates in-place without duplicating or shifting timeOffsetMs.
      final existing = <TransformKeyframe>[
        const TransformKeyframe(
          id: 'kf_a',
          timeOffsetMs: 1000,
          scale: 1.0,
          easing: KeyframeEasing.overshoot,
        ),
      ];
      final updated = KeyframeEvaluator.upsert(
        existing,
        existing.first.copyWith(timeOffsetMs: 1040, scale: 1.8),
      );
      expect(updated.length, 1);
      expect(updated.single.id, 'kf_a');
      expect(updated.single.timeOffsetMs, 1000);
      expect(updated.single.scale, closeTo(1.8, 1e-4));
      expect(updated.single.easing, KeyframeEasing.overshoot);
    });

    testWidgets(
      'Desktop 1280x720: 9:16 27s clip with Zoom keyframes + easing plays without StackOverflow and Pause/Import/Adjust respond cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final project = CutkelProject(
          id: 'p_repro_v171',
          name: 'Repro 9x16',
          createdAtMs: 1,
          updatedAtMs: 1,
          aspectRatio: AspectRatioPreset.portrait9x16,
          assets: const <MediaAsset>[
            MediaAsset(
              id: 'a1',
              type: MediaAssetType.video,
              path: 'C:/fake/clip_27s.mp4',
              displayName: 'clip_27s.mp4',
              durationMs: 27250,
              width: 720,
              height: 1280,
              fps: 30,
              hasAudio: true,
            ),
          ],
          videoClips: const <VideoClip>[
            VideoClip(
              id: 'v1',
              assetId: 'a1',
              sourceInMs: 0,
              sourceOutMs: 27250,
              keyframes: <TransformKeyframe>[
                TransformKeyframe(
                  id: 'k1',
                  timeOffsetMs: 0,
                  scale: 1.0,
                  easing: KeyframeEasing.overshoot,
                ),
                TransformKeyframe(
                  id: 'k2',
                  timeOffsetMs: 10000,
                  scale: 2.2,
                  easing: KeyframeEasing.easeOutExpo,
                ),
              ],
            ),
          ],
        );

        final ctrl = _FakeV170Controller(
          EditorState(
            project: project,
            projectDir: r'C:\Cutkel\build\test_tmp\p_repro_v171',
            selection: const SelectedClipRef(track: TrackKind.video, clipId: 'v1'),
          ),
        );
        final engine = _DesktopPlaybackTestEngine(project);
        addTearDown(ctrl.dispose);
        addTearDown(engine.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) {
                  final s = ctrl.state!;
                  return Column(
                    children: <Widget>[
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            MediaBinPanel(
                              controller: ctrl,
                              editorState: s,
                              activeTab: 0,
                              onAddText: () {},
                              onOpenVoiceover: () {},
                              currentPlayheadMs: () => engine.playheadMs.value,
                            ),
                            Expanded(
                              child: PreviewStage(
                                previewEngine: engine,
                                controller: ctrl,
                                editorState: s,
                              ),
                            ),
                            ValueListenableBuilder<int>(
                              valueListenable: engine.playheadMs,
                              builder: (_, ms, _) => ClipInspectorPanel(
                                controller: ctrl,
                                editorState: s,
                                playheadMs: ms,
                                onSeek: (t) => engine.seekTo(t),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 348,
                        child: TimelinePanel(
                          controller: ctrl,
                          editorState: s,
                          playheadMs: engine.playheadMs,
                          onSeek: (ms, {exact = true}) => engine.seekTo(ms),
                          onSplit: () {},
                          onAddText: () {},
                          onImportQuick: () {},
                          onOpenVoiceover: () {},
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1) Press Play and step through non-identity Zoom keyframe frames
        // (regression test for v1.7.0 self-referential LayoutBuilder StackOverflow).
        await tester.tap(find.byIcon(Icons.play_arrow));
        await tester.pump();
        expect(engine.isPlaying.value, isTrue);

        for (final ms in <int>[100, 2500, 6500, 10000, 18000]) {
          engine.advanceTo(ms);
          await tester.pump(const Duration(milliseconds: 16));
        }

        // Video surface is still mounted and painted with non-identity transform!
        expect(find.byKey(const ValueKey<String>('fake_video_frame')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2) While actively playing, clicking Import Local Media, Adjust, and Pause MUST all respond!
        await tester.tap(find.text('Import Local Media'));
        await tester.pump();
        expect(ctrl.importMediaCalls, 1);

        await tester.tap(find.text('Adjust').first);
        await tester.pump();
        expect(ctrl.state!.project.adjustmentClips.length, 1);

        await tester.tap(find.byIcon(Icons.pause));
        await tester.pump();
        expect(engine.isPlaying.value, isFalse);
        expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      },
    );
  });
}

class _DesktopPlaybackTestEngine implements PreviewEngine {
  _DesktopPlaybackTestEngine(this._project) {
    _updateVisual(0);
  }

  CutkelProject _project;

  @override
  final ValueNotifier<int> playheadMs = ValueNotifier<int>(0);

  @override
  final ValueNotifier<bool> isPlaying = ValueNotifier<bool>(false);

  @override
  final ValueNotifier<PreviewVisualState> visualState =
      ValueNotifier<PreviewVisualState>(const PreviewVisualState());

  bool _muted = false;

  void _updateVisual(int ms) {
    final clip = _project.videoClips.first;
    final ev = KeyframeEvaluator.evaluate(clip.keyframes, ms);
    visualState.value = PreviewVisualState(
      hasContent: true,
      evaluatedTransform: ev,
      colorAdjustments: clip.colorAdjustments,
      clipTransform: clip.transform,
      canvasBackground: _project.canvasBackground,
    );
  }

  void advanceTo(int ms) {
    playheadMs.value = ms;
    _updateVisual(ms);
  }

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) {
    return ValueListenableBuilder<PreviewVisualState>(
      valueListenable: visualState,
      builder: (_, state, _) {
        return MediaKitPreviewEngine.applyKeyframeTransform(
          evaluatedTransform: state.evaluatedTransform,
          child: const ColoredBox(
            key: ValueKey<String>('fake_video_frame'),
            color: Color(0xFFFFEE00),
          ),
        );
      },
    );
  }

  @override
  Widget buildOverlayVideoSurface(
    String overlayClipId, {
    BoxFit fit = BoxFit.contain,
  }) =>
      const SizedBox.shrink();

  @override
  Future<void> syncProject(CutkelProject project) async {
    _project = project;
    _updateVisual(playheadMs.value);
  }

  @override
  Future<void> seekTo(int timelineMs, {bool exact = true}) async {
    advanceTo(timelineMs);
  }

  @override
  Future<void> play() async {
    isPlaying.value = true;
    _updateVisual(playheadMs.value);
  }

  @override
  Future<void> pause() async {
    isPlaying.value = false;
  }

  @override
  Future<void> togglePlayPause() async {
    if (isPlaying.value) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  void setPreviewMuted(bool muted) => _muted = muted;

  @override
  bool get previewMuted => _muted;

  @override
  void setProxyConfig({
    required bool enabled,
    required Map<String, String> proxyPathsByAssetId,
  }) {}

  @override
  void attachTicker(TickerProvider vsync) {}

  @override
  Future<void> dispose() async {
    playheadMs.dispose();
    isPlaying.dispose();
    visualState.dispose();
  }
}
