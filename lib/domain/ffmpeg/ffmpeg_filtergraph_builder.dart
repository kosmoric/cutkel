import 'dart:io';
import 'dart:math' as math;

import '../../core/errors/cutkel_exception.dart';
import '../../core/utils/atempo_chain.dart';
import '../../core/utils/timecode_formatter.dart';
import '../models/adjustment_clip.dart';
import '../models/canvas_background.dart';
import '../models/export_settings.dart';
import '../models/media_asset.dart';
import '../models/overlay_clip.dart';
import '../models/project.dart';
import '../models/speed_ramp.dart';
import '../models/text_clip.dart';
import '../models/transform_keyframe.dart';
import '../models/visual_effects.dart';
import '../timeline/timeline_ops.dart';

/// Rasterized transparent PNG overlay descriptor paired with a [TextClip].
class RasterizedTextOverlay {
  const RasterizedTextOverlay({
    required this.clip,
    required this.pngPath,
    this.isTightBox = false,
  });

  final TextClip clip;
  final String pngPath;

  /// True when rasterized tightly around the text box for keyframe animation.
  final bool isTightBox;
}

/// Rasterized monochrome alpha mask PNG paired with an [OverlayClip] that has
/// rounded corners or a circular mask (`cornerRadiusRatio > 0`).
class RasterizedOverlayMask {
  const RasterizedOverlayMask({
    required this.overlayClipId,
    required this.pngPath,
  });

  final String overlayClipId;
  final String pngPath;
}

/// Pure FFmpeg command-line plan generated independently of process execution
/// so it can be unit-tested cleanly.
class FfmpegExportPlan {
  const FfmpegExportPlan({
    required this.inputArgs,
    required this.filterComplexScript,
    required this.outputArgs,
    required this.totalDurationMs,
    required this.outputWidth,
    required this.outputHeight,
    required this.fps,
    this.format = ExportFormat.mp4,
  });

  final List<String> inputArgs;
  final String filterComplexScript;
  final List<String> outputArgs;
  final int totalDurationMs;
  final int outputWidth;
  final int outputHeight;
  final int fps;
  final ExportFormat format;

  List<String> buildCliArgs({
    required String filterScriptPath,
    required String tempOutputPath,
    bool useLegacyFilterScript = false,
  }) {
    return <String>[
      '-y',
      '-hide_banner',
      '-nostats',
      '-progress',
      'pipe:1',
      ...inputArgs,
      useLegacyFilterScript ? '-filter_complex_script' : '-/filter_complex',
      filterScriptPath,
      if (!format.isAudioOnly) ...<String>['-map', '[vout]'],
      if (format != ExportFormat.gif) ...<String>['-map', '[aout]'],
      ...outputArgs,
      tempOutputPath,
    ];
  }
}

