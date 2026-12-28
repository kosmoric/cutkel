import '../../core/constants/editor_constants.dart';
import '../timeline/timeline_ops.dart';
import 'adjustment_clip.dart';
import 'aspect_ratio_preset.dart';
import 'audio_clip.dart';
import 'canvas_background.dart';
import 'media_asset.dart';
import 'overlay_clip.dart';
import 'subtitle_entry.dart';
import 'text_clip.dart';
import 'video_clip.dart';

enum TrackKind { video, overlay, adjustment, text, subtitle, audio }

/// Lightweight reference identifying the currently selected clip on any track.
class SelectedClipRef {
  const SelectedClipRef({
    required this.track,
    required this.clipId,
  });

  final TrackKind track;
  final String clipId;

  @override
  bool operator ==(Object other) =>
      other is SelectedClipRef &&
      other.track == track &&
      other.clipId == clipId;

  @override
  int get hashCode => Object.hash(track, clipId);
}

/// Summary displayed in the Project Hub without parsing full clip timelines.
class ProjectSummary {
  const ProjectSummary({
    required this.id,
    required this.name,
    required this.aspectRatio,
    required this.durationMs,
    required this.clipCount,
    required this.updatedAtMs,
    required this.createdAtMs,
    this.customAspectWidth,
    this.customAspectHeight,
    this.coverPath,
  });

  final String id;
  final String name;
  final AspectRatioPreset aspectRatio;
  final int? customAspectWidth;
  final int? customAspectHeight;
  final int durationMs;
  final int clipCount;
  final int updatedAtMs;
  final int createdAtMs;
  final String? coverPath;

  String get aspectRatioLabel => aspectRatio.resolveLabel(
        customWidth: customAspectWidth,
        customHeight: customAspectHeight,
      );
}

/// Root immutable Cutkel project document persisted to `project.json`.
class CutkelProject {
  const CutkelProject({
    required this.id,
    required this.name,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.schemaVersion = EditorConstants.projectSchemaVersion,
    this.aspectRatio = AspectRatioPreset.landscape16x9,
    this.customAspectWidth,
    this.customAspectHeight,
    this.canvasBackground = CanvasBackgroundMode.solidBlack,
    this.assets = const <MediaAsset>[],
    this.videoClips = const <VideoClip>[],
    this.overlayClips = const <OverlayClip>[],
    this.adjustmentClips = const <AdjustmentClip>[],
    this.textClips = const <TextClip>[],
    this.subtitles = const <SubtitleEntry>[],
    this.subtitleStyle = SubtitleStyle.defaults,
    this.audioClips = const <AudioClip>[],
    this.videoTrackMuted = false,
    this.audioTrackMuted = false,
  });

  final int schemaVersion;
  final String id;
  final String name;
  final int createdAtMs;
  final int updatedAtMs;
  final AspectRatioPreset aspectRatio;
  final int? customAspectWidth;
  final int? customAspectHeight;
  final CanvasBackgroundMode canvasBackground;
  final List<MediaAsset> assets;
  final List<VideoClip> videoClips;
  final List<OverlayClip> overlayClips;
  final List<AdjustmentClip> adjustmentClips;
  final List<TextClip> textClips;
  final List<SubtitleEntry> subtitles;
  final SubtitleStyle subtitleStyle;
  final List<AudioClip> audioClips;
  final bool videoTrackMuted;
  final bool audioTrackMuted;

  double get canvasRatio => aspectRatio.resolveRatio(
        customWidth: customAspectWidth,
        customHeight: customAspectHeight,
      );

  String get aspectRatioLabel => aspectRatio.resolveLabel(
        customWidth: customAspectWidth,
        customHeight: customAspectHeight,
      );

  ({int width, int height}) exportDimensions(int tier) =>
      aspectRatio.exportDimensions(
        tier,
        customWidth: customAspectWidth,
        customHeight: customAspectHeight,
      );

  /// Total duration of the magnetic video track, accounting for transition
  /// overlaps between adjacent clips.
  int get videoDurationMs {
    final slots = TimelineOps.computeVideoSlots(videoClips);
    return slots.isEmpty ? 0 : slots.last.timelineEndMs;
  }

  /// Max end timestamp across all tracks (used for timeline scroll range).
  int get timelineExtentMs {
    var maxMs = videoDurationMs;
    for (final clip in overlayClips) {
      if (clip.timelineEndMs > maxMs) maxMs = clip.timelineEndMs;
    }
    for (final clip in adjustmentClips) {
      if (clip.timelineEndMs > maxMs) maxMs = clip.timelineEndMs;
    }
    for (final clip in textClips) {
      if (clip.timelineEndMs > maxMs) maxMs = clip.timelineEndMs;
    }
    for (final sub in subtitles) {
      if (sub.endMs > maxMs) maxMs = sub.endMs;
    }
    for (final clip in audioClips) {
      if (clip.timelineEndMs > maxMs) maxMs = clip.timelineEndMs;
    }
    return maxMs;
  }

  MediaAsset? assetById(String id) {
    for (final asset in assets) {
      if (asset.id == id) return asset;
    }
    return null;
  }

  VideoClip? videoClipById(String id) {
    for (final clip in videoClips) {
      if (clip.id == id) return clip;
    }
    return null;
  }

  OverlayClip? overlayClipById(String id) {
    for (final clip in overlayClips) {
      if (clip.id == id) return clip;
    }
    return null;
  }

  AdjustmentClip? adjustmentClipById(String id) {
    for (final clip in adjustmentClips) {
      if (clip.id == id) return clip;
    }
    return null;
  }

  AudioClip? audioClipById(String id) {
    for (final clip in audioClips) {
      if (clip.id == id) return clip;
    }
    return null;
  }

