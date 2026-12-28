import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../shared/glass_widgets.dart';
import 'image_compressor_screen.dart';
import 'media_tools_logic.dart';
import 'quick_tools_screens.dart';
import 'remove_silence_screen.dart';
import 'text_to_speech_screen.dart';
import 'video_compressor_screen.dart';

String _localizedCategoryTab(
  CutkelLocalizations l10n,
  MediaToolCategory cat,
) =>
    switch (cat) {
      MediaToolCategory.compress => l10n.catCompress,
      MediaToolCategory.quickEdit => l10n.catEdit,
      MediaToolCategory.audio => l10n.catAudio,
      MediaToolCategory.convert => l10n.catConvert,
    };

String _localizedCategorySection(
  CutkelLocalizations l10n,
  MediaToolCategory cat,
) =>
    switch (cat) {
      MediaToolCategory.compress => l10n.catCompress,
      MediaToolCategory.quickEdit => l10n.catQuickEdit,
      MediaToolCategory.audio => l10n.catAudio,
      MediaToolCategory.convert => l10n.catConvert,
    };

String _localizedToolLabel(CutkelLocalizations l10n, MediaToolKind kind) =>
    switch (kind) {
      MediaToolKind.compressVideo => l10n.toolCompressVideo,
      MediaToolKind.compressImage => l10n.toolCompressImage,
      MediaToolKind.quickTrim => l10n.toolQuickTrim,
      MediaToolKind.videoToAudio => l10n.toolVideoToAudio,
      MediaToolKind.textToSpeech => l10n.toolTextToSpeech,
      MediaToolKind.mergeVideos => l10n.toolMergeVideos,
      MediaToolKind.muteVideo => l10n.toolMuteVideo,
      MediaToolKind.removeSilence => l10n.toolRemoveSilence,
      MediaToolKind.speedReverse => l10n.toolSpeedReverse,
      MediaToolKind.resizeRatio => l10n.toolResize,
      MediaToolKind.formatConverter => l10n.toolFormatConverter,
      MediaToolKind.extractFrame => l10n.toolExtractFrame,
      MediaToolKind.burnSubtitles => l10n.toolBurnSubtitles,
    };

/// Returns the crisp monochrome icon representing each offline media tool.
IconData iconForMediaTool(MediaToolKind kind) => switch (kind) {
      MediaToolKind.compressVideo => Icons.video_file_outlined,
      MediaToolKind.compressImage => Icons.compress_outlined,
      MediaToolKind.quickTrim => Icons.content_cut_outlined,
      MediaToolKind.videoToAudio => Icons.audiotrack_outlined,
      MediaToolKind.textToSpeech => Icons.record_voice_over_outlined,
      MediaToolKind.mergeVideos => Icons.merge_type_outlined,
      MediaToolKind.muteVideo => Icons.volume_off_outlined,
      MediaToolKind.removeSilence => Icons.graphic_eq_outlined,
      MediaToolKind.speedReverse => Icons.speed_outlined,
      MediaToolKind.resizeRatio => Icons.aspect_ratio_outlined,
      MediaToolKind.formatConverter => Icons.transform_outlined,
      MediaToolKind.extractFrame => Icons.camera_alt_outlined,
      MediaToolKind.burnSubtitles => Icons.subtitles_outlined,
    };