/// Builds deterministic FFmpeg filtergraphs for Cutkel v1.1.0 MP4 export:
/// - Crop, Flip H/V, Rotate (90° steps + fine straightening angle)
/// - Canvas background fill (`solidBlack`, `solidWhite`, `blurredVideo`)
/// - Per-clip color adjustments (`eq` + `exposure`)
/// - Keyframed Scale, Position, Rotation, and Opacity (linear & ease-in-out)
/// - Adjacent clip transitions (`xfade` + `acrossfade`)
/// - Speed (`0.25x..4x` chained `atempo`), Mute & Volume (`0%..200%` + `alimiter`)
/// - Audio mixing (`amix normalize=0`), PiP Overlays, and Text PNG overlays
abstract final class FfmpegFiltergraphBuilder {
  static FfmpegExportPlan build({
    required CutkelProject project,
    required ExportSettings settings,
    List<RasterizedTextOverlay> textOverlays = const <RasterizedTextOverlay>[],
    List<RasterizedOverlayMask> overlayMasks = const <RasterizedOverlayMask>[],
    bool useScaleRef = false,
  }) {
    final isAudioOnly = settings.format.isAudioOnly;
    final hasVideoClips = project.videoClips.isNotEmpty;
    final hasAudioClips = project.audioClips.isNotEmpty;

    if (!isAudioOnly && !hasVideoClips) {
      throw const CutkelException(
        CutkelErrorCode.exportInvalidTimeline,
        'Add at least one video or image clip to the timeline before exporting.',
      );
    }
    if (isAudioOnly && !hasVideoClips && !hasAudioClips) {
      throw const CutkelException(
        CutkelErrorCode.exportInvalidTimeline,
        'Add at least one clip with audio to the timeline before exporting.',
      );
    }

    final dims = settings.dimensionsFor(
      project.aspectRatio,
      customWidth: project.customAspectWidth,
      customHeight: project.customAspectHeight,
    );
    final width = dims.width;
    final height = dims.height;
    final fps = settings.format == ExportFormat.gif
        ? settings.gifFps
        : settings.fps;

    final slots = TimelineOps.computeVideoSlots(project.videoClips);
    final totalDurationMs = hasVideoClips
        ? slots.last.timelineEndMs
        : project.audioClips
            .map((c) => c.timelineEndMs)
            .fold<int>(0, math.max);
    if (totalDurationMs <= 0) {
      throw const CutkelException(
        CutkelErrorCode.exportInvalidTimeline,
        'Timeline duration must be greater than zero.',
      );
    }

    final inputArgs = <String>[];
    final filters = <String>[];
    var nextInputIdx = 0;

    // 1. Video track clips (videos & still images).
    if (!hasVideoClips && isAudioOnly) {
      final totalSec = TimecodeFormatter.formatFfmpegSeconds(totalDurationMs);
      filters.add(
        'anullsrc=r=48000:cl=stereo,'
        'atrim=duration=$totalSec,'
        'asetpts=PTS-STARTPTS,'
        'aformat=sample_fmts=fltp:channel_layouts=stereo'
        '[avideo]',
      );
    } else {
      for (var i = 0; i < slots.length; i++) {
        final slot = slots[i];
        final clip = slot.clip;
        final asset = project.assetById(clip.assetId);
        if (asset == null) {
          throw CutkelException(
            CutkelErrorCode.mediaMissing,
            'Clip references a missing media asset (${clip.assetId}).',
          );
        }

        final inputIdx = nextInputIdx++;
        final clipTimelineSec =
            TimecodeFormatter.formatFfmpegSeconds(slot.timelineDurationMs);
        final speed = clip.clampedSpeed;

        final preMaskTransform = clip.transform.toPreMaskFfmpegFilter();
        final colorFrag = clip.colorAdjustments.toFfmpegFilter();
        final fineRotFrag = clip.transform.toFineRotationFfmpegFilter();
        // Run color grading (including vignette) BEFORE fine rotation so
        // vignette never strips alpha from transparent rotated corners.
        final preChain = <String>[
          if (preMaskTransform.isNotEmpty) preMaskTransform,
          if (colorFrag.isNotEmpty) colorFrag,
          if (fineRotFrag.isNotEmpty) fineRotFrag,
        ].join(',');
        final prePrefix = preChain.isEmpty ? '' : '$preChain,';

        if (asset.type == MediaAssetType.image) {
          if (!isAudioOnly) {
            inputArgs.addAll(<String>[
              '-loop',
              '1',
              '-t',
              clipTimelineSec,
              '-i',
              asset.path,
            ]);

            filters.add(
              '[$inputIdx:v]'
              '${prePrefix}fps=$fps,setsar=1,'
              'trim=duration=$clipTimelineSec,setpts=PTS-STARTPTS'
              '[vraw$i]',
            );
          } else {
            // Audio-only export skips image video decoding.
            nextInputIdx--;
          }

          filters.add(
            'anullsrc=r=48000:cl=stereo,'
            'atrim=duration=$clipTimelineSec,'
            'asetpts=PTS-STARTPTS,'
            'aformat=sample_fmts=fltp:channel_layouts=stereo'
            '[a$i]',
          );
        } else {
          final useReversedCache = clip.hasValidReversedCache &&
              File(clip.reversedCachePath!).existsSync();
          final sourcePath =
              useReversedCache ? clip.reversedCachePath! : asset.path;
          final effectiveInMs = useReversedCache ? 0 : clip.sourceInMs;
          final effectiveOutMs =
              useReversedCache ? clip.sourceDurationMs : clip.sourceOutMs;

          const seekMarginMs = 2000;
          final fastSeekMs = effectiveInMs > seekMarginMs
              ? effectiveInMs - seekMarginMs
              : 0;
          final localInMs = effectiveInMs - fastSeekMs;
          final localOutMs = effectiveOutMs - fastSeekMs;

          if (fastSeekMs > 0) {
            inputArgs.addAll(<String>[
              '-ss',
              TimecodeFormatter.formatFfmpegSeconds(fastSeekMs),
            ]);
          }
          inputArgs.addAll(<String>['-i', sourcePath]);

          final inSec = TimecodeFormatter.formatFfmpegSeconds(localInMs);
          final outSec = TimecodeFormatter.formatFfmpegSeconds(localOutMs);
          final inlineReverseV =
              clip.isReversed && !useReversedCache ? 'reverse,' : '';
          final inlineReverseA =
              clip.isReversed && !useReversedCache ? 'areverse,' : '';
          final effectiveSourceDurMs = effectiveOutMs - effectiveInMs;
          final rampSegments = clip.hasSpeedRamp
              ? clip.speedRamp!.toExportSegments(effectiveSourceDurMs)
              : const <SpeedRampExportSegment>[];
          final usePiecewiseRamp = rampSegments.length > 1;
          final effectiveSingleSpeed = rampSegments.length == 1
              ? rampSegments.single.speed
              : speed;
          final effectiveSingleSpeedExpr = _formatNumber(effectiveSingleSpeed);

          if (!isAudioOnly) {
            if (usePiecewiseRamp) {
              final segCount = rampSegments.length;
              final splitLabels = List<String>.generate(
                segCount,
                (s) => '[srv${i}_$s]',
              ).join();
              final segOutLabels = StringBuffer();
              if (clip.isReversed && !useReversedCache) {
                filters.add(
                  '[$inputIdx:v]trim=start=$inSec:end=$outSec,'
                  'setpts=PTS-STARTPTS,reverse,split=$segCount$splitLabels',
                );
              } else {
                filters.add('[$inputIdx:v]split=$segCount$splitLabels');
              }
              final baseOffsetMs =
                  (clip.isReversed && !useReversedCache) ? 0 : localInMs;
              for (var s = 0; s < segCount; s++) {
                final seg = rampSegments[s];
                final segInSec = TimecodeFormatter.formatFfmpegSeconds(
                  baseOffsetMs + seg.sourceStartMs,
                );
                final segOutSec = TimecodeFormatter.formatFfmpegSeconds(
                  baseOffsetMs + seg.sourceEndMs,
                );
                final segSpd = _formatNumber(seg.speed);
                filters.add(
                  '[srv${i}_$s]trim=start=$segInSec:end=$segOutSec,'
                  'setpts=(PTS-STARTPTS)/$segSpd[srvd${i}_$s]',
                );
                segOutLabels.write('[srvd${i}_$s]');
              }
              filters.add(
                '${segOutLabels}concat=n=$segCount:v=1:a=0,'
                '${prePrefix}fps=$fps,setpts=PTS-STARTPTS,setsar=1[vraw$i]',
              );
            } else {
              filters.add(
                '[$inputIdx:v]'
                'trim=start=$inSec:end=$outSec,'
                'setpts=PTS-STARTPTS,'
                '$inlineReverseV'
                'setpts=PTS/$effectiveSingleSpeedExpr,'
                '${prePrefix}fps=$fps,setpts=PTS-STARTPTS,setsar=1'
                '[vraw$i]',
              );
            }
          }

          final effectiveVol =
              project.videoTrackMuted ? 0.0 : clip.effectiveVolume;
          if (!asset.hasAudio || effectiveVol <= 0.0001) {
            filters.add(
              'anullsrc=r=48000:cl=stereo,'
              'atrim=duration=$clipTimelineSec,'
              'asetpts=PTS-STARTPTS,'
              'aformat=sample_fmts=fltp:channel_layouts=stereo'
              '[a$i]',
            );
          } else {
            final dspChain = _buildAudioDspFilter(
              denoiseEnabled: clip.denoiseEnabled,
              normalizeAudio: clip.normalizeAudio,
            );
            final volStr = _formatNumber(effectiveVol);
            final limiter = effectiveVol > 1.0 ? ',alimiter=limit=0.95' : '';
            final fadeChain = _buildAudioFadeFilter(
              durationMs: slot.timelineDurationMs,
              fadeInMs: clip.fadeInMs,
              fadeOutMs: clip.fadeOutMs,
            );
            if (usePiecewiseRamp) {
              final segCount = rampSegments.length;
              final splitLabels = List<String>.generate(
                segCount,
                (s) => '[sra${i}_$s]',
              ).join();
              final segOutLabels = StringBuffer();
              if (clip.isReversed && !useReversedCache) {
                filters.add(
                  '[$inputIdx:a]atrim=start=$inSec:end=$outSec,'
                  'asetpts=PTS-STARTPTS,areverse,asplit=$segCount$splitLabels',
                );
              } else {
                filters.add('[$inputIdx:a]asplit=$segCount$splitLabels');
              }
              final baseOffsetMs =
                  (clip.isReversed && !useReversedCache) ? 0 : localInMs;
              for (var s = 0; s < segCount; s++) {
                final seg = rampSegments[s];
                final segInSec = TimecodeFormatter.formatFfmpegSeconds(
                  baseOffsetMs + seg.sourceStartMs,
                );
                final segOutSec = TimecodeFormatter.formatFfmpegSeconds(
                  baseOffsetMs + seg.sourceEndMs,
                );
                final segAtempo = buildAtempoChain(
                  seg.speed,
                  maxSpeed: SpeedPoint.maxSpeed,
                );
                filters.add(
                  '[sra${i}_$s]atrim=start=$segInSec:end=$segOutSec,'
                  'asetpts=PTS-STARTPTS,$segAtempo[srad${i}_$s]',
                );
                segOutLabels.write('[srad${i}_$s]');
              }
              filters.add(
                '${segOutLabels}concat=n=$segCount:v=0:a=1'
                '$dspChain,'
                'volume=$volStr$limiter,'
                'aresample=48000,'
                'aformat=sample_fmts=fltp:channel_layouts=stereo,'
                'apad=whole_dur=$clipTimelineSec,'
                'atrim=duration=$clipTimelineSec$fadeChain'
                '[a$i]',
              );
            } else {
              final atempo = buildAtempoChain(
                effectiveSingleSpeed,
                maxSpeed: SpeedPoint.maxSpeed,
              );
              filters.add(
                '[$inputIdx:a]'
                'atrim=start=$inSec:end=$outSec,'
                'asetpts=PTS-STARTPTS,'
                '$inlineReverseA'
                '$atempo'
                '$dspChain,'
                'volume=$volStr$limiter,'
                'aresample=48000,'
                'aformat=sample_fmts=fltp:channel_layouts=stereo,'
                'apad=whole_dur=$clipTimelineSec,'
                'atrim=duration=$clipTimelineSec$fadeChain'
                '[a$i]',
              );
            }
          }
        }

        // Apply per-clip Visual Effects (Blur, RGB Split, Glow/Bloom), then
        // fit clip onto canvas with chosen background fill and keyframes.
        if (!isAudioOnly) {
          var clipVideoLabel = 'vraw$i';
          final hasFineRot = clip.transform.fineRotationDeg.abs() >= 0.05;
          if (clip.visualEffects.hasAny) {
            final fxOut = 'vfx$i';
            _emitVisualEffectsChain(
              filters: filters,
              inputLabel: clipVideoLabel,
              outputLabel: fxOut,
              prefix: 'vfxp$i',
              effects: clip.visualEffects,
              heightPx: height,
              preserveAlpha: hasFineRot,
            );
            clipVideoLabel = fxOut;
          }
          _emitCanvasAndKeyframes(
            filters: filters,
            inputLabel: clipVideoLabel,
            outputLabel: 'v$i',
            index: i,
            width: width,
            height: height,
            fps: fps,
            durationSec: clipTimelineSec,
            bgMode: project.canvasBackground,
            keyframes: clip.keyframes,
            hasFineRotation: hasFineRot,
          );
        }
      }

      // 2. Join adjacent video track clips (concat or xfade/acrossfade).
      final hasAnyTransition = slots.any((s) => s.outgoingTransitionMs > 0);
      if (slots.length == 1) {
        if (!isAudioOnly) filters.add('[v0]null[vbase]');
        filters.add('[a0]anull[avideo]');
      } else if (!hasAnyTransition) {
        if (isAudioOnly) {
          final concatLabels = StringBuffer();
          for (var i = 0; i < slots.length; i++) {
            concatLabels.write('[a$i]');
          }
          filters.add('${concatLabels}concat=n=${slots.length}:v=0:a=1[avideo]');
        } else {
          final concatLabels = StringBuffer();
          for (var i = 0; i < slots.length; i++) {
            concatLabels.write('[v$i][a$i]');
          }
          filters.add(
            '${concatLabels}concat=n=${slots.length}:v=1:a=1[vbase][avideo]',
          );
        }
      } else {
        var prevV = 'v0';
        var prevA = 'a0';
        var accumDurationMs = slots[0].timelineDurationMs;

        for (var i = 0; i < slots.length - 1; i++) {
          final isLastPair = i == slots.length - 2;
          final outV = isLastPair ? 'vbase' : 'vx$i';
          final outA = isLastPair ? 'avideo' : 'ax$i';
          final overlapMs = slots[i].outgoingTransitionMs;
          final xfadeName = slots[i].clip.transitionOut.type.ffmpegName;

          if (overlapMs > 0 && xfadeName != null) {
            final offsetMs = accumDurationMs - overlapMs;
            final dSec = TimecodeFormatter.formatFfmpegSeconds(overlapMs);
            final offSec = TimecodeFormatter.formatFfmpegSeconds(offsetMs);
            if (!isAudioOnly) {
              filters.add(
                '[$prevV][v${i + 1}]'
                'xfade=transition=$xfadeName:duration=$dSec:offset=$offSec'
                '[$outV]',
              );
            }
            filters.add(
              '[$prevA][a${i + 1}]'
              'acrossfade=d=$dSec:c1=tri:c2=tri'
              '[$outA]',
            );
            accumDurationMs =
                accumDurationMs + slots[i + 1].timelineDurationMs - overlapMs;
          } else {
            if (isAudioOnly) {
              filters.add('[$prevA][a${i + 1}]concat=n=2:v=0:a=1[$outA]');
            } else {
              filters.add(
                '[$prevV][$prevA][v${i + 1}][a${i + 1}]concat=n=2:v=1:a=1[$outV][$outA]',
              );
            }
            accumDurationMs = accumDurationMs + slots[i + 1].timelineDurationMs;
          }

          prevV = outV;
          prevA = outA;
        }
      }
    }

    // 3. Separate Audio track clips mixed onto the base audio stream.
    if (settings.format != ExportFormat.gif) {
      final activeAudioLabels = <String>['[avideo]'];
      if (!project.audioTrackMuted) {
        var audioIdx = 0;
        for (final audioClip in project.audioClips) {
          if (audioClip.timelineStartMs >= totalDurationMs) continue;
          final effectiveVol = audioClip.effectiveVolume;
          if (effectiveVol <= 0.0001) continue;
          final asset = project.assetById(audioClip.assetId);
          if (asset == null) {
            throw CutkelException(
              CutkelErrorCode.mediaMissing,
              'Audio clip references a missing media asset (${audioClip.assetId}).',
            );
          }

          final inputIdx = nextInputIdx++;
          inputArgs.addAll(<String>['-i', asset.path]);

          final inSec =
              TimecodeFormatter.formatFfmpegSeconds(audioClip.sourceInMs);
          final outSec =
              TimecodeFormatter.formatFfmpegSeconds(audioClip.sourceOutMs);
          final atempo = buildAtempoChain(audioClip.clampedSpeed);
          final dspChain = _buildAudioDspFilter(
            denoiseEnabled: audioClip.denoiseEnabled,
            normalizeAudio: audioClip.normalizeAudio,
          );
          final volStr = _formatNumber(effectiveVol);
          final limiter = effectiveVol > 1.0 ? ',alimiter=limit=0.95' : '';
          final delayMs =
              audioClip.timelineStartMs < 0 ? 0 : audioClip.timelineStartMs;
          final fadeChain = _buildAudioFadeFilter(
            durationMs: audioClip.timelineDurationMs,
            fadeInMs: audioClip.fadeInMs,
            fadeOutMs: audioClip.fadeOutMs,
          );
          final label = 'am$audioIdx';
          audioIdx++;

          filters.add(
            '[$inputIdx:a]'
            'atrim=start=$inSec:end=$outSec,'
            'asetpts=PTS-STARTPTS,'
            '$atempo'
            '$dspChain,'
            'volume=$volStr$limiter,'
            'aresample=48000,'
            'aformat=sample_fmts=fltp:channel_layouts=stereo'
            '$fadeChain,'
            'adelay=$delayMs|$delayMs'
            '[$label]',
          );
          activeAudioLabels.add('[$label]');
        }
      }

      if (activeAudioLabels.length == 1) {
        filters.add('[avideo]anull[aout]');
      } else {
        filters.add(
          '${activeAudioLabels.join()}'
          'amix=inputs=${activeAudioLabels.length}:'
          'duration=first:dropout_transition=0:normalize=0'
          '[aout]',
        );
      }
    } else {
      filters.add('[avideo]anullsink');
    }

    final totalSec = TimecodeFormatter.formatFfmpegSeconds(totalDurationMs);

    if (isAudioOnly) {
      final audioKbps = settings.audioBitrateKbps;
      final audioOutArgs = switch (settings.format) {
        ExportFormat.mp3 => <String>[
            '-t',
            totalSec,
            '-c:a',
            'libmp3lame',
            '-b:a',
            '${audioKbps}k',
            '-ar',
            '48000',
            '-ac',
            '2',
          ],
        ExportFormat.wav => <String>[
            '-t',
            totalSec,
            '-c:a',
            'pcm_s16le',
            '-ar',
            '48000',
            '-ac',
            '2',
          ],
        _ => <String>[],
      };

      return FfmpegExportPlan(
        inputArgs: inputArgs,
        filterComplexScript: filters.join(';\n'),
        outputArgs: audioOutArgs,
        totalDurationMs: totalDurationMs,
        outputWidth: 0,
        outputHeight: 0,
        fps: 0,
        format: settings.format,
      );
    }

    // 4. Secondary Picture-in-Picture video/image overlays.
    final maskByOverlayId = <String, RasterizedOverlayMask>{
      for (final m in overlayMasks) m.overlayClipId: m,
    };
    var currentVideoLabel = 'vbase';
    var pipCount = 0;
    for (final pip in project.overlayClips) {
      if (pip.timelineStartMs >= totalDurationMs) continue;
      if (pip.timelineDurationMs <= 0) continue;
      final hasKfs = pip.keyframes.isNotEmpty;
      if (!hasKfs && pip.opacity <= 0.001) continue;

      final asset = project.assetById(pip.assetId);
      if (asset == null) {
        throw CutkelException(
          CutkelErrorCode.mediaMissing,
          'Overlay clip references a missing media asset (${pip.assetId}).',
        );
      }

      final inputIdx = nextInputIdx++;
      final startMs = pip.timelineStartMs < 0 ? 0 : pip.timelineStartMs;
      final startSecNum = startMs / 1000.0;
      final startSec = TimecodeFormatter.formatFfmpegSeconds(startMs);
      final clampedEndMs =
          pip.timelineEndMs > totalDurationMs ? totalDurationMs : pip.timelineEndMs;
      final endSec = TimecodeFormatter.formatFfmpegSeconds(clampedEndMs);
      final durSec =
          TimecodeFormatter.formatFfmpegSeconds(clampedEndMs - startMs);
      final baseW = ((width * pip.scale) / 2).round() * 2;
      final safeBaseW = baseW < 16 ? 16 : baseW;

      final preMaskTransform = pip.transform.toPreMaskFfmpegFilter();
      final colorFrag = pip.colorAdjustments.toFfmpegFilter();
      final fineRotFrag = pip.transform.toFineRotationFfmpegFilter();
      final extras = <String>[
        if (preMaskTransform.isNotEmpty) preMaskTransform,
        if (colorFrag.isNotEmpty) colorFrag,
      ].join(',');
      final extrasChain = extras.isEmpty ? '' : ',$extras';

      final ovIdx = pipCount;
      final pipLabel = 'ov$ovIdx';
      final nextLabel = 'vp$ovIdx';
      pipCount++;

      final chainParts = StringBuffer();
      if (asset.type == MediaAssetType.image) {
        inputArgs.addAll(<String>[
          '-loop',
          '1',
          '-t',
          durSec,
          '-i',
          asset.path,
        ]);
        chainParts.write('[$inputIdx:v]fps=$fps$extrasChain,scale=$safeBaseW:-2');
        chainParts.write(',setpts=PTS-STARTPTS+$startSec/TB');
      } else {
        const seekMarginMs = 2000;
        final fastSeekMs =
            pip.sourceInMs > seekMarginMs ? pip.sourceInMs - seekMarginMs : 0;
        final localInMs = pip.sourceInMs - fastSeekMs;
        final localOutMs = pip.sourceOutMs - fastSeekMs;
        if (fastSeekMs > 0) {
          inputArgs.addAll(<String>[
            '-ss',
            TimecodeFormatter.formatFfmpegSeconds(fastSeekMs),
          ]);
        }
        inputArgs.addAll(<String>['-i', asset.path]);
        final inSec = TimecodeFormatter.formatFfmpegSeconds(localInMs);
        final outSec = TimecodeFormatter.formatFfmpegSeconds(localOutMs);
        final speedExpr = _formatNumber(pip.clampedSpeed);
        chainParts.write(
          '[$inputIdx:v]trim=start=$inSec:end=$outSec,'
          'setpts=(PTS-STARTPTS)/$speedExpr,'
          'fps=$fps,setpts=PTS-STARTPTS+$startSec/TB'
          '$extrasChain,scale=$safeBaseW:-2',
        );
      }

      // Always normalize to RGBA and apply Chroma Key if enabled.
      chainParts.write(',format=rgba');
      if (pip.chromaKeyEnabled) {
        chainParts.write(
          ',colorkey=${pip.chromaKeyHexRgb}:'
          '${_formatNumber(pip.chromaKeySimilarity)}:'
          '${_formatNumber(pip.chromaKeyBlend)}',
        );
      }

      // Fast rounded-rect / circle mask via rasterized mask PNG + `alphamerge`
      // (zero slow `geq`, ALWAYS multiplies with existing alpha so transparent
      // PNGs and Chroma Key alpha are preserved cleanly, and runs before fine
      // straightening rotation so rounded corners rotate cleanly with the clip).
      final maskOverlay = pip.hasCornerMask ? maskByOverlayId[pip.id] : null;
      String prePostLabel;
      if (maskOverlay != null) {
        final maskInputIdx = nextInputIdx++;
        inputArgs.addAll(<String>[
          '-loop',
          '1',
          '-t',
          durSec,
          '-i',
          maskOverlay.pngPath,
        ]);
        final preLabel = 'ovpre$ovIdx';
        final mRawLabel = 'ovmr$ovIdx';
        final mScaledLabel = 'ovms$ovIdx';
        final maskedLabel = 'ovmk$ovIdx';
        filters.add('$chainParts[$preLabel]');
        filters.add(
          '[$maskInputIdx:v]fps=$fps,setpts=PTS-STARTPTS+$startSec/TB,format=gray[$mRawLabel]',
        );
        if (useScaleRef) {
          // FFmpeg >= 7.1 native multi-input `scale=rw:rh` (no deprecation warnings).
          filters.add(
            '[$preLabel]split=3[ovref$ovIdx][ovc$ovIdx][ovaIn$ovIdx]',
          );
          filters.add(
            '[$mRawLabel][ovref$ovIdx]scale=rw:rh[$mScaledLabel]',
          );
        } else {
          // FFmpeg 4.x–7.0 / Android FFmpegKit compatibility (`scale2ref`).
          final pScaledLabel = 'ovps$ovIdx';
          filters.add(
            '[$mRawLabel][$preLabel]scale2ref[$mScaledLabel][$pScaledLabel]',
          );
          filters.add(
            '[$pScaledLabel]split[ovc$ovIdx][ovaIn$ovIdx]',
          );
        }
        filters.add('[ovaIn$ovIdx]alphaextract[ova$ovIdx]');
        filters.add(
          '[ova$ovIdx][$mScaledLabel]blend=all_mode=multiply[ovma$ovIdx]',
        );
        filters.add('[ovc$ovIdx][ovma$ovIdx]alphamerge[$maskedLabel]');
        if (fineRotFrag.isNotEmpty) {
          final rotLabel = 'ovrt$ovIdx';
          filters.add('[$maskedLabel]$fineRotFrag[$rotLabel]');
          prePostLabel = '[$rotLabel]';
        } else {
          prePostLabel = '[$maskedLabel]';
        }
      } else {
        if (fineRotFrag.isNotEmpty) {
          chainParts.write(',$fineRotFrag');
        }
        prePostLabel = chainParts.toString();
      }

      var preIsLabel = maskOverlay != null;
      if (pip.visualEffects.hasAny) {
        final ovFxIn = 'ovfxin$ovIdx';
        final ovFxOut = 'ovfxout$ovIdx';
        if (preIsLabel) {
          filters.add('${prePostLabel}null[$ovFxIn]');
        } else {
          filters.add('$prePostLabel[$ovFxIn]');
        }
        _emitVisualEffectsChain(
          filters: filters,
          inputLabel: ovFxIn,
          outputLabel: ovFxOut,
          prefix: 'ovfxp$ovIdx',
          effects: pip.visualEffects,
          heightPx: height,
          preserveAlpha: true,
        );
        prePostLabel = '[$ovFxOut]';
        preIsLabel = true;
      }

      final String xExpr;
      final String yExpr;
      final bool useFrameEval;

      final blendFfmpeg = pip.blendMode.ffmpegMode;
      if (hasKfs) {
        final animFilters = _buildKeyframeOverlayModifiers(
          keyframes: pip.keyframes,
          clipStartSec: startSecNum,
          fallbackOpacity: pip.opacity,
          fallbackScale: 1.0,
          timeVar: 't',
          overlayUsesRgb: blendFfmpeg != null,
        );
        if (preIsLabel) {
          final mod = animFilters.isEmpty ? 'null' : animFilters;
          filters.add('$prePostLabel$mod[$pipLabel]');
        } else {
          final mod = animFilters.isEmpty ? '' : ',$animFilters';
          filters.add('$prePostLabel$mod[$pipLabel]');
        }

        final pxExpr = KeyframeEvaluator.buildFfmpegExpr(
          keyframes: pip.keyframes,
          pick: (k) => k.positionX,
          fallbackValue: pip.positionX,
          clipStartSec: startSecNum,
          timeVar: 't',
        );
        final pyExpr = KeyframeEvaluator.buildFfmpegExpr(
          keyframes: pip.keyframes,
          pick: (k) => k.positionY,
          fallbackValue: pip.positionY,
          clipStartSec: startSecNum,
          timeVar: 't',
        );
        xExpr = '($width*($pxExpr))-w/2';
        yExpr = '($height*($pyExpr))-h/2';
        useFrameEval = true;
      } else {
        if (preIsLabel) {
          final opChain = pip.opacity < 0.999
              ? 'colorchannelmixer=aa=${_formatNumber(pip.opacity)}'
              : 'null';
          filters.add('$prePostLabel$opChain[$pipLabel]');
        } else {
          final opChain = pip.opacity < 0.999
              ? ',colorchannelmixer=aa=${_formatNumber(pip.opacity)}'
              : '';
          filters.add('$prePostLabel$opChain[$pipLabel]');
        }
        final xPos = _formatNumber(width * pip.positionX);
        final yPos = _formatNumber(height * pip.positionY);
        xExpr = '$xPos-w/2';
        yExpr = '$yPos-h/2';
        useFrameEval = false;
      }

      final evalArg = useFrameEval ? ':eval=frame' : '';
      if (blendFfmpeg == null) {
        filters.add(
          '[$currentVideoLabel][$pipLabel]'
          "overlay=x='$xExpr':y='$yExpr'$evalArg:"
          "eof_action=pass:enable='between(t,$startSec,$endSec)'"
          '[$nextLabel]',
        );
      } else {
        // Alpha-preserving, canvas-safe GPU-equivalent blend compositing:
        // 1. Place transformed/keyframed RGBA overlay onto a full-canvas
        //    transparent timeline frame (`format=rgb` preserves RGBA alpha and
        //    prevents libavfilter from inserting an `auto_scale` after
        //    `scale=eval=frame`).
        // 2. Blend full RGB canvas against the base stream using `blend`.
        // 3. Re-attach the exact overlay alpha (bounds + corner mask + chroma
        //    key + opacity) via `alphamerge` and composite over the untouched
        //    base frame so non-overlapping pixels are NEVER darkened/corrupted.
        filters.add(
          '[$currentVideoLabel]format=gbrp,split=2[bOrig$ovIdx][bBlend$ovIdx]',
        );
        filters.add(
          'color=c=black@0.0:s=${width}x$height:r=$fps:d=$totalSec,'
          'format=rgba[ovBg$ovIdx]',
        );
        filters.add(
          '[ovBg$ovIdx][$pipLabel]'
          "overlay=x='$xExpr':y='$yExpr'$evalArg:format=rgb:"
          "eof_action=pass:enable='between(t,$startSec,$endSec)',"
          'format=rgba,split=2[ovRgbIn$ovIdx][ovAlpIn$ovIdx]',
        );
        filters.add('[ovAlpIn$ovIdx]alphaextract[ovAlpha$ovIdx]');
        filters.add('[ovRgbIn$ovIdx]format=gbrp[ovRgb$ovIdx]');
        filters.add(
          '[bBlend$ovIdx][ovRgb$ovIdx]'
          'blend=all_mode=$blendFfmpeg:shortest=1,format=rgba[ovBlended$ovIdx]',
        );
        filters.add(
          '[ovBlended$ovIdx][ovAlpha$ovIdx]alphamerge[ovMasked$ovIdx]',
        );
        filters.add('[bOrig$ovIdx]format=rgba[bOrigRgba$ovIdx]');
        filters.add(
          '[bOrigRgba$ovIdx][ovMasked$ovIdx]'
          "overlay=0:0:eof_action=pass:enable='between(t,$startSec,$endSec)',"
          'format=yuv420p[$nextLabel]',
        );
      }
      currentVideoLabel = nextLabel;
    }

    // 4.5. Adjustment Layers (global Color Grading / LUT / Vignette / Sharpen
    // + deterministic sinusoidal Camera Shake applied over composited Video +
    // Overlays, strictly below top-level Text & Subtitles).
    var adjIdx = 0;
    for (final adj in project.adjustmentClips) {
      if (!adj.hasEffects) continue;
      if (adj.timelineStartMs >= totalDurationMs) continue;
      if (adj.durationMs <= 0) continue;

      final startMs = adj.timelineStartMs < 0 ? 0 : adj.timelineStartMs;
      final clampedEndMs =
          adj.timelineEndMs > totalDurationMs ? totalDurationMs : adj.timelineEndMs;
      if (clampedEndMs <= startMs) continue;

      final startSec = TimecodeFormatter.formatFfmpegSeconds(startMs);
      final endSec = TimecodeFormatter.formatFfmpegSeconds(clampedEndMs);

      if (adj.hasColorGrading) {
        final colorFrag = adj.colorAdjustments.toFfmpegFilter();
        if (colorFrag.isNotEmpty) {
          final colOut = 'vac$adjIdx';
          final opSuffix = adj.opacity < 0.999
              ? ',colorchannelmixer=aa=${_formatNumber(adj.opacity)}'
              : '';
          filters.add(
            '[$currentVideoLabel]split=2[aco$adjIdx][acp$adjIdx]',
          );
          filters.add(
            '[acp$adjIdx]$colorFrag,format=rgba$opSuffix[acfx$adjIdx]',
          );
          filters.add(
            '[aco$adjIdx][acfx$adjIdx]'
            "overlay=0:0:eof_action=pass:enable='between(t,$startSec,$endSec)',"
            'format=yuv420p[$colOut]',
          );
          currentVideoLabel = colOut;
        }
      }

      if (adj.hasVisualEffects) {
        final vfxOut = 'vave$adjIdx';
        final opSuffix = adj.opacity < 0.999
            ? ',colorchannelmixer=aa=${_formatNumber(adj.opacity)}'
            : '';
        filters.add(
          '[$currentVideoLabel]split=2[aveo$adjIdx][avep$adjIdx]',
        );
        _emitVisualEffectsChain(
          filters: filters,
          inputLabel: 'avep$adjIdx',
          outputLabel: 'avefx$adjIdx',
          prefix: 'ave$adjIdx',
          effects: adj.visualEffects,
          heightPx: height,
        );
        filters.add('[avefx$adjIdx]format=rgba$opSuffix[aveov$adjIdx]');
        filters.add(
          '[aveo$adjIdx][aveov$adjIdx]'
          "overlay=0:0:eof_action=pass:enable='between(t,$startSec,$endSec)',"
          'format=yuv420p[$vfxOut]',
        );
        currentVideoLabel = vfxOut;
      }

      if (adj.hasShake) {
        final shkOut = 'vas$adjIdx';
        final overscan = adj.overscanScale;
        final rawOsW = ((width * overscan) / 2.0).ceil() * 2;
        final rawOsH = ((height * overscan) / 2.0).ceil() * 2;
        final osW = math.max(width + 4, rawOsW);
        final osH = math.max(height + 4, rawOsH);
        final freq = _formatNumber(adj.clampedFrequencyHz);
        final ampX = _formatNumber(
          AdjustmentClip.maxTranslationNorm *
              adj.effectiveShakeIntensity *
              width,
        );
        final ampY = _formatNumber(
          AdjustmentClip.maxTranslationNorm *
              adj.effectiveShakeIntensity *
              height,
        );
        final shakeStages = <String>['scale=$osW:$osH'];
        if (adj.effectiveShakeRotationDeg > 0.01) {
          final rotAmp =
              _formatNumber(adj.effectiveShakeRotationDeg * math.pi / 180.0);
          shakeStages.add(
            "rotate='($rotAmp)*(0.7*sin(2*PI*$freq*0.83*t+0.7)+0.3*cos(2*PI*$freq*1.61*t))':"
            'ow=iw:oh=ih:fillcolor=black',
          );
        }
        shakeStages.add(
          "crop=w=$width:h=$height:"
          "x='clip((iw-$width)/2-($ampX)*(0.65*sin(2*PI*$freq*t)+0.35*sin(2*PI*$freq*1.73*t+1.1)),0,iw-$width)':"
          "y='clip((ih-$height)/2-($ampY)*(0.65*cos(2*PI*$freq*1.19*t+0.5)+0.35*sin(2*PI*$freq*2.11*t+2.3)),0,ih-$height)'",
        );

        filters.add(
          '[$currentVideoLabel]split=2[aso$adjIdx][asp$adjIdx]',
        );
        filters.add(
          '[asp$adjIdx]${shakeStages.join(',')}[asfx$adjIdx]',
        );
        filters.add(
          '[aso$adjIdx][asfx$adjIdx]'
          "overlay=0:0:eof_action=pass:enable='between(t,$startSec,$endSec)',"
          'format=yuv420p[$shkOut]',
        );
        currentVideoLabel = shkOut;
      }

      adjIdx++;
    }

    // 5. Rasterized transparent PNG text overlays (top-most visual layer).
    var overlayCount = 0;
    for (final overlay in textOverlays) {
      final clip = overlay.clip;
      if (clip.timelineStartMs >= totalDurationMs) continue;
      if (clip.durationMs <= 0) continue;

      final inputIdx = nextInputIdx++;
      final startMs = clip.timelineStartMs < 0 ? 0 : clip.timelineStartMs;
      final startSecNum = startMs / 1000.0;
      final startSec = TimecodeFormatter.formatFfmpegSeconds(startMs);
      final clampedEndMs =
          clip.timelineEndMs > totalDurationMs ? totalDurationMs : clip.timelineEndMs;
      final endSec = TimecodeFormatter.formatFfmpegSeconds(clampedEndMs);
      final durSec =
          TimecodeFormatter.formatFfmpegSeconds(clampedEndMs - startMs);
      final nextLabel = 'vt$overlayCount';
      overlayCount++;

      final exportKfs = clip.toExportKeyframes();
      if (overlay.isTightBox && exportKfs.isNotEmpty) {
        inputArgs.addAll(<String>[
          '-loop',
          '1',
          '-t',
          durSec,
          '-i',
          overlay.pngPath,
        ]);
        final useNativeTextFade = clip.keyframes.isEmpty && clip.hasAnimation;
        final animDurMs = useNativeTextFade
            ? math.min(
                clip.animationDurationMs.clamp(200, 1500),
                clip.durationMs ~/ 2,
              )
            : 0;
        final animFilters = _buildKeyframeOverlayModifiers(
          keyframes: exportKfs,
          clipStartSec: startSecNum,
          fallbackOpacity: 1.0,
          fallbackScale: 1.0,
          timeVar: 't',
          nativeFadeInMs: useNativeTextFade &&
                  clip.enterAnimation != TextAnimationType.none
              ? animDurMs
              : null,
          nativeFadeOutMs: useNativeTextFade &&
                  clip.exitAnimation != TextAnimationType.none
              ? animDurMs
              : null,
          nativeClipDurationMs: useNativeTextFade ? clip.durationMs : null,
        );
        final tLabel = 'tx$overlayCount';
        final modChain = animFilters.isEmpty ? '' : ',$animFilters';
        filters.add(
          '[$inputIdx:v]fps=$fps,setpts=PTS-STARTPTS+$startSec/TB$modChain[$tLabel]',
        );
        final pxExpr = KeyframeEvaluator.buildFfmpegExpr(
          keyframes: exportKfs,
          pick: (k) => k.positionX,
          fallbackValue: clip.positionX,
          clipStartSec: startSecNum,
          timeVar: 't',
        );
        final pyExpr = KeyframeEvaluator.buildFfmpegExpr(
          keyframes: exportKfs,
          pick: (k) => k.positionY,
          fallbackValue: clip.positionY,
          clipStartSec: startSecNum,
          timeVar: 't',
        );
        filters.add(
          '[$currentVideoLabel][$tLabel]'
          "overlay=x='($width*($pxExpr))-w/2':y='($height*($pyExpr))-h/2':"
          "eval=frame:eof_action=pass:enable='between(t,$startSec,$endSec)'"
          '[$nextLabel]',
        );
      } else {
        inputArgs.addAll(<String>['-i', overlay.pngPath]);
        filters.add(
          '[$currentVideoLabel][$inputIdx:v]'
          "overlay=0:0:enable='between(t,$startSec,$endSec)'"
          '[$nextLabel]',
        );
      }
      currentVideoLabel = nextLabel;
    }

    List<String> outputArgs;
    if (settings.format == ExportFormat.gif) {
      filters.add(
        '[$currentVideoLabel]fps=${settings.gifFps},'
        'scale=$width:$height:flags=lanczos,'
        'split[g0][g1];'
        '[g0]palettegen=stats_mode=diff[gp];'
        '[g1][gp]paletteuse=dither=bayer:bayer_scale=5[vout]',
      );
      outputArgs = <String>[
        '-t',
        totalSec,
        '-loop',
        '0',
      ];
    } else {
      filters.add('[$currentVideoLabel]format=yuv420p[vout]');
      final videoKbps = settings.videoBitrateKbps;
      final maxrateKbps = (videoKbps * 1.35).round();
      final bufsizeKbps = videoKbps * 2;
      final audioKbps = settings.audioBitrateKbps;
      outputArgs = <String>[
        '-t',
        totalSec,
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-b:v',
        '${videoKbps}k',
        '-maxrate',
        '${maxrateKbps}k',
        '-bufsize',
        '${bufsizeKbps}k',
        '-pix_fmt',
        'yuv420p',
        '-r',
        '$fps',
        '-c:a',
        'aac',
        '-b:a',
        '${audioKbps}k',
        '-ar',
        '48000',
        '-ac',
        '2',
        '-movflags',
        '+faststart',
      ];
    }

    return FfmpegExportPlan(
      inputArgs: inputArgs,
      filterComplexScript: filters.join(';\n'),
      outputArgs: outputArgs,
      totalDurationMs: totalDurationMs,
      outputWidth: width,
      outputHeight: height,
      fps: fps,
      format: settings.format,
    );
  }

