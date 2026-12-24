import '../../core/errors/cutkel_exception.dart';
import '../../core/utils/atempo_chain.dart';
import '../../core/utils/timecode_formatter.dart';
import '../models/export_settings.dart';
import '../models/media_asset.dart';
import '../models/project.dart';
import '../models/text_clip.dart';
import '../timeline/timeline_ops.dart';

/// Rasterized transparent PNG overlay descriptor paired with a [TextClip].
class RasterizedTextOverlay {
  const RasterizedTextOverlay({
    required this.clip,
    required this.pngPath,
  });

  final TextClip clip;
  final String pngPath;
}

/// Pure FFmpeg command-line plan (input args, filtergraph script text, output
/// args) generated independently of process execution so it can be unit-tested.
class FfmpegExportPlan {
  const FfmpegExportPlan({
    required this.inputArgs,
    required this.filterComplexScript,
    required this.outputArgs,
    required this.totalDurationMs,
    required this.outputWidth,
    required this.outputHeight,
    required this.fps,
  });

  final List<String> inputArgs;
  final String filterComplexScript;
  final List<String> outputArgs;
  final int totalDurationMs;
  final int outputWidth;
  final int outputHeight;
  final int fps;

  List<String> buildCliArgs({
    required String filterScriptPath,
    required String tempOutputPath,
  }) {
    return <String>[
      '-y',
      '-hide_banner',
      '-nostats',
      '-progress',
      'pipe:1',
      ...inputArgs,
      '-/filter_complex',
      filterScriptPath,
      '-map',
      '[vout]',
      '-map',
      '[aout]',
      ...outputArgs,
      tempOutputPath,
    ];
  }
}

