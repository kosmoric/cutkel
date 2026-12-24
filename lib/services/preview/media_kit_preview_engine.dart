import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/logging/local_logger.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/project.dart';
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

  Future<void> ensureConfigured() async {
    if (configured) return;
    configured = true;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('volume-max', '200');
      await platform.setProperty('keep-open', 'yes');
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

/// Cross-platform real-time preview engine built on `media_kit` (`libmpv`).
/// Supports A/B ping-pong video slots, live color grading, transition previews,
/// muted PiP video overlays, and audio clips up to 200% volume.
class MediaKitPreviewEngine implements PreviewEngine {
  MediaKitPreviewEngine({LocalLogger? logger})
      : _logger = logger ?? LocalLogger();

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
  bool _disposed = false;
  bool _isSyncing = false;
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
        Widget content = Stack(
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
                  fill: const Color(0xFF000000),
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

        // Live 60 fps color adjustment matrix.
        if (!state.colorAdjustments.isNeutral) {
          content = ColorFiltered(
            colorFilter:
                ColorFilter.matrix(state.colorAdjustments.toColorMatrix()),
            child: content,
          );
        }

        // Live transition visual feedback at clip boundaries.
        final t = state.transitionProgress.clamp(0.0, 1.0);
        switch (state.transitionType) {
          case TransitionType.none:
            return content;
          case TransitionType.crossfade:
            final opacity = (t < 0.5 ? 1.0 - (t * 2) : (t - 0.5) * 2)
                .clamp(0.08, 1.0);
            return Opacity(opacity: opacity, child: content);
          case TransitionType.fadeToBlack:
            final blackAlpha =
                (t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0).clamp(0.0, 1.0);
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                content,
                IgnorePointer(
                  child: ColoredBox(
                    color: Color.fromRGBO(0, 0, 0, blackAlpha),
                  ),
                ),
              ],
            );
          case TransitionType.slideLeft:
            final dx = t < 0.5 ? -t * 0.45 : (1.0 - t) * 0.45;
            return FractionalTranslation(
              translation: Offset(dx, 0),
              child: content,
            );
          case TransitionType.slideRight:
            final dx = t < 0.5 ? t * 0.45 : -(1.0 - t) * 0.45;
            return FractionalTranslation(
              translation: Offset(dx, 0),
              child: content,
            );
        }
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

    // Clean up deleted audio players.
    final liveAudioIds = project.audioClips.map((c) => c.id).toSet();
    final staleAudioIds = _audioPool.keys
        .where((id) => !liveAudioIds.contains(id))
        .toList(growable: false);
    for (final id in staleAudioIds) {
      await _audioPool.remove(id)?.dispose();
    }

    // Clean up deleted overlay players.
    final liveOverlayIds = project.overlayClips.map((c) => c.id).toSet();
    final staleOverlayIds = _overlayPool.keys
        .where((id) => !liveOverlayIds.contains(id))
        .toList(growable: false);
    for (final id in staleOverlayIds) {
      await _overlayPool.remove(id)?.dispose();
    }

    final maxMs = project.videoDurationMs;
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
  Future<void> seekTo(int timelineMs, {bool exact = true}) async {
    if (_disposed) return;
    final project = _project;
    final clamped = project == null
        ? (timelineMs < 0 ? 0 : timelineMs)
        : timelineMs.clamp(0, project.videoDurationMs);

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
    if (project == null || project.videoClips.isEmpty) return;

    if (playheadMs.value >= project.videoDurationMs) {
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
    if (project == null || project.videoDurationMs <= 0) {
      unawaited(pause());
      return;
    }

    final deltaMs = _lastTickElapsed == Duration.zero
        ? 16
        : (elapsed - _lastTickElapsed).inMilliseconds;
    _lastTickElapsed = elapsed;
    if (deltaMs <= 0) return;

    final nextMs = playheadMs.value + deltaMs;
    if (nextMs >= project.videoDurationMs) {
      playheadMs.value = project.videoDurationMs;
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
    if (_disposed || _isSyncing) return;
    final project = _project;
    if (project == null || project.videoClips.isEmpty) {
      visualState.value = const PreviewVisualState(hasContent: false);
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
        visualState.value = const PreviewVisualState(hasContent: false);
      } else {
        final asset = project.assetById(videoSlot.clip.assetId);
        if (asset == null || asset.isMissing || !File(asset.path).existsSync()) {
          for (final s in _videoSlots) {
            await s.player.pause();
          }
          visualState.value = const PreviewVisualState(
            hasContent: true,
            isMissingMedia: true,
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
            transitionType: trans?.type ?? TransitionType.none,
            transitionProgress: trans?.progress ?? 0.0,
          );
        } else {
          final currentSlot = _selectSlotForClip(videoSlot.clip.id);
          final standbySlot = _videoSlots[1 - currentSlot.index];
          await standbySlot.player.pause();

          final clipChanged = currentSlot.loadedClipId != videoSlot.clip.id;
          await currentSlot.openIfNeeded(videoSlot.clip.id, asset.path);
          await currentSlot.player.setRate(videoSlot.clip.clampedSpeed);

          final vol =
              (_previewMuted || project.videoTrackMuted || !asset.hasAudio)
                  ? 0.0
                  : videoSlot.clip.effectiveVolume;
          await currentSlot.applyVolume(vol);

          final targetSourceMs =
              frame.videoSourceTimeMs ?? videoSlot.clip.sourceInMs;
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
              _preloadedNextClipId = nextSlot.clip.id;
              unawaited(
                standbySlot
                    .openIfNeeded(nextSlot.clip.id, nextAsset.path)
                    .then(
                      (_) => standbySlot.player.seek(
                        Duration(milliseconds: nextSlot.clip.sourceInMs),
                      ),
                    ),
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
        final openedNow = wrap.loadedPath != asset.path;
        if (openedNow) {
          await wrap.ensureConfigured();
          wrap.loadedPath = asset.path;
          await wrap.player.open(Media(asset.path), play: false);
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

      // Sync free-placed Audio track clips.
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
        final vol = (_previewMuted || project.audioTrackMuted)
            ? 0.0
            : activeAudio.clip.effectiveVolume;
        await playerWrap.applyVolume(vol);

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
