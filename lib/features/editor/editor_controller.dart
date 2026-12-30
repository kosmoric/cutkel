import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/constants/editor_constants.dart';
import '../../core/errors/cutkel_exception.dart';
import '../../core/logging/local_logger.dart';
import '../../domain/models/adjustment_clip.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/audio_clip.dart';
import '../../domain/models/canvas_background.dart';
import '../../domain/models/clip_transform.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/color_adjustments.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/overlay_clip.dart';
import '../../domain/models/project.dart';
import '../../domain/models/speed_ramp.dart';
import '../../domain/models/subtitle_entry.dart';
import '../../domain/models/text_clip.dart';
import '../../domain/models/transform_keyframe.dart';
import '../../domain/models/video_clip.dart';
import '../../domain/models/visual_effects.dart';
import '../../domain/subtitles/srt_codec.dart';
import '../../domain/timeline/timeline_ops.dart';
import '../../domain/timeline/undo_stack.dart';
import '../../services/audio/silence_detector.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/fonts/font_manager_service.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/media_import/proxy_service.dart';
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
    this.isSaving = false,
    this.lastSavedAt,
    this.canUndo = false,
    this.canRedo = false,
    this.thumbnailsByAssetId = const <String, List<String>>{},
    this.waveformsByAssetId = const <String, List<double>>{},
    this.reversingClipIds = const <String>{},
    this.proxyModeEnabled = false,
    this.proxyPathsByAssetId = const <String, String>{},
    this.proxyGeneratingDone = 0,
    this.proxyGeneratingTotal = 0,
    this.statusMessage,
    this.errorMessage,
    this.pendingSharePath,
  });

  final CutkelProject project;
  final String projectDir;
  final SelectedClipRef? selection;
  final double pixelsPerSecond;
  final bool snapEnabled;
  final bool isImporting;
  final bool isSaving;
  final DateTime? lastSavedAt;
  final bool canUndo;
  final bool canRedo;
  final Map<String, List<String>> thumbnailsByAssetId;
  final Map<String, List<double>> waveformsByAssetId;
  final Set<String> reversingClipIds;
  final bool proxyModeEnabled;
  final Map<String, String> proxyPathsByAssetId;
  final int proxyGeneratingDone;
  final int proxyGeneratingTotal;
  final String? statusMessage;
  final String? errorMessage;
  final String? pendingSharePath;

  bool get isGeneratingProxies =>
      proxyGeneratingTotal > 0 && proxyGeneratingDone < proxyGeneratingTotal;

  EditorState copyWith({
    CutkelProject? project,
    SelectedClipRef? selection,
    bool clearSelection = false,
    double? pixelsPerSecond,
    bool? snapEnabled,
    bool? isImporting,
    bool? isSaving,
    DateTime? lastSavedAt,
    bool? canUndo,
    bool? canRedo,
    Map<String, List<String>>? thumbnailsByAssetId,
    Map<String, List<double>>? waveformsByAssetId,
    Set<String>? reversingClipIds,
    bool? proxyModeEnabled,
    Map<String, String>? proxyPathsByAssetId,
    int? proxyGeneratingDone,
    int? proxyGeneratingTotal,
    String? statusMessage,
    bool clearStatus = false,
    String? errorMessage,
    bool clearError = false,
    String? pendingSharePath,
  }) {
    return EditorState(
      project: project ?? this.project,
      projectDir: projectDir,
      selection: clearSelection ? null : (selection ?? this.selection),
      pixelsPerSecond: pixelsPerSecond ?? this.pixelsPerSecond,
      snapEnabled: snapEnabled ?? this.snapEnabled,
      isImporting: isImporting ?? this.isImporting,
      isSaving: isSaving ?? this.isSaving,
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      canUndo: canUndo ?? this.canUndo,
      canRedo: canRedo ?? this.canRedo,
      thumbnailsByAssetId: thumbnailsByAssetId ?? this.thumbnailsByAssetId,
      waveformsByAssetId: waveformsByAssetId ?? this.waveformsByAssetId,
      reversingClipIds: reversingClipIds ?? this.reversingClipIds,
      proxyModeEnabled: proxyModeEnabled ?? this.proxyModeEnabled,
      proxyPathsByAssetId: proxyPathsByAssetId ?? this.proxyPathsByAssetId,
      proxyGeneratingDone: proxyGeneratingDone ?? this.proxyGeneratingDone,
      proxyGeneratingTotal: proxyGeneratingTotal ?? this.proxyGeneratingTotal,
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      pendingSharePath:
          clearStatus ? null : (pendingSharePath ?? this.pendingSharePath),
    );
  }
}

/// Manages the active Cutkel editor session: immutable project edits, undo/redo,
/// periodic 30-second + debounced atomic JSON auto-save, media probing,
/// keyframe editing, and background thumbnail/waveform caching.
class EditorSessionController extends ChangeNotifier {
  EditorSessionController({
    required this.projectId,
    required ProjectRepository repository,
    required this._ffmpeg,
    required this._picker,
    required CacheManager cacheManager,
    required this._fontManager,
    required this._logger,
    ProxyService? proxyService,
  })  : _repo = repository,
        _cache = cacheManager,
        _proxyService = proxyService ??
            ProxyService(
              ffmpeg: _ffmpeg,
              cache: cacheManager,
              logger: _logger,
            );

  final String projectId;
  final ProjectRepository _repo;
  final FfmpegExecutor _ffmpeg;
  final MediaPickerService _picker;
  final CacheManager _cache;
  final FontManagerService _fontManager;
  final LocalLogger _logger;
  final ProxyService _proxyService;

  FfmpegCancelToken? _proxyCancelToken;
  bool _autoGenerateHighResProxies = true;

  List<InstalledFont> get availableFonts => _fontManager.availableFonts;
  final Uuid _uuid = const Uuid();
  final UndoStack _undoStack = UndoStack();

  EditorState? _state;
  EditorState? get state => _state;

  bool _loading = true;
  bool get isLoading => _loading;

  String? _loadError;
  String? get loadError => _loadError;

  Timer? _saveDebounce;
  Timer? _periodicAutoSave;
  Future<void>? _pendingSave;
  bool _isDirty = false;
  bool get isDirty => _isDirty;
  bool _gestureUndoPushed = false;
  bool _disposed = false;

  void _onLutCacheUpdated() {
    if (!_disposed && _state != null) {
      notifyListeners();
    }
  }

