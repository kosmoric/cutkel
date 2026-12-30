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
import '../../domain/models/speed_ramp.dart';
import '../../domain/models/transform_keyframe.dart';
import '../../domain/timeline/timeline_ops.dart';
import 'preview_engine.dart';
import 'visual_effects_layer.dart';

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
  double? _lastRate;
  int _lastRateUpdateMs = 0;
  double? _lastVolumePct;
  int lastSeekEpochMs = 0;
  int lastObservedPosMs = -1;

  Future<void> ensureConfigured() async {
    if (configured) return;
    configured = true;
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('volume-max', '200');
      await platform.setProperty('keep-open', 'yes');
    }
  }

  Future<void> applyRate(double speed, {bool isRamped = false}) async {
    final clamped = speed.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed);
    final threshold = isRamped ? 0.04 : 0.001;
    if (_lastRate != null && (_lastRate! - clamped).abs() < threshold) return;
    if (isRamped && _lastRate != null) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastRateUpdateMs < 75) return;
      _lastRateUpdateMs = now;
    } else {
      _lastRateUpdateMs = DateTime.now().millisecondsSinceEpoch;
    }
    _lastRate = clamped;
    await player.setRate(clamped);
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
    if (_lastVolumePct != null && (_lastVolumePct! - clamped).abs() < 0.2) {
      return;
    }
    _lastVolumePct = clamped;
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
    _lastRate = null;
    _lastVolumePct = null;
    lastSeekEpochMs = 0;
    lastObservedPosMs = -1;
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
  double? _lastRate;
  int lastSeekEpochMs = 0;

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

  Future<void> applyRate(double speed) async {
    final clamped = speed.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed);
    if (_lastRate != null && (_lastRate! - clamped).abs() < 0.001) return;
    _lastRate = clamped;
    await player.setRate(clamped);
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
  double? _lastRate;
  double? _lastVolumePct;
  int lastSeekEpochMs = 0;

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

  Future<void> applyRate(double speed) async {
    final clamped = speed.clamp(SpeedPoint.minSpeed, SpeedPoint.maxSpeed);
    if (_lastRate != null && (_lastRate! - clamped).abs() < 0.001) return;
    _lastRate = clamped;
    await player.setRate(clamped);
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
    if (_lastVolumePct != null && (_lastVolumePct! - clamped).abs() < 0.2) {
      return;
    }
    _lastVolumePct = clamped;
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
    bool Function(String path)? fileExists,
  }) {
    if (useReversedCache &&
        reversedCachePath != null &&
        reversedCachePath.isNotEmpty) {
      return reversedCachePath;
    }
    if (proxyModeEnabled && asset.type == MediaAssetType.video) {
      final proxyPath = proxyPathsByAssetId[asset.id];
      final checkExists = fileExists ?? (path) => File(path).existsSync();
      if (proxyPath != null &&
          proxyPath.isNotEmpty &&
          checkExists(proxyPath)) {
        return proxyPath;
      }
    }
    return asset.path;
  }

  /// Computes the exact timeline position from a playback wall-clock anchor
  /// using microsecond elapsed time — zero integer-ms truncation drift across
  /// 60Hz, 120Hz, 144Hz, and 240Hz refresh rates.
  static int computeAnchoredTimelineMs({
    required int anchorTimelineMs,
    required Duration anchorElapsed,
    required Duration currentElapsed,
    required int durationMs,
  }) {
    if (durationMs <= 0) return 0;
    final elapsedUs = (currentElapsed - anchorElapsed).inMicroseconds;
    if (elapsedUs <= 0) return anchorTimelineMs.clamp(0, durationMs);
    final nextMs = anchorTimelineMs + (elapsedUs / 1000.0).round();
    return nextMs.clamp(0, durationMs);
  }

  /// Decides whether live preview should issue a `player.seek(...)` to correct
  /// A/V drift, applying startup grace, cooldown, and generous hysteresis so
  /// continuous `Constant (1x)` playback never micro-seeks backward or stutters.
  static bool shouldCorrectPlaybackDrift({
    required bool forceSeek,
    required bool clipChanged,
    required bool isPlaying,
    required bool isRamped,
    required int driftMs,
    required int msSincePlayStart,
    required int msSinceLastSeek,
    bool isCompleted = false,
  }) {
    if (clipChanged) return true;
    if (forceSeek) {
      // On Play start when already parked accurately on the target frame
      // (and not at EOF), skip redundant seek so libmpv starts immediately
      // without flushing its decoded buffer.
      if (isPlaying && !isCompleted && driftMs <= 30) return false;
      return true;
    }
    if (!isPlaying) {
      return driftMs > 40;
    }
    final startupGraceMs = isRamped ? 450 : 900;
    if (msSincePlayStart < startupGraceMs) return false;
    final cooldownMs = isRamped ? 600 : 1800;
    if (msSinceLastSeek < cooldownMs) return false;
    final thresholdMs = isRamped ? 450 : 900;
    return driftMs > thresholdMs;
  }

  /// Clamps a video seek target inside `[minSourceMs, maxSourceMs]`, leaving a
  /// ~1-frame safety margin (`endMarginMs`, default 40ms) before strict EOF so
  /// `libmpv` decodes and holds the final outro frame instead of triggering
  /// `eof-reached` or snapping to frame `00:00`.
  static int clampVideoSeekSourceMs({
    required int targetSourceMs,
    required int minSourceMs,
    required int maxSourceMs,
    int endMarginMs = 40,
  }) {
    final safeMin = minSourceMs < 0 ? 0 : minSourceMs;
    if (maxSourceMs <= safeMin) return safeMin;
    final safeMax = (maxSourceMs - endMarginMs) > safeMin
        ? maxSourceMs - endMarginMs
        : safeMin;
    return targetSourceMs.clamp(safeMin, safeMax);
  }

  /// Applies evaluated keyframe transform & opacity cleanly without
  /// `LayoutBuilder` recursion or non-finite matrix values.
  static Widget applyKeyframeTransform({
    required Widget child,
    required EvaluatedTransform evaluatedTransform,
  }) {
    if (evaluatedTransform.isIdentity) return child;
    final safePosX = evaluatedTransform.positionX.isFinite
        ? evaluatedTransform.positionX.clamp(-2.0, 3.0)
        : 0.5;
    final safePosY = evaluatedTransform.positionY.isFinite
        ? evaluatedTransform.positionY.clamp(-2.0, 3.0)
        : 0.5;
    final safeRotDeg = evaluatedTransform.rotationDeg.isFinite
        ? evaluatedTransform.rotationDeg.clamp(-720.0, 720.0)
        : 0.0;
    final safeScale = evaluatedTransform.scale.isFinite
        ? evaluatedTransform.scale.clamp(0.05, 6.0)
        : 1.0;
    final safeOpacity = evaluatedTransform.opacity.isFinite
        ? evaluatedTransform.opacity.clamp(0.0, 1.0)
        : 1.0;
    return Opacity(
      opacity: safeOpacity,
      child: FractionalTranslation(
        translation: Offset(safePosX - 0.5, safePosY - 0.5),
        child: Transform.rotate(
          angle: safeRotDeg * math.pi / 180.0,
          child: Transform.scale(
            scale: safeScale,
            child: child,
          ),
        ),
      ),
    );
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
  final List<GlobalKey> _videoSlotKeys = <GlobalKey>[
    GlobalKey(debugLabel: 'cutkel_video_slot_0'),
    GlobalKey(debugLabel: 'cutkel_video_slot_1'),
  ];
  final Map<String, _OverlayVideoPlayer> _overlayPool =
      <String, _OverlayVideoPlayer>{};
  final Map<String, _AudioTrackPlayer> _audioPool =
      <String, _AudioTrackPlayer>{};

  CutkelProject? _project;
  Ticker? _ticker;
  int _playAnchorTimelineMs = 0;
  Duration? _playAnchorElapsed;
  int _playStartedEpochMs = 0;
  int _playSessionToken = 0;
  final Map<String, bool> _fileExistsCache = <String, bool>{};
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

  bool _fileExistsCached(String path) {
    return _fileExistsCache.putIfAbsent(path, () => File(path).existsSync());
  }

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
        if (state.isDualTransition) {
          return _buildDualTransitionSurface(state, fit);
        }

        final primaryLayer = PreviewLayerState(
          imagePath: state.imagePath,
          slotIndex: state.activeSlotIndex,
          isMissingMedia: state.isMissingMedia,
          hasContent: state.hasContent,
          colorAdjustments: state.colorAdjustments,
          visualEffects: state.visualEffects,
          clipTransform: state.clipTransform,
          evaluatedTransform: state.evaluatedTransform,
        );

        final showImage = state.imagePath != null;
        final standbyIndex = 1 - state.activeSlotIndex;

        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // Keep standby video slot warm offstage for instant cut/transition handoff.
            Offstage(
              offstage: true,
              child: Video(
                key: _videoSlotKeys[standbyIndex],
                controller: _videoSlots[standbyIndex].controller,
                fit: fit,
                controls: NoVideoControls,
                wakelock: false,
                fill: Colors.transparent,
              ),
            ),
            if (showImage || !state.hasContent || state.isMissingMedia)
              Offstage(
                offstage: true,
                child: Video(
                  key: _videoSlotKeys[state.activeSlotIndex],
                  controller: _videoSlots[state.activeSlotIndex].controller,
                  fit: fit,
                  controls: NoVideoControls,
                  wakelock: false,
                  fill: Colors.transparent,
                ),
              ),
            _buildComposedLayer(
              layer: primaryLayer,
              bgMode: state.canvasBackground,
              fit: fit,
            ),
          ],
        );
      },
    );
  }

  Widget _buildDualTransitionSurface(PreviewVisualState state, BoxFit fit) {
    final fromLayer = state.transitionFromLayer!;
    final toLayer = state.transitionToLayer!;
    final t = state.transitionProgress.clamp(0.0, 1.0);

    final fromWidget = _buildComposedLayer(
      layer: fromLayer,
      bgMode: state.canvasBackground,
      fit: fit,
    );
    final toWidget = _buildComposedLayer(
      layer: toLayer,
      bgMode: state.canvasBackground,
      fit: fit,
    );

    final activeVideoSlots = <int>{
      if (fromLayer.hasContent &&
          !fromLayer.isMissingMedia &&
          fromLayer.imagePath == null)
        fromLayer.slotIndex,
      if (toLayer.hasContent &&
          !toLayer.isMissingMedia &&
          toLayer.imagePath == null)
        toLayer.slotIndex,
    };

    Widget composite;
    switch (state.transitionType) {
      case TransitionType.none:
        composite = t < 0.5 ? fromWidget : toWidget;
      case TransitionType.crossfade:
        // Exact linear cross-dissolve `(1 - t) * A + t * B` matching FFmpeg
        // `xfade=transition=fade` with zero background brightness dip.
        composite = Stack(
          fit: StackFit.expand,
          children: <Widget>[
            fromWidget,
            Opacity(opacity: t, child: toWidget),
          ],
        );
      case TransitionType.slideLeft:
        composite = ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              FractionalTranslation(
                translation: Offset(-t, 0),
                child: fromWidget,
              ),
              FractionalTranslation(
                translation: Offset(1.0 - t, 0),
                child: toWidget,
              ),
            ],
          ),
        );
      case TransitionType.slideRight:
        composite = ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              FractionalTranslation(
                translation: Offset(t, 0),
                child: fromWidget,
              ),
              FractionalTranslation(
                translation: Offset(t - 1.0, 0),
                child: toWidget,
              ),
            ],
          ),
        );
      case TransitionType.fadeToBlack:
        final blackAlpha =
            (t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0).clamp(0.0, 1.0);
        composite = Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Offstage(offstage: t >= 0.5, child: fromWidget),
            Offstage(offstage: t < 0.5, child: toWidget),
            IgnorePointer(
              child: ColoredBox(
                color: Color.fromRGBO(0, 0, 0, blackAlpha),
              ),
            ),
          ],
        );
      case TransitionType.fadeToWhite:
        final whiteAlpha =
            (t < 0.5 ? t * 2.0 : (1.0 - t) * 2.0).clamp(0.0, 1.0);
        composite = Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Offstage(offstage: t >= 0.5, child: fromWidget),
            Offstage(offstage: t < 0.5, child: toWidget),
            IgnorePointer(
              child: ColoredBox(
                color: Color.fromRGBO(255, 255, 255, whiteAlpha),
              ),
            ),
          ],
        );
    }

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        for (final slot in _videoSlots)
          if (!activeVideoSlots.contains(slot.index))
            Offstage(
              offstage: true,
              child: Video(
                key: _videoSlotKeys[slot.index],
                controller: slot.controller,
                fit: fit,
                controls: NoVideoControls,
                wakelock: false,
                fill: Colors.transparent,
              ),
            ),
        composite,
      ],
    );
  }

  Widget _buildComposedLayer({
    required PreviewLayerState layer,
    required CanvasBackgroundMode bgMode,
    required BoxFit fit,
  }) {
    final showImage = layer.imagePath != null;

    Widget backgroundLayer;
    switch (bgMode) {
      case CanvasBackgroundMode.solidBlack:
        backgroundLayer = const ColoredBox(color: Color(0xFF000000));
      case CanvasBackgroundMode.solidWhite:
        backgroundLayer = const ColoredBox(color: Color(0xFFFFFFFF));
      case CanvasBackgroundMode.blurredVideo:
        backgroundLayer = layer.hasContent && !layer.isMissingMedia
            ? ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Transform.scale(
                  scale: 1.15,
                  child: showImage
                      ? Image.file(
                          File(layer.imagePath!),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) =>
                              const ColoredBox(color: Color(0xFF000000)),
                        )
                      : Video(
                          controller: _videoSlots[layer.slotIndex].controller,
                          fit: BoxFit.cover,
                          controls: NoVideoControls,
                          wakelock: false,
                          fill: const Color(0xFF000000),
                        ),
                ),
              )
            : const ColoredBox(color: Color(0xFF000000));
    }

    Widget fg;
    if (!layer.hasContent || layer.isMissingMedia) {
      fg = const SizedBox.shrink();
    } else if (showImage) {
      fg = Image.file(
        File(layer.imagePath!),
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) => const SizedBox.shrink(),
      );
    } else {
      fg = Video(
        key: _videoSlotKeys[layer.slotIndex],
        controller: _videoSlots[layer.slotIndex].controller,
        fit: fit,
        controls: NoVideoControls,
        wakelock: false,
        fill: Colors.transparent,
      );
    }

    final ct = layer.clipTransform;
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

    if (layer.colorAdjustments.hasColorMatrixAdjustments) {
      fg = ColorFiltered(
        colorFilter: ColorFilter.matrix(layer.colorAdjustments.toColorMatrix()),
        child: fg,
      );
    }
    if (layer.colorAdjustments.vignette >= 0.001) {
      final vigAlpha = (layer.colorAdjustments.vignette * 0.78).clamp(0.0, 0.85);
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

    if (layer.visualEffects.hasAny) {
      fg = VisualEffectsPreviewComposer.wrap(
        child: fg,
        effects: layer.visualEffects,
      );
    }

    fg = applyKeyframeTransform(
      child: fg,
      evaluatedTransform: layer.evaluatedTransform,
    );

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        backgroundLayer,
        fg,
      ],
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
    _fileExistsCache.clear();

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
    _fileExistsCache.clear();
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
    if (isPlaying.value) {
      _playAnchorTimelineMs = clamped;
      _playAnchorElapsed = null;
      _playStartedEpochMs = DateTime.now().millisecondsSinceEpoch;
    }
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

    final token = ++_playSessionToken;
    if (playheadMs.value >= durationMs) {
      playheadMs.value = 0;
    }

    isPlaying.value = true;
    _playStartedEpochMs = DateTime.now().millisecondsSinceEpoch;

    // Kick off media_kit seek + play BEFORE starting the timeline clock so
    // Dart's playhead doesn't sprint ahead while libmpv opens, seeks, and
    // initializes audio output.
    await _syncFrameAt(playheadMs.value, forceSeek: true, allowPlay: true);
    if (_disposed || !isPlaying.value || _playSessionToken != token) return;

    _playAnchorTimelineMs = playheadMs.value;
    _playAnchorElapsed = null;
    _playStartedEpochMs = DateTime.now().millisecondsSinceEpoch;
    if (_ticker != null && !_ticker!.isActive) {
      _ticker!.start();
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    _playSessionToken++;
    isPlaying.value = false;
    _ticker?.stop();
    _playAnchorElapsed = null;
    // Cancel any queued play sync so an in-flight tick never restarts mpv.
    _queuedSyncMs = null;
    _queuedForceSeek = false;
    _queuedAllowPlay = false;
    for (final slot in _videoSlots) {
      if (slot.player.state.playing) {
        await slot.player.pause();
      }
    }
    for (final ov in _overlayPool.values) {
      if (ov.player.state.playing) {
        await ov.player.pause();
      }
    }
    for (final audio in _audioPool.values) {
      if (audio.player.state.playing) {
        await audio.player.pause();
      }
    }
  }

  void _finishPlaybackAtEnd() {
    if (_disposed) return;
    _playSessionToken++;
    isPlaying.value = false;
    _ticker?.stop();
    _playAnchorElapsed = null;
    _queuedSyncMs = null;
    _queuedForceSeek = false;
    _queuedAllowPlay = false;
    for (final slot in _videoSlots) {
      if (slot.player.state.playing) {
        unawaited(slot.player.pause());
      }
    }
    for (final ov in _overlayPool.values) {
      if (ov.player.state.playing) {
        unawaited(ov.player.pause());
      }
    }
    for (final audio in _audioPool.values) {
      if (audio.player.state.playing) {
        unawaited(audio.player.pause());
      }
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

    if (_playAnchorElapsed == null) {
      _playAnchorElapsed = elapsed;
      return;
    }

    final nextMs = computeAnchoredTimelineMs(
      anchorTimelineMs: _playAnchorTimelineMs,
      anchorElapsed: _playAnchorElapsed!,
      currentElapsed: elapsed,
      durationMs: durationMs,
    );
    if (nextMs >= durationMs) {
      playheadMs.value = durationMs;
      unawaited(pause());
      return;
    }
    if (nextMs <= playheadMs.value) return;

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

      if (trans != null && trans.type != TransitionType.none) {
        // Simultaneous dual-slot A -> B transition playback & compositing.
        final fromSlot = trans.fromSlot;
        final toSlot = trans.toSlot;
        final fromIdx = _resolveTransitionFromSlotIndex(
          fromSlot.clip.id,
          toSlot.clip.id,
        );
        final toIdx = 1 - fromIdx;

        final fromLayer = await _syncSingleVideoSlot(
          project: project,
          videoSlot: fromSlot,
          timelineMs: timelineMs,
          slotIndex: fromIdx,
          forceSeek: forceSeek,
          allowPlay: allowPlay,
          audioMixWeight: (1.0 - trans.progress).clamp(0.0, 1.0),
          inDualTransition: true,
        );
        final toLayer = await _syncSingleVideoSlot(
          project: project,
          videoSlot: toSlot,
          timelineMs: timelineMs,
          slotIndex: toIdx,
          forceSeek: forceSeek,
          allowPlay: allowPlay,
          audioMixWeight: trans.progress.clamp(0.0, 1.0),
          inDualTransition: true,
        );

        final dominant = trans.progress < 0.5 ? fromLayer : toLayer;
        _activeSlotIdx = dominant.slotIndex;
        visualState.value = PreviewVisualState(
          hasContent: fromLayer.hasContent || toLayer.hasContent,
          imagePath: dominant.imagePath,
          activeSlotIndex: _activeSlotIdx,
          isMissingMedia: fromLayer.isMissingMedia && toLayer.isMissingMedia,
          colorAdjustments: dominant.colorAdjustments,
          visualEffects: dominant.visualEffects,
          clipTransform: dominant.clipTransform,
          evaluatedTransform: dominant.evaluatedTransform,
          canvasBackground: project.canvasBackground,
          transitionType: trans.type,
          transitionProgress: trans.progress,
          transitionFromLayer: fromLayer,
          transitionToLayer: toLayer,
        );
      } else if (videoSlot == null) {
        for (final s in _videoSlots) {
          await s.player.pause();
        }
        visualState.value = PreviewVisualState(
          hasContent: false,
          canvasBackground: project.canvasBackground,
        );
      } else {
        final currentSlot = _selectSlotForClip(videoSlot.clip.id);
        final standbySlot = _videoSlots[1 - currentSlot.index];
        if (standbySlot.player.state.playing) {
          await standbySlot.player.pause();
        }

        final layer = await _syncSingleVideoSlot(
          project: project,
          videoSlot: videoSlot,
          timelineMs: timelineMs,
          slotIndex: currentSlot.index,
          forceSeek: forceSeek,
          allowPlay: allowPlay,
          audioMixWeight: 1.0,
          inDualTransition: false,
        );

        _activeSlotIdx = currentSlot.index;
        visualState.value = PreviewVisualState(
          hasContent: layer.hasContent,
          imagePath: layer.imagePath,
          activeSlotIndex: _activeSlotIdx,
          isMissingMedia: layer.isMissingMedia,
          colorAdjustments: layer.colorAdjustments,
          visualEffects: layer.visualEffects,
          clipTransform: layer.clipTransform,
          evaluatedTransform: layer.evaluatedTransform,
          canvasBackground: project.canvasBackground,
          transitionType: TransitionType.none,
          transitionProgress: 0.0,
        );

        final nextSlot = frame.nextVideoSlot;
        if (nextSlot != null &&
            (videoSlot.timelineEndMs - timelineMs) <= 1500 &&
            _preloadedNextClipId != nextSlot.clip.id) {
          final nextAsset = project.assetById(nextSlot.clip.assetId);
          if (nextAsset != null &&
              nextAsset.type == MediaAssetType.video &&
              !nextAsset.isMissing &&
              _fileExistsCached(nextAsset.path)) {
            final nextUseRev = nextSlot.clip.hasValidReversedCache &&
                _fileExistsCached(nextSlot.clip.reversedCachePath!);
            final nextPath = resolvePreviewMediaPath(
              asset: nextAsset,
              proxyModeEnabled: _proxyModeEnabled,
              proxyPathsByAssetId: _proxyPathsByAssetId,
              reversedCachePath: nextSlot.clip.reversedCachePath,
              useReversedCache: nextUseRev,
              fileExists: _fileExistsCached,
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

      // Sync active video PiP overlays (muted).
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final isActivelyPlaying = allowPlay && isPlaying.value;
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
            !_fileExistsCached(asset.path)) {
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
          fileExists: _fileExistsCached,
        );
        final openedNow = wrap.loadedPath != ovPlayPath;
        if (openedNow) {
          await wrap.ensureConfigured();
          wrap.loadedPath = ovPlayPath;
          wrap._lastRate = null;
          wrap.lastSeekEpochMs = 0;
          await wrap.player.open(Media(ovPlayPath), play: false);
        }
        await wrap.applyRate(activeOv.clip.clampedSpeed);
        final clampedOvMs = clampVideoSeekSourceMs(
          targetSourceMs: activeOv.sourceTimeMs,
          minSourceMs: activeOv.clip.sourceInMs,
          maxSourceMs: activeOv.clip.sourceOutMs,
        );
        final driftMs = (wrap.player.state.position.inMilliseconds -
                activeOv.sourceTimeMs)
            .abs();
        final ovCompleted = wrap.player.state.completed;
        final ovNearEnd = activeOv.sourceTimeMs >= (activeOv.clip.sourceOutMs - 250);
        if (ovCompleted && isActivelyPlaying && ovNearEnd && !forceSeek) {
          // Hold final overlay frame without media_kit resetting it to 00:00.
          continue;
        }
        final needOvSeek = shouldCorrectPlaybackDrift(
          forceSeek: forceSeek,
          clipChanged: openedNow,
          isPlaying: isActivelyPlaying,
          isRamped: false,
          driftMs: driftMs,
          msSincePlayStart: nowMs - _playStartedEpochMs,
          msSinceLastSeek: nowMs - wrap.lastSeekEpochMs,
          isCompleted: ovCompleted,
        );
        if (needOvSeek) {
          wrap.lastSeekEpochMs = nowMs;
          await wrap.player.seek(Duration(milliseconds: clampedOvMs));
        }
        if (isActivelyPlaying && !wrap.player.state.playing) {
          if (wrap.player.state.completed) {
            wrap.lastSeekEpochMs = nowMs;
            await wrap.player.seek(Duration(milliseconds: clampedOvMs));
          }
          if (!_disposed && isPlaying.value) {
            await wrap.player.play();
          }
        } else if (!isActivelyPlaying && wrap.player.state.playing) {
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
        if (asset == null ||
            asset.isMissing ||
            !_fileExistsCached(asset.path)) {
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
          playerWrap._lastRate = null;
          playerWrap._lastVolumePct = null;
          playerWrap.lastSeekEpochMs = 0;
          await playerWrap.player.open(Media(asset.path), play: false);
        }

        await playerWrap.applyRate(activeAudio.clip.clampedSpeed);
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
        final audioCompleted = playerWrap.player.state.completed;
        final audioNearEnd =
            activeAudio.sourceTimeMs >= (activeAudio.clip.sourceOutMs - 250);
        if (audioCompleted && isActivelyPlaying && audioNearEnd && !forceSeek) {
          continue;
        }
        final needAudioSeek = shouldCorrectPlaybackDrift(
          forceSeek: forceSeek,
          clipChanged: openedNow,
          isPlaying: isActivelyPlaying,
          isRamped: false,
          driftMs: driftMs,
          msSincePlayStart: nowMs - _playStartedEpochMs,
          msSinceLastSeek: nowMs - playerWrap.lastSeekEpochMs,
          isCompleted: audioCompleted,
        );
        if (needAudioSeek) {
          playerWrap.lastSeekEpochMs = nowMs;
          await playerWrap.player
              .seek(Duration(milliseconds: activeAudio.sourceTimeMs));
        }
        if (isActivelyPlaying && !playerWrap.player.state.playing) {
          if (playerWrap.player.state.completed) {
            playerWrap.lastSeekEpochMs = nowMs;
            await playerWrap.player
                .seek(Duration(milliseconds: activeAudio.sourceTimeMs));
          }
          if (!_disposed && isPlaying.value) {
            await playerWrap.player.play();
          }
        } else if (!isActivelyPlaying && playerWrap.player.state.playing) {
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

  Future<PreviewLayerState> _syncSingleVideoSlot({
    required CutkelProject project,
    required VideoClipSlot videoSlot,
    required int timelineMs,
    required int slotIndex,
    required bool forceSeek,
    required bool allowPlay,
    required double audioMixWeight,
    required bool inDualTransition,
  }) async {
    final slotPlayer = _videoSlots[slotIndex];
    final localOffsetMs = (timelineMs - videoSlot.timelineStartMs)
        .clamp(0, videoSlot.timelineDurationMs);
    final evaluatedKf = KeyframeEvaluator.evaluate(
      videoSlot.clip.keyframes,
      localOffsetMs,
    );
    final asset = project.assetById(videoSlot.clip.assetId);

    if (asset == null || asset.isMissing || !_fileExistsCached(asset.path)) {
      await slotPlayer.player.pause();
      return PreviewLayerState(
        slotIndex: slotIndex,
        hasContent: true,
        isMissingMedia: true,
      );
    }

    if (asset.type == MediaAssetType.image) {
      await slotPlayer.player.pause();
      return PreviewLayerState(
        slotIndex: slotIndex,
        imagePath: asset.path,
        hasContent: true,
        colorAdjustments: videoSlot.clip.colorAdjustments,
        visualEffects: videoSlot.clip.visualEffects,
        clipTransform: videoSlot.clip.transform,
        evaluatedTransform: evaluatedKf,
      );
    }

    final useReversedCache = videoSlot.clip.hasValidReversedCache &&
        _fileExistsCached(videoSlot.clip.reversedCachePath!);
    final playPath = resolvePreviewMediaPath(
      asset: asset,
      proxyModeEnabled: _proxyModeEnabled,
      proxyPathsByAssetId: _proxyPathsByAssetId,
      reversedCachePath: videoSlot.clip.reversedCachePath,
      useReversedCache: useReversedCache,
      fileExists: _fileExistsCached,
    );

    final clipChanged = slotPlayer.loadedClipId != videoSlot.clip.id ||
        slotPlayer.loadedPath != playPath;
    await slotPlayer.openIfNeeded(videoSlot.clip.id, playPath);
    final instantSpeed = videoSlot.clip.instantSpeedAtLocalMs(localOffsetMs);
    final isRamped = videoSlot.clip.hasSpeedRamp;
    await slotPlayer.applyRate(
      instantSpeed,
      isRamped: isRamped,
    );

    final fadeGain = videoSlot.clip.fadeGainAt(localOffsetMs);
    final vol = (_previewMuted || project.videoTrackMuted || !asset.hasAudio)
        ? 0.0
        : videoSlot.clip.effectiveVolume * fadeGain * audioMixWeight;
    await slotPlayer.applyVolume(vol);
    await slotPlayer.applyAudioDsp(
      denoiseEnabled: videoSlot.clip.denoiseEnabled,
      normalizeAudio: videoSlot.clip.normalizeAudio,
    );

    final rawSourceMs = videoSlot.clip.sourceTimeAtLocalMs(localOffsetMs);
    final minSourceMs = useReversedCache ? 0 : videoSlot.clip.sourceInMs;
    final maxSourceMs = useReversedCache
        ? videoSlot.clip.sourceDurationMs
        : videoSlot.clip.sourceOutMs;
    final rawTargetSourceMs = useReversedCache
        ? (rawSourceMs - videoSlot.clip.sourceInMs)
            .clamp(0, videoSlot.clip.sourceDurationMs)
        : rawSourceMs;
    final clampedTargetSourceMs = clampVideoSeekSourceMs(
      targetSourceMs: rawTargetSourceMs,
      minSourceMs: minSourceMs,
      maxSourceMs: maxSourceMs,
    );

    final currentPosMs = slotPlayer.player.state.position.inMilliseconds;
    final driftMs = (currentPosMs - rawTargetSourceMs).abs();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isActivelyPlaying = allowPlay && isPlaying.value;
    final clipCompleted = slotPlayer.player.state.completed;

    // Gentle hardware-audio clock phase-lock for continuous single-clip
    // constant-speed playback: keeps Dart's playhead smoothly aligned with
    // libmpv's true audio clock without EVER triggering backward micro-seeks.
    if (isActivelyPlaying &&
        !forceSeek &&
        !clipChanged &&
        !isRamped &&
        !clipCompleted &&
        !inDualTransition &&
        slotPlayer.player.state.playing &&
        (nowMs - _playStartedEpochMs) >= 900 &&
        (nowMs - slotPlayer.lastSeekEpochMs) >= 900 &&
        currentPosMs > minSourceMs &&
        currentPosMs != slotPlayer.lastObservedPosMs) {
      slotPlayer.lastObservedPosMs = currentPosMs;
      final speed = videoSlot.clip.clampedSpeed;
      final mpvTimelineMs = videoSlot.timelineStartMs +
          ((currentPosMs - minSourceMs) / speed).round();
      final clockErrorMs = mpvTimelineMs - timelineMs;
      if (clockErrorMs.abs() >= 80 && clockErrorMs.abs() <= 600) {
        final nudgeMs = (clockErrorMs * 0.2).round();
        if (nudgeMs > 0 || (nudgeMs < 0 && clockErrorMs < -120)) {
          _playAnchorTimelineMs += nudgeMs;
        }
      }
    }

    final nearClipEnd = rawTargetSourceMs >= (maxSourceMs - 250);
    if (clipCompleted && isActivelyPlaying && nearClipEnd && !forceSeek) {
      // libmpv naturally reached EOF at the end of this clip!
      // NEVER call player.play() here: media_kit's Player.play() automatically
      // seeks to Duration.zero when state.completed is true, snapping the
      // preview back to frame 00:00. keep-open=yes holds the final outro frame.
      final totalDur = effectiveDurationMs(project);
      if (!inDualTransition && videoSlot.timelineEndMs >= totalDur - 50) {
        playheadMs.value = totalDur;
        _finishPlaybackAtEnd();
      }
    } else {
      final needSeek = shouldCorrectPlaybackDrift(
        forceSeek: forceSeek,
        clipChanged: clipChanged,
        isPlaying: isActivelyPlaying,
        isRamped: isRamped,
        driftMs: driftMs,
        msSincePlayStart: nowMs - _playStartedEpochMs,
        msSinceLastSeek: nowMs - slotPlayer.lastSeekEpochMs,
        isCompleted: clipCompleted,
      );

      if (needSeek) {
        slotPlayer.lastSeekEpochMs = nowMs;
        slotPlayer.lastObservedPosMs = -1;
        await slotPlayer.player.seek(
          Duration(milliseconds: clampedTargetSourceMs),
        );
      }

      if (isActivelyPlaying) {
        if (!slotPlayer.player.state.playing) {
          // If media_kit still reports completed (e.g., playing from mid-clip
          // after a prior EOF), seek to the intended frame first to clear
          // completed instead of letting Player.play() reset to 00:00.
          if (slotPlayer.player.state.completed) {
            slotPlayer.lastSeekEpochMs = nowMs;
            slotPlayer.lastObservedPosMs = -1;
            await slotPlayer.player.seek(
              Duration(milliseconds: clampedTargetSourceMs),
            );
          }
          if (!_disposed && isPlaying.value) {
            await slotPlayer.player.play();
          }
        }
      } else {
        if (slotPlayer.player.state.playing) {
          await slotPlayer.player.pause();
        }
      }
    }

    return PreviewLayerState(
      slotIndex: slotIndex,
      hasContent: true,
      colorAdjustments: videoSlot.clip.colorAdjustments,
      visualEffects: videoSlot.clip.visualEffects,
      clipTransform: videoSlot.clip.transform,
      evaluatedTransform: evaluatedKf,
    );
  }

  int _resolveTransitionFromSlotIndex(String fromClipId, String toClipId) {
    for (final slot in _videoSlots) {
      if (slot.loadedClipId == fromClipId) return slot.index;
    }
    for (final slot in _videoSlots) {
      if (slot.loadedClipId == toClipId) return 1 - slot.index;
    }
    return _activeSlotIdx;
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
