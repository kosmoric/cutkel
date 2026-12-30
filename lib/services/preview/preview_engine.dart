import 'package:material_ui/material_ui.dart';

import '../../domain/models/canvas_background.dart';
import '../../domain/models/clip_transform.dart';
import '../../domain/models/clip_transition.dart';
import '../../domain/models/color_adjustments.dart';
import '../../domain/models/project.dart';
import '../../domain/models/transform_keyframe.dart';
import '../../domain/models/visual_effects.dart';

/// Visual description of a single video/image clip layer on the Preview Stage.
/// Used for both normal single-clip playback and simultaneous A → B transition
/// compositing.
class PreviewLayerState {
  const PreviewLayerState({
    this.imagePath,
    this.slotIndex = 0,
    this.isMissingMedia = false,
    this.hasContent = false,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.visualEffects = VisualEffects.none,
    this.clipTransform = ClipTransform.none,
    this.evaluatedTransform = const EvaluatedTransform(),
  });

  final String? imagePath;
  final int slotIndex;
  final bool isMissingMedia;
  final bool hasContent;
  final ColorAdjustments colorAdjustments;
  final VisualEffects visualEffects;
  final ClipTransform clipTransform;
  final EvaluatedTransform evaluatedTransform;

  @override
  bool operator ==(Object other) =>
      other is PreviewLayerState &&
      other.imagePath == imagePath &&
      other.slotIndex == slotIndex &&
      other.isMissingMedia == isMissingMedia &&
      other.hasContent == hasContent &&
      other.colorAdjustments == colorAdjustments &&
      other.visualEffects == visualEffects &&
      other.clipTransform == clipTransform &&
      other.evaluatedTransform == evaluatedTransform;

  @override
  int get hashCode => Object.hash(
        imagePath,
        slotIndex,
        isMissingMedia,
        hasContent,
        colorAdjustments,
        visualEffects,
        clipTransform,
        evaluatedTransform,
      );
}

/// Describes which visual state the Preview Stage should render right now.
class PreviewVisualState {
  const PreviewVisualState({
    this.imagePath,
    this.activeSlotIndex = 0,
    this.isMissingMedia = false,
    this.hasContent = false,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.visualEffects = VisualEffects.none,
    this.clipTransform = ClipTransform.none,
    this.evaluatedTransform = const EvaluatedTransform(),
    this.canvasBackground = CanvasBackgroundMode.solidBlack,
    this.transitionType = TransitionType.none,
    this.transitionProgress = 0.0,
    this.transitionFromLayer,
    this.transitionToLayer,
  });

  final String? imagePath;
  final int activeSlotIndex;
  final bool isMissingMedia;
  final bool hasContent;
  final ColorAdjustments colorAdjustments;
  final VisualEffects visualEffects;
  final ClipTransform clipTransform;
  final EvaluatedTransform evaluatedTransform;
  final CanvasBackgroundMode canvasBackground;
  final TransitionType transitionType;
  final double transitionProgress;

  /// Outgoing clip A layer during an active A → B transition window.
  final PreviewLayerState? transitionFromLayer;

  /// Incoming clip B layer during an active A → B transition window.
  final PreviewLayerState? transitionToLayer;

  bool get isDualTransition =>
      transitionType != TransitionType.none &&
      transitionFromLayer != null &&
      transitionToLayer != null;

  @override
  bool operator ==(Object other) =>
      other is PreviewVisualState &&
      other.imagePath == imagePath &&
      other.activeSlotIndex == activeSlotIndex &&
      other.isMissingMedia == isMissingMedia &&
      other.hasContent == hasContent &&
      other.colorAdjustments == colorAdjustments &&
      other.visualEffects == visualEffects &&
      other.clipTransform == clipTransform &&
      other.evaluatedTransform == evaluatedTransform &&
      other.canvasBackground == canvasBackground &&
      other.transitionType == transitionType &&
      (other.transitionProgress - transitionProgress).abs() < 1e-4 &&
      other.transitionFromLayer == transitionFromLayer &&
      other.transitionToLayer == transitionToLayer;

  @override
  int get hashCode => Object.hash(
        imagePath,
        activeSlotIndex,
        isMissingMedia,
        hasContent,
        colorAdjustments,
        visualEffects,
        clipTransform,
        evaluatedTransform,
        canvasBackground,
        transitionType,
        (transitionProgress * 1000).round(),
        transitionFromLayer,
        transitionToLayer,
      );
}

/// Abstract real-time preview engine interface so platform playback backends
/// stay cleanly decoupled from the timeline UI and domain logic.
abstract class PreviewEngine {
  ValueNotifier<int> get playheadMs;
  ValueNotifier<bool> get isPlaying;
  ValueNotifier<PreviewVisualState> get visualState;

  /// Builds the live main video/image surface with background fill, crop,
  /// flip, rotate, color grading, keyframe animation, and true A → B transitions.
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain});

  /// Builds a live muted video surface for a Picture-in-Picture overlay clip.
  Widget buildOverlayVideoSurface(
    String overlayClipId, {
    BoxFit fit = BoxFit.contain,
  });

  /// Updates the active project reference and re-syncs if stopped.
  Future<void> syncProject(CutkelProject project);

  /// Seeks all preview players to [timelineMs].
  /// Set [exact] to `false` while rapidly scrubbing to coalesce seeks.
  Future<void> seekTo(int timelineMs, {bool exact = true});

  Future<void> play();
  Future<void> pause();
  Future<void> togglePlayPause();

  void setPreviewMuted(bool muted);
  bool get previewMuted;

  /// Updates Proxy Editing Mode state for live preview playback.
  /// Export NEVER reads proxy paths — always uses original full-res assets.
  void setProxyConfig({
    required bool enabled,
    required Map<String, String> proxyPathsByAssetId,
  });

  void attachTicker(TickerProvider vsync);
  Future<void> dispose();
}
