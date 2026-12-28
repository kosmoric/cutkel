import 'dart:math' as math;

import '../../core/constants/editor_constants.dart';
import '../models/adjustment_clip.dart';
import '../models/audio_clip.dart';
import '../models/clip_transition.dart';
import '../models/media_asset.dart';
import '../models/overlay_clip.dart';
import '../models/project.dart';
import '../models/subtitle_entry.dart';
import '../models/text_clip.dart';
import '../models/transform_keyframe.dart';
import '../models/video_clip.dart';

/// Positioned slot computed for a clip on the magnetic Video track.
class VideoClipSlot {
  const VideoClipSlot({
    required this.index,
    required this.clip,
    required this.timelineStartMs,
    required this.timelineEndMs,
    this.outgoingTransitionMs = 0,
  });

  final int index;
  final VideoClip clip;
  final int timelineStartMs;
  final int timelineEndMs;

  /// Effective clamped duration of the outgoing transition overlapping the
  /// next adjacent clip (`0` if `none` or last clip).
  final int outgoingTransitionMs;

  int get timelineDurationMs => timelineEndMs - timelineStartMs;
}

class ActiveTransitionState {
  const ActiveTransitionState({
    required this.fromSlot,
    required this.toSlot,
    required this.type,
    required this.durationMs,
    required this.progress,
  });

  final VideoClipSlot fromSlot;
  final VideoClipSlot toSlot;
  final TransitionType type;
  final int durationMs;

  /// Progress normalized from `0.0` (start of transition) to `1.0` (end).
  final double progress;
}

class ActiveOverlayClip {
  const ActiveOverlayClip({
    required this.clip,
    required this.sourceTimeMs,
  });

  final OverlayClip clip;
  final int sourceTimeMs;
}

class ActiveAudioClip {
  const ActiveAudioClip({
    required this.clip,
    required this.sourceTimeMs,
  });

  final AudioClip clip;
  final int sourceTimeMs;
}

/// Active clip state resolved for a single point in timeline time.
class ActiveTimelineFrame {
  const ActiveTimelineFrame({
    required this.playheadMs,
    this.videoSlot,
    this.videoSourceTimeMs,
    this.nextVideoSlot,
    this.activeTransition,
    this.activeOverlays = const <ActiveOverlayClip>[],
    this.activeAdjustments = const <AdjustmentClip>[],
    this.activeTexts = const <TextClip>[],
    this.activeSubtitles = const <SubtitleEntry>[],
    this.activeAudio = const <ActiveAudioClip>[],
  });

  final int playheadMs;
  final VideoClipSlot? videoSlot;
  final int? videoSourceTimeMs;
  final VideoClipSlot? nextVideoSlot;
  final ActiveTransitionState? activeTransition;
  final List<ActiveOverlayClip> activeOverlays;
  final List<AdjustmentClip> activeAdjustments;
  final List<TextClip> activeTexts;
  final List<SubtitleEntry> activeSubtitles;
  final List<ActiveAudioClip> activeAudio;
}

/// Pure, deterministic timeline operations (100% unit-testable).
abstract final class TimelineOps {
  /// Clamps an outgoing transition strictly to half the shorter adjacent clip.
  static int effectiveTransitionMs(VideoClip current, VideoClip? next) {
    if (next == null || !current.transitionOut.isActive) return 0;
    final maxAllowed =
        math.min(current.timelineDurationMs, next.timelineDurationMs) ~/ 2;
    if (maxAllowed < ClipTransition.minDurationMs) return 0;
    return math.min(current.transitionOut.clampedDurationMs, maxAllowed);
  }