/// Navigates with Cutkel's smooth `220ms` fade+scale route transition into any
/// standalone offline tool screen.
Future<void> openMediaTool(BuildContext context, MediaToolKind kind) {
  final Widget page = switch (kind) {
    MediaToolKind.compressVideo => const VideoCompressorScreen(),
    MediaToolKind.compressImage => const ImageCompressorScreen(),
    MediaToolKind.quickTrim => const QuickTrimScreen(),
    MediaToolKind.videoToAudio => const VideoToAudioScreen(),
    MediaToolKind.textToSpeech => const TextToSpeechScreen(),
    MediaToolKind.mergeVideos => const MergeVideosScreen(),
    MediaToolKind.muteVideo => const MuteVideoScreen(),
    MediaToolKind.removeSilence => const RemoveSilenceScreen(),
    MediaToolKind.speedReverse => const SpeedReverseScreen(),
    MediaToolKind.resizeRatio => const ResizeAspectScreen(),
    MediaToolKind.formatConverter => const FormatConverterScreen(),
    MediaToolKind.extractFrame => const ExtractFrameScreen(),
    MediaToolKind.burnSubtitles => const BurnSubtitlesScreen(),
  };
  return pushKosmoricRoute<void>(context, page);
}

/// Tab 2 (`Tools`) inside Cutkel's unified 4-tab shell:
/// Airy Scankel-parity layout featuring a minimal header with expandable
/// search, smoked-glass category capsule (`Compress | Edit | Audio | Convert`),
/// and one continuous `SingleChildScrollView` + `Column` of 4-column circular
/// monochrome icon grids (zero bulky cards, zero Video-to-GIF, zero cloud/AI).
class ToolsHubView extends StatefulWidget {
  const ToolsHubView({
    super.key,
    required this.isDesktop,
  });

  final bool isDesktop;

  @override
  State<ToolsHubView> createState() => _ToolsHubViewState();
}