  /// Emits FFmpeg filter stages for [VisualEffects] (Gaussian Blur, RGB Split
  /// chromatic aberration, and highlight Glow/Bloom) from `[inputLabel]` to
  /// `[outputLabel]`, preserving alpha when [preserveAlpha] is true.
  static void _emitVisualEffectsChain({
    required List<String> filters,
    required String inputLabel,
    required String outputLabel,
    required String prefix,
    required VisualEffects effects,
    required int heightPx,
    bool preserveAlpha = false,
  }) {
    if (effects.isNone) {
      filters.add('[$inputLabel]null[$outputLabel]');
      return;
    }

    final preStages = <String>[];
    if (effects.hasBlur) {
      final sigma = effects.blurSigmaForHeight(heightPx.toDouble());
      preStages.add('gblur=sigma=${_formatNumber(sigma)}');
    }
    if (effects.hasRgbSplit) {
      final shiftPx = math.max(
        1,
        effects.rgbShiftPxForHeight(heightPx.toDouble()).round(),
      );
      preStages.add('format=rgba,rgbashift=rh=$shiftPx:bh=-$shiftPx:edge=smear');
    }

    if (!effects.hasGlow) {
      if (!preserveAlpha && effects.hasRgbSplit) {
        preStages.add('format=yuv420p');
      }
      filters.add('[$inputLabel]${preStages.join(',')}[$outputLabel]');
      return;
    }

    final glowSigma = _formatNumber(
      effects.glowSigmaForHeight(heightPx.toDouble()),
    );
    final glowOp = _formatNumber(effects.glowIntensity.clamp(0.0, 1.0));
    final preOut = '${prefix}_pre';
    if (preStages.isNotEmpty) {
      filters.add('[$inputLabel]${preStages.join(',')}[$preOut]');
    } else {
      filters.add('[$inputLabel]null[$preOut]');
    }

    if (preserveAlpha) {
      filters.add('[$preOut]format=rgba,split=2[${prefix}_c][${prefix}_ai]');
      filters.add('[${prefix}_ai]alphaextract[${prefix}_a]');
      filters.add(
        '[${prefix}_c]format=yuv420p,split=2[${prefix}_b][${prefix}_h]',
      );
      filters.add(
        '[${prefix}_h]eq=brightness=-0.12:contrast=1.35,gblur=sigma=$glowSigma'
        '[${prefix}_bl]',
      );
      filters.add(
        '[${prefix}_b][${prefix}_bl]'
        'blend=all_mode=screen:all_opacity=$glowOp,format=rgba[${prefix}_m]',
      );
      filters.add('[${prefix}_m][${prefix}_a]alphamerge[$outputLabel]');
    } else {
      filters.add(
        '[$preOut]format=yuv420p,split=2[${prefix}_b][${prefix}_h]',
      );
      filters.add(
        '[${prefix}_h]eq=brightness=-0.12:contrast=1.35,gblur=sigma=$glowSigma'
        '[${prefix}_bl]',
      );
      filters.add(
        '[${prefix}_b][${prefix}_bl]'
        'blend=all_mode=screen:all_opacity=$glowOp[$outputLabel]',
      );
    }
  }