  Future<void> load() async {
    _loading = true;
    _loadError = null;
    notifyListeners();

    try {
      ColorAdjustments.addLutCacheListener(_onLutCacheUpdated);
      await _fontManager.initialize();
      final project = await _repo.loadProject(projectId);
      final dir = await _repo.projectDirectoryPath(projectId);
      final settings = await _repo.loadSettings();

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

      final readyProxies =
          await _proxyService.listReadyProxies(dir, project.assets);
      _autoGenerateHighResProxies = settings.autoGenerateHighResProxies;

      _state = EditorState(
        project: project,
        projectDir: dir,
        snapEnabled: settings.snapEnabled,
        lastSavedAt: DateTime.now(),
        thumbnailsByAssetId: thumbs,
        waveformsByAssetId: waves,
        proxyModeEnabled: settings.proxyModeEnabled,
        proxyPathsByAssetId: readyProxies,
      );
      _loading = false;
      _startPeriodicAutoSave();
      notifyListeners();

      if (settings.proxyModeEnabled) {
        unawaited(_ensureProxiesForAssets(project.assets));
      } else if (settings.autoGenerateHighResProxies) {
        final highRes =
            project.assets.where(ProxyService.isHighResolutionVideo).toList();
        if (highRes.isNotEmpty) {
          unawaited(_ensureProxiesForAssets(highRes));
        }
      }

      final missingCover = !File(_cache.coverPath(dir)).existsSync();
      var coverScheduled = !missingCover;
      for (final asset in project.assets) {
        if (asset.isMissing) continue;
        final needsThumbs = asset.type == MediaAssetType.video &&
            (thumbs[asset.id]?.isEmpty ?? true);
        final needsWave = (asset.hasAudio || asset.type == MediaAssetType.audio) &&
            (waves[asset.id]?.isEmpty ?? true);
        final shouldMakeCover = !coverScheduled && asset.isVisual;
        if (shouldMakeCover) coverScheduled = true;
        if (needsThumbs || needsWave || shouldMakeCover) {
          unawaited(_extractAssetCache(asset, generateCover: shouldMakeCover));
        }
      }
      for (final clip in project.videoClips) {
        if (clip.colorAdjustments.hasLut) {
          unawaited(
            ColorAdjustments.preloadLutPreview(clip.colorAdjustments.lutPath),
          );
        }
      }
      for (final clip in project.overlayClips) {
        if (clip.colorAdjustments.hasLut) {
          unawaited(
            ColorAdjustments.preloadLutPreview(clip.colorAdjustments.lutPath),
          );
        }
      }
      for (final clip in project.adjustmentClips) {
        if (clip.colorAdjustments.hasLut) {
          unawaited(
            ColorAdjustments.preloadLutPreview(clip.colorAdjustments.lutPath),
          );
        }
      }
      unawaited(_ensureReversedCachesForProject());
    } catch (e) {
      _loadError = e.toString();
      _loading = false;
      notifyListeners();
    }
  }

