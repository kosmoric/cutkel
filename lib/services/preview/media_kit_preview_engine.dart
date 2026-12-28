import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/logging/local_logger.dart';
import '../../domain/models/canvas_background.dart';
import '../../domain/models/clip_transform.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/project.dart';
import '../../domain/models/transform_keyframe.dart';
import '../../domain/timeline/timeline_ops.dart';
import 'preview_engine.dart';

class _VideoSlotPlayer {
  _VideoSlotPlayer(this.index)
      : player = Player(
          configuration: const PlayerConfiguration(
            title: 'Cutkel Preview',
            vo: 'gpu',
          ),
        ) {
    controller = VideoController(player);
  }

  final int index;
  final Player player;
  late final VideoController controller;

  String? loadedClipId;
  String? loadedPath;
  bool configured = false;
  String _lastAf = '';

  Future<void> ensureConfigured() async {
    if (configured) return;
    configured = true;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('volume-max', '200');
      await platform.setProperty('keep-open', 'yes');
    }
  }

  Future<void> applyAudioDsp({
    required bool denoiseEnabled,
    required bool normalizeAudio,
  }) async {
    await ensureConfigured();
    final af = MediaKitPreviewEngine.buildPreviewAudioFilter(
      denoiseEnabled: denoiseEnabled,
      normalizeAudio: normalizeAudio,
    );
    if (af == _lastAf) return;
    _lastAf = af;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('af', af);
    }
  }

  Future<void> applyVolume(double effectiveVolume) async {
    await ensureConfigured();
    final clamped = (effectiveVolume * 100.0).clamp(0.0, 200.0);
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('volume', clamped.toStringAsFixed(1));
    } else {
      await player.setVolume(clamped.clamp(0.0, 100.0));
    }
  }

  Future<void> openIfNeeded(String clipId, String path) async {
    if (loadedClipId == clipId && loadedPath == path) return;
    await ensureConfigured();
    loadedClipId = clipId;
    loadedPath = path;
    await player.open(Media(path), play: false);
  }

  Future<void> dispose() async {
    await player.dispose();
  }
}

class _OverlayVideoPlayer {
  _OverlayVideoPlayer(this.clipId)
      : player = Player(
          configuration: const PlayerConfiguration(
            title: 'Cutkel Overlay Preview',
            vo: 'gpu',
          ),
        ) {
    controller = VideoController(player);
  }

  final String clipId;
  final Player player;
  late final VideoController controller;
  String? loadedPath;
  bool configured = false;

  Future<void> ensureConfigured() async {
    if (configured) return;
    configured = true;
    await player.setVolume(0.0);
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('keep-open', 'yes');
      await platform.setProperty('aid', 'no');
    }
  }

  Future<void> dispose() async {
    await player.dispose();
  }
}

class _AudioTrackPlayer {
  _AudioTrackPlayer(this.clipId)
      : player = Player(
          configuration: const PlayerConfiguration(
            title: 'Cutkel Audio Preview',
          ),
        );

  final String clipId;
  final Player player;
  String? loadedPath;
  bool configured = false;
  String _lastAf = '';

  Future<void> ensureConfigured() async {
    if (configured) return;
    configured = true;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('vid', 'no');
      await platform.setProperty('vo', 'null');
      await platform.setProperty('volume-max', '200');
    }
  }

  Future<void> applyAudioDsp({
    required bool denoiseEnabled,
    required bool normalizeAudio,
  }) async {
    await ensureConfigured();
    final af = MediaKitPreviewEngine.buildPreviewAudioFilter(
      denoiseEnabled: denoiseEnabled,
      normalizeAudio: normalizeAudio,
    );
    if (af == _lastAf) return;
    _lastAf = af;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('af', af);
    }
  }

  Future<void> applyVolume(double effectiveVolume) async {
    await ensureConfigured();
    final clamped = (effectiveVolume * 100.0).clamp(0.0, 200.0);
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('volume', clamped.toStringAsFixed(1));
    } else {
      await player.setVolume(clamped.clamp(0.0, 100.0));
    }
  }

  Future<void> dispose() async {
    await player.dispose();
  }
}