  static void _emitCanvasAndKeyframes({
    required List<String> filters,
    required String inputLabel,
    required String outputLabel,
    required int index,
    required int width,
    required int height,
    required int fps,
    required String durationSec,
    required CanvasBackgroundMode bgMode,
    required List<TransformKeyframe> keyframes,
    bool hasFineRotation = false,
  }) {
    final hasKeyframes = keyframes.isNotEmpty;

    if (!hasKeyframes) {
      switch (bgMode) {
        case CanvasBackgroundMode.solidBlack:
          if (hasFineRotation) {
            filters.add(
              'color=c=black:s=${width}x$height:r=$fps:d=$durationSec,'
              'format=yuv420p[vbg$index]',
            );
            filters.add(
              '[$inputLabel]'
              'scale=$width:$height:force_original_aspect_ratio=decrease'
              '[vfg$index]',
            );
            filters.add(
              '[vbg$index][vfg$index]overlay=(W-w)/2:(H-h)/2:shortest=1,'
              'format=yuv420p,settb=AVTB'
              '[$outputLabel]',
            );
          } else {
            filters.add(
              '[$inputLabel]'
              'scale=$width:$height:force_original_aspect_ratio=decrease,'
              'pad=$width:$height:(ow-iw)/2:(oh-ih)/2:color=black,'
              'format=yuv420p,settb=AVTB'
              '[$outputLabel]',
            );
          }
        case CanvasBackgroundMode.solidWhite:
          if (hasFineRotation) {
            filters.add(
              'color=c=white:s=${width}x$height:r=$fps:d=$durationSec,'
              'format=yuv420p[vbg$index]',
            );
            filters.add(
              '[$inputLabel]'
              'scale=$width:$height:force_original_aspect_ratio=decrease'
              '[vfg$index]',
            );
            filters.add(
              '[vbg$index][vfg$index]overlay=(W-w)/2:(H-h)/2:shortest=1,'
              'format=yuv420p,settb=AVTB'
              '[$outputLabel]',
            );
          } else {
            filters.add(
              '[$inputLabel]'
              'scale=$width:$height:force_original_aspect_ratio=decrease,'
              'pad=$width:$height:(ow-iw)/2:(oh-ih)/2:color=white,'
              'format=yuv420p,settb=AVTB'
              '[$outputLabel]',
            );
          }
        case CanvasBackgroundMode.blurredVideo:
          filters.add(
            '[$inputLabel]split[vbgsrc$index][vfgsrc$index]',
          );
          filters.add(
            '[vbgsrc$index]'
            'scale=$width:$height:force_original_aspect_ratio=increase,'
            'crop=$width:$height,boxblur=20:2'
            '[vbg$index]',
          );
          filters.add(
            '[vfgsrc$index]'
            'scale=$width:$height:force_original_aspect_ratio=decrease'
            '[vfg$index]',
          );
          filters.add(
            '[vbg$index][vfg$index]overlay=(W-w)/2:(H-h)/2,'
            'format=yuv420p,settb=AVTB'
            '[$outputLabel]',
          );
      }
      return;
    }

    // Animated video clip composited over the chosen canvas background.
    final fgLabel = 'vfg$index';
    final bgLabel = 'vbg$index';
    if (bgMode == CanvasBackgroundMode.blurredVideo) {
      filters.add('[$inputLabel]split[vbgsrc$index][vfgsrc$index]');
      filters.add(
        '[vbgsrc$index]'
        'scale=$width:$height:force_original_aspect_ratio=increase,'
        'crop=$width:$height,boxblur=20:2,format=yuv420p'
        '[$bgLabel]',
      );
      filters.add(
        '[vfgsrc$index]'
        'scale=$width:$height:force_original_aspect_ratio=decrease:force_divisible_by=2'
        '[$fgLabel]',
      );
    } else {
      final colorName =
          bgMode == CanvasBackgroundMode.solidWhite ? 'white' : 'black';
      filters.add(
        'color=c=$colorName:s=${width}x$height:r=$fps:d=$durationSec,'
        'format=yuv420p[$bgLabel]',
      );
      filters.add(
        '[$inputLabel]'
        'scale=$width:$height:force_original_aspect_ratio=decrease:force_divisible_by=2'
        '[$fgLabel]',
      );
    }

    final animChain = _buildKeyframeOverlayModifiers(
      keyframes: keyframes,
      clipStartSec: 0.0,
      fallbackOpacity: 1.0,
      fallbackScale: 1.0,
      timeVar: 't',
    );
    final animLabel = 'vka$index';
    final modChain = animChain.isEmpty ? 'null' : animChain;
    filters.add('[$fgLabel]$modChain[$animLabel]');

    final pxExpr = KeyframeEvaluator.buildFfmpegExpr(
      keyframes: keyframes,
      pick: (k) => k.positionX,
      fallbackValue: 0.5,
      timeVar: 't',
    );
    final pyExpr = KeyframeEvaluator.buildFfmpegExpr(
      keyframes: keyframes,
      pick: (k) => k.positionY,
      fallbackValue: 0.5,
      timeVar: 't',
    );

    filters.add(
      '[$bgLabel][$animLabel]'
      "overlay=x='($width*($pxExpr))-w/2':y='($height*($pyExpr))-h/2':"
      'eval=frame:shortest=1,format=yuv420p,settb=AVTB'
      '[$outputLabel]',
    );
  }

