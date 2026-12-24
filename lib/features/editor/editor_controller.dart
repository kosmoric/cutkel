import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/constants/editor_constants.dart';
import '../../core/errors/cutkel_exception.dart';
import '../../core/logging/local_logger.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/audio_clip.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/color_adjustments.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/overlay_clip.dart';
import '../../domain/models/project.dart';
import '../../domain/models/text_clip.dart';
import '../../domain/models/video_clip.dart';
import '../../domain/timeline/timeline_ops.dart';
import '../../domain/timeline/undo_stack.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/storage/cache_manager.dart';
import '../../services/storage/project_repository.dart';

@immutable
class EditorState {
  const EditorState({
    required this.project,
    required this.projectDir,
    this.selection,
    this.pixelsPerSecond = EditorConstants.defaultPixelsPerSecond,
    this.snapEnabled = true,
    this.isImporting = false,
    this.canUndo = false,
    this.canRedo = false,
    this.thumbnailsByAssetId = const <String, List<String>>{},
    this.waveformsByAssetId = const <String, List<double>>{},
    this.statusMessage,
    this.errorMessage,
  });

  final CutkelProject project;
  final String projectDir;
  final SelectedClipRef? selection;
  final double pixelsPerSecond;
  final bool snapEnabled;
  final bool isImporting;
  final bool canUndo;
  final bool canRedo;
  final Map<String, List<String>> thumbnailsByAssetId;
  final Map<String, List<double>> waveformsByAssetId;
  final String? statusMessage;
  final String? errorMessage;