class _NormalizedCropClipper extends CustomClipper<Rect> {
  const _NormalizedCropClipper(this.transform);

  final ClipTransform transform;

  @override
  Rect getClip(Size size) {
    final left = size.width * transform.cropLeft;
    final top = size.height * transform.cropTop;
    final right = size.width * (1.0 - transform.cropRight);
    final bottom = size.height * (1.0 - transform.cropBottom);
    return Rect.fromLTRB(
      left,
      top,
      right > left ? right : left + 1,
      bottom > top ? bottom : top + 1,
    );
  }

  @override
  bool shouldReclip(covariant _NormalizedCropClipper oldClipper) =>
      oldClipper.transform != transform;
}

/// Cross-platform real-time preview engine built on `media_kit` (`libmpv`).
/// Supports A/B ping-pong video slots, canvas background modes (black / white
/// / blurred), crop/flip/rotate, color grading, keyframe transform/opacity
/// animation, transitions, muted PiP overlays, and audio up to 200% volume.
class MediaKitPreviewEngine implements PreviewEngine {
  MediaKitPreviewEngine({LocalLogger? logger})
      : _logger = logger ?? LocalLogger();

  /// Effective playable timeline duration (supports audio-only projects where
  /// `videoClips` is empty so users can still scrub & preview Audio/TTS tracks).
  static int effectiveDurationMs(CutkelProject project) =>
      math.max(project.videoDurationMs, project.timelineExtentMs);

  /// Resolves the local file path used for **live preview only**.
  /// Priority:
  /// 1. Valid reversed clip cache (when reversed playback is active)
  /// 2. Ready 540p editing proxy (when [proxyModeEnabled] is ON and proxy exists)
  /// 3. Original full-resolution `asset.path`
  ///
  /// Export (`FfmpegFiltergraphBuilder` / `ExportDialog`) NEVER calls this
  /// helper and ALWAYS renders from original `asset.path`.
  static String resolvePreviewMediaPath({
    required MediaAsset asset,
    required bool proxyModeEnabled,
    required Map<String, String> proxyPathsByAssetId,
    String? reversedCachePath,
    bool useReversedCache = false,
  }) {
    if (useReversedCache &&
        reversedCachePath != null &&
        reversedCachePath.isNotEmpty) {
      return reversedCachePath;
    }
    if (proxyModeEnabled && asset.type == MediaAssetType.video) {
      final proxyPath = proxyPathsByAssetId[asset.id];
      if (proxyPath != null &&
          proxyPath.isNotEmpty &&
          File(proxyPath).existsSync()) {
        return proxyPath;
      }
    }
    return asset.path;
  }

  /// Builds the libmpv `af` filter chain matching FFmpeg Export's Audio DSP
  /// (`denoiseEnabled` -> `highpass=f=80,afftdn=nf=-25`,
  /// `normalizeAudio` -> `dynaudnorm=f=150:g=15`).
  static String buildPreviewAudioFilter({
    required bool denoiseEnabled,
    required bool normalizeAudio,
  }) {
    final parts = <String>[];
    if (denoiseEnabled) {
      parts.add('lavfi=[highpass=f=80,afftdn=nf=-25]');
    }
    if (normalizeAudio) {
      parts.add('lavfi=[dynaudnorm=f=150:g=15]');
    }
    return parts.join(',');
  }

  final LocalLogger _logger;

  @override
  final ValueNotifier<int> playheadMs = ValueNotifier<int>(0);

  @override
  final ValueNotifier<bool> isPlaying = ValueNotifier<bool>(false);

  @override
  final ValueNotifier<PreviewVisualState> visualState =
      ValueNotifier<PreviewVisualState>(const PreviewVisualState());

  final List<_VideoSlotPlayer> _videoSlots = <_VideoSlotPlayer>[];
  final Map<String, _OverlayVideoPlayer> _overlayPool =
      <String, _OverlayVideoPlayer>{};
  final Map<String, _AudioTrackPlayer> _audioPool =
      <String, _AudioTrackPlayer>{};