  /// Computes sequential packed start/end ranges for the magnetic Video track,
  /// overlapping adjacent clips by their effective outgoing transition length.
  static List<VideoClipSlot> computeVideoSlots(List<VideoClip> clips) {
    final slots = <VideoClipSlot>[];
    var cursor = 0;
    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      final duration = clip.timelineDurationMs;
      final next = i + 1 < clips.length ? clips[i + 1] : null;
      final overlap = effectiveTransitionMs(clip, next);
      slots.add(
        VideoClipSlot(
          index: i,
          clip: clip,
          timelineStartMs: cursor,
          timelineEndMs: cursor + duration,
          outgoingTransitionMs: overlap,
        ),
      );
      cursor += duration - overlap;
    }
    return slots;
  }

  /// Resolves active video clip, outgoing transition, PiP overlays, text
  /// overlays, and audio clips at [playheadMs].
  static ActiveTimelineFrame resolveAt(CutkelProject project, int playheadMs) {
    final t = playheadMs < 0 ? 0 : playheadMs;
    final slots = computeVideoSlots(project.videoClips);

    VideoClipSlot? current;
    VideoClipSlot? next;
    int? videoSourceMs;
    ActiveTransitionState? activeTransition;

    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final isLast = i == slots.length - 1;

      if (slot.outgoingTransitionMs > 0 && i + 1 < slots.length) {
        final overlapStart = slot.timelineEndMs - slot.outgoingTransitionMs;
        if (t >= overlapStart && t < slot.timelineEndMs) {
          final progress =
              ((t - overlapStart) / slot.outgoingTransitionMs).clamp(0.0, 1.0);
          activeTransition = ActiveTransitionState(
            fromSlot: slot,
            toSlot: slots[i + 1],
            type: slot.clip.transitionOut.type,
            durationMs: slot.outgoingTransitionMs,
            progress: progress,
          );
          // Switch dominant clip at midpoint for crisp audio/metadata tracking.
          current = progress < 0.5 ? slot : slots[i + 1];
          next = progress < 0.5
              ? slots[i + 1]
              : (i + 2 < slots.length ? slots[i + 2] : null);
          final localMs =
              (t - current.timelineStartMs).clamp(0, current.timelineDurationMs);
          videoSourceMs = current.clip.sourceInMs +
              (localMs * current.clip.clampedSpeed).round();
          if (videoSourceMs > current.clip.sourceOutMs) {
            videoSourceMs = current.clip.sourceOutMs;
          }
          break;
        }
      }

      if (t >= slot.timelineStartMs &&
          (t < slot.timelineEndMs || (isLast && t <= slot.timelineEndMs))) {
        current = slot;
        final localMs =
            (t - slot.timelineStartMs).clamp(0, slot.timelineDurationMs);
        videoSourceMs =
            slot.clip.sourceInMs + (localMs * slot.clip.clampedSpeed).round();
        if (videoSourceMs > slot.clip.sourceOutMs) {
          videoSourceMs = slot.clip.sourceOutMs;
        }
        if (i + 1 < slots.length) {
          next = slots[i + 1];
        }
        break;
      }
    }

    final activeOverlays = <ActiveOverlayClip>[];
    for (final overlay in project.overlayClips) {
      if (t >= overlay.timelineStartMs && t < overlay.timelineEndMs) {
        final localMs = t - overlay.timelineStartMs;
        final srcMs =
            overlay.sourceInMs + (localMs * overlay.clampedSpeed).round();
        activeOverlays.add(
          ActiveOverlayClip(
            clip: overlay,
            sourceTimeMs: srcMs.clamp(overlay.sourceInMs, overlay.sourceOutMs),
          ),
        );
      }
    }

    final activeAdjustments = <AdjustmentClip>[];
    for (final adj in project.adjustmentClips) {
      if (t >= adj.timelineStartMs && t < adj.timelineEndMs) {
        activeAdjustments.add(adj);
      }
    }

    final activeTexts = <TextClip>[];
    for (final text in project.textClips) {
      if (t >= text.timelineStartMs && t < text.timelineEndMs) {
        activeTexts.add(text);
      }
    }

    final activeSubtitles = <SubtitleEntry>[];
    for (final sub in project.subtitles) {
      if (t >= sub.startMs && t < sub.endMs) {
        activeSubtitles.add(sub);
      }
    }

    final activeAudio = <ActiveAudioClip>[];
    for (final audio in project.audioClips) {
      if (t >= audio.timelineStartMs && t < audio.timelineEndMs) {
        final localMs = t - audio.timelineStartMs;
        final srcMs =
            audio.sourceInMs + (localMs * audio.clampedSpeed).round();
        activeAudio.add(
          ActiveAudioClip(
            clip: audio,
            sourceTimeMs: srcMs.clamp(audio.sourceInMs, audio.sourceOutMs),
          ),
        );
      }
    }

    return ActiveTimelineFrame(
      playheadMs: t,
      videoSlot: current,
      videoSourceTimeMs: videoSourceMs,
      nextVideoSlot: next,
      activeTransition: activeTransition,
      activeOverlays: activeOverlays,
      activeAdjustments: activeAdjustments,
      activeTexts: activeTexts,
      activeSubtitles: activeSubtitles,
      activeAudio: activeAudio,
    );
  }

  /// Collects all snap anchor timestamps (0, clip starts, and clip ends).
  static List<int> snapPoints(
    CutkelProject project, {
    String? excludeClipId,
  }) {
    final points = <int>{0};
    for (final slot in computeVideoSlots(project.videoClips)) {
      if (slot.clip.id == excludeClipId) continue;
      points.add(slot.timelineStartMs);
      points.add(slot.timelineEndMs);
    }
    for (final overlay in project.overlayClips) {
      if (overlay.id == excludeClipId) continue;
      points.add(overlay.timelineStartMs);
      points.add(overlay.timelineEndMs);
    }
    for (final adj in project.adjustmentClips) {
      if (adj.id == excludeClipId) continue;
      points.add(adj.timelineStartMs);
      points.add(adj.timelineEndMs);
    }
    for (final text in project.textClips) {
      if (text.id == excludeClipId) continue;
      points.add(text.timelineStartMs);
      points.add(text.timelineEndMs);
    }
    for (final sub in project.subtitles) {
      if (sub.id == excludeClipId) continue;
      points.add(sub.startMs);
      points.add(sub.endMs);
    }
    for (final audio in project.audioClips) {
      if (audio.id == excludeClipId) continue;
      points.add(audio.timelineStartMs);
      points.add(audio.timelineEndMs);
    }
    final sorted = points.toList()..sort();
    return sorted;
  }

  /// Snaps [candidateMs] to the nearest point inside [thresholdMs].
  static int snapTime(
    int candidateMs,
    List<int> anchors,
    int thresholdMs,
  ) {
    var best = candidateMs;
    var bestDist = thresholdMs + 1;
    for (final anchor in anchors) {
      final dist = (anchor - candidateMs).abs();
      if (dist < bestDist) {
        bestDist = dist;
        best = anchor;
      }
    }
    return best < 0 ? 0 : best;
  }

  /// Splits the clip under [playheadMs] on the selected track (or falls back
  /// to the Video clip spanning [playheadMs]).
  static ({CutkelProject project, SelectedClipRef newSelection})?
      splitAtPlayhead({
    required CutkelProject project,
    required int playheadMs,
    required String newClipId,
    SelectedClipRef? selected,
  }) {
    if (selected != null) {
      switch (selected.track) {
        case TrackKind.video:
          final split = _splitVideoClip(
            project: project,
            clipId: selected.clipId,
            playheadMs: playheadMs,
            newClipId: newClipId,
          );
          if (split != null) return split;
        case TrackKind.overlay:
          final split = _splitOverlayClip(
            project: project,
            clipId: selected.clipId,
            playheadMs: playheadMs,
            newClipId: newClipId,
          );
          if (split != null) return split;
        case TrackKind.adjustment:
          final split = _splitAdjustmentClip(
            project: project,
            clipId: selected.clipId,
            playheadMs: playheadMs,
            newClipId: newClipId,
          );
          if (split != null) return split;
        case TrackKind.audio:
          final split = _splitAudioClip(
            project: project,
            clipId: selected.clipId,
            playheadMs: playheadMs,
            newClipId: newClipId,
          );
          if (split != null) return split;
        case TrackKind.text:
          final split = _splitTextClip(
            project: project,
            clipId: selected.clipId,
            playheadMs: playheadMs,
            newClipId: newClipId,
          );
          if (split != null) return split;
        case TrackKind.subtitle:
          final split = _splitSubtitleEntry(
            project: project,
            subId: selected.clipId,
            playheadMs: playheadMs,
            newSubId: newClipId,
          );
          if (split != null) return split;
      }
    }

    for (final slot in computeVideoSlots(project.videoClips)) {
      if (playheadMs > slot.timelineStartMs &&
          playheadMs < slot.timelineEndMs) {
        return _splitVideoClip(
          project: project,
          clipId: slot.clip.id,
          playheadMs: playheadMs,
          newClipId: newClipId,
        );
      }
    }
    return null;
  }

  static ({CutkelProject project, SelectedClipRef newSelection})?
      _splitVideoClip({
    required CutkelProject project,
    required String clipId,
    required int playheadMs,
    required String newClipId,
  }) {
    final slots = computeVideoSlots(project.videoClips);
    final idx = slots.indexWhere((s) => s.clip.id == clipId);
    if (idx < 0) return null;

    final slot = slots[idx];
    final leftTimelineMs = playheadMs - slot.timelineStartMs;
    final rightTimelineMs = slot.timelineEndMs - playheadMs;
    if (leftTimelineMs < EditorConstants.minClipDurationMs ||
        rightTimelineMs < EditorConstants.minClipDurationMs) {
      return null;
    }

    final clip = slot.clip;
    final splitSourceMs =
        clip.sourceInMs + (leftTimelineMs * clip.clampedSpeed).round();
    if (splitSourceMs <= clip.sourceInMs || splitSourceMs >= clip.sourceOutMs) {
      return null;
    }

    final left = clip.copyWith(
      sourceOutMs: splitSourceMs,
      transitionOut: ClipTransition.none,
    );
    final right = clip.copyWith(
      id: newClipId,
      sourceInMs: splitSourceMs,
    );

    final updated = List<VideoClip>.from(project.videoClips);
    updated[idx] = left;
    updated.insert(idx + 1, right);

    return (
      project: project.copyWith(videoClips: updated),
      newSelection: SelectedClipRef(track: TrackKind.video, clipId: newClipId),
    );
  }

  static ({CutkelProject project, SelectedClipRef newSelection})?
      _splitOverlayClip({
    required CutkelProject project,
    required String clipId,
    required int playheadMs,
    required String newClipId,
  }) {
    final idx = project.overlayClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return null;

    final clip = project.overlayClips[idx];
    final leftTimelineMs = playheadMs - clip.timelineStartMs;
    final rightTimelineMs = clip.timelineEndMs - playheadMs;
    if (leftTimelineMs < EditorConstants.minClipDurationMs ||
        rightTimelineMs < EditorConstants.minClipDurationMs) {
      return null;
    }

    final splitSourceMs =
        clip.sourceInMs + (leftTimelineMs * clip.clampedSpeed).round();
    if (splitSourceMs <= clip.sourceInMs || splitSourceMs >= clip.sourceOutMs) {
      return null;
    }

    final left = clip.copyWith(sourceOutMs: splitSourceMs);
    final right = clip.copyWith(
      id: newClipId,
      timelineStartMs: playheadMs,
      sourceInMs: splitSourceMs,
    );

    final updated = List<OverlayClip>.from(project.overlayClips);
    updated[idx] = left;
    updated.insert(idx + 1, right);

    return (
      project: project.copyWith(overlayClips: updated),
      newSelection: SelectedClipRef(track: TrackKind.overlay, clipId: newClipId),
    );
  }

  static ({CutkelProject project, SelectedClipRef newSelection})?
      _splitAudioClip({
    required CutkelProject project,
    required String clipId,
    required int playheadMs,
    required String newClipId,
  }) {
    final idx = project.audioClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return null;

    final clip = project.audioClips[idx];
    final leftTimelineMs = playheadMs - clip.timelineStartMs;
    final rightTimelineMs = clip.timelineEndMs - playheadMs;
    if (leftTimelineMs < EditorConstants.minClipDurationMs ||
        rightTimelineMs < EditorConstants.minClipDurationMs) {
      return null;
    }

    final splitSourceMs =
        clip.sourceInMs + (leftTimelineMs * clip.clampedSpeed).round();
    if (splitSourceMs <= clip.sourceInMs || splitSourceMs >= clip.sourceOutMs) {
      return null;
    }

    final left = clip.copyWith(sourceOutMs: splitSourceMs);
    final right = clip.copyWith(
      id: newClipId,
      timelineStartMs: playheadMs,
      sourceInMs: splitSourceMs,
    );

    final updated = List<AudioClip>.from(project.audioClips);
    updated[idx] = left;
    updated.insert(idx + 1, right);

    return (
      project: project.copyWith(audioClips: updated),
      newSelection: SelectedClipRef(track: TrackKind.audio, clipId: newClipId),
    );
  }

  static ({CutkelProject project, SelectedClipRef newSelection})?
      _splitAdjustmentClip({
    required CutkelProject project,
    required String clipId,
    required int playheadMs,
    required String newClipId,
  }) {
    final idx = project.adjustmentClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return null;

    final clip = project.adjustmentClips[idx];
    final leftMs = playheadMs - clip.timelineStartMs;
    final rightMs = clip.timelineEndMs - playheadMs;
    if (leftMs < EditorConstants.minClipDurationMs ||
        rightMs < EditorConstants.minClipDurationMs) {
      return null;
    }

    final left = clip.copyWith(durationMs: leftMs);
    final right = clip.copyWith(
      id: newClipId,
      timelineStartMs: playheadMs,
      durationMs: rightMs,
    );

    final updated = List<AdjustmentClip>.from(project.adjustmentClips);
    updated[idx] = left;
    updated.insert(idx + 1, right);

    return (
      project: project.copyWith(adjustmentClips: updated),
      newSelection:
          SelectedClipRef(track: TrackKind.adjustment, clipId: newClipId),
    );
  }

  static ({CutkelProject project, SelectedClipRef newSelection})?
      _splitTextClip({
    required CutkelProject project,
    required String clipId,
    required int playheadMs,
    required String newClipId,
  }) {
    final idx = project.textClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return null;

    final clip = project.textClips[idx];
    final leftMs = playheadMs - clip.timelineStartMs;
    final rightMs = clip.timelineEndMs - playheadMs;
    if (leftMs < EditorConstants.minClipDurationMs ||
        rightMs < EditorConstants.minClipDurationMs) {
      return null;
    }

    final left = clip.copyWith(durationMs: leftMs);
    final right = clip.copyWith(
      id: newClipId,
      timelineStartMs: playheadMs,
      durationMs: rightMs,
    );

    final updated = List<TextClip>.from(project.textClips);
    updated[idx] = left;
    updated.insert(idx + 1, right);

    return (
      project: project.copyWith(textClips: updated),
      newSelection: SelectedClipRef(track: TrackKind.text, clipId: newClipId),
    );
  }

  static ({CutkelProject project, SelectedClipRef newSelection})?
      _splitSubtitleEntry({
    required CutkelProject project,
    required String subId,
    required int playheadMs,
    required String newSubId,
  }) {
    final idx = project.subtitles.indexWhere((s) => s.id == subId);
    if (idx < 0) return null;

    final sub = project.subtitles[idx];
    final leftMs = playheadMs - sub.startMs;
    final rightMs = sub.endMs - playheadMs;
    if (leftMs < EditorConstants.minClipDurationMs ||
        rightMs < EditorConstants.minClipDurationMs) {
      return null;
    }

    final left = sub.copyWith(endMs: playheadMs);
    final right = sub.copyWith(
      id: newSubId,
      startMs: playheadMs,
      endMs: sub.endMs,
    );

    final updated = List<SubtitleEntry>.from(project.subtitles);
    updated[idx] = left;
    updated.insert(idx + 1, right);
    updated.sort((a, b) => a.startMs.compareTo(b.startMs));

    return (
      project: project.copyWith(subtitles: updated),
      newSelection: SelectedClipRef(track: TrackKind.subtitle, clipId: newSubId),
    );
  }

  /// Extracts a video clip's audio stream into an independent [AudioClip] on
  /// the Audio track and mutes the original video clip.
  static ({CutkelProject project, SelectedClipRef newSelection})?
      detachAudioFromVideoClip({
    required CutkelProject project,
    required String videoClipId,
    required String newAudioClipId,
  }) {
    final slots = computeVideoSlots(project.videoClips);
    final idx = slots.indexWhere((s) => s.clip.id == videoClipId);
    if (idx < 0) return null;
    final slot = slots[idx];
    final asset = project.assetById(slot.clip.assetId);
    if (asset == null || asset.type != MediaAssetType.video || !asset.hasAudio) {
      return null;
    }

    final clip = slot.clip;
    final detached = AudioClip(
      id: newAudioClipId,
      assetId: clip.assetId,
      timelineStartMs: slot.timelineStartMs,
      sourceInMs: clip.sourceInMs,
      sourceOutMs: clip.sourceOutMs,
      speed: clip.speed,
      volume: clip.volume,
      isMuted: false,
      fadeInMs: clip.fadeInMs,
      fadeOutMs: clip.fadeOutMs,
    );

    final updatedVideo = List<VideoClip>.from(project.videoClips);
    updatedVideo[idx] = clip.copyWith(isMuted: true);

    return (
      project: project.copyWith(
        videoClips: updatedVideo,
        audioClips: <AudioClip>[...project.audioClips, detached],
      ),
      newSelection:
          SelectedClipRef(track: TrackKind.audio, clipId: newAudioClipId),
    );
  }

  /// Inserts a still-image freeze-frame clip at [playheadMs] on the Video
  /// track, splitting the active clip when [playheadMs] falls inside it.
  static ({CutkelProject project, SelectedClipRef newSelection})
      insertFreezeFrame({
    required CutkelProject project,
    required MediaAsset freezeAsset,
    required int playheadMs,
    required String freezeClipId,
    required String rightSplitClipId,
    int durationMs = 3000,
  }) {
    final safeDuration = durationMs.clamp(
      EditorConstants.minClipDurationMs,
      EditorConstants.maxImageDurationMs,
    );
    final freezeClipBase = VideoClip(
      id: freezeClipId,
      assetId: freezeAsset.id,
      sourceInMs: 0,
      sourceOutMs: safeDuration,
    );

    final updatedAssets = project.assets.any((a) => a.id == freezeAsset.id)
        ? project.assets
        : <MediaAsset>[...project.assets, freezeAsset];
    final updatedVideo = List<VideoClip>.from(project.videoClips);

    if (updatedVideo.isEmpty) {
      updatedVideo.add(freezeClipBase);
      return (
        project: project.copyWith(
          assets: updatedAssets,
          videoClips: updatedVideo,
        ),
        newSelection:
            SelectedClipRef(track: TrackKind.video, clipId: freezeClipId),
      );
    }

    final frame = resolveAt(project, playheadMs);
    final slot = frame.videoSlot;
    if (slot == null) {
      updatedVideo.add(freezeClipBase);
      return (
        project: project.copyWith(
          assets: updatedAssets,
          videoClips: updatedVideo,
        ),
        newSelection:
            SelectedClipRef(track: TrackKind.video, clipId: freezeClipId),
      );
    }

    final orig = slot.clip;
    final freezeClip = freezeClipBase.copyWith(
      colorAdjustments: orig.colorAdjustments,
      transform: orig.transform,
    );

    final leftTimelineMs = playheadMs - slot.timelineStartMs;
    final rightTimelineMs = slot.timelineEndMs - playheadMs;

    if (leftTimelineMs >= EditorConstants.minClipDurationMs &&
        rightTimelineMs >= EditorConstants.minClipDurationMs) {
      final splitSourceMs =
          orig.sourceInMs + (leftTimelineMs * orig.clampedSpeed).round();
      if (splitSourceMs > orig.sourceInMs && splitSourceMs < orig.sourceOutMs) {
        final left = orig.copyWith(
          sourceOutMs: splitSourceMs,
          transitionOut: ClipTransition.none,
          clearReversedCache: orig.isReversed,
        );
        final right = orig.copyWith(
          id: rightSplitClipId,
          sourceInMs: splitSourceMs,
          clearReversedCache: orig.isReversed,
        );
        updatedVideo[slot.index] = left;
        updatedVideo.insert(slot.index + 1, freezeClip);
        updatedVideo.insert(slot.index + 2, right);
        return (
          project: project.copyWith(
            assets: updatedAssets,
            videoClips: updatedVideo,
          ),
          newSelection:
              SelectedClipRef(track: TrackKind.video, clipId: freezeClipId),
        );
      }
    }

    final insertIdx =
        leftTimelineMs < EditorConstants.minClipDurationMs
            ? slot.index
            : slot.index + 1;
    updatedVideo.insert(insertIdx, freezeClip);
    return (
      project: project.copyWith(
        assets: updatedAssets,
        videoClips: updatedVideo,
      ),
      newSelection:
          SelectedClipRef(track: TrackKind.video, clipId: freezeClipId),
    );
  }

  static CutkelProject trimSubtitle({
    required CutkelProject project,
    required String subId,
    int? newStartMs,
    int? newEndMs,
  }) {
    final idx = project.subtitles.indexWhere((s) => s.id == subId);
    if (idx < 0) return project;
    final sub = project.subtitles[idx];
    var start = newStartMs ?? sub.startMs;
    var end = newEndMs ?? sub.endMs;
    if (newStartMs != null && newEndMs == null) {
      start = start.clamp(0, end - EditorConstants.minClipDurationMs);
    } else if (newEndMs != null && newStartMs == null) {
      if (end < start + EditorConstants.minClipDurationMs) {
        end = start + EditorConstants.minClipDurationMs;
      }
    }
    final updated = List<SubtitleEntry>.from(project.subtitles);
    updated[idx] = sub.copyWith(startMs: start, endMs: end);
    return project.copyWith(subtitles: updated);
  }

  static CutkelProject trimVideoClip({
    required CutkelProject project,
    required String clipId,
    int? newSourceInMs,
    int? newSourceOutMs,
  }) {
    final idx = project.videoClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return project;

    final clip = project.videoClips[idx];
    final asset = project.assetById(clip.assetId);
    final maxSourceMs = asset?.type == MediaAssetType.image
        ? EditorConstants.maxImageDurationMs
        : (asset?.durationMs ?? clip.sourceOutMs);
    final minSourceSpan =
        (EditorConstants.minClipDurationMs * clip.clampedSpeed).ceil();

    var inMs = newSourceInMs ?? clip.sourceInMs;
    var outMs = newSourceOutMs ?? clip.sourceOutMs;

    if (newSourceInMs != null && newSourceOutMs == null) {
      inMs = inMs.clamp(0, (outMs - minSourceSpan).clamp(0, maxSourceMs));
    } else if (newSourceOutMs != null && newSourceInMs == null) {
      outMs = outMs.clamp(
        (inMs + minSourceSpan).clamp(0, maxSourceMs),
        maxSourceMs,
      );
    } else {
      inMs = inMs.clamp(0, maxSourceMs);
      outMs = outMs.clamp(
        (inMs + minSourceSpan).clamp(0, maxSourceMs),
        maxSourceMs,
      );
    }

    if (outMs - inMs < minSourceSpan) return project;

    final updated = List<VideoClip>.from(project.videoClips);
    updated[idx] = clip.copyWith(sourceInMs: inMs, sourceOutMs: outMs);
    return project.copyWith(videoClips: updated);
  }

  static CutkelProject trimOverlayClip({
    required CutkelProject project,
    required String clipId,
    int? deltaStartTimelineMs,
    int? deltaEndTimelineMs,
  }) {
    final idx = project.overlayClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return project;

    final clip = project.overlayClips[idx];
    final asset = project.assetById(clip.assetId);
    final maxSourceMs = asset?.type == MediaAssetType.image
        ? EditorConstants.maxImageDurationMs
        : (asset?.durationMs ?? clip.sourceOutMs);
    final minSourceSpan =
        (EditorConstants.minClipDurationMs * clip.clampedSpeed).ceil();

    var newStart = clip.timelineStartMs;
    var newIn = clip.sourceInMs;
    var newOut = clip.sourceOutMs;

    if (deltaStartTimelineMs != null && deltaStartTimelineMs != 0) {
      final earliestFromSource = asset?.type == MediaAssetType.image
          ? 0
          : clip.timelineStartMs - (clip.sourceInMs / clip.clampedSpeed).floor();
      final latestFromMinLen =
          clip.timelineEndMs - EditorConstants.minClipDurationMs;
      final lowerBound = earliestFromSource > 0 ? earliestFromSource : 0;
      newStart = (clip.timelineStartMs + deltaStartTimelineMs)
          .clamp(lowerBound, latestFromMinLen);
      final actualDelta = newStart - clip.timelineStartMs;
      if (asset?.type != MediaAssetType.image) {
        newIn = (clip.sourceInMs + (actualDelta * clip.clampedSpeed).round())
            .clamp(0, (clip.sourceOutMs - minSourceSpan).clamp(0, maxSourceMs));
      } else {
        newOut = (clip.sourceOutMs - actualDelta)
            .clamp(minSourceSpan, maxSourceMs);
      }
    } else if (deltaEndTimelineMs != null && deltaEndTimelineMs != 0) {
      final sourceDelta = (deltaEndTimelineMs * clip.clampedSpeed).round();
      newOut = (clip.sourceOutMs + sourceDelta).clamp(
        (clip.sourceInMs + minSourceSpan).clamp(0, maxSourceMs),
        maxSourceMs,
      );
    }

    if (newOut - newIn < minSourceSpan) return project;

    final updated = List<OverlayClip>.from(project.overlayClips);
    updated[idx] = clip.copyWith(
      timelineStartMs: newStart,
      sourceInMs: newIn,
      sourceOutMs: newOut,
    );
    return project.copyWith(overlayClips: updated);
  }

  static CutkelProject trimAudioClip({
    required CutkelProject project,
    required String clipId,
    int? deltaStartTimelineMs,
    int? deltaEndTimelineMs,
  }) {
    final idx = project.audioClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return project;

    final clip = project.audioClips[idx];
    final asset = project.assetById(clip.assetId);
    final maxSourceMs = asset?.durationMs ?? clip.sourceOutMs;
    final minSourceSpan =
        (EditorConstants.minClipDurationMs * clip.clampedSpeed).ceil();

    var newStart = clip.timelineStartMs;
    var newIn = clip.sourceInMs;
    var newOut = clip.sourceOutMs;

    if (deltaStartTimelineMs != null && deltaStartTimelineMs != 0) {
      final earliestFromSource =
          clip.timelineStartMs - (clip.sourceInMs / clip.clampedSpeed).floor();
      final latestFromMinLen =
          clip.timelineEndMs - EditorConstants.minClipDurationMs;
      final lowerBound = earliestFromSource > 0 ? earliestFromSource : 0;
      newStart = (clip.timelineStartMs + deltaStartTimelineMs)
          .clamp(lowerBound, latestFromMinLen);
      final actualDeltaTimeline = newStart - clip.timelineStartMs;
      newIn =
          (clip.sourceInMs + (actualDeltaTimeline * clip.clampedSpeed).round())
              .clamp(0, (clip.sourceOutMs - minSourceSpan).clamp(0, maxSourceMs));
    } else if (deltaEndTimelineMs != null && deltaEndTimelineMs != 0) {
      final sourceDelta = (deltaEndTimelineMs * clip.clampedSpeed).round();
      newOut = (clip.sourceOutMs + sourceDelta).clamp(
        (clip.sourceInMs + minSourceSpan).clamp(0, maxSourceMs),
        maxSourceMs,
      );
    }

    if (newOut - newIn < minSourceSpan) return project;

    final updated = List<AudioClip>.from(project.audioClips);
    updated[idx] = clip.copyWith(
      timelineStartMs: newStart,
      sourceInMs: newIn,
      sourceOutMs: newOut,
    );
    return project.copyWith(audioClips: updated);
  }

  static CutkelProject trimAdjustmentClip({
    required CutkelProject project,
    required String clipId,
    int? newStartMs,
    int? newEndMs,
  }) {
    final idx = project.adjustmentClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return project;

    final clip = project.adjustmentClips[idx];
    var start = newStartMs ?? clip.timelineStartMs;
    var end = newEndMs ?? clip.timelineEndMs;

    if (newStartMs != null && newEndMs == null) {
      start = start.clamp(0, end - EditorConstants.minClipDurationMs);
    } else if (newEndMs != null && newStartMs == null) {
      if (end < start + EditorConstants.minClipDurationMs) {
        end = start + EditorConstants.minClipDurationMs;
      }
    } else {
      start = start < 0 ? 0 : start;
      if (end < start + EditorConstants.minClipDurationMs) {
        end = start + EditorConstants.minClipDurationMs;
      }
    }

    final updated = List<AdjustmentClip>.from(project.adjustmentClips);
    updated[idx] = clip.copyWith(
      timelineStartMs: start,
      durationMs: end - start,
    );
    return project.copyWith(adjustmentClips: updated);
  }

  static CutkelProject trimTextClip({
    required CutkelProject project,
    required String clipId,
    int? newStartMs,
    int? newEndMs,
  }) {
    final idx = project.textClips.indexWhere((c) => c.id == clipId);
    if (idx < 0) return project;

    final clip = project.textClips[idx];
    var start = newStartMs ?? clip.timelineStartMs;
    var end = newEndMs ?? clip.timelineEndMs;

    if (newStartMs != null && newEndMs == null) {
      start = start.clamp(0, end - EditorConstants.minClipDurationMs);
    } else if (newEndMs != null && newStartMs == null) {
      if (end < start + EditorConstants.minClipDurationMs) {
        end = start + EditorConstants.minClipDurationMs;
      }
    } else {
      start = start < 0 ? 0 : start;
      if (end < start + EditorConstants.minClipDurationMs) {
        end = start + EditorConstants.minClipDurationMs;
      }
    }

    final updated = List<TextClip>.from(project.textClips);
    updated[idx] = clip.copyWith(
      timelineStartMs: start,
      durationMs: end - start,
    );
    return project.copyWith(textClips: updated);
  }

  static CutkelProject reorderVideoClip({
    required CutkelProject project,
    required int oldIndex,
    required int newIndex,
  }) {
    final list = List<VideoClip>.from(project.videoClips);
    if (oldIndex < 0 || oldIndex >= list.length) return project;
    final target = newIndex.clamp(0, list.length - 1);
    if (oldIndex == target) return project;

    final item = list.removeAt(oldIndex);
    list.insert(target, item);
    return project.copyWith(videoClips: list);
  }

  static CutkelProject deleteClip({
    required CutkelProject project,
    required SelectedClipRef target,
  }) {
    return switch (target.track) {
      TrackKind.video => project.copyWith(
          videoClips:
              project.videoClips.where((c) => c.id != target.clipId).toList(),
        ),
      TrackKind.overlay => project.copyWith(
          overlayClips:
              project.overlayClips.where((c) => c.id != target.clipId).toList(),
        ),
      TrackKind.adjustment => project.copyWith(
          adjustmentClips: project.adjustmentClips
              .where((c) => c.id != target.clipId)
              .toList(),
        ),
      TrackKind.text => project.copyWith(
          textClips:
              project.textClips.where((c) => c.id != target.clipId).toList(),
        ),
      TrackKind.subtitle => project.copyWith(
          subtitles:
              project.subtitles.where((s) => s.id != target.clipId).toList(),
        ),
      TrackKind.audio => project.copyWith(
          audioClips:
              project.audioClips.where((c) => c.id != target.clipId).toList(),
        ),
    };
  }

  /// Duplicates the target clip cleanly across Video, Overlay, Text, Subtitle,
  /// or Audio tracks, preserving styling/transforms/keyframes and selecting the clone.
  static ({CutkelProject project, SelectedClipRef newSelection})? duplicateClip({
    required CutkelProject project,
    required SelectedClipRef target,
    required String newClipId,
  }) {
    switch (target.track) {
      case TrackKind.video:
        final idx = project.videoClips.indexWhere((c) => c.id == target.clipId);
        if (idx < 0) return null;
        final orig = project.videoClips[idx];
        final clone = orig.copyWith(
          id: newClipId,
          transitionOut: ClipTransition.none,
        );
        final updated = List<VideoClip>.from(project.videoClips)
          ..insert(idx + 1, clone);
        return (
          project: project.copyWith(videoClips: updated),
          newSelection: SelectedClipRef(track: TrackKind.video, clipId: newClipId),
        );

      case TrackKind.overlay:
        final idx =
            project.overlayClips.indexWhere((c) => c.id == target.clipId);
        if (idx < 0) return null;
        final orig = project.overlayClips[idx];
        final clone = orig.copyWith(
          id: newClipId,
          timelineStartMs: orig.timelineEndMs,
        );
        final updated = List<OverlayClip>.from(project.overlayClips)
          ..insert(idx + 1, clone);
        return (
          project: project.copyWith(overlayClips: updated),
          newSelection:
              SelectedClipRef(track: TrackKind.overlay, clipId: newClipId),
        );

      case TrackKind.adjustment:
        final idx =
            project.adjustmentClips.indexWhere((c) => c.id == target.clipId);
        if (idx < 0) return null;
        final orig = project.adjustmentClips[idx];
        final clone = orig.copyWith(
          id: newClipId,
          timelineStartMs: orig.timelineEndMs,
        );
        final updated = List<AdjustmentClip>.from(project.adjustmentClips)
          ..insert(idx + 1, clone);
        return (
          project: project.copyWith(adjustmentClips: updated),
          newSelection:
              SelectedClipRef(track: TrackKind.adjustment, clipId: newClipId),
        );

      case TrackKind.text:
        final idx = project.textClips.indexWhere((c) => c.id == target.clipId);
        if (idx < 0) return null;
        final orig = project.textClips[idx];
        final clone = orig.copyWith(
          id: newClipId,
          timelineStartMs: orig.timelineEndMs,
        );
        final updated = List<TextClip>.from(project.textClips)
          ..insert(idx + 1, clone);
        return (
          project: project.copyWith(textClips: updated),
          newSelection: SelectedClipRef(track: TrackKind.text, clipId: newClipId),
        );

      case TrackKind.subtitle:
        final idx = project.subtitles.indexWhere((s) => s.id == target.clipId);
        if (idx < 0) return null;
        final orig = project.subtitles[idx];
        final clone = orig.copyWith(
          id: newClipId,
          startMs: orig.endMs,
          endMs: orig.endMs + orig.durationMs,
        );
        final updated = List<SubtitleEntry>.from(project.subtitles)
          ..insert(idx + 1, clone)
          ..sort((a, b) => a.startMs.compareTo(b.startMs));
        return (
          project: project.copyWith(subtitles: updated),
          newSelection:
              SelectedClipRef(track: TrackKind.subtitle, clipId: newClipId),
        );

      case TrackKind.audio:
        final idx = project.audioClips.indexWhere((c) => c.id == target.clipId);
        if (idx < 0) return null;
        final orig = project.audioClips[idx];
        final clone = orig.copyWith(
          id: newClipId,
          timelineStartMs: orig.timelineEndMs,
        );
        final updated = List<AudioClip>.from(project.audioClips)
          ..insert(idx + 1, clone);
        return (
          project: project.copyWith(audioClips: updated),
          newSelection: SelectedClipRef(track: TrackKind.audio, clipId: newClipId),
        );
    }
  }

  /// Splits a [VideoClip] into kept audible segments `[startMs, endMs)` (in
  /// source media milliseconds), removes silent gaps, ripples the magnetic
  /// Video track tightly, and remaps per-clip keyframes into each segment.
  static ({CutkelProject project, SelectedClipRef newSelection})?
      applySilenceRemovalToVideoClip({
    required CutkelProject project,
    required String clipId,
    required List<({int startMs, int endMs})> keptSourceSegments,
    required String Function(int index) idGenerator,
  }) {
    final idx = project.videoClips.indexWhere((c) => c.id == clipId);
    if (idx < 0 || keptSourceSegments.isEmpty) return null;

    final orig = project.videoClips[idx];
    final valid = <({int startMs, int endMs})>[];
    for (final seg in keptSourceSegments) {
      final s = seg.startMs.clamp(orig.sourceInMs, orig.sourceOutMs);
      final e = seg.endMs.clamp(orig.sourceInMs, orig.sourceOutMs);
      if (e - s >= EditorConstants.minClipDurationMs) {
        valid.add((startMs: s, endMs: e));
      }
    }
    if (valid.isEmpty) return null;

    final speed = orig.clampedSpeed;
    final replacement = <VideoClip>[];
    for (var i = 0; i < valid.length; i++) {
      final seg = valid[i];
      final isFirst = i == 0;
      final isLast = i == valid.length - 1;
      final segStartLocalMs = ((seg.startMs - orig.sourceInMs) / speed).round();
      final segDurLocalMs = ((seg.endMs - seg.startMs) / speed).round();
      final segEndLocalMs = segStartLocalMs + segDurLocalMs;

      final segKfs = _sliceKeyframesForSegment(
        orig.keyframes,
        segStartLocalMs: segStartLocalMs,
        segEndLocalMs: segEndLocalMs,
        idPrefix: 'skf_${i}_',
      );

      replacement.add(
        orig.copyWith(
          id: isFirst ? orig.id : idGenerator(i),
          sourceInMs: seg.startMs,
          sourceOutMs: seg.endMs,
          fadeInMs: isFirst ? orig.fadeInMs : 0,
          fadeOutMs: isLast ? orig.fadeOutMs : 0,
          transitionOut: isLast ? orig.transitionOut : ClipTransition.none,
          keyframes: segKfs,
          isReversed: false,
          clearReversedCache: true,
        ),
      );
    }

    final updated = List<VideoClip>.from(project.videoClips)
      ..removeAt(idx)
      ..insertAll(idx, replacement);

    return (
      project: project.copyWith(videoClips: updated),
      newSelection: SelectedClipRef(
        track: TrackKind.video,
        clipId: replacement.first.id,
      ),
    );
  }

  /// Splits an [AudioClip] into kept audible segments `[startMs, endMs)` (in
  /// source media milliseconds), packs them tightly starting at the original
  /// `timelineStartMs`, and ripples subsequent audio clips left cleanly.
  static ({CutkelProject project, SelectedClipRef newSelection})?
      applySilenceRemovalToAudioClip({
    required CutkelProject project,
    required String clipId,
    required List<({int startMs, int endMs})> keptSourceSegments,
    required String Function(int index) idGenerator,
  }) {
    final idx = project.audioClips.indexWhere((c) => c.id == clipId);
    if (idx < 0 || keptSourceSegments.isEmpty) return null;

    final orig = project.audioClips[idx];
    final valid = <({int startMs, int endMs})>[];
    for (final seg in keptSourceSegments) {
      final s = seg.startMs.clamp(orig.sourceInMs, orig.sourceOutMs);
      final e = seg.endMs.clamp(orig.sourceInMs, orig.sourceOutMs);
      if (e - s >= EditorConstants.minClipDurationMs) {
        valid.add((startMs: s, endMs: e));
      }
    }
    if (valid.isEmpty) return null;

    var cursorMs = orig.timelineStartMs;
    final replacement = <AudioClip>[];
    for (var i = 0; i < valid.length; i++) {
      final seg = valid[i];
      final isFirst = i == 0;
      final isLast = i == valid.length - 1;
      final nextClip = orig.copyWith(
        id: isFirst ? orig.id : idGenerator(i),
        timelineStartMs: cursorMs,
        sourceInMs: seg.startMs,
        sourceOutMs: seg.endMs,
        fadeInMs: isFirst ? orig.fadeInMs : 0,
        fadeOutMs: isLast ? orig.fadeOutMs : 0,
      );
      replacement.add(nextClip);
      cursorMs += nextClip.timelineDurationMs;
    }

    final removedTimelineMs = math.max(0, orig.timelineEndMs - cursorMs);
    final updated = <AudioClip>[];
    for (var i = 0; i < project.audioClips.length; i++) {
      if (i == idx) {
        updated.addAll(replacement);
        continue;
      }
      final other = project.audioClips[i];
      if (removedTimelineMs > 0 && other.timelineStartMs >= orig.timelineEndMs) {
        updated.add(
          other.copyWith(
            timelineStartMs: math.max(0, other.timelineStartMs - removedTimelineMs),
          ),
        );
      } else {
        updated.add(other);
      }
    }
    updated.sort((a, b) => a.timelineStartMs.compareTo(b.timelineStartMs));

    return (
      project: project.copyWith(audioClips: updated),
      newSelection: SelectedClipRef(
        track: TrackKind.audio,
        clipId: replacement.first.id,
      ),
    );
  }

  static List<TransformKeyframe> _sliceKeyframesForSegment(
    List<TransformKeyframe> sourceKfs, {
    required int segStartLocalMs,
    required int segEndLocalMs,
    required String idPrefix,
  }) {
    if (sourceKfs.isEmpty) return const <TransformKeyframe>[];
    final segDur = math.max(1, segEndLocalMs - segStartLocalMs);
    final inside = sourceKfs
        .where(
          (k) =>
              k.timeOffsetMs >= segStartLocalMs &&
              k.timeOffsetMs <= segEndLocalMs,
        )
        .map(
          (k) => k.copyWith(
            id: '$idPrefix${k.id}',
            timeOffsetMs: (k.timeOffsetMs - segStartLocalMs).clamp(0, segDur),
          ),
        )
        .toList();
    if (inside.isNotEmpty) return inside;

    // Preserve interpolated transform state when original keyframes span
    // outside this cut segment.
    final startEval = KeyframeEvaluator.evaluate(sourceKfs, segStartLocalMs);
    final endEval = KeyframeEvaluator.evaluate(sourceKfs, segEndLocalMs);
    final sameStartEnd = (startEval.scale - endEval.scale).abs() < 0.001 &&
        (startEval.positionX - endEval.positionX).abs() < 0.001 &&
        (startEval.positionY - endEval.positionY).abs() < 0.001 &&
        (startEval.rotationDeg - endEval.rotationDeg).abs() < 0.05 &&
        (startEval.opacity - endEval.opacity).abs() < 0.001;
    if (sameStartEnd) {
      return <TransformKeyframe>[
        TransformKeyframe(
          id: '${idPrefix}0',
          timeOffsetMs: 0,
          scale: startEval.scale,
          positionX: startEval.positionX,
          positionY: startEval.positionY,
          rotationDeg: startEval.rotationDeg,
          opacity: startEval.opacity,
        ),
      ];
    }
    return <TransformKeyframe>[
      TransformKeyframe(
        id: '${idPrefix}start',
        timeOffsetMs: 0,
        scale: startEval.scale,
        positionX: startEval.positionX,
        positionY: startEval.positionY,
        rotationDeg: startEval.rotationDeg,
        opacity: startEval.opacity,
      ),
      TransformKeyframe(
        id: '${idPrefix}end',
        timeOffsetMs: segDur,
        scale: endEval.scale,
        positionX: endEval.positionX,
        positionY: endEval.positionY,
        rotationDeg: endEval.rotationDeg,
        opacity: endEval.opacity,
      ),
    ];
  }
}