  EditorState copyWith({
    CutkelProject? project,
    SelectedClipRef? selection,
    bool clearSelection = false,
    double? pixelsPerSecond,
    bool? snapEnabled,
    bool? isImporting,
    bool? canUndo,
    bool? canRedo,
    Map<String, List<String>>? thumbnailsByAssetId,
    Map<String, List<double>>? waveformsByAssetId,
    String? statusMessage,
    bool clearStatus = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return EditorState(
      project: project ?? this.project,
      projectDir: projectDir,
      selection: clearSelection ? null : (selection ?? this.selection),
      pixelsPerSecond: pixelsPerSecond ?? this.pixelsPerSecond,
      snapEnabled: snapEnabled ?? this.snapEnabled,
      isImporting: isImporting ?? this.isImporting,
      canUndo: canUndo ?? this.canUndo,
      canRedo: canRedo ?? this.canRedo,
      thumbnailsByAssetId: thumbnailsByAssetId ?? this.thumbnailsByAssetId,
      waveformsByAssetId: waveformsByAssetId ?? this.waveformsByAssetId,
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages the active Cutkel editor session: immutable project edits, undo/redo,
/// debounced atomic JSON persistence, media probing, and background thumbnail /
/// waveform caching.
class EditorSessionController extends ChangeNotifier {
  EditorSessionController({
    required this.projectId,
    required ProjectRepository repository,
    required this._ffmpeg,
    required this._picker,
    required CacheManager cacheManager,
    required this._logger,
  })  : _repo = repository,
        _cache = cacheManager;

  final String projectId;
  final ProjectRepository _repo;
  final FfmpegExecutor _ffmpeg;
  final MediaPickerService _picker;
  final CacheManager _cache;
  final LocalLogger _logger;
  final Uuid _uuid = const Uuid();
  final UndoStack _undoStack = UndoStack();

  EditorState? _state;
  EditorState? get state => _state;

  bool _loading = true;
  bool get isLoading => _loading;

  String? _loadError;
  String? get loadError => _loadError;

  Timer? _saveDebounce;
  bool _gestureUndoPushed = false;
  bool _disposed = false;

  Future<void> load() async {
    _loading = true;
    _loadError = null;
    notifyListeners();

    try {
      final project = await _repo.loadProject(projectId);
      final dir = await _repo.projectDirectoryPath(projectId);
      final settings = await _repo.loadSettings();

      // Load any cached thumbnails/waveforms from disk.
      final thumbs = <String, List<String>>{};
      final waves = <String, List<double>>{};
      for (final asset in project.assets) {
        if (asset.type == MediaAssetType.image && !asset.isMissing) {
          thumbs[asset.id] = <String>[asset.path];
        } else if (asset.type == MediaAssetType.video) {
          final cached = await _cache.listCachedThumbnails(dir, asset.id);
          if (cached.isNotEmpty) thumbs[asset.id] = cached;
        }
        if (asset.hasAudio || asset.type == MediaAssetType.audio) {
          final wave = await _cache.loadWaveform(dir, asset.id);
          if (wave != null && wave.isNotEmpty) waves[asset.id] = wave;
        }
      }

      _state = EditorState(
        project: project,
        projectDir: dir,
        snapEnabled: settings.snapEnabled,
        thumbnailsByAssetId: thumbs,
        waveformsByAssetId: waves,
      );
      _loading = false;
      notifyListeners();

      // Regenerate missing caches in background for existing assets.
      for (final asset in project.assets) {
        if (asset.isMissing) continue;
        final needsThumbs = asset.type == MediaAssetType.video &&
            (thumbs[asset.id]?.isEmpty ?? true);
        final needsWave = (asset.hasAudio || asset.type == MediaAssetType.audio) &&
            (waves[asset.id]?.isEmpty ?? true);
        if (needsThumbs || needsWave) {
          unawaited(_extractAssetCache(asset, generateCover: false));
        }
      }
    } catch (e) {
      _loadError = e.toString();
      _loading = false;
      notifyListeners();
    }
  }

  void _commitProject(
    CutkelProject next, {
    bool recordUndo = true,
    SelectedClipRef? selection,
    bool clearSelection = false,
  }) {
    final s = _state;
    if (s == null || _disposed) return;

    if (recordUndo) {
      _undoStack.push(s.project);
    }

    _state = s.copyWith(
      project: next,
      selection: selection,
      clearSelection: clearSelection,
      canUndo: _undoStack.canUndo,
      canRedo: _undoStack.canRedo,
      clearError: true,
    );
    notifyListeners();
    _scheduleSave();
  }

  void beginGesture() {
    final s = _state;
    if (s == null || _gestureUndoPushed) return;
    _undoStack.push(s.project);
    _gestureUndoPushed = true;
  }

  void endGesture() {
    _gestureUndoPushed = false;
    final s = _state;
    if (s == null) return;
    _state = s.copyWith(
      canUndo: _undoStack.canUndo,
      canRedo: _undoStack.canRedo,
    );
    notifyListeners();
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(saveNow());
    });
  }

  Future<void> saveNow() async {
    _saveDebounce?.cancel();
    final s = _state;
    if (s == null) return;
    try {
      await _repo.saveProject(s.project);
    } catch (e) {
      _logger.error('Editor', 'Autosave failed: $e');
    }
  }

  void clearMessages() {
    final s = _state;
    if (s == null) return;
    _state = s.copyWith(clearError: true, clearStatus: true);
    notifyListeners();
  }

  void selectClip(SelectedClipRef? ref) {
    final s = _state;
    if (s == null) return;
    if (s.selection == ref) return;
    _state = ref == null
        ? s.copyWith(clearSelection: true)
        : s.copyWith(selection: ref);
    notifyListeners();
  }

  void renameProject(String name) {
    final s = _state;
    if (s == null) return;
    final clean = name.trim();
    if (clean.isEmpty || clean == s.project.name) return;
    _commitProject(s.project.copyWith(name: clean));
  }

  void setAspectRatio(AspectRatioPreset preset) {
    final s = _state;
    if (s == null || s.project.aspectRatio == preset) return;
    _commitProject(s.project.copyWith(aspectRatio: preset));
  }

  void toggleVideoTrackMute() {
    final s = _state;
    if (s == null) return;
    _commitProject(
      s.project.copyWith(videoTrackMuted: !s.project.videoTrackMuted),
    );
  }

  void toggleAudioTrackMute() {
    final s = _state;
    if (s == null) return;
    _commitProject(
      s.project.copyWith(audioTrackMuted: !s.project.audioTrackMuted),
    );
  }

  void toggleSnap() {
    final s = _state;
    if (s == null) return;
    _state = s.copyWith(snapEnabled: !s.snapEnabled);
    notifyListeners();
  }

  void setZoom(double pixelsPerSecond) {
    final s = _state;
    if (s == null) return;
    final clamped = pixelsPerSecond.clamp(
      EditorConstants.minPixelsPerSecond,
      EditorConstants.maxPixelsPerSecond,
    );
    _state = s.copyWith(pixelsPerSecond: clamped);
    notifyListeners();
  }

  void zoomIn() {
    final s = _state;
    if (s == null) return;
    setZoom(s.pixelsPerSecond * 1.25);
  }

  void zoomOut() {
    final s = _state;
    if (s == null) return;
    setZoom(s.pixelsPerSecond / 1.25);
  }

  void fitToWidth(double viewportWidthPx) {
    final s = _state;
    if (s == null || viewportWidthPx <= 40) return;
    final extentMs = s.project.timelineExtentMs;
    if (extentMs <= 0) {
      setZoom(EditorConstants.defaultPixelsPerSecond);
      return;
    }
    final durationSec = extentMs / 1000.0;
    final idealPps = (viewportWidthPx - 48) / durationSec;
    setZoom(idealPps);
  }

  Future<void> importMedia({
    MediaImportFilter filter = MediaImportFilter.all,
    bool autoAddToTimeline = false,
    int playheadMs = 0,
  }) async {
    final s = _state;
    if (s == null) return;

    List<String> paths;
    try {
      paths = await _picker.pickMediaFiles(filter: filter);
    } catch (e) {
      _state = s.copyWith(errorMessage: 'Failed to open file picker: $e');
      notifyListeners();
      return;
    }
    if (paths.isEmpty) return;

    _state = s.copyWith(
      isImporting: true,
      statusMessage: 'Inspecting ${paths.length} local file(s)...',
      clearError: true,
    );
    notifyListeners();

    final addedAssets = <MediaAsset>[];
    String? lastError;

    for (final filePath in paths) {
      try {
        final assetId = _uuid.v4();
        final asset = await _ffmpeg.probeAsset(
          assetId: assetId,
          filePath: filePath,
        );
        addedAssets.add(asset);
      } on CutkelException catch (e) {
        lastError = e.message;
        _logger.warn('Import', e.toString());
      } catch (e) {
        lastError = 'Failed to import ${p.basename(filePath)}: $e';
        _logger.warn('Import', lastError);
      }
    }

    final current = _state;
    if (current == null || _disposed) return;

    if (addedAssets.isNotEmpty) {
      var updatedProject = current.project.copyWith(
        assets: <MediaAsset>[...current.project.assets, ...addedAssets],
      );
      SelectedClipRef? newSelection = current.selection;

      if (autoAddToTimeline) {
        for (final asset in addedAssets) {
          final added = _appendAsset(updatedProject, asset, atMs: playheadMs);
          updatedProject = added.project;
          newSelection = added.selection;
        }
      }

      _commitProject(updatedProject, selection: newSelection);

      // Kick off thumbnail & waveform caching in the background.
      final hadVisualClip = current.project.videoClips.isNotEmpty;
      var coverRequested = hadVisualClip;
      for (final asset in addedAssets) {
        final shouldMakeCover = !coverRequested && asset.isVisual;
        if (shouldMakeCover) coverRequested = true;
        unawaited(_extractAssetCache(asset, generateCover: shouldMakeCover));
      }
    }

    _state = _state?.copyWith(
      isImporting: false,
      clearStatus: true,
      errorMessage: lastError,
    );
    notifyListeners();
  }

  Future<void> _extractAssetCache(
    MediaAsset asset, {
    required bool generateCover,
  }) async {
    final s = _state;
    if (s == null || _disposed) return;

    try {
      if (asset.type == MediaAssetType.image) {
        final thumbs = Map<String, List<String>>.from(_state!.thumbnailsByAssetId);
        thumbs[asset.id] = <String>[asset.path];
        _state = _state?.copyWith(thumbnailsByAssetId: thumbs);
        notifyListeners();

        if (generateCover) {
          await _ffmpeg.extractCoverFrame(
            sourcePath: asset.path,
            outputPath: _cache.coverPath(s.projectDir),
            isImage: true,
          );
        }
      } else if (asset.type == MediaAssetType.video) {
        final thumbsDir = _cache.thumbnailsDir(s.projectDir, asset.id);
        final extracted = await _ffmpeg.extractThumbnails(
          sourcePath: asset.path,
          outputDir: thumbsDir,
          durationMs: asset.durationMs,
        );
        if (_disposed) return;
        final currentState = _state;
        if (currentState != null && extracted.isNotEmpty) {
          final thumbs =
              Map<String, List<String>>.from(currentState.thumbnailsByAssetId);
          thumbs[asset.id] = extracted;
          _state = currentState.copyWith(thumbnailsByAssetId: thumbs);
          notifyListeners();
        }
        if (generateCover) {
          await _ffmpeg.extractCoverFrame(
            sourcePath: asset.path,
            outputPath: _cache.coverPath(s.projectDir),
            isImage: false,
            seekMs: asset.durationMs > 1000 ? 500 : 0,
          );
        }
      }

      if (asset.hasAudio || asset.type == MediaAssetType.audio) {
        final peaks = await _ffmpeg.extractWaveformPeaks(
          sourcePath: asset.path,
          bucketCount: 160,
        );
        if (_disposed) return;
        if (peaks.isNotEmpty) {
          await _cache.saveWaveform(s.projectDir, asset.id, peaks);
          final currentState = _state;
          if (currentState != null) {
            final waves =
                Map<String, List<double>>.from(currentState.waveformsByAssetId);
            waves[asset.id] = peaks;
            _state = currentState.copyWith(waveformsByAssetId: waves);
            notifyListeners();
          }
        }
      }
    } catch (e) {
      _logger.warn('Cache', 'Cache generation warning for ${asset.displayName}: $e');
    }
  }

  void addAssetToTimeline(MediaAsset asset, {int atMs = 0}) {
    final s = _state;
    if (s == null) return;
    final res = _appendAsset(s.project, asset, atMs: atMs);
    _commitProject(res.project, selection: res.selection);

    final coverFile = File(_cache.coverPath(s.projectDir));
    if (asset.isVisual && !coverFile.existsSync() && !asset.isMissing) {
      unawaited(
        _ffmpeg.extractCoverFrame(
          sourcePath: asset.path,
          outputPath: coverFile.path,
          isImage: asset.type == MediaAssetType.image,
          seekMs: asset.durationMs > 1000 ? 500 : 0,
        ),
      );
    }
  }

  ({CutkelProject project, SelectedClipRef selection}) _appendAsset(
    CutkelProject project,
    MediaAsset asset, {
    required int atMs,
  }) {
    final clipId = _uuid.v4();
    if (asset.type == MediaAssetType.audio) {
      final clip = AudioClip(
        id: clipId,
        assetId: asset.id,
        timelineStartMs: atMs < 0 ? 0 : atMs,
        sourceInMs: 0,
        sourceOutMs: asset.durationMs,
      );
      return (
        project: project.copyWith(
          audioClips: <AudioClip>[...project.audioClips, clip],
        ),
        selection: SelectedClipRef(track: TrackKind.audio, clipId: clipId),
      );
    }

    final duration = asset.type == MediaAssetType.image
        ? EditorConstants.defaultImageDurationMs
        : asset.durationMs;
    final clip = VideoClip(
      id: clipId,
      assetId: asset.id,
      sourceInMs: 0,
      sourceOutMs: duration,
    );
    return (
      project: project.copyWith(
        videoClips: <VideoClip>[...project.videoClips, clip],
      ),
      selection: SelectedClipRef(track: TrackKind.video, clipId: clipId),
    );
  }

  void addOverlayToTimeline(MediaAsset asset, {int atMs = 0}) {
    final s = _state;
    if (s == null || !asset.isVisual) return;
    final clipId = _uuid.v4();
    final duration = asset.type == MediaAssetType.image
        ? EditorConstants.defaultImageDurationMs
        : asset.durationMs;
    final clip = OverlayClip(
      id: clipId,
      assetId: asset.id,
      timelineStartMs: atMs < 0 ? 0 : atMs,
      sourceInMs: 0,
      sourceOutMs: duration,
    );
    _commitProject(
      s.project.copyWith(
        overlayClips: <OverlayClip>[...s.project.overlayClips, clip],
      ),
      selection: SelectedClipRef(track: TrackKind.overlay, clipId: clipId),
    );
  }

  void removeAssetFromBin(String assetId) {
    final s = _state;
    if (s == null) return;
    final isUsed = s.project.videoClips.any((c) => c.assetId == assetId) ||
        s.project.overlayClips.any((c) => c.assetId == assetId) ||
        s.project.audioClips.any((c) => c.assetId == assetId);
    if (isUsed) {
      _state = s.copyWith(
        errorMessage: 'Remove clips using this media from the timeline first.',
      );
      notifyListeners();
      return;
    }
    _commitProject(
      s.project.copyWith(
        assets: s.project.assets.where((a) => a.id != assetId).toList(),
      ),
    );
  }

  void addTextOverlay({
    required int atMs,
    String text = 'New Title',
  }) {
    final s = _state;
    if (s == null) return;
    final id = _uuid.v4();
    final clip = TextClip(
      id: id,
      timelineStartMs: atMs < 0 ? 0 : atMs,
      durationMs: EditorConstants.defaultTextDurationMs,
      text: text,
    );
    _commitProject(
      s.project.copyWith(textClips: <TextClip>[...s.project.textClips, clip]),
      selection: SelectedClipRef(track: TrackKind.text, clipId: id),
    );
  }

  bool splitAtPlayhead(int playheadMs) {
    final s = _state;
    if (s == null) return false;
    final res = TimelineOps.splitAtPlayhead(
      project: s.project,
      playheadMs: playheadMs,
      newClipId: _uuid.v4(),
      selected: s.selection,
    );
    if (res == null) {
      _state = s.copyWith(
        statusMessage: 'Move playhead inside a clip to split.',
      );
      notifyListeners();
      return false;
    }
    _commitProject(res.project, selection: res.newSelection);
    return true;
  }

  void deleteSelected() {
    final s = _state;
    if (s == null || s.selection == null) return;
    final updated = TimelineOps.deleteClip(
      project: s.project,
      target: s.selection!,
    );
    _commitProject(updated, clearSelection: true);
  }

  void reorderVideoClip(int oldIndex, int newIndex) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.reorderVideoClip(
      project: s.project,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    if (updated != s.project) {
      _commitProject(updated);
    }
  }

  void trimVideoClip(
    String clipId, {
    int? newSourceInMs,
    int? newSourceOutMs,
    bool recordUndo = false,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.trimVideoClip(
      project: s.project,
      clipId: clipId,
      newSourceInMs: newSourceInMs,
      newSourceOutMs: newSourceOutMs,
    );
    _commitProject(updated, recordUndo: recordUndo);
  }

  void trimAudioClip(
    String clipId, {
    int? deltaStartTimelineMs,
    int? deltaEndTimelineMs,
    bool recordUndo = false,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.trimAudioClip(
      project: s.project,
      clipId: clipId,
      deltaStartTimelineMs: deltaStartTimelineMs,
      deltaEndTimelineMs: deltaEndTimelineMs,
    );
    _commitProject(updated, recordUndo: recordUndo);
  }

  void trimTextClip(
    String clipId, {
    int? newStartMs,
    int? newEndMs,
    bool recordUndo = false,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.trimTextClip(
      project: s.project,
      clipId: clipId,
      newStartMs: newStartMs,
      newEndMs: newEndMs,
    );
    _commitProject(updated, recordUndo: recordUndo);
  }

  void trimOverlayClip(
    String clipId, {
    int? deltaStartTimelineMs,
    int? deltaEndTimelineMs,
    bool recordUndo = false,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.trimOverlayClip(
      project: s.project,
      clipId: clipId,
      deltaStartTimelineMs: deltaStartTimelineMs,
      deltaEndTimelineMs: deltaEndTimelineMs,
    );
    _commitProject(updated, recordUndo: recordUndo);
  }

  void updateOverlayClip(
    String clipId, {
    int? timelineStartMs,
    double? speed,
    double? positionX,
    double? positionY,
    double? scale,
    double? opacity,
    ColorAdjustments? colorAdjustments,
    int? imageDurationMs,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.overlayClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        timelineStartMs: timelineStartMs != null
            ? (timelineStartMs < 0 ? 0 : timelineStartMs)
            : c.timelineStartMs,
        speed: speed,
        positionX: positionX,
        positionY: positionY,
        scale: scale,
        opacity: opacity,
        colorAdjustments: colorAdjustments,
        sourceOutMs: imageDurationMs != null
            ? c.sourceInMs +
                imageDurationMs.clamp(
                  EditorConstants.minClipDurationMs,
                  EditorConstants.maxImageDurationMs,
                )
            : c.sourceOutMs,
      );
    }).toList();
    _commitProject(
      s.project.copyWith(overlayClips: updated),
      recordUndo: recordUndo,
    );
  }

  void updateVideoClip(
    String clipId, {
    double? speed,
    double? volume,
    bool? isMuted,
    int? imageDurationMs,
    ColorAdjustments? colorAdjustments,
    ClipTransition? transitionOut,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.videoClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        speed: speed,
        volume: volume,
        isMuted: isMuted,
        colorAdjustments: colorAdjustments,
        transitionOut: transitionOut,
        sourceOutMs: imageDurationMs != null
            ? c.sourceInMs +
                imageDurationMs.clamp(
                  EditorConstants.minClipDurationMs,
                  EditorConstants.maxImageDurationMs,
                )
            : c.sourceOutMs,
      );
    }).toList();
    _commitProject(s.project.copyWith(videoClips: updated), recordUndo: recordUndo);
  }

  void updateAudioClip(
    String clipId, {
    int? timelineStartMs,
    double? speed,
    double? volume,
    bool? isMuted,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.audioClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        timelineStartMs:
            timelineStartMs != null ? (timelineStartMs < 0 ? 0 : timelineStartMs) : c.timelineStartMs,
        speed: speed,
        volume: volume,
        isMuted: isMuted,
      );
    }).toList();
    _commitProject(s.project.copyWith(audioClips: updated), recordUndo: recordUndo);
  }