  /// Generates dynamic `scale`, `rotate`, and alpha opacity filter stages for a
  /// keyframed clip stream. Uses fast C-native `colorchannelmixer` for constant
  /// opacity and `fade=...:alpha=1` for text entrance/exit fades, falling back
  /// to per-pixel `geq` strictly for custom multi-point opacity curves.
  ///
  /// CRITICAL: When `hasScale` is true, `scale=...:eval=frame` MUST be the very
  /// last stage (with NO trailing `format=...` filter). Appending `format=rgba`
  /// after `scale=eval=frame` prevents `scale` from negotiating `overlay`'s
  /// native `yuva420p` format, causing libavfilter to auto-insert an
  /// `auto_scale` (`eval=init`) filter that locks frame dimensions to Frame 0!
  static String _buildKeyframeOverlayModifiers({
    required List<TransformKeyframe> keyframes,
    required double clipStartSec,
    required double fallbackOpacity,
    required double fallbackScale,
    required String timeVar,
    int? nativeFadeInMs,
    int? nativeFadeOutMs,
    int? nativeClipDurationMs,
    bool overlayUsesRgb = false,
  }) {
    final stages = <String>[];
    final hasScale =
        KeyframeEvaluator.hasVariation(keyframes, (k) => k.scale, fallbackScale);
    final hasRot =
        KeyframeEvaluator.hasVariation(keyframes, (k) => k.rotationDeg, 0.0);

    // Always evaluate opacity against 1.0 (an opaque stream's true baseline)
    // so constant sub-100% keyframed PiP opacity is never dropped.
    final hasOpacity =
        KeyframeEvaluator.hasVariation(keyframes, (k) => k.opacity, 1.0) ||
            (keyframes.isEmpty && fallbackOpacity < 0.999);
    final firstOp = keyframes.isEmpty ? fallbackOpacity : keyframes.first.opacity;
    final isConstantOpacity = keyframes.every(
      (k) => (k.opacity - firstOp).abs() <= 0.001,
    );
    final hasNativeFade = !isConstantOpacity &&
        nativeClipDurationMs != null &&
        nativeClipDurationMs > 0 &&
        ((nativeFadeInMs ?? 0) > 0 || (nativeFadeOutMs ?? 0) > 0);
    final needsGeq = hasOpacity && !isConstantOpacity && !hasNativeFade;

    // IMPORTANT: `rotate`, `colorchannelmixer`, `fade`, and `geq` require fixed
    // frame dimensions, so they MUST execute BEFORE `scale=eval=frame`.
    if (hasRot || (hasOpacity && !needsGeq)) {
      stages.add('format=rgba');
    }

    if (hasRot) {
      final rotExpr = KeyframeEvaluator.buildFfmpegExpr(
        keyframes: keyframes,
        pick: (k) => k.rotationDeg,
        fallbackValue: 0.0,
        clipStartSec: clipStartSec,
        timeVar: timeVar,
      );
      stages.add(
        "rotate='($rotExpr)*PI/180':ow='ceil(hypot(iw,ih)/2)*2':oh='ceil(hypot(iw,ih)/2)*2':fillcolor=none",
      );
    }

    if (hasOpacity) {
      if (isConstantOpacity) {
        if (firstOp < 0.999) {
          stages.add('colorchannelmixer=aa=${_formatNumber(firstOp.clamp(0.0, 1.0))}');
        }
      } else if (hasNativeFade) {
        final fadeInSec = (nativeFadeInMs ?? 0) / 1000.0;
        final fadeOutSec = (nativeFadeOutMs ?? 0) / 1000.0;
        final clipDurSec = nativeClipDurationMs / 1000.0;
        if (fadeInSec > 0.001) {
          stages.add(
            'fade=t=in:st=${_formatNumber(clipStartSec)}:d=${_formatNumber(fadeInSec)}:alpha=1',
          );
        }
        if (fadeOutSec > 0.001) {
          final outStart = math.max(clipStartSec, clipStartSec + clipDurSec - fadeOutSec);
          stages.add(
            'fade=t=out:st=${_formatNumber(outStart)}:d=${_formatNumber(fadeOutSec)}:alpha=1',
          );
        }
      } else {
        stages.add('format=yuva420p');
        final opExpr = KeyframeEvaluator.buildFfmpegExpr(
          keyframes: keyframes,
          pick: (k) => k.opacity,
          fallbackValue: fallbackOpacity,
          clipStartSec: clipStartSec,
          timeVar: 'T',
          clampMin: 0.0,
          clampMax: 1.0,
        );
        stages.add(
          "geq=lum='p(X,Y)':cb='cb(X,Y)':cr='cr(X,Y)':a='alpha(X,Y)*($opExpr)'",
        );
      }
    }

    if (hasScale) {
      final scaleExpr = KeyframeEvaluator.buildFfmpegExpr(
        keyframes: keyframes,
        pick: (k) => k.scale,
        fallbackValue: fallbackScale,
        clipStartSec: clipStartSec,
        timeVar: timeVar,
        clampMin: 0.05,
        clampMax: 6.0,
      );
      stages.add(
        "scale=w='max(16,trunc(iw*($scaleExpr)/2)*2)':"
        "h='max(16,trunc(ih*($scaleExpr)/2)*2)':eval=frame",
      );
    } else if (!hasRot && !hasOpacity) {
      stages.add(overlayUsesRgb ? 'format=rgba' : 'format=yuva420p');
    }

    return stages.join(',');
  }