  void _startPeriodicAutoSave() {
    _periodicAutoSave?.cancel();
    _periodicAutoSave = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (_isDirty && !_disposed) {
          unawaited(saveNow());
        }
      },
    );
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

    _isDirty = true;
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
    unawaited(_ensureReversedCachesForProject());
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(saveNow());
    });
  }

  Future<void> saveNow({bool notify = true}) {
    _saveDebounce?.cancel();
    final snapshot = _state?.project;
    if (snapshot == null) return Future<void>.value();

    final prev = _pendingSave ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      final currentProject = _state?.project ?? snapshot;
      if (notify && !_disposed && _state != null) {
        _state = _state!.copyWith(isSaving: true);
        notifyListeners();
      }
      try {
        await _repo.saveProject(currentProject);
        _isDirty = false;
        if (notify && !_disposed && _state != null) {
          _state = _state!.copyWith(
            isSaving: false,
            lastSavedAt: DateTime.now(),
          );
          notifyListeners();
        }
      } catch (e) {
        _logger.error('Editor', 'Autosave failed: $e');
        if (notify && !_disposed && _state != null) {
          _state = _state!.copyWith(isSaving: false);
          notifyListeners();
        }
      }
    });
    _pendingSave = next;
    return next;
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

  void setAspectRatio(
    AspectRatioPreset preset, {
    int? customWidth,
    int? customHeight,
  }) {
    final s = _state;
    if (s == null) return;
    final nextW = preset == AspectRatioPreset.custom
        ? (customWidth ?? s.project.customAspectWidth ?? 16).clamp(1, 10000)
        : s.project.customAspectWidth;
    final nextH = preset == AspectRatioPreset.custom
        ? (customHeight ?? s.project.customAspectHeight ?? 9).clamp(1, 10000)
        : s.project.customAspectHeight;
    if (s.project.aspectRatio == preset &&
        s.project.customAspectWidth == nextW &&
        s.project.customAspectHeight == nextH) {
      return;
    }
    _commitProject(
      s.project.copyWith(
        aspectRatio: preset,
        customAspectWidth: nextW,
        customAspectHeight: nextH,
      ),
    );
  }

  void setCanvasBackground(CanvasBackgroundMode mode) {
    final s = _state;
    if (s == null || s.project.canvasBackground == mode) return;
    _commitProject(s.project.copyWith(canvasBackground: mode));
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
    final nextSnap = !s.snapEnabled;
    _state = s.copyWith(snapEnabled: nextSnap);
    notifyListeners();
    unawaited(
      _repo.loadSettings().then(
            (cur) => _repo.saveSettings(cur.copyWith(snapEnabled: nextSnap)),
          ),
    );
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

  Future<void> shareLocalFile(String filePath) async {
    try {
      await _picker.shareFile(filePath);
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Failed to open share sheet: $e');
      notifyListeners();
    }
  }

  Future<String> _persistAndroidCachedMedia({
    required String sourcePath,
    required String projectDir,
    required String assetId,
  }) async {
    final normalized = sourcePath.replaceAll('\\', '/');
    if (!normalized.contains('/cache/')) return sourcePath;

    final srcFile = File(sourcePath);
    if (!await srcFile.exists()) return sourcePath;

    final mediaDir = Directory(p.join(projectDir, 'media'));
    await mediaDir.create(recursive: true);

    final rawBase = p.basename(sourcePath);
    final sanitized = rawBase.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    final shortId = assetId.length >= 8 ? assetId.substring(0, 8) : assetId;
    final destPath = p.join(
      mediaDir.path,
      '${shortId}_${sanitized.isEmpty ? 'media' : sanitized}',
    );

    try {
      await srcFile.rename(destPath);
      return destPath;
    } on FileSystemException {
      await srcFile.copy(destPath);
      try {
        await srcFile.delete();
      } catch (_) {
        // Best-effort cleanup of temp cache copy.
      }
      return destPath;
    }
  }

  Future<void> importMedia({
    MediaImportFilter filter = MediaImportFilter.all,
    bool autoAddToTimeline = false,
    bool addAsOverlay = false,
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

    await importMediaPaths(
      paths,
      autoAddToTimeline: autoAddToTimeline,
      addAsOverlay: addAsOverlay,
      playheadMs: playheadMs,
    );
  }

  /// Probes and imports an explicit list of already-picked local media [paths].
  Future<void> importMediaPaths(
    List<String> paths, {
    bool autoAddToTimeline = false,
    bool addAsOverlay = false,
    int playheadMs = 0,
  }) async {
    final s = _state;
    if (s == null || paths.isEmpty) return;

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
        final resolvedPath = Platform.isAndroid
            ? await _persistAndroidCachedMedia(
                sourcePath: filePath,
                projectDir: s.projectDir,
                assetId: assetId,
              )
            : filePath;
        final asset = await _ffmpeg.probeAsset(
          assetId: assetId,
          filePath: resolvedPath,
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
          if (addAsOverlay && asset.isVisual) {
            final clipId = _uuid.v4();
            final duration = asset.type == MediaAssetType.image
                ? EditorConstants.defaultImageDurationMs
                : asset.durationMs;
            final overlayClip = OverlayClip(
              id: clipId,
              assetId: asset.id,
              timelineStartMs: playheadMs < 0 ? 0 : playheadMs,
              sourceInMs: 0,
              sourceOutMs: duration,
            );
            updatedProject = updatedProject.copyWith(
              overlayClips: <OverlayClip>[
                ...updatedProject.overlayClips,
                overlayClip,
              ],
            );
            newSelection = SelectedClipRef(
              track: TrackKind.overlay,
              clipId: clipId,
            );
          } else {
            final added = _appendAsset(updatedProject, asset, atMs: playheadMs);
            updatedProject = added.project;
            newSelection = added.selection;
          }
        }
      }

      _commitProject(updatedProject, selection: newSelection);

      final hadVisualClip = current.project.videoClips.isNotEmpty;
      var coverRequested = hadVisualClip;
      for (final asset in addedAssets) {
        final shouldMakeCover = !coverRequested && asset.isVisual;
        if (shouldMakeCover) coverRequested = true;
        unawaited(_extractAssetCache(asset, generateCover: shouldMakeCover));
      }

      final curState = _state;
      if (curState != null) {
        final proxyTargets = curState.proxyModeEnabled
            ? addedAssets
                .where((a) => a.type == MediaAssetType.video && !a.isMissing)
                .toList()
            : (_autoGenerateHighResProxies
                ? addedAssets
                    .where(ProxyService.isHighResolutionVideo)
                    .toList()
                : const <MediaAsset>[]);
        if (proxyTargets.isNotEmpty) {
          unawaited(_ensureProxiesForAssets(proxyTargets));
        }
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
        final thumbs =
            Map<String, List<String>>.from(_state!.thumbnailsByAssetId);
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
      _logger.warn(
        'Cache',
        'Cache generation warning for ${asset.displayName}: $e',
      );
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

  void addAdjustmentLayer({
    required int atMs,
    int? durationMs,
    String? name,
  }) {
    final s = _state;
    if (s == null) return;
    final id = _uuid.v4();
    final safeStart = atMs < 0 ? 0 : atMs;
    final remaining = s.project.videoDurationMs - safeStart;
    final resolvedDuration = (durationMs ??
            (remaining >= 1500
                ? remaining.clamp(2000, 6000)
                : EditorConstants.defaultTextDurationMs))
        .clamp(EditorConstants.minClipDurationMs, 3600000);
    final idx = s.project.adjustmentClips.length + 1;
    final clip = AdjustmentClip(
      id: id,
      timelineStartMs: safeStart,
      durationMs: resolvedDuration,
      name: (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : 'Adjustment $idx',
    );
    _commitProject(
      s.project.copyWith(
        adjustmentClips: <AdjustmentClip>[...s.project.adjustmentClips, clip],
      ),
      selection: SelectedClipRef(track: TrackKind.adjustment, clipId: id),
    );
  }

  void trimAdjustmentClip(
    String clipId, {
    int? newStartMs,
    int? newEndMs,
    bool recordUndo = false,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.trimAdjustmentClip(
      project: s.project,
      clipId: clipId,
      newStartMs: newStartMs,
      newEndMs: newEndMs,
    );
    _commitProject(updated, recordUndo: recordUndo);
  }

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
    final s = _state;
    if (s == null) return;
    final updated = s.project.adjustmentClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        timelineStartMs: timelineStartMs,
        durationMs: durationMs,
        name: name,
        opacity: opacity,
        colorAdjustments: colorAdjustments,
        visualEffects: visualEffects,
        shakeIntensity: shakeIntensity,
        shakeFrequencyHz: shakeFrequencyHz,
        shakeRotationDeg: shakeRotationDeg,
      );
    }).toList();
    _commitProject(
      s.project.copyWith(adjustmentClips: updated),
      recordUndo: recordUndo,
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
    unawaited(_ensureReversedCachesForProject());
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

  bool duplicateSelected() {
    final s = _state;
    if (s == null || s.selection == null) return false;
    return duplicateClip(s.selection!);
  }

  bool duplicateClip(SelectedClipRef target) {
    final s = _state;
    if (s == null) return false;
    final res = TimelineOps.duplicateClip(
      project: s.project,
      target: target,
      newClipId: _uuid.v4(),
    );
    if (res == null) return false;
    _commitProject(res.project, selection: res.newSelection);
    unawaited(_ensureReversedCachesForProject());
    return true;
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
    if (recordUndo) {
      unawaited(_ensureReversedCachesForProject());
    }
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
    if (recordUndo) {
      unawaited(_ensureReversedCachesForProject());
    }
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
    if (recordUndo) {
      unawaited(_ensureReversedCachesForProject());
    }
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
    if (recordUndo) {
      unawaited(_ensureReversedCachesForProject());
    }
  }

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
    ClipTransform? transform,
    List<TransformKeyframe>? keyframes,
    ClipTransition? transitionOut,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.videoClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        speed: speed,
        speedRamp: speedRamp,
        clearSpeedRamp: clearSpeedRamp,
        volume: volume,
        isMuted: isMuted,
        fadeInMs: fadeInMs,
        fadeOutMs: fadeOutMs,
        denoiseEnabled: denoiseEnabled,
        normalizeAudio: normalizeAudio,
        colorAdjustments: colorAdjustments,
        visualEffects: visualEffects,
        transform: transform,
        keyframes: keyframes,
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
    _commitProject(
      s.project.copyWith(videoClips: updated),
      recordUndo: recordUndo,
    );
  }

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
    ClipTransform? transform,
    List<TransformKeyframe>? keyframes,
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
        blendMode: blendMode,
        chromaKeyEnabled: chromaKeyEnabled,
        chromaKeyColorArgb: chromaKeyColorArgb,
        chromaKeySimilarity: chromaKeySimilarity,
        chromaKeyBlend: chromaKeyBlend,
        cornerRadiusRatio: cornerRadiusRatio,
        colorAdjustments: colorAdjustments,
        visualEffects: visualEffects,
        transform: transform,
        keyframes: keyframes,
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

  /// Imports a local `.cube` 3D LUT file, copies it into `<projectDir>/luts/`
  /// so the project remains 100% self-contained offline, and applies it to the
  /// selected Video or Overlay clip.
  Future<void> importCubeLutForClip({
    required String clipId,
    bool isOverlay = false,
    bool isAdjustment = false,
  }) async {
    final s = _state;
    if (s == null) return;

    String? pickedPath;
    try {
      pickedPath = await _picker.pickCubeLutFile();
    } catch (e) {
      _state = s.copyWith(errorMessage: 'Failed to open LUT picker: $e');
      notifyListeners();
      return;
    }
    if (pickedPath == null || pickedPath.trim().isEmpty) return;

    try {
      final srcFile = File(pickedPath);
      if (!await srcFile.exists()) {
        _state = _state?.copyWith(errorMessage: 'Selected .cube file not found.');
        notifyListeners();
        return;
      }
      final lutsDir = Directory(p.join(s.projectDir, 'luts'));
      await lutsDir.create(recursive: true);
      final rawName = p.basename(pickedPath);
      final cleanName = rawName
          .replaceAll(RegExp(r'''[<>:"/\\|?*';,\[\]]'''), '_')
          .trim();
      final shortId = _uuid.v4().substring(0, 8);
      final destPath = p.join(
        lutsDir.path,
        '${shortId}_${cleanName.isEmpty ? 'lut.cube' : cleanName}',
      );
      await srcFile.copy(destPath);
      await ColorAdjustments.preloadLutPreview(destPath);

      final current = _state;
      if (current == null || _disposed) return;
      if (isAdjustment) {
        final clip = current.project.adjustmentClipById(clipId);
        if (clip == null) return;
        updateAdjustmentClip(
          clipId,
          colorAdjustments: clip.colorAdjustments.copyWith(lutPath: destPath),
          recordUndo: true,
        );
      } else if (isOverlay) {
        final clip = current.project.overlayClipById(clipId);
        if (clip == null) return;
        updateOverlayClip(
          clipId,
          colorAdjustments: clip.colorAdjustments.copyWith(lutPath: destPath),
          recordUndo: true,
        );
      } else {
        final clip = current.project.videoClipById(clipId);
        if (clip == null) return;
        updateVideoClip(
          clipId,
          colorAdjustments: clip.colorAdjustments.copyWith(lutPath: destPath),
          recordUndo: true,
        );
      }
      _state = _state?.copyWith(
        statusMessage: 'Imported LUT: ${p.basename(pickedPath)}',
      );
      notifyListeners();
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Failed to import .cube LUT: $e');
      notifyListeners();
    }
  }

  void updateAudioClip(
    String clipId, {
    int? timelineStartMs,
    double? speed,
    double? volume,
    bool? isMuted,
    int? fadeInMs,
    int? fadeOutMs,
    bool? denoiseEnabled,
    bool? normalizeAudio,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.audioClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        timelineStartMs: timelineStartMs != null
            ? (timelineStartMs < 0 ? 0 : timelineStartMs)
            : c.timelineStartMs,
        speed: speed,
        volume: volume,
        isMuted: isMuted,
        fadeInMs: fadeInMs,
        fadeOutMs: fadeOutMs,
        denoiseEnabled: denoiseEnabled,
        normalizeAudio: normalizeAudio,
      );
    }).toList();
    _commitProject(
      s.project.copyWith(audioClips: updated),
      recordUndo: recordUndo,
    );
  }

  void updateTextClip(
    String clipId, {
    String? text,
    String? fontFamily,
    double? fontSizeRatio,
    int? textColorArgb,
    bool? hasBackgroundBox,
    int? boxColorArgb,
    double? boxOpacity,
    int? strokeColorArgb,
    double? strokeWidthRatio,
    bool? hasShadow,
    double? shadowOpacity,
    double? lineSpacing,
    double? letterSpacing,
    bool? isRtl,
    bool clearIsRtl = false,
    double? positionX,
    double? positionY,
    double? rotationDeg,
    OverlayTextAlign? alignment,
    bool? bold,
    int? timelineStartMs,
    int? durationMs,
    TextAnimationType? enterAnimation,
    TextAnimationType? exitAnimation,
    int? animationDurationMs,
    List<TransformKeyframe>? keyframes,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.textClips.map((c) {
      if (c.id != clipId) return c;
      return c.copyWith(
        text: text,
        fontFamily: fontFamily,
        fontSizeRatio: fontSizeRatio,
        textColorArgb: textColorArgb,
        hasBackgroundBox: hasBackgroundBox,
        boxColorArgb: boxColorArgb,
        boxOpacity: boxOpacity,
        strokeColorArgb: strokeColorArgb,
        strokeWidthRatio: strokeWidthRatio,
        hasShadow: hasShadow,
        shadowOpacity: shadowOpacity,
        lineSpacing: lineSpacing,
        letterSpacing: letterSpacing,
        isRtl: isRtl,
        clearIsRtl: clearIsRtl,
        positionX: positionX,
        positionY: positionY,
        rotationDeg: rotationDeg,
        alignment: alignment,
        bold: bold,
        enterAnimation: enterAnimation,
        exitAnimation: exitAnimation,
        animationDurationMs: animationDurationMs,
        keyframes: keyframes,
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
    _commitProject(
      s.project.copyWith(textClips: updated),
      recordUndo: recordUndo,
    );
  }

  /// Extracts a video clip's audio onto the Audio track and mutes the original.
  void detachAudioFromVideo(String videoClipId) {
    final s = _state;
    if (s == null) return;
    final res = TimelineOps.detachAudioFromVideoClip(
      project: s.project,
      videoClipId: videoClipId,
      newAudioClipId: _uuid.v4(),
    );
    if (res == null) {
      _state = s.copyWith(statusMessage: 'Selected clip has no audio stream.');
      notifyListeners();
      return;
    }
    _commitProject(res.project, selection: res.newSelection);
    _state = _state?.copyWith(statusMessage: 'Audio detached to Audio track.');
    notifyListeners();
  }

  /// Applies offline Auto Silence Remover kept speech segments to a Video or
  /// Audio clip in ONE single undoable transaction, rippling remaining segments
  /// cleanly with zero gaps.
  void applySilenceRemoval({
    required SelectedClipRef target,
    required List<TimeIntervalMs> keptSegments,
  }) {
    final s = _state;
    if (s == null || keptSegments.isEmpty) return;

    final tuples = keptSegments
        .map((seg) => (startMs: seg.startMs, endMs: seg.endMs))
        .toList(growable: false);

    final res = switch (target.track) {
      TrackKind.video => TimelineOps.applySilenceRemovalToVideoClip(
          project: s.project,
          clipId: target.clipId,
          keptSourceSegments: tuples,
          idGenerator: (_) => _uuid.v4(),
        ),
      TrackKind.audio => TimelineOps.applySilenceRemovalToAudioClip(
          project: s.project,
          clipId: target.clipId,
          keptSourceSegments: tuples,
          idGenerator: (_) => _uuid.v4(),
        ),
      _ => null,
    };

    if (res == null) return;
    _commitProject(
      res.project,
      recordUndo: true,
      selection: res.newSelection,
    );
    _state = _state?.copyWith(
      statusMessage:
          'Removed silence — kept ${tuples.length} ${tuples.length == 1 ? 'segment' : 'segments'}.',
    );
    notifyListeners();
  }

  /// Captures the exact preview frame at [playheadMs] as a local PNG and
  /// inserts a configurable still-image clip (default 3s) right at the playhead.
  Future<void> freezeFrameAtPlayhead(
    int playheadMs, {
    int durationMs = 3000,
  }) async {
    final s = _state;
    if (s == null) return;
    final frame = TimelineOps.resolveAt(s.project, playheadMs);
    final slot = frame.videoSlot;
    if (slot == null) {
      _state = s.copyWith(
        statusMessage: 'Move playhead onto a video or image clip to freeze.',
      );
      notifyListeners();
      return;
    }
    final asset = s.project.assetById(slot.clip.assetId);
    if (asset == null || asset.isMissing) {
      _state = s.copyWith(errorMessage: 'Source media is missing on disk.');
      notifyListeners();
      return;
    }

    try {
      MediaAsset freezeAsset;
      if (asset.type == MediaAssetType.image) {
        freezeAsset = asset;
      } else {
        final useRev = slot.clip.hasValidReversedCache &&
            File(slot.clip.reversedCachePath!).existsSync();
        final srcPath = useRev ? slot.clip.reversedCachePath! : asset.path;
        final rawSeek = frame.videoSourceTimeMs ?? slot.clip.sourceInMs;
        final seekMs = useRev
            ? (rawSeek - slot.clip.sourceInMs)
                .clamp(0, slot.clip.sourceDurationMs)
            : (slot.clip.isReversed
                ? (slot.clip.sourceOutMs - (rawSeek - slot.clip.sourceInMs))
                    .clamp(slot.clip.sourceInMs, slot.clip.sourceOutMs)
                : rawSeek);
        final mediaDir = Directory(p.join(s.projectDir, 'media'));
        await mediaDir.create(recursive: true);
        final outPath = p.join(
          mediaDir.path,
          'freeze_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await _ffmpeg.extractFullFramePng(
          sourcePath: srcPath,
          outputPath: outPath,
          isImage: false,
          seekMs: seekMs,
        );
        freezeAsset = await _ffmpeg.probeAsset(
          assetId: _uuid.v4(),
          filePath: outPath,
        );
      }

      final current = _state;
      if (current == null || _disposed) return;
      final res = TimelineOps.insertFreezeFrame(
        project: current.project,
        freezeAsset: freezeAsset,
        playheadMs: playheadMs,
        freezeClipId: _uuid.v4(),
        rightSplitClipId: _uuid.v4(),
        durationMs: durationMs,
      );

      final thumbs =
          Map<String, List<String>>.from(current.thumbnailsByAssetId);
      thumbs[freezeAsset.id] = <String>[freezeAsset.path];
      _state = current.copyWith(thumbnailsByAssetId: thumbs);
      _commitProject(res.project, selection: res.newSelection);
      _state = _state?.copyWith(
        statusMessage: 'Inserted ${(durationMs / 1000).toStringAsFixed(1)}s freeze frame.',
      );
      notifyListeners();
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Freeze frame failed: $e');
      notifyListeners();
    }
  }

  /// Exports the active frame at [playheadMs] as a high-res PNG snapshot to a
  /// user-selected local folder.
  Future<void> saveSnapshotAtPlayhead(int playheadMs) async {
    final s = _state;
    if (s == null) return;
    final frame = TimelineOps.resolveAt(s.project, playheadMs);
    final slot = frame.videoSlot;
    if (slot == null) {
      _state = s.copyWith(
        statusMessage: 'Move playhead onto a video or image clip first.',
      );
      notifyListeners();
      return;
    }
    final asset = s.project.assetById(slot.clip.assetId);
    if (asset == null || asset.isMissing) {
      _state = s.copyWith(errorMessage: 'Source media is missing on disk.');
      notifyListeners();
      return;
    }

    try {
      final safeName = s.project.name
          .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
          .trim();
      final fileName =
          '${safeName.isEmpty ? 'cutkel' : safeName}_frame_${playheadMs}ms.png';
      String outPath;
      if (Platform.isAndroid) {
        final exportDir = Directory(_cache.stagedExportsDir(s.projectDir));
        await exportDir.create(recursive: true);
        outPath = p.join(exportDir.path, fileName);
      } else {
        final dir = await _picker.pickExportDirectory();
        if (dir == null) return;
        outPath = p.join(dir, fileName);
      }

      final useRev = slot.clip.hasValidReversedCache &&
          File(slot.clip.reversedCachePath!).existsSync();
      final srcPath = useRev ? slot.clip.reversedCachePath! : asset.path;
      final rawSeek = frame.videoSourceTimeMs ?? slot.clip.sourceInMs;
      final seekMs = useRev
          ? (rawSeek - slot.clip.sourceInMs)
              .clamp(0, slot.clip.sourceDurationMs)
          : (slot.clip.isReversed
              ? (slot.clip.sourceOutMs - (rawSeek - slot.clip.sourceInMs))
                  .clamp(slot.clip.sourceInMs, slot.clip.sourceOutMs)
              : rawSeek);

      final vfParts = <String>[
        if (!slot.clip.colorAdjustments.isNeutral)
          slot.clip.colorAdjustments.toFfmpegFilter(),
        if (!slot.clip.transform.isIdentity) slot.clip.transform.toFfmpegFilter(),
      ].where((x) => x.isNotEmpty).join(',');

      await _ffmpeg.extractFullFramePng(
        sourcePath: srcPath,
        outputPath: outPath,
        isImage: asset.type == MediaAssetType.image,
        seekMs: seekMs,
        vfFilter: vfParts.isEmpty ? null : vfParts,
      );

      if (Platform.isAndroid) {
        final savedUri = await _picker.saveFileToDevice(
          sourcePath: outPath,
          fileName: fileName,
          mimeType: 'image/png',
          dialogTitle: 'Save Snapshot',
        );
        _state = _state?.copyWith(
          statusMessage: savedUri != null
              ? 'Saved $fileName to device.'
              : 'Snapshot ready — tap Share to save or send.',
          pendingSharePath: outPath,
        );
      } else {
        _state = _state?.copyWith(statusMessage: 'Saved snapshot to $outPath');
      }
      notifyListeners();
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Snapshot export failed: $e');
      notifyListeners();
    }
  }

  /// Toggles video + audio reversal on a Video clip, generating a cached MP4
  /// via FFmpeg in the background so playback stays fast and smooth.
  Future<void> toggleReverseVideoClip(String clipId) async {
    final s = _state;
    if (s == null) return;
    final clip = s.project.videoClipById(clipId);
    if (clip == null) return;
    final asset = s.project.assetById(clip.assetId);
    if (asset == null || asset.type != MediaAssetType.video || asset.isMissing) {
      _state = s.copyWith(
        statusMessage: 'Reverse is available for local video clips.',
      );
      notifyListeners();
      return;
    }

    if (clip.isReversed) {
      final updated = s.project.videoClips
          .map((c) => c.id == clipId ? c.copyWith(isReversed: false) : c)
          .toList();
      _commitProject(s.project.copyWith(videoClips: updated));
      return;
    }

    // Check if an exact reversed cache already exists.
    final cachePath = _cache.reversedClipPath(
      s.projectDir,
      asset.id,
      clip.sourceInMs,
      clip.sourceOutMs,
    );
    if (File(cachePath).existsSync()) {
      final updated = s.project.videoClips.map((c) {
        if (c.id != clipId) return c;
        return c.copyWith(
          isReversed: true,
          reversedCachePath: cachePath,
          reversedInMs: clip.sourceInMs,
          reversedOutMs: clip.sourceOutMs,
        );
      }).toList();
      _commitProject(s.project.copyWith(videoClips: updated));
      return;
    }

    final busy = Set<String>.from(s.reversingClipIds)..add(clipId);
    _state = s.copyWith(reversingClipIds: busy, clearError: true);
    notifyListeners();

    try {
      final savedPath = await _ffmpeg.renderReversedClip(
        sourcePath: asset.path,
        outputPath: cachePath,
        sourceInMs: clip.sourceInMs,
        sourceOutMs: clip.sourceOutMs,
        hasAudio: asset.hasAudio,
      );
      final current = _state;
      if (current == null || _disposed) return;
      final doneBusy = Set<String>.from(current.reversingClipIds)..remove(clipId);
      final updated = current.project.videoClips.map((c) {
        if (c.id != clipId) return c;
        return c.copyWith(
          isReversed: true,
          reversedCachePath: savedPath,
          reversedInMs: c.sourceInMs,
          reversedOutMs: c.sourceOutMs,
        );
      }).toList();
      _state = current.copyWith(reversingClipIds: doneBusy);
      _commitProject(current.project.copyWith(videoClips: updated));
      _state = _state?.copyWith(statusMessage: 'Clip reversed cleanly.');
      notifyListeners();
    } catch (e) {
      final current = _state;
      if (current == null || _disposed) return;
      final doneBusy = Set<String>.from(current.reversingClipIds)..remove(clipId);
      _state = current.copyWith(
        reversingClipIds: doneBusy,
        errorMessage: 'Reverse failed: $e',
      );
      notifyListeners();
    }
  }

  /// Ensures every reversed video clip in the active project has an up-to-date
  /// reversed cache file matching its current `[sourceInMs, sourceOutMs]` range.
  Future<void> _ensureReversedCachesForProject() async {
    final s = _state;
    if (s == null || _disposed) return;

    final staleClips = s.project.videoClips.where((clip) {
      if (!clip.isReversed) return false;
      if (s.reversingClipIds.contains(clip.id)) return false;
      final asset = s.project.assetById(clip.assetId);
      if (asset == null ||
          asset.type != MediaAssetType.video ||
          asset.isMissing) {
        return false;
      }
      return !clip.hasValidReversedCache ||
          !File(clip.reversedCachePath!).existsSync();
    }).toList();

    for (final clip in staleClips) {
      if (_disposed) return;
      final curState = _state;
      if (curState == null) return;
      final latestClip = curState.project.videoClipById(clip.id);
      if (latestClip == null || !latestClip.isReversed) continue;
      final asset = curState.project.assetById(latestClip.assetId);
      if (asset == null || asset.isMissing) continue;

      final targetIn = latestClip.sourceInMs;
      final targetOut = latestClip.sourceOutMs;
      final cachePath = _cache.reversedClipPath(
        curState.projectDir,
        asset.id,
        targetIn,
        targetOut,
      );

      if (File(cachePath).existsSync()) {
        final patched = curState.project.videoClips.map((c) {
          if (c.id != latestClip.id ||
              c.sourceInMs != targetIn ||
              c.sourceOutMs != targetOut) {
            return c;
          }
          return c.copyWith(
            reversedCachePath: cachePath,
            reversedInMs: targetIn,
            reversedOutMs: targetOut,
          );
        }).toList();
        _commitProject(
          curState.project.copyWith(videoClips: patched),
          recordUndo: false,
        );
        continue;
      }

      final busy = Set<String>.from(curState.reversingClipIds)
        ..add(latestClip.id);
      _state = curState.copyWith(reversingClipIds: busy);
      notifyListeners();

      try {
        final savedPath = await _ffmpeg.renderReversedClip(
          sourcePath: asset.path,
          outputPath: cachePath,
          sourceInMs: targetIn,
          sourceOutMs: targetOut,
          hasAudio: asset.hasAudio,
        );
        final after = _state;
        if (after == null || _disposed) return;
        final doneBusy = Set<String>.from(after.reversingClipIds)
          ..remove(latestClip.id);
        final patched = after.project.videoClips.map((c) {
          if (c.id != latestClip.id ||
              c.sourceInMs != targetIn ||
              c.sourceOutMs != targetOut) {
            return c;
          }
          return c.copyWith(
            reversedCachePath: savedPath,
            reversedInMs: targetIn,
            reversedOutMs: targetOut,
          );
        }).toList();
        _state = after.copyWith(reversingClipIds: doneBusy);
        _commitProject(
          after.project.copyWith(videoClips: patched),
          recordUndo: false,
        );
      } catch (e) {
        final after = _state;
        if (after == null || _disposed) return;
        final doneBusy = Set<String>.from(after.reversingClipIds)
          ..remove(latestClip.id);
        _state = after.copyWith(reversingClipIds: doneBusy);
        notifyListeners();
        _logger.warn('ReverseCache', 'Background reverse regen failed: $e');
      }
    }
  }

  /// Probes and imports a locally recorded voiceover `.wav` onto the Audio track.
  Future<void> importRecordedVoiceover(
    String filePath, {
    required int timelineStartMs,
  }) =>
      _importGeneratedAudioFile(
        filePath,
        timelineStartMs: timelineStartMs,
        successMessage: 'Voiceover added to Audio track.',
        errorPrefix: 'Failed to add voiceover',
      );

  /// Probes and imports an offline-synthesized male TTS `.wav` onto the Audio
  /// track aligned to [timelineStartMs].
  Future<void> importGeneratedTtsAudio(
    String filePath, {
    required int timelineStartMs,
    String? voiceName,
  }) =>
      _importGeneratedAudioFile(
        filePath,
        timelineStartMs: timelineStartMs,
        successMessage: voiceName != null && voiceName.isNotEmpty
            ? '$voiceName speech added to Audio track.'
            : 'Speech added to Audio track.',
        errorPrefix: 'Failed to add generated speech',
      );

  Future<void> _importGeneratedAudioFile(
    String filePath, {
    required int timelineStartMs,
    required String successMessage,
    required String errorPrefix,
  }) async {
    final s = _state;
    if (s == null) return;
    try {
      final asset = await _ffmpeg.probeAsset(
        assetId: _uuid.v4(),
        filePath: filePath,
      );
      final clipId = _uuid.v4();
      final clip = AudioClip(
        id: clipId,
        assetId: asset.id,
        timelineStartMs: timelineStartMs < 0 ? 0 : timelineStartMs,
        sourceInMs: 0,
        sourceOutMs: asset.durationMs,
      );
      final current = _state;
      if (current == null || _disposed) return;
      _commitProject(
        current.project.copyWith(
          assets: <MediaAsset>[...current.project.assets, asset],
          audioClips: <AudioClip>[...current.project.audioClips, clip],
        ),
        selection: SelectedClipRef(track: TrackKind.audio, clipId: clipId),
      );
      unawaited(_extractAssetCache(asset, generateCover: false));
      _state = _state?.copyWith(statusMessage: successMessage);
      notifyListeners();
    } catch (e) {
      _state = _state?.copyWith(errorMessage: '$errorPrefix: $e');
      notifyListeners();
    }
  }

  /// Imports a local `.ttf` / `.otf` font into Cutkel's shared fonts folder.
  Future<InstalledFont?> importCustomFont() async {
    try {
      final path = await _picker.pickFontFile();
      if (path == null) return null;
      final font = await _fontManager.importFont(path);
      _state = _state?.copyWith(
        statusMessage: 'Imported font "${font.familyName}".',
      );
      notifyListeners();
      return font;
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Font import failed: $e');
      notifyListeners();
      return null;
    }
  }

  void addSubtitleEntry({required int atMs, String text = 'Subtitle'}) {
    final s = _state;
    if (s == null) return;
    final id = _uuid.v4();
    final start = atMs < 0 ? 0 : atMs;
    final entry = SubtitleEntry(
      id: id,
      startMs: start,
      endMs: start + 2500,
      text: text,
    );
    final updated = <SubtitleEntry>[...s.project.subtitles, entry]
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    _commitProject(
      s.project.copyWith(subtitles: updated),
      selection: SelectedClipRef(track: TrackKind.subtitle, clipId: id),
    );
  }

  void updateSubtitleEntry(
    String subId, {
    int? startMs,
    int? endMs,
    String? text,
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = s.project.subtitles.map((sub) {
      if (sub.id != subId) return sub;
      return sub.copyWith(startMs: startMs, endMs: endMs, text: text);
    }).toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    _commitProject(
      s.project.copyWith(subtitles: updated),
      recordUndo: recordUndo,
    );
  }

  void trimSubtitleEntry(
    String subId, {
    int? newStartMs,
    int? newEndMs,
    bool recordUndo = false,
  }) {
    final s = _state;
    if (s == null) return;
    final updated = TimelineOps.trimSubtitle(
      project: s.project,
      subId: subId,
      newStartMs: newStartMs,
      newEndMs: newEndMs,
    );
    _commitProject(updated, recordUndo: recordUndo);
    if (recordUndo) {
      unawaited(_ensureReversedCachesForProject());
    }
  }

  void updateSubtitleStyle(
    SubtitleStyle style, {
    bool recordUndo = true,
  }) {
    final s = _state;
    if (s == null) return;
    _commitProject(
      s.project.copyWith(subtitleStyle: style),
      recordUndo: recordUndo,
    );
  }

  Future<void> importSrtFile() async {
    final s = _state;
    if (s == null) return;
    try {
      final path = await _picker.pickSrtFile();
      if (path == null) return;
      final raw = await File(path).readAsString();
      final parsed = SrtCodec.parse(raw, idGenerator: _uuid.v4);
      if (parsed.isEmpty) {
        _state = s.copyWith(errorMessage: 'No valid subtitle entries found in .srt file.');
        notifyListeners();
        return;
      }
      _commitProject(
        s.project.copyWith(subtitles: parsed),
        selection: SelectedClipRef(
          track: TrackKind.subtitle,
          clipId: parsed.first.id,
        ),
      );
      _state = _state?.copyWith(
        statusMessage: 'Imported ${parsed.length} subtitles.',
      );
      notifyListeners();
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Failed to import .srt: $e');
      notifyListeners();
    }
  }

  Future<void> exportSrtFile() async {
    final s = _state;
    if (s == null || s.project.subtitles.isEmpty) {
      _state = s?.copyWith(statusMessage: 'Add subtitles before exporting .srt.');
      notifyListeners();
      return;
    }
    try {
      final safeName = s.project.name
          .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
          .trim();
      final fileName =
          '${safeName.isEmpty ? 'cutkel_subtitles' : safeName}.srt';
      final content = SrtCodec.serialize(s.project.subtitles);

      if (Platform.isAndroid) {
        final exportDir = Directory(_cache.stagedExportsDir(s.projectDir));
        await exportDir.create(recursive: true);
        final outPath = p.join(exportDir.path, fileName);
        await File(outPath).writeAsString(content, flush: true);
        final savedUri = await _picker.saveFileToDevice(
          sourcePath: outPath,
          fileName: fileName,
          mimeType: 'application/x-subrip',
          dialogTitle: 'Save Subtitles (.srt)',
        );
        _state = _state?.copyWith(
          statusMessage: savedUri != null
              ? 'Saved $fileName to device.'
              : 'Subtitles ready — tap Share to save or send.',
          pendingSharePath: outPath,
        );
      } else {
        final dir = await _picker.pickExportDirectory();
        if (dir == null) return;
        final outPath = p.join(dir, fileName);
        await File(outPath).writeAsString(content, flush: true);
        _state = _state?.copyWith(statusMessage: 'Exported .srt to $outPath');
      }
      notifyListeners();
    } catch (e) {
      _state = _state?.copyWith(errorMessage: 'Failed to export .srt: $e');
      notifyListeners();
    }
  }

  /// Adds or updates a transform/opacity keyframe on the selected clip at the
  /// current [playheadMs].
  void upsertKeyframeAtPlayhead(int playheadMs, {SelectedClipRef? target}) {
    final s = _state;
    final sel = target ?? s?.selection;
    if (s == null || sel == null) return;

    if (sel.track == TrackKind.video) {
      final slots = TimelineOps.computeVideoSlots(s.project.videoClips);
      final slotIdx = slots.indexWhere((sl) => sl.clip.id == sel.clipId);
      if (slotIdx < 0) return;
      final slot = slots[slotIdx];
      final localMs =
          (playheadMs - slot.timelineStartMs).clamp(0, slot.timelineDurationMs);
      final ev = KeyframeEvaluator.evaluate(slot.clip.keyframes, localMs);
      final nextKfs = KeyframeEvaluator.upsert(
        slot.clip.keyframes,
        TransformKeyframe(
          id: _uuid.v4(),
          timeOffsetMs: localMs,
          scale: ev.scale,
          positionX: ev.positionX,
          positionY: ev.positionY,
          rotationDeg: ev.rotationDeg,
          opacity: ev.opacity,
        ),
      );
      updateVideoClip(slot.clip.id, keyframes: nextKfs);
    } else if (sel.track == TrackKind.overlay) {
      final clip = s.project.overlayClipById(sel.clipId);
      if (clip == null) return;
      final localMs =
          (playheadMs - clip.timelineStartMs).clamp(0, clip.timelineDurationMs);
      final ev = KeyframeEvaluator.evaluate(
        clip.keyframes,
        localMs,
        fallback: EvaluatedTransform(
          scale: 1.0,
          positionX: clip.positionX,
          positionY: clip.positionY,
          opacity: clip.opacity,
        ),
      );
      final nextKfs = KeyframeEvaluator.upsert(
        clip.keyframes,
        TransformKeyframe(
          id: _uuid.v4(),
          timeOffsetMs: localMs,
          scale: ev.scale,
          positionX: ev.positionX,
          positionY: ev.positionY,
          rotationDeg: ev.rotationDeg,
          opacity: ev.opacity,
        ),
      );
      updateOverlayClip(clip.id, keyframes: nextKfs);
    } else if (sel.track == TrackKind.text) {
      final clip = s.project.textClipById(sel.clipId);
      if (clip == null) return;
      final localMs =
          (playheadMs - clip.timelineStartMs).clamp(0, clip.durationMs);
      final ev = KeyframeEvaluator.evaluate(
        clip.keyframes,
        localMs,
        fallback: EvaluatedTransform(
          scale: 1.0,
          positionX: clip.positionX,
          positionY: clip.positionY,
          rotationDeg: clip.rotationDeg,
          opacity: 1.0,
        ),
      );
      final nextKfs = KeyframeEvaluator.upsert(
        clip.keyframes,
        TransformKeyframe(
          id: _uuid.v4(),
          timeOffsetMs: localMs,
          scale: ev.scale,
          positionX: ev.positionX,
          positionY: ev.positionY,
          rotationDeg: ev.rotationDeg,
          opacity: ev.opacity,
        ),
      );
      updateTextClip(clip.id, keyframes: nextKfs);
    }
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
    _isDirty = true;
    _state = s.copyWith(
      project: previous,
      canUndo: _undoStack.canUndo,
      canRedo: _undoStack.canRedo,
      clearSelection: true,
    );
    notifyListeners();
    _scheduleSave();
    unawaited(_ensureReversedCachesForProject());
  }

  void redo() {
    final s = _state;
    if (s == null || !_undoStack.canRedo) return;
    final next = _undoStack.redo(s.project);
    if (next == null) return;
    _isDirty = true;
    _state = s.copyWith(
      project: next,
      canUndo: _undoStack.canUndo,
      canRedo: _undoStack.canRedo,
      clearSelection: true,
    );
    notifyListeners();
    _scheduleSave();
    unawaited(_ensureReversedCachesForProject());
  }

  /// Toggles 540p Proxy Editing Mode for smooth 4K preview playback and
  /// persists the preference to `settings.json`. Export ALWAYS renders from
  /// original full-resolution assets regardless of this toggle.
  Future<void> toggleProxyMode() async {
    final s = _state;
    if (s == null || _disposed) return;
    await setProxyMode(!s.proxyModeEnabled);
  }

  Future<void> setProxyMode(bool enabled) async {
    final s = _state;
    if (s == null || _disposed) return;

    _state = s.copyWith(proxyModeEnabled: enabled);
    notifyListeners();

    try {
      final current = await _repo.loadSettings();
      _autoGenerateHighResProxies = current.autoGenerateHighResProxies;
      if (current.proxyModeEnabled != enabled) {
        await _repo.saveSettings(current.copyWith(proxyModeEnabled: enabled));
      }
    } catch (_) {
      // Non-fatal settings persistence failure.
    }

    if (enabled) {
      final ready = await _proxyService.listReadyProxies(
        s.projectDir,
        s.project.assets,
      );
      if (_disposed || _state == null) return;
      _state = _state!.copyWith(proxyPathsByAssetId: ready);
      notifyListeners();
      unawaited(_ensureProxiesForAssets(_state!.project.assets));
    } else {
      _proxyCancelToken?.cancel();
      _proxyCancelToken = null;
      if (!_disposed && _state != null) {
        _state = _state!.copyWith(
          proxyGeneratingDone: 0,
          proxyGeneratingTotal: 0,
        );
        notifyListeners();
      }
    }
  }

  /// Syncs Proxy Mode settings if toggled while visiting Settings from Editor.
  Future<void> syncProxySettingsFromDisk() async {
    final s = _state;
    if (s == null || _disposed) return;
    try {
      final settings = await _repo.loadSettings();
      _autoGenerateHighResProxies = settings.autoGenerateHighResProxies;
      if (settings.proxyModeEnabled != s.proxyModeEnabled) {
        await setProxyMode(settings.proxyModeEnabled);
      } else if (settings.proxyModeEnabled) {
        final ready = await _proxyService.listReadyProxies(
          s.projectDir,
          s.project.assets,
        );
        if (!_disposed && _state != null) {
          _state = _state!.copyWith(proxyPathsByAssetId: ready);
          notifyListeners();
          unawaited(_ensureProxiesForAssets(_state!.project.assets));
        }
      }
    } catch (_) {}
  }

  Future<void> _ensureProxiesForAssets(Iterable<MediaAsset> assets) async {
    final s = _state;
    if (s == null || _disposed) return;

    final pending = <MediaAsset>[];
    for (final asset in assets) {
      if (asset.type != MediaAssetType.video || asset.isMissing) continue;
      if (!File(asset.path).existsSync()) continue;
      if (await _proxyService.hasReadyProxy(s.projectDir, asset.id)) {
        final path = _proxyService.proxyPathFor(s.projectDir, asset.id);
        if (_state != null && _state!.proxyPathsByAssetId[asset.id] != path) {
          final nextMap = Map<String, String>.from(_state!.proxyPathsByAssetId);
          nextMap[asset.id] = path;
          _state = _state!.copyWith(proxyPathsByAssetId: nextMap);
          notifyListeners();
        }
        continue;
      }
      pending.add(asset);
    }

    if (pending.isEmpty || _disposed || _state == null) return;

    _proxyCancelToken?.cancel();
    final token = FfmpegCancelToken();
    _proxyCancelToken = token;

    _state = _state!.copyWith(
      proxyGeneratingDone: 0,
      proxyGeneratingTotal: pending.length,
    );
    notifyListeners();

    var done = 0;
    for (final asset in pending) {
      if (_disposed || token.isCancelled) break;
      try {
        final proxyPath = await _proxyService.generateProxy(
          projectDir: s.projectDir,
          asset: asset,
          cancelToken: token,
        );
        done++;
        if (_disposed || token.isCancelled || _state == null) break;
        final nextMap = Map<String, String>.from(_state!.proxyPathsByAssetId);
        nextMap[asset.id] = proxyPath;
        _state = _state!.copyWith(
          proxyPathsByAssetId: nextMap,
          proxyGeneratingDone: done,
          proxyGeneratingTotal: done >= pending.length ? 0 : pending.length,
        );
        notifyListeners();
      } on CutkelException catch (e) {
        if (e.code == CutkelErrorCode.ffmpegCancelled) break;
        done++;
        _logger.warn('Proxy', 'Proxy generation skipped for ${asset.displayName}: ${e.message}');
      } catch (e) {
        done++;
        _logger.warn('Proxy', 'Proxy generation failed for ${asset.displayName}: $e');
      }
    }

    if (!_disposed && _state != null) {
      _state = _state!.copyWith(
        proxyGeneratingDone: 0,
        proxyGeneratingTotal: 0,
      );
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _proxyCancelToken?.cancel();
    ColorAdjustments.removeLutCacheListener(_onLutCacheUpdated);
    _saveDebounce?.cancel();
    _periodicAutoSave?.cancel();
    super.dispose();
  }
}