  CutkelProject? _project;
  Ticker? _ticker;
  Duration _lastTickElapsed = Duration.zero;
  Timer? _scrubCoalesceTimer;
  int? _pendingScrubMs;
  bool _previewMuted = false;
  bool _proxyModeEnabled = false;
  Map<String, String> _proxyPathsByAssetId = const <String, String>{};
  bool _disposed = false;
  bool _isSyncing = false;
  int? _queuedSyncMs;
  bool _queuedForceSeek = false;
  bool _queuedAllowPlay = false;
  int _activeSlotIdx = 0;
  String? _preloadedNextClipId;

  @override
  bool get previewMuted => _previewMuted;

  void _ensureVideoSlots() {
    if (_videoSlots.isNotEmpty) return;
    _videoSlots.add(_VideoSlotPlayer(0));
    _videoSlots.add(_VideoSlotPlayer(1));
  }

  @override
  void attachTicker(TickerProvider vsync) {
    _ticker?.dispose();
    _ticker = vsync.createTicker(_onTick);
  }

  @override
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain}) {
    _ensureVideoSlots();
    return ValueListenableBuilder<PreviewVisualState>(
      valueListenable: visualState,
      builder: (context, state, _) {
        final showImage = state.imagePath != null;

        // Background layer matching project CanvasBackgroundMode.
        Widget backgroundLayer;
        switch (state.canvasBackground) {
          case CanvasBackgroundMode.solidBlack:
            backgroundLayer = const ColoredBox(color: Color(0xFF000000));
          case CanvasBackgroundMode.solidWhite:
            backgroundLayer = const ColoredBox(color: Color(0xFFFFFFFF));
          case CanvasBackgroundMode.blurredVideo:
            backgroundLayer = state.hasContent && !state.isMissingMedia
                ? ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Transform.scale(
                      scale: 1.15,
                      child: showImage
                          ? Image.file(
                              File(state.imagePath!),
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) =>
                                  const ColoredBox(color: Color(0xFF000000)),
                            )
                          : Video(
                              controller:
                                  _videoSlots[state.activeSlotIndex].controller,
                              fit: BoxFit.cover,
                              controls: NoVideoControls,
                              wakelock: false,
                              fill: const Color(0xFF000000),
                            ),
                    ),
                  )
                : const ColoredBox(color: Color(0xFF000000));
        }

        // Foreground media layer.
        Widget fg = Stack(
          fit: StackFit.expand,
          children: <Widget>[
            for (final slot in _videoSlots)
              Offstage(
                offstage: showImage ||
                    !state.hasContent ||
                    state.isMissingMedia ||
                    state.activeSlotIndex != slot.index,
                child: Video(
                  controller: slot.controller,
                  fit: fit,
                  controls: NoVideoControls,
                  wakelock: false,
                  fill: Colors.transparent,
                ),
              ),
            if (showImage && !state.isMissingMedia)
              Image.file(
                File(state.imagePath!),
                fit: fit,
                gaplessPlayback: true,
                errorBuilder: (context, error, stack) =>
                    const SizedBox.shrink(),
              ),
          ],
        );

        // Apply per-clip crop, flip H/V, and rotation.
        final ct = state.clipTransform;
        if (ct.hasCrop) {
          fg = ClipRect(
            clipper: _NormalizedCropClipper(ct),
            child: fg,
          );
        }
        if (ct.flipHorizontal || ct.flipVertical) {
          fg = Transform.scale(
            scaleX: ct.flipHorizontal ? -1.0 : 1.0,
            scaleY: ct.flipVertical ? -1.0 : 1.0,
            child: fg,
          );
        }
        if (ct.totalRotationDeg.abs() >= 0.05) {
          fg = Transform.rotate(
            angle: ct.totalRotationDeg * math.pi / 180.0,
            child: fg,
          );
        }

        // Live 60 fps color adjustment matrix + optional radial vignette overlay.
        if (state.colorAdjustments.hasColorMatrixAdjustments) {
          fg = ColorFiltered(
            colorFilter:
                ColorFilter.matrix(state.colorAdjustments.toColorMatrix()),
            child: fg,
          );
        }
        if (state.colorAdjustments.vignette >= 0.001) {
          final vigAlpha =
              (state.colorAdjustments.vignette * 0.78).clamp(0.0, 0.85);
          fg = Stack(
            fit: StackFit.expand,
            children: <Widget>[
              fg,
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.85,
                      stops: const <double>[0.42, 1.0],
                      colors: <Color>[
                        const Color(0x00000000),
                        Color.fromRGBO(0, 0, 0, vigAlpha),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        // Live keyframed transform & opacity.
        final kf = state.evaluatedTransform;
        if (!kf.isIdentity) {
          fg = LayoutBuilder(
            builder: (context, constraints) {
              final dx = (kf.positionX - 0.5) * constraints.maxWidth;
              final dy = (kf.positionY - 0.5) * constraints.maxHeight;
              return Opacity(
                opacity: kf.opacity.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(dx, dy),
                  child: Transform.rotate(
                    angle: kf.rotationDeg * math.pi / 180.0,
                    child: Transform.scale(
                      scale: kf.scale.clamp(0.1, 4.0),
                      child: fg,
                    ),
                  ),
                ),
              );
            },
          );
        }

        // Live transition visual feedback at clip boundaries.
        final t = state.transitionProgress.clamp(0.0, 1.0);
        switch (state.transitionType) {
          case TransitionType.none:
            break;
          case TransitionType.crossfade:
            final opacity =
                (t < 0.5 ? 1.0 - (t * 2) : (t - 0.5) * 2).clamp(0.08, 1.0);
            fg = Opacity(opacity: opacity, child: fg);
          case TransitionType.fadeToBlack:
            final blackAlpha =
                (t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0).clamp(0.0, 1.0);
            fg = Stack(
              fit: StackFit.expand,
              children: <Widget>[
                fg,
                IgnorePointer(
                  child: ColoredBox(
                    color: Color.fromRGBO(0, 0, 0, blackAlpha),
                  ),
                ),
              ],
            );
          case TransitionType.slideLeft:
            final dx = t < 0.5 ? -t * 0.45 : (1.0 - t) * 0.45;
            fg = FractionalTranslation(
              translation: Offset(dx, 0),
              child: fg,
            );
          case TransitionType.slideRight:
            final dx = t < 0.5 ? t * 0.45 : -(1.0 - t) * 0.45;
            fg = FractionalTranslation(
              translation: Offset(dx, 0),
              child: fg,
            );
        }

        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            backgroundLayer,
            fg,
          ],
        );
      },
    );
  }

  @override
  Widget buildOverlayVideoSurface(
    String overlayClipId, {
    BoxFit fit = BoxFit.contain,
  }) {
    final wrap = _overlayPool.putIfAbsent(
      overlayClipId,
      () => _OverlayVideoPlayer(overlayClipId),
    );
    return Video(
      controller: wrap.controller,
      fit: fit,
      controls: NoVideoControls,
      wakelock: false,
      fill: const Color(0x00000000),
    );
  }

  @override
  Future<void> syncProject(CutkelProject project) async {
    if (_disposed) return;
    _project = project;

    final liveAudioIds = project.audioClips.map((c) => c.id).toSet();
    final staleAudioIds = _audioPool.keys
        .where((id) => !liveAudioIds.contains(id))
        .toList(growable: false);
    for (final id in staleAudioIds) {
      await _audioPool.remove(id)?.dispose();
    }

    final liveOverlayIds = project.overlayClips.map((c) => c.id).toSet();
    final staleOverlayIds = _overlayPool.keys
        .where((id) => !liveOverlayIds.contains(id))
        .toList(growable: false);
    for (final id in staleOverlayIds) {
      await _overlayPool.remove(id)?.dispose();
    }

    final maxMs = effectiveDurationMs(project);
    if (maxMs > 0 && playheadMs.value > maxMs) {
      playheadMs.value = maxMs;
    }

    await _syncFrameAt(
      playheadMs.value,
      forceSeek: false,
      allowPlay: isPlaying.value,
    );
  }

  @override
  void setPreviewMuted(bool muted) {
    _previewMuted = muted;
    final project = _project;
    if (project != null) {
      unawaited(_syncVolumes(project, playheadMs.value));
    }
  }

  @override
  void setProxyConfig({
    required bool enabled,
    required Map<String, String> proxyPathsByAssetId,
  }) {
    final mapChanged = _proxyPathsByAssetId.length != proxyPathsByAssetId.length ||
        proxyPathsByAssetId.entries.any(
          (e) => _proxyPathsByAssetId[e.key] != e.value,
        );
    if (_proxyModeEnabled == enabled && !mapChanged) return;
    _proxyModeEnabled = enabled;
    _proxyPathsByAssetId = Map<String, String>.unmodifiable(proxyPathsByAssetId);
    _preloadedNextClipId = null;
    if (!_disposed && _project != null) {
      unawaited(
        _syncFrameAt(
          playheadMs.value,
          forceSeek: true,
          allowPlay: isPlaying.value,
        ),
      );
    }
  }

  @override
  Future<void> seekTo(int timelineMs, {bool exact = true}) async {
    if (_disposed) return;
    final project = _project;
    final clamped = project == null
        ? (timelineMs < 0 ? 0 : timelineMs)
        : timelineMs.clamp(0, effectiveDurationMs(project));

    playheadMs.value = clamped;
    if (project == null) return;

    if (exact) {
      _scrubCoalesceTimer?.cancel();
      _pendingScrubMs = null;
      await _syncFrameAt(clamped, forceSeek: true, allowPlay: isPlaying.value);
      return;
    }

    _pendingScrubMs = clamped;
    if (_scrubCoalesceTimer?.isActive ?? false) return;
    _scrubCoalesceTimer = Timer(const Duration(milliseconds: 36), () {
      final target = _pendingScrubMs;
      _pendingScrubMs = null;
      if (target != null && !_disposed) {
        unawaited(
          _syncFrameAt(target, forceSeek: true, allowPlay: isPlaying.value),
        );
      }
    });
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    final project = _project;
    if (project == null) return;
    final durationMs = effectiveDurationMs(project);
    if (durationMs <= 0) return;

    if (playheadMs.value >= durationMs) {
      playheadMs.value = 0;
    }

    isPlaying.value = true;
    _lastTickElapsed = Duration.zero;
    if (_ticker != null && !_ticker!.isActive) {
      _ticker!.start();
    }
    await _syncFrameAt(playheadMs.value, forceSeek: true, allowPlay: true);
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    isPlaying.value = false;
    _ticker?.stop();
    for (final slot in _videoSlots) {
      await slot.player.pause();
    }
    for (final ov in _overlayPool.values) {
      await ov.player.pause();
    }
    for (final audio in _audioPool.values) {
      await audio.player.pause();
    }
  }

  @override
  Future<void> togglePlayPause() async {
    if (isPlaying.value) {
      await pause();
    } else {
      await play();
    }
  }

  void _onTick(Duration elapsed) {
    if (_disposed || !isPlaying.value) return;
    final project = _project;
    final durationMs = project == null ? 0 : effectiveDurationMs(project);
    if (project == null || durationMs <= 0) {
      unawaited(pause());
      return;
    }

    final deltaMs = _lastTickElapsed == Duration.zero
        ? 16
        : (elapsed - _lastTickElapsed).inMilliseconds;
    _lastTickElapsed = elapsed;
    if (deltaMs <= 0) return;

    final nextMs = playheadMs.value + deltaMs;
    if (nextMs >= durationMs) {
      playheadMs.value = durationMs;
      unawaited(pause());
      return;
    }

    playheadMs.value = nextMs;
    unawaited(_syncFrameAt(nextMs, forceSeek: false, allowPlay: true));
  }

  Future<void> _syncFrameAt(
    int timelineMs, {
    required bool forceSeek,
    required bool allowPlay,
  }) async {
    if (_disposed) return;
    if (_isSyncing) {
      _queuedSyncMs = timelineMs;
      _queuedForceSeek = _queuedForceSeek || forceSeek;
      _queuedAllowPlay = allowPlay;
      return;
    }
    final project = _project;
    if (project == null || effectiveDurationMs(project) <= 0) {
      visualState.value = PreviewVisualState(
        hasContent: false,
        canvasBackground:
            project?.canvasBackground ?? CanvasBackgroundMode.solidBlack,
      );
      return;
    }

    _isSyncing = true;
    try {
      _ensureVideoSlots();
      final frame = TimelineOps.resolveAt(project, timelineMs);
      final videoSlot = frame.videoSlot;
      final trans = frame.activeTransition;

      if (videoSlot == null) {
        for (final s in _videoSlots) {
          await s.player.pause();
        }
        visualState.value = PreviewVisualState(
          hasContent: false,
          canvasBackground: project.canvasBackground,
        );
      } else {
        final localOffsetMs =
            (timelineMs - videoSlot.timelineStartMs).clamp(0, videoSlot.timelineDurationMs);
        final evaluatedKf = KeyframeEvaluator.evaluate(
          videoSlot.clip.keyframes,
          localOffsetMs,
        );
        final asset = project.assetById(videoSlot.clip.assetId);

        if (asset == null || asset.isMissing || !File(asset.path).existsSync()) {
          for (final s in _videoSlots) {
            await s.player.pause();
          }
          visualState.value = PreviewVisualState(
            hasContent: true,
            isMissingMedia: true,
            canvasBackground: project.canvasBackground,
          );
        } else if (asset.type == MediaAssetType.image) {
          for (final s in _videoSlots) {
            await s.player.pause();
          }
          visualState.value = PreviewVisualState(
            hasContent: true,
            imagePath: asset.path,
            activeSlotIndex: _activeSlotIdx,
            colorAdjustments: videoSlot.clip.colorAdjustments,
            clipTransform: videoSlot.clip.transform,
            evaluatedTransform: evaluatedKf,
            canvasBackground: project.canvasBackground,
            transitionType: trans?.type ?? TransitionType.none,
            transitionProgress: trans?.progress ?? 0.0,
          );
        } else {
          final useReversedCache = videoSlot.clip.hasValidReversedCache &&
              File(videoSlot.clip.reversedCachePath!).existsSync();
          final playPath = resolvePreviewMediaPath(
            asset: asset,
            proxyModeEnabled: _proxyModeEnabled,
            proxyPathsByAssetId: _proxyPathsByAssetId,
            reversedCachePath: videoSlot.clip.reversedCachePath,
            useReversedCache: useReversedCache,
          );
          final currentSlot = _selectSlotForClip(videoSlot.clip.id);
          final standbySlot = _videoSlots[1 - currentSlot.index];
          await standbySlot.player.pause();

          final clipChanged = currentSlot.loadedClipId != videoSlot.clip.id ||
              currentSlot.loadedPath != playPath;
          await currentSlot.openIfNeeded(videoSlot.clip.id, playPath);
          await currentSlot.player.setRate(videoSlot.clip.clampedSpeed);

          final fadeGain = videoSlot.clip.fadeGainAt(localOffsetMs);
          final vol =
              (_previewMuted || project.videoTrackMuted || !asset.hasAudio)
                  ? 0.0
                  : videoSlot.clip.effectiveVolume * fadeGain;
          await currentSlot.applyVolume(vol);
          await currentSlot.applyAudioDsp(
            denoiseEnabled: videoSlot.clip.denoiseEnabled,
            normalizeAudio: videoSlot.clip.normalizeAudio,
          );

          final rawSourceMs =
              frame.videoSourceTimeMs ?? videoSlot.clip.sourceInMs;
          final targetSourceMs = useReversedCache
              ? (rawSourceMs - videoSlot.clip.sourceInMs)
                  .clamp(0, videoSlot.clip.sourceDurationMs)
              : rawSourceMs;
          final currentPosMs = currentSlot.player.state.position.inMilliseconds;
          final driftMs = (currentPosMs - targetSourceMs).abs();

          if (forceSeek || clipChanged || driftMs > 280) {
            await currentSlot.player
                .seek(Duration(milliseconds: targetSourceMs));
          }

          if (allowPlay) {
            if (!currentSlot.player.state.playing) {
              await currentSlot.player.play();
            }
          } else {
            if (currentSlot.player.state.playing) {
              await currentSlot.player.pause();
            }
          }

          _activeSlotIdx = currentSlot.index;
          visualState.value = PreviewVisualState(
            hasContent: true,
            activeSlotIndex: _activeSlotIdx,
            colorAdjustments: videoSlot.clip.colorAdjustments,
            clipTransform: videoSlot.clip.transform,
            evaluatedTransform: evaluatedKf,
            canvasBackground: project.canvasBackground,
            transitionType: trans?.type ?? TransitionType.none,
            transitionProgress: trans?.progress ?? 0.0,
          );

          final nextSlot = frame.nextVideoSlot;
          if (nextSlot != null &&
              (videoSlot.timelineEndMs - timelineMs) <= 1500 &&
              _preloadedNextClipId != nextSlot.clip.id) {
            final nextAsset = project.assetById(nextSlot.clip.assetId);
            if (nextAsset != null &&
                nextAsset.type == MediaAssetType.video &&
                !nextAsset.isMissing &&
                File(nextAsset.path).existsSync()) {
              final nextUseRev = nextSlot.clip.hasValidReversedCache &&
                  File(nextSlot.clip.reversedCachePath!).existsSync();
              final nextPath = resolvePreviewMediaPath(
                asset: nextAsset,
                proxyModeEnabled: _proxyModeEnabled,
                proxyPathsByAssetId: _proxyPathsByAssetId,
                reversedCachePath: nextSlot.clip.reversedCachePath,
                useReversedCache: nextUseRev,
              );
              final nextSeekMs = nextUseRev ? 0 : nextSlot.clip.sourceInMs;
              _preloadedNextClipId = nextSlot.clip.id;
              unawaited(
                standbySlot
                    .openIfNeeded(nextSlot.clip.id, nextPath)
                    .then((_) {
                  if (_disposed) return null;
                  return standbySlot.player.seek(
                    Duration(milliseconds: nextSeekMs),
                  );
                }).catchError((_) {}),
              );
            }
          }
        }
      }

      // Sync active video PiP overlays (muted).
      final activeOverlayIds = frame.activeOverlays.map((o) => o.clip.id).toSet();
      for (final entry in _overlayPool.entries) {
        if (!activeOverlayIds.contains(entry.key) &&
            entry.value.player.state.playing) {
          await entry.value.player.pause();
        }
      }
      for (final activeOv in frame.activeOverlays) {
        final asset = project.assetById(activeOv.clip.assetId);
        if (asset == null ||
            asset.type != MediaAssetType.video ||
            asset.isMissing ||
            !File(asset.path).existsSync()) {
          continue;
        }
        final wrap = _overlayPool.putIfAbsent(
          activeOv.clip.id,
          () => _OverlayVideoPlayer(activeOv.clip.id),
        );
        final ovPlayPath = resolvePreviewMediaPath(
          asset: asset,
          proxyModeEnabled: _proxyModeEnabled,
          proxyPathsByAssetId: _proxyPathsByAssetId,
        );
        final openedNow = wrap.loadedPath != ovPlayPath;
        if (openedNow) {
          await wrap.ensureConfigured();
          wrap.loadedPath = ovPlayPath;
          await wrap.player.open(Media(ovPlayPath), play: false);
        }
        await wrap.player.setRate(activeOv.clip.clampedSpeed);
        final driftMs = (wrap.player.state.position.inMilliseconds -
                activeOv.sourceTimeMs)
            .abs();
        if (forceSeek || openedNow || driftMs > 280) {
          await wrap.player.seek(Duration(milliseconds: activeOv.sourceTimeMs));
        }
        if (allowPlay && !wrap.player.state.playing) {
          await wrap.player.play();
        } else if (!allowPlay && wrap.player.state.playing) {
          await wrap.player.pause();
        }
      }

      // Sync Audio track clips.
      final activeAudioIds = frame.activeAudio.map((a) => a.clip.id).toSet();
      for (final entry in _audioPool.entries) {
        if (!activeAudioIds.contains(entry.key) &&
            entry.value.player.state.playing) {
          await entry.value.player.pause();
        }
      }

      for (final activeAudio in frame.activeAudio) {
        final asset = project.assetById(activeAudio.clip.assetId);
        if (asset == null || asset.isMissing || !File(asset.path).existsSync()) {
          continue;
        }
        final playerWrap = _audioPool.putIfAbsent(
          activeAudio.clip.id,
          () => _AudioTrackPlayer(activeAudio.clip.id),
        );
        final openedNow = playerWrap.loadedPath != asset.path;
        if (openedNow) {
          await playerWrap.ensureConfigured();
          playerWrap.loadedPath = asset.path;
          await playerWrap.player.open(Media(asset.path), play: false);
        }

        await playerWrap.player.setRate(activeAudio.clip.clampedSpeed);
        final localAudioMs =
            (timelineMs - activeAudio.clip.timelineStartMs)
                .clamp(0, activeAudio.clip.timelineDurationMs);
        final audioFadeGain = activeAudio.clip.fadeGainAt(localAudioMs);
        final vol = (_previewMuted || project.audioTrackMuted)
            ? 0.0
            : activeAudio.clip.effectiveVolume * audioFadeGain;
        await playerWrap.applyVolume(vol);
        await playerWrap.applyAudioDsp(
          denoiseEnabled: activeAudio.clip.denoiseEnabled,
          normalizeAudio: activeAudio.clip.normalizeAudio,
        );

        final driftMs = (playerWrap.player.state.position.inMilliseconds -
                activeAudio.sourceTimeMs)
            .abs();
        if (forceSeek || openedNow || driftMs > 280) {
          await playerWrap.player
              .seek(Duration(milliseconds: activeAudio.sourceTimeMs));
        }
        if (allowPlay && !playerWrap.player.state.playing) {
          await playerWrap.player.play();
        } else if (!allowPlay && playerWrap.player.state.playing) {
          await playerWrap.player.pause();
        }
      }
    } catch (e) {
      _logger.warn('Preview', 'Sync frame error: $e');
    } finally {
      _isSyncing = false;
      final nextMs = _queuedSyncMs;
      if (!_disposed && nextMs != null) {
        final nextForce = _queuedForceSeek;
        final nextPlay = _queuedAllowPlay;
        _queuedSyncMs = null;
        _queuedForceSeek = false;
        _queuedAllowPlay = false;
        unawaited(
          _syncFrameAt(
            nextMs,
            forceSeek: nextForce,
            allowPlay: nextPlay,
          ),
        );
      }
    }
  }

  _VideoSlotPlayer _selectSlotForClip(String clipId) {
    for (final slot in _videoSlots) {
      if (slot.loadedClipId == clipId) return slot;
    }
    return _videoSlots[_activeSlotIdx];
  }

  Future<void> _syncVolumes(CutkelProject project, int timelineMs) async {
    final frame = TimelineOps.resolveAt(project, timelineMs);
    if (frame.videoSlot != null) {
      final asset = project.assetById(frame.videoSlot!.clip.assetId);
      final slot = _videoSlots[_activeSlotIdx];
      final vol =
          (_previewMuted || project.videoTrackMuted || !(asset?.hasAudio ?? false))
              ? 0.0
              : frame.videoSlot!.clip.effectiveVolume;
      await slot.applyVolume(vol);
    }
    for (final activeAudio in frame.activeAudio) {
      final wrap = _audioPool[activeAudio.clip.id];
      if (wrap != null) {
        final vol = (_previewMuted || project.audioTrackMuted)
            ? 0.0
            : activeAudio.clip.effectiveVolume;
        await wrap.applyVolume(vol);
      }
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _scrubCoalesceTimer?.cancel();
    _ticker?.dispose();
    playheadMs.dispose();
    isPlaying.dispose();
    visualState.dispose();
    for (final slot in _videoSlots) {
      await slot.dispose();
    }
    for (final ov in _overlayPool.values) {
      await ov.dispose();
    }
    for (final audio in _audioPool.values) {
      await audio.dispose();
    }
    _videoSlots.clear();
    _overlayPool.clear();
    _audioPool.clear();
  }
}