  void updateTextClip(
    String clipId, {
    String? text,
    double? fontSizeRatio,
    int? textColorArgb,
    bool? hasBackgroundBox,
    int? boxColorArgb,
    double? boxOpacity,
    double? positionX,
    double? positionY,
    OverlayTextAlign? alignment,
    bool? bold,
    int? timelineStartMs,
    int? durationMs,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.textClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        text: text,
        fontSizeRatio: fontSizeRatio,
        textColorArgb: textColorArgb,
        hasBackgroundBox: hasBackgroundBox,
        boxColorArgb: boxColorArgb,
        boxOpacity: boxOpacity,
        positionX: positionX,
        positionY: positionY,
        alignment: alignment,
        bold: bold,
        timelineStartMs: timelineStartMs != null
            ? (timelineStartMs < 0 ? 0 : timelineStartMs)
            : c.timelineStartMs,
        durationMs: durationMs != null
            ? (durationMs < EditorConstants.minClipDurationMs
                ? EditorConstants.minClipDurationMs
                : durationMs)
            : c.durationMs,
      );
    }).toList();
    _commitProject(s.project.copyWith(textClips: updated), recordUndo: recordUndo);
  }

  void toggleMuteSelected() {
    final s = _state;
    final sel = s?.selection;
    if (s == null || sel == null) return;
    if (sel.track == TrackKind.video) {
      final clip = s.project.videoClipById(sel.clipId);
      if (clip != null) {
        updateVideoClip(clip.id, isMuted: !clip.isMuted);
      }
    } else if (sel.track == TrackKind.audio) {
      final clip = s.project.audioClipById(sel.clipId);
      if (clip != null) {
        updateAudioClip(clip.id, isMuted: !clip.isMuted);
      }
    }
  }

  void undo() {
    final s = _state;
    if (s == null || !_undoStack.canUndo) return;
    final previous = _undoStack.undo(s.project);
    if (previous == null) return;
    _state = s.copyWith(
      project: previous,
      canUndo: _undoStack.canUndo,
      canRedo: _undoStack.canRedo,
      clearSelection: true,
    );
    notifyListeners();
    _scheduleSave();
  }

  void redo() {
    final s = _state;
    if (s == null || !_undoStack.canRedo) return;
    final next = _undoStack.redo(s.project);
    if (next == null) return;
    _state = s.copyWith(
      project: next,
      canUndo: _undoStack.canUndo,
      canRedo: _undoStack.canRedo,
      clearSelection: true,
    );
    notifyListeners();
    _scheduleSave();
  }

  @override
  void dispose() {
    _disposed = true;
    _saveDebounce?.cancel();
    super.dispose();
  }
}