/// Builds deterministic FFmpeg filtergraphs for Cutkel MP4 export:
/// - Mixed video & image clips on the magnetic Video track
/// - Exact letterboxed/pillarboxed scaling to `16:9` / `9:16` / `1:1`
/// - Per-clip color adjustments (`eq` + `exposure`)
/// - Adjacent clip transitions (`xfade` + `acrossfade`)
/// - Speed control (`0.25x..4x`) with chained `atempo` stages
/// - Mute & volume (`0%..200%`) with `alimiter` clipping protection
/// - Separate Audio track mixed via `amix` (`normalize=0`)
/// - Picture-in-Picture video/image `OverlayClip` compositing (position, scale, opacity, color)
/// - Pixel-exact PNG `TextClip` overlays gated by `enable='between(t,s,e)'`
abstract final class FfmpegFiltergraphBuilder {
  static FfmpegExportPlan build({
    required CutkelProject project,
    required ExportSettings settings,
    List<RasterizedTextOverlay> textOverlays = const <RasterizedTextOverlay>[],
  }) {
    if (project.videoClips.isEmpty) {
      throw const CutkelException(
        CutkelErrorCode.exportInvalidTimeline,
        'Add at least one video or image clip to the timeline before exporting.',
      );
    }

    final dims = settings.dimensionsFor(project.aspectRatio);
    final width = dims.width;
    final height = dims.height;
    final fps = settings.fps;

    final slots = TimelineOps.computeVideoSlots(project.videoClips);
    final totalDurationMs = slots.last.timelineEndMs;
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
      final colorFrag = clip.colorAdjustments.toFfmpegFilter();
      final colorChain = colorFrag.isEmpty ? '' : ',$colorFrag';

      if (asset.type == MediaAssetType.image) {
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
          'scale=$width:$height:force_original_aspect_ratio=decrease,'
          'pad=$width:$height:(ow-iw)/2:(oh-ih)/2:color=black,'
          'setsar=1,fps=$fps$colorChain,format=yuv420p,'
          'trim=duration=$clipTimelineSec,setpts=PTS-STARTPTS,settb=AVTB'
          '[v$i]',
        );

        filters.add(
          'anullsrc=r=48000:cl=stereo,'
          'atrim=duration=$clipTimelineSec,'
          'asetpts=PTS-STARTPTS,'
          'aformat=sample_fmts=fltp:channel_layouts=stereo'
          '[a$i]',
        );
      } else {
        const seekMarginMs = 2000;
        final fastSeekMs =
            clip.sourceInMs > seekMarginMs ? clip.sourceInMs - seekMarginMs : 0;
        final localInMs = clip.sourceInMs - fastSeekMs;
        final localOutMs = clip.sourceOutMs - fastSeekMs;

        if (fastSeekMs > 0) {
          inputArgs.addAll(<String>[
            '-ss',
            TimecodeFormatter.formatFfmpegSeconds(fastSeekMs),
          ]);
        }
        inputArgs.addAll(<String>['-i', asset.path]);

        final inSec = TimecodeFormatter.formatFfmpegSeconds(localInMs);
        final outSec = TimecodeFormatter.formatFfmpegSeconds(localOutMs);
        final speedExpr = _formatNumber(speed);

        filters.add(
          '[$inputIdx:v]'
          'trim=start=$inSec:end=$outSec,'
          'setpts=(PTS-STARTPTS)/$speedExpr,'
          'scale=$width:$height:force_original_aspect_ratio=decrease,'
          'pad=$width:$height:(ow-iw)/2:(oh-ih)/2:color=black,'
          'setsar=1,fps=$fps$colorChain,format=yuv420p,settb=AVTB'
          '[v$i]',
        );

        final effectiveVol = project.videoTrackMuted ? 0.0 : clip.effectiveVolume;
        if (!asset.hasAudio || effectiveVol <= 0.0001) {
          filters.add(
            'anullsrc=r=48000:cl=stereo,'
            'atrim=duration=$clipTimelineSec,'
            'asetpts=PTS-STARTPTS,'
            'aformat=sample_fmts=fltp:channel_layouts=stereo'
            '[a$i]',
          );
        } else {
          final atempo = buildAtempoChain(speed);
          final volStr = _formatNumber(effectiveVol);
          final limiter = effectiveVol > 1.0 ? ',alimiter=limit=0.95' : '';
          filters.add(
            '[$inputIdx:a]'
            'atrim=start=$inSec:end=$outSec,'
            'asetpts=PTS-STARTPTS,'
            '$atempo,'
            'volume=$volStr$limiter,'
            'aresample=48000,'
            'aformat=sample_fmts=fltp:channel_layouts=stereo,'
            'apad=whole_dur=$clipTimelineSec,'
            'atrim=duration=$clipTimelineSec'
            '[a$i]',
          );
        }
      }
    }

    // 2. Join adjacent video track clips (concat or xfade/acrossfade).
    final hasAnyTransition =
        slots.any((s) => s.outgoingTransitionMs > 0);
    if (slots.length == 1) {
      filters.add('[v0]null[vbase]');
      filters.add('[a0]anull[avideo]');
    } else if (!hasAnyTransition) {
      final concatLabels = StringBuffer();
      for (var i = 0; i < slots.length; i++) {
        concatLabels.write('[v$i][a$i]');
      }
      filters.add(
        '${concatLabels}concat=n=${slots.length}:v=1:a=1[vbase][avideo]',
      );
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
          filters.add(
            '[$prevV][v${i + 1}]'
            'xfade=transition=$xfadeName:duration=$dSec:offset=$offSec'
            '[$outV]',
          );
          filters.add(
            '[$prevA][a${i + 1}]'
            'acrossfade=d=$dSec:c1=tri:c2=tri'
            '[$outA]',
          );
          accumDurationMs = accumDurationMs + slots[i + 1].timelineDurationMs - overlapMs;
        } else {
          filters.add(
            '[$prevV][$prevA][v${i + 1}][a${i + 1}]concat=n=2:v=1:a=1[$outV][$outA]',
          );
          accumDurationMs = accumDurationMs + slots[i + 1].timelineDurationMs;
        }

        prevV = outV;
        prevA = outA;
      }
    }

    // 3. Separate Audio track clips mixed onto the base audio stream.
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
        final volStr = _formatNumber(effectiveVol);
        final limiter = effectiveVol > 1.0 ? ',alimiter=limit=0.95' : '';
        final delayMs =
            audioClip.timelineStartMs < 0 ? 0 : audioClip.timelineStartMs;
        final label = 'am$audioIdx';
        audioIdx++;

        filters.add(
          '[$inputIdx:a]'
          'atrim=start=$inSec:end=$outSec,'
          'asetpts=PTS-STARTPTS,'
          '$atempo,'
          'volume=$volStr$limiter,'
          'aresample=48000,'
          'aformat=sample_fmts=fltp:channel_layouts=stereo,'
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

    // 4. Secondary Picture-in-Picture video/image overlays.
    var currentVideoLabel = 'vbase';
    var pipCount = 0;
    for (final pip in project.overlayClips) {
      if (pip.timelineStartMs >= totalDurationMs) continue;
      if (pip.timelineDurationMs <= 0 || pip.opacity <= 0.001) continue;
      final asset = project.assetById(pip.assetId);
      if (asset == null) {
        throw CutkelException(
          CutkelErrorCode.mediaMissing,
          'Overlay clip references a missing media asset (${pip.assetId}).',
        );
      }

      final inputIdx = nextInputIdx++;
      final startMs = pip.timelineStartMs < 0 ? 0 : pip.timelineStartMs;
      final startSec = TimecodeFormatter.formatFfmpegSeconds(startMs);
      final clampedEndMs =
          pip.timelineEndMs > totalDurationMs ? totalDurationMs : pip.timelineEndMs;
      final endSec = TimecodeFormatter.formatFfmpegSeconds(clampedEndMs);
      final durSec =
          TimecodeFormatter.formatFfmpegSeconds(clampedEndMs - startMs);
      final targetW = ((width * pip.scale) / 2).round() * 2;
      final safeW = targetW < 16 ? 16 : targetW;
      final colorFrag = pip.colorAdjustments.toFfmpegFilter();
      final colorChain = colorFrag.isEmpty ? '' : ',$colorFrag';
      final alphaChain = pip.opacity < 0.999
          ? ',format=rgba,colorchannelmixer=aa=${_formatNumber(pip.opacity)}'
          : ',format=rgba';

      final pipLabel = 'ov$pipCount';
      final nextLabel = 'vp$pipCount';
      pipCount++;

      if (asset.type == MediaAssetType.image) {
        inputArgs.addAll(<String>[
          '-loop',
          '1',
          '-t',
          durSec,
          '-i',
          asset.path,
        ]);
        filters.add(
          '[$inputIdx:v]'
          'scale=$safeW:-2,fps=$fps$colorChain$alphaChain,'
          'setpts=PTS-STARTPTS+$startSec/TB'
          '[$pipLabel]',
        );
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
        filters.add(
          '[$inputIdx:v]'
          'trim=start=$inSec:end=$outSec,'
          'setpts=(PTS-STARTPTS)/$speedExpr+$startSec/TB,'
          'scale=$safeW:-2,fps=$fps$colorChain$alphaChain'
          '[$pipLabel]',
        );
      }

      final xPos = _formatNumber(width * pip.positionX);
      final yPos = _formatNumber(height * pip.positionY);
      filters.add(
        '[$currentVideoLabel][$pipLabel]'
        "overlay=x='$xPos-w/2':y='$yPos-h/2':eof_action=pass:enable='between(t,$startSec,$endSec)'"
        '[$nextLabel]',
      );
      currentVideoLabel = nextLabel;
    }

    // 5. Rasterized transparent PNG text overlays (top-most visual layer).
    var overlayCount = 0;
    for (final overlay in textOverlays) {
      if (overlay.clip.timelineStartMs >= totalDurationMs) continue;
      if (overlay.clip.durationMs <= 0) continue;

      final inputIdx = nextInputIdx++;
      inputArgs.addAll(<String>['-i', overlay.pngPath]);

      final startSec =
          TimecodeFormatter.formatFfmpegSeconds(overlay.clip.timelineStartMs);
      final clampedEndMs = overlay.clip.timelineEndMs > totalDurationMs
          ? totalDurationMs
          : overlay.clip.timelineEndMs;
      final endSec = TimecodeFormatter.formatFfmpegSeconds(clampedEndMs);

      final nextLabel = 'vt$overlayCount';
      overlayCount++;

      filters.add(
        '[$currentVideoLabel][$inputIdx:v]'
        "overlay=0:0:enable='between(t,$startSec,$endSec)'"
        '[$nextLabel]',
      );
      currentVideoLabel = nextLabel;
    }

    filters.add('[$currentVideoLabel]format=yuv420p[vout]');

    final totalSec = TimecodeFormatter.formatFfmpegSeconds(totalDurationMs);
    final outputArgs = <String>[
      '-t',
      totalSec,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-pix_fmt',
      'yuv420p',
      '-r',
      '$fps',
      '-c:a',
      'aac',
      '-b:a',
      '192k',
      '-ar',
      '48000',
      '-ac',
      '2',
      '-movflags',
      '+faststart',
    ];

    return FfmpegExportPlan(
      inputArgs: inputArgs,
      filterComplexScript: filters.join(';\n'),
      outputArgs: outputArgs,
      totalDurationMs: totalDurationMs,
      outputWidth: width,
      outputHeight: height,
      fps: fps,
    );
  }

  static String _formatNumber(double value) {
    final fixed = value.toStringAsFixed(4);
    return fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}