  static String _buildAudioDspFilter({
    required bool denoiseEnabled,
    required bool normalizeAudio,
  }) {
    final parts = <String>[];
    if (denoiseEnabled) {
      parts.add('highpass=f=80,afftdn=nf=-25');
    }
    if (normalizeAudio) {
      parts.add('dynaudnorm=f=150:g=15');
    }
    return parts.isEmpty ? '' : ',${parts.join(',')}';
  }

  static String _buildAudioFadeFilter({
    required int durationMs,
    required int fadeInMs,
    required int fadeOutMs,
  }) {
    if (durationMs <= 0) return '';
    final parts = <String>[];
    final maxFade = durationMs ~/ 2;
    if (fadeInMs > 0) {
      final safeIn = fadeInMs > maxFade ? maxFade : fadeInMs;
      if (safeIn >= 20) {
        parts.add(
          'afade=t=in:st=0:d=${TimecodeFormatter.formatFfmpegSeconds(safeIn)}',
        );
      }
    }
    if (fadeOutMs > 0) {
      final safeOut = fadeOutMs > maxFade ? maxFade : fadeOutMs;
      if (safeOut >= 20) {
        final startMs = (durationMs - safeOut).clamp(0, durationMs);
        parts.add(
          'afade=t=out:st=${TimecodeFormatter.formatFfmpegSeconds(startMs)}:d=${TimecodeFormatter.formatFfmpegSeconds(safeOut)}',
        );
      }
    }
    return parts.isEmpty ? '' : ',${parts.join(',')}';
  }

  static String _formatNumber(double value) {
    final fixed = value.toStringAsFixed(4);
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}
