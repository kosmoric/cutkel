import 'package:material_ui/material_ui.dart';

import '../../domain/models/clip_transition.dart';
import '../../domain/models/color_adjustments.dart';
import '../../domain/models/project.dart';

/// Describes which visual state the Preview Stage should render right now.
class PreviewVisualState {
  const PreviewVisualState({
    this.imagePath,
    this.activeSlotIndex = 0,
    this.isMissingMedia = false,
    this.hasContent = false,
    this.colorAdjustments = ColorAdjustments.neutral,
    this.transitionType = TransitionType.none,
    this.transitionProgress = 0.0,
  });

  final String? imagePath;
  final int activeSlotIndex;
  final bool isMissingMedia;
  final bool hasContent;
  final ColorAdjustments colorAdjustments;
  final TransitionType transitionType;
  final double transitionProgress;
}

/// Abstract real-time preview engine interface so platform playback backends
/// stay cleanly decoupled from the timeline UI and domain logic.
abstract class PreviewEngine {
  ValueNotifier<int> get playheadMs;
  ValueNotifier<bool> get isPlaying;
  ValueNotifier<PreviewVisualState> get visualState;

  /// Builds the live main video/image surface with color adjustments & transitions.
  Widget buildVideoSurface({BoxFit fit = BoxFit.contain});

  /// Builds a live muted video surface for a Picture-in-Picture overlay clip.
  Widget buildOverlayVideoSurface(String overlayClipId, {BoxFit fit = BoxFit.contain});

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

  void attachTicker(TickerProvider vsync);
  Future<void> dispose();
}