class _ToolsHubViewState extends State<ToolsHubView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  final Map<MediaToolCategory, GlobalKey> _sectionKeys =
      <MediaToolCategory, GlobalKey>{
    for (final cat in MediaToolCategory.values) cat: GlobalKey(),
  };

  MediaToolCategory _activeCategory = MediaToolCategory.compress;
  bool _searchOpen = false;
  bool _isProgrammaticScrolling = false;
  int _programmaticScrollToken = 0;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_handleManualScroll);
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_handleManualScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    HapticFeedback.selectionClick();
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchCtrl.clear();
        _searchFocus.unfocus();
      }
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen) {
          _searchFocus.requestFocus();
        }
      });
    }
  }

  Future<void> _scrollToCategory(MediaToolCategory category) async {
    final token = ++_programmaticScrollToken;
    setState(() {
      _activeCategory = category;
      _isProgrammaticScrolling = true;
    });

    if (!_scrollCtrl.hasClients) {
      if (token == _programmaticScrollToken) {
        _isProgrammaticScrolling = false;
      }
      return;
    }

    try {
      double? targetOffset;
      if (category == MediaToolCategory.compress) {
        targetOffset = 0.0;
      } else {
        final sectionCtx = _sectionKeys[category]?.currentContext;
        final viewportCtx = _viewportKey.currentContext;
        final sectionBox = sectionCtx?.findRenderObject() as RenderBox?;
        final viewportBox = viewportCtx?.findRenderObject() as RenderBox?;
        if (sectionBox != null &&
            viewportBox != null &&
            sectionBox.attached &&
            viewportBox.attached) {
          final dy = sectionBox
              .localToGlobal(Offset.zero, ancestor: viewportBox)
              .dy;
          // Land cleanly below the floating 52px glass category capsule
          targetOffset = (_scrollCtrl.offset + dy - 70.0).clamp(
            0.0,
            _scrollCtrl.position.maxScrollExtent,
          );
        }
      }

      if (targetOffset != null) {
        await _scrollCtrl.animateTo(
          targetOffset,
          duration: const Duration(milliseconds: 340),
          curve: Curves.easeOutCubic,
        );
      }
    } finally {
      if (token == _programmaticScrollToken) {
        _isProgrammaticScrolling = false;
      }
    }
  }

  void _handleManualScroll() {
    if (_isProgrammaticScrolling ||
        !_scrollCtrl.hasClients ||
        _searchCtrl.text.trim().isNotEmpty) {
      return;
    }

    final viewportBox =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.attached) return;

    final pos = _scrollCtrl.position;
    if (pos.pixels <= 4.0) {
      if (_activeCategory != MediaToolCategory.compress) {
        setState(() => _activeCategory = MediaToolCategory.compress);
      }
      return;
    }

    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 8.0) {
      if (_activeCategory != MediaToolCategory.convert) {
        setState(() => _activeCategory = MediaToolCategory.convert);
      }
      return;
    }

    MediaToolCategory resolved = MediaToolCategory.compress;
    for (final cat in MediaToolCategory.values) {
      final box =
          _sectionKeys[cat]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
      if (dy <= 116.0) {
        resolved = cat;
      }
    }

    if (resolved != _activeCategory) {
      setState(() => _activeCategory = resolved);
    }
  }

  List<MediaToolKind> _toolsForCategory(MediaToolCategory cat) {
    return MediaToolKind.values
        .where((tool) => tool.category == cat)
        .toList(growable: false);
  }

  List<MediaToolKind> _searchResults(
    String query,
    CutkelLocalizations l10n,
  ) {
    final q = query.trim().toLowerCase();
    return MediaToolKind.values.where((tool) {
      return tool.title.toLowerCase().contains(q) ||
          tool.shortLabel.toLowerCase().contains(q) ||
          _localizedToolLabel(l10n, tool).toLowerCase().contains(q) ||
          tool.description.toLowerCase().contains(q) ||
          tool.category.sectionTitle.toLowerCase().contains(q) ||
          _localizedCategorySection(l10n, tool.category)
              .toLowerCase()
              .contains(q);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final padX = widget.isDesktop ? 28.0 : 16.0;
    final query = _searchCtrl.text.trim();
    final isSearching = query.isNotEmpty;

    return ColoredBox(
      color: AppTheme.hubBackground,
      child: Column(
        children: <Widget>[
          SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(padX, 14, padX, 12),
              child: SizedBox(
                height: 40,
                child: _searchOpen
                    ? TextField(
                        key: const ValueKey<String>('tools_search_field'),
                        controller: _searchCtrl,
                        focusNode: _searchFocus,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(
                          fontSize: 14.5,
                          color: AppTheme.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: l10n.searchToolsHint,
                          hintStyle: const TextStyle(
                            fontSize: 14.5,
                            color: AppTheme.textMuted,
                          ),
                          filled: true,
                          fillColor: AppTheme.hubInputBg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                              color: AppTheme.hubHairline,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                              color: AppTheme.hubHairline,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                              color: AppTheme.borderStrong,
                            ),
                          ),
                          prefixIcon: const Icon(
                            Icons.search,
                            size: 19,
                            color: AppTheme.textMuted,
                          ),
                          suffixIcon: IconButton(
                            tooltip: l10n.actionCancel,
                            icon: const Icon(
                              Icons.close,
                              size: 16,
                              color: AppTheme.textSecondary,
                            ),
                            onPressed: _toggleSearch,
                          ),
                        ),
                      )
                    : Row(
                        children: <Widget>[
                          Text(
                            l10n.navTools,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.45,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          TactileScale(
                            child: IconButton(
                              key: const ValueKey<String>(
                                'tools_search_toggle',
                              ),
                              tooltip: l10n.searchHint,
                              visualDensity: VisualDensity.compact,
                              onPressed: _toggleSearch,
                              icon: const Icon(
                                Icons.search,
                                size: 22,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),

          // Continuous scrollable tools body with live-blurred floating top
          // glass category capsule (matching Scankel 1:1 — icons glide and
          // softly blur right behind BOTH the top capsule and bottom dock!)
          Expanded(
            key: _viewportKey,
            child: isSearching
                ? _buildSearchBody(query, padX, l10n)
                : Stack(
                    children: <Widget>[
                      SingleChildScrollView(
                        key: const ValueKey<String>('tools_scroll_view'),
                        controller: _scrollCtrl,
                        padding: EdgeInsets.fromLTRB(
                          padX,
                          70,
                          padX,
                          widget.isDesktop ? 56 : 240,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                for (var i = 0;
                                    i < MediaToolCategory.values.length;
                                    i++) ...<Widget>[
                                  if (i > 0) const SizedBox(height: 36),
                                  _buildCategorySection(
                                    MediaToolCategory.values[i],
                                    l10n,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Floating Scankel-exact 52px live-blur glass category capsule
                      Positioned(
                        top: 0,
                        left: padX,
                        right: padX,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child:
                                GlidingGlassSegmentedControl<MediaToolCategory>(
                              key: const ValueKey<String>(
                                'tools_category_capsule',
                              ),
                              height: 52,
                              sigma: 20,
                              enableBlur: true,
                              frostedThumb: true,
                              proportionalWidths: true,
                              showShadow: true,
                              trackTint: AppTheme.glassDockSurface,
                              topBorderColor: AppTheme.glassBorderTop,
                              bottomBorderColor: AppTheme.glassBorderBottom,
                              borderRadius: 999,
                              padding: const EdgeInsets.all(5),
                              segmentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              fontSize: 13.5,
                              selectedValue: _activeCategory,
                              onSelected: (cat) =>
                                  unawaited(_scrollToCategory(cat)),
                              segments: MediaToolCategory.values
                                  .map(
                                    (cat) => GlidingSegment<MediaToolCategory>(
                                      value: cat,
                                      label: _localizedCategoryTab(l10n, cat),
                                    ),
                                  )
                                  .toList(growable: false),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBody(
    String query,
    double padX,
    CutkelLocalizations l10n,
  ) {
    final matches = _searchResults(query, l10n);
    if (matches.isEmpty) {
      return Center(
        child: Text(
          'No tools match "$query"',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        padX,
        14,
        padX,
        widget.isDesktop ? 44 : 124,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _buildCircularGrid(matches, l10n),
        ),
      ),
    );
  }

  Widget _buildCategorySection(
    MediaToolCategory category,
    CutkelLocalizations l10n,
  ) {
    final tools = _toolsForCategory(category);
    return Container(
      key: _sectionKeys[category],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, bottom: 16),
            child: Text(
              _localizedCategorySection(l10n, category),
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.25,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          _buildCircularGrid(tools, l10n),
        ],
      ),
    );
  }

  /// Airy 4-column monochrome circular icon grid matching Scankel 1:1.
  Widget _buildCircularGrid(
    List<MediaToolKind> tools,
    CutkelLocalizations l10n,
  ) {
    const int cols = 4;
    final rows = <Widget>[];
    for (var i = 0; i < tools.length; i += cols) {
      final slice = tools.sublist(i, (i + cols).clamp(0, tools.length));
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + cols < tools.length ? 18 : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (var j = 0; j < cols; j++) ...<Widget>[
                if (j > 0) const SizedBox(width: 8),
                Expanded(
                  child: j < slice.length
                      ? _CircularToolItem(
                          kind: slice[j],
                          label: _localizedToolLabel(l10n, slice[j]),
                          onTap: () => openMediaTool(context, slice[j]),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

class _CircularToolItem extends StatefulWidget {
  const _CircularToolItem({
    required this.kind,
    required this.label,
    required this.onTap,
  });

  final MediaToolKind kind;
  final String label;
  final VoidCallback onTap;

  @override
  State<_CircularToolItem> createState() => _CircularToolItemState();
}

class _CircularToolItemState extends State<_CircularToolItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return TactileScale(
      pressedScale: 0.94,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _hovered
                        ? AppTheme.elevated
                        : AppTheme.hubCircleBg,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _hovered
                          ? AppTheme.borderStrong
                          : AppTheme.hubCircleBorder,
                      width: 1,
                    ),
                  ),
                  child: Icon(
                    iconForMediaTool(widget.kind),
                    size: 22,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.25,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFFE4E4E7),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