  TextClip? textClipById(String id) {
    for (final clip in textClips) {
      if (clip.id == id) return clip;
    }
    return null;
  }

  SubtitleEntry? subtitleById(String id) {
    for (final sub in subtitles) {
      if (sub.id == id) return sub;
    }
    return null;
  }

  CutkelProject copyWith({
    int? schemaVersion,
    String? id,
    String? name,
    int? createdAtMs,
    int? updatedAtMs,
    AspectRatioPreset? aspectRatio,
    int? customAspectWidth,
    int? customAspectHeight,
    CanvasBackgroundMode? canvasBackground,
    List<MediaAsset>? assets,
    List<VideoClip>? videoClips,
    List<OverlayClip>? overlayClips,
    List<AdjustmentClip>? adjustmentClips,
    List<TextClip>? textClips,
    List<SubtitleEntry>? subtitles,
    SubtitleStyle? subtitleStyle,
    List<AudioClip>? audioClips,
    bool? videoTrackMuted,
    bool? audioTrackMuted,
  }) {
    return CutkelProject(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      id: id ?? this.id,
      name: name ?? this.name,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      customAspectWidth: customAspectWidth ?? this.customAspectWidth,
      customAspectHeight: customAspectHeight ?? this.customAspectHeight,
      canvasBackground: canvasBackground ?? this.canvasBackground,
      assets: assets ?? this.assets,
      videoClips: videoClips ?? this.videoClips,
      overlayClips: overlayClips ?? this.overlayClips,
      adjustmentClips: adjustmentClips ?? this.adjustmentClips,
      textClips: textClips ?? this.textClips,
      subtitles: subtitles ?? this.subtitles,
      subtitleStyle: subtitleStyle ?? this.subtitleStyle,
      audioClips: audioClips ?? this.audioClips,
      videoTrackMuted: videoTrackMuted ?? this.videoTrackMuted,
      audioTrackMuted: audioTrackMuted ?? this.audioTrackMuted,
    );
  }

  ProjectSummary toSummary({String? coverPath}) => ProjectSummary(
        id: id,
        name: name,
        aspectRatio: aspectRatio,
        customAspectWidth: customAspectWidth,
        customAspectHeight: customAspectHeight,
        durationMs: videoDurationMs,
        clipCount: videoClips.length +
            overlayClips.length +
            adjustmentClips.length +
            textClips.length +
            subtitles.length +
            audioClips.length,
        updatedAtMs: updatedAtMs,
        createdAtMs: createdAtMs,
        coverPath: coverPath,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'id': id,
        'name': name,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'aspectRatio': aspectRatio.id,
        if (customAspectWidth != null) 'customAspectWidth': customAspectWidth,
        if (customAspectHeight != null)
          'customAspectHeight': customAspectHeight,
        'canvasBackground': canvasBackground.name,
        'videoTrackMuted': videoTrackMuted,
        'audioTrackMuted': audioTrackMuted,
        'assets': assets.map((a) => a.toJson()).toList(),
        'videoClips': videoClips.map((c) => c.toJson()).toList(),
        'overlayClips': overlayClips.map((c) => c.toJson()).toList(),
        if (adjustmentClips.isNotEmpty)
          'adjustmentClips': adjustmentClips.map((c) => c.toJson()).toList(),
        'textClips': textClips.map((c) => c.toJson()).toList(),
        'subtitles': subtitles.map((s) => s.toJson()).toList(),
        'subtitleStyle': subtitleStyle.toJson(),
        'audioClips': audioClips.map((c) => c.toJson()).toList(),
      };

  factory CutkelProject.fromJson(Map<String, dynamic> json) {
    final assetsJson = (json['assets'] as List<dynamic>? ?? const <dynamic>[])
        .cast<Map<String, dynamic>>();
    final videoJson =
        (json['videoClips'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>();
    final overlayJson =
        (json['overlayClips'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>();
    final adjustmentJson =
        (json['adjustmentClips'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>();
    final textJson = (json['textClips'] as List<dynamic>? ?? const <dynamic>[])
        .cast<Map<String, dynamic>>();
    final subJson = (json['subtitles'] as List<dynamic>? ?? const <dynamic>[])
        .cast<Map<String, dynamic>>();
    final audioJson =
        (json['audioClips'] as List<dynamic>? ?? const <dynamic>[])
            .cast<Map<String, dynamic>>();

    return CutkelProject(
      schemaVersion: (json['schemaVersion'] as num?)?.round() ?? 1,
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Untitled Project',
      createdAtMs: (json['createdAtMs'] as num?)?.round() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.round() ?? 0,
      aspectRatio: AspectRatioPreset.fromId(json['aspectRatio'] as String?),
      customAspectWidth: (json['customAspectWidth'] as num?)?.round(),
      customAspectHeight: (json['customAspectHeight'] as num?)?.round(),
      canvasBackground: CanvasBackgroundMode.fromName(
        json['canvasBackground'] as String?,
      ),
      videoTrackMuted: json['videoTrackMuted'] as bool? ?? false,
      audioTrackMuted: json['audioTrackMuted'] as bool? ?? false,
      assets: assetsJson.map(MediaAsset.fromJson).toList(),
      videoClips: videoJson.map(VideoClip.fromJson).toList(),
      overlayClips: overlayJson.map(OverlayClip.fromJson).toList(),
      adjustmentClips: adjustmentJson.map(AdjustmentClip.fromJson).toList(),
      textClips: textJson.map(TextClip.fromJson).toList(),
      subtitles: subJson.map(SubtitleEntry.fromJson).toList(),
      subtitleStyle: SubtitleStyle.fromJson(
        json['subtitleStyle'] as Map<String, dynamic>?,
      ),
      audioClips: audioJson.map(AudioClip.fromJson).toList(),
    );
  }
}
