import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../shared/glass_widgets.dart';
import 'image_compressor_screen.dart';
import 'media_tools_logic.dart';
import 'quick_tools_screens.dart';
import 'text_to_speech_screen.dart';
import 'video_compressor_screen.dart';

/// Returns the crisp monochrome icon representing each offline media tool.
IconData iconForMediaTool(MediaToolKind kind) => switch (kind) {
      MediaToolKind.compressVideo => Icons.video_file_outlined,
      MediaToolKind.compressImage => Icons.compress_outlined,
      MediaToolKind.quickTrim => Icons.content_cut_outlined,
      MediaToolKind.videoToAudio => Icons.audiotrack_outlined,
      MediaToolKind.textToSpeech => Icons.record_voice_over_outlined,
      MediaToolKind.mergeVideos => Icons.merge_type_outlined,
      MediaToolKind.muteVideo => Icons.volume_off_outlined,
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
    MediaToolKind.speedReverse => const SpeedReverseScreen(),
    MediaToolKind.resizeRatio => const ResizeAspectScreen(),
    MediaToolKind.formatConverter => const FormatConverterScreen(),
    MediaToolKind.extractFrame => const ExtractFrameScreen(),
    MediaToolKind.burnSubtitles => const BurnSubtitlesScreen(),
  };
  return pushKosmoricRoute<void>(context, page);
}

/// Tab 2 (`Tools`) inside Cutkel's unified 4-tab shell:
/// Categorized, searchable 100% offline media utilities featuring flagship
/// Video & Image Compressors side-by-side plus 9 high-utility quick tools
/// (strictly zero Video-to-GIF, zero cloud, zero AI).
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
  MediaToolCategory _category = MediaToolCategory.all;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<MediaToolKind> _filteredTools() {
    final q = _searchCtrl.text.trim().toLowerCase();
    return MediaToolKind.values.where((tool) {
      if (_category != MediaToolCategory.all && tool.category != _category) {
        return false;
      }
      if (q.isEmpty) return true;
      return tool.title.toLowerCase().contains(q) ||
          tool.description.toLowerCase().contains(q) ||
          tool.category.label.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final tools = _filteredTools();
    final isFiltered =
        _category != MediaToolCategory.all || _searchCtrl.text.trim().isNotEmpty;

    return Column(
      children: <Widget>[
        KosmoricGlass(
          borderRadius: BorderRadius.zero,
          bottomEdgeOnly: true,
          showShadow: false,
          sigma: 14,
          tint: AppTheme.glassSurface,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                widget.isDesktop ? 28 : 16,
                14,
                widget.isDesktop ? 28 : 16,
                14,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Text(
                    'Tools',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.4,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 40,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search tools...',
                        prefixIcon: const Icon(
                          Icons.search,
                          size: 17,
                          color: AppTheme.textMuted,
                        ),
                        suffixIcon: _searchCtrl.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(
                                  Icons.close,
                                  size: 15,
                                  color: AppTheme.textSecondary,
                                ),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {});
                                },
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: constraints.maxWidth,
                          ),
                          child: IntrinsicWidth(
                            child: GlidingGlassSegmentedControl<
                                MediaToolCategory>(
                              enableBlur: false,
                              frostedThumb: true,
                              borderRadius: 999,
                              padding: const EdgeInsets.all(4),
                              segmentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              fontSize: 12,
                              selectedValue: _category,
                              onSelected: (cat) =>
                                  setState(() => _category = cat),
                              segments: const <GlidingSegment<
                                  MediaToolCategory>>[
                                GlidingSegment<MediaToolCategory>(
                                  value: MediaToolCategory.all,
                                  label: 'All',
                                ),
                                GlidingSegment<MediaToolCategory>(
                                  value: MediaToolCategory.compress,
                                  label: 'Compress',
                                ),
                                GlidingSegment<MediaToolCategory>(
                                  value: MediaToolCategory.quickEdit,
                                  label: 'Quick Edit',
                                ),
                                GlidingSegment<MediaToolCategory>(
                                  value: MediaToolCategory.audioConvert,
                                  label: 'Audio',
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: tools.isEmpty
              ? Center(
                  child: Text(
                    'No tools match "${_searchCtrl.text.trim()}"',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              : SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    widget.isDesktop ? 28 : 16,
                    18,
                    widget.isDesktop ? 28 : 16,
                    widget.isDesktop ? 32 : 108,
                  ),
                  child: isFiltered
                      ? _buildToolGrid(tools)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _sectionHeader('COMPRESS & OPTIMIZE'),
                            const SizedBox(height: 10),
                            _buildFlagshipCompressRow(),
                            const SizedBox(height: 24),
                            _sectionHeader('QUICK EDIT'),
                            const SizedBox(height: 10),
                            _buildToolGrid(
                              MediaToolKind.values
                                  .where(
                                    (t) =>
                                        t.category ==
                                        MediaToolCategory.quickEdit,
                                  )
                                  .toList(),
                            ),
                            const SizedBox(height: 24),
                            _sectionHeader('AUDIO & CONVERT'),
                            const SizedBox(height: 10),
                            _buildToolGrid(
                              MediaToolKind.values
                                  .where(
                                    (t) =>
                                        t.category ==
                                        MediaToolCategory.audioConvert,
                                  )
                                  .toList(),
                            ),
                          ],
                        ),
                ),
        ),
      ],
    );
  }

  Widget _buildFlagshipCompressRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 520;
        final cards = <Widget>[
          _FlagshipToolCard(
            kind: MediaToolKind.compressVideo,
            badge: '4 TIERS · TARGET MB',
            onTap: () => openMediaTool(context, MediaToolKind.compressVideo),
          ),
          _FlagshipToolCard(
            kind: MediaToolKind.compressImage,
            badge: 'BATCH · JPG / WEBP',
            onTap: () => openMediaTool(context, MediaToolKind.compressImage),
          ),
        ];
        if (wide) {
          return Row(
            children: <Widget>[
              Expanded(child: cards[0]),
              const SizedBox(width: 12),
              Expanded(child: cards[1]),
            ],
          );
        }
        return Column(
          children: <Widget>[
            cards[0],
            const SizedBox(height: 10),
            cards[1],
          ],
        );
      },
    );
  }

  Widget _buildToolGrid(List<MediaToolKind> tools) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 920
            ? 3
            : (constraints.maxWidth >= 540 ? 2 : 1);
        if (cols == 1) {
          return Column(
            children: tools
                .map(
                  (tool) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _ToolRowCard(
                      kind: tool,
                      onTap: () => openMediaTool(context, tool),
                    ),
                  ),
                )
                .toList(),
          );
        }

        final rows = <Widget>[];
        for (var i = 0; i < tools.length; i += cols) {
          final slice = tools.sublist(i, (i + cols).clamp(0, tools.length));
          rows.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (var j = 0; j < cols; j++) ...<Widget>[
                    if (j > 0) const SizedBox(width: 12),
                    Expanded(
                      child: j < slice.length
                          ? _ToolRowCard(
                              kind: slice[j],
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
      },
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.9,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}

class _FlagshipToolCard extends StatefulWidget {
  const _FlagshipToolCard({
    required this.kind,
    required this.badge,
    required this.onTap,
  });

  final MediaToolKind kind;
  final String badge;
  final VoidCallback onTap;

  @override
  State<_FlagshipToolCard> createState() => _FlagshipToolCardState();
}

class _FlagshipToolCardState extends State<_FlagshipToolCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return TactileScale(
      pressedScale: 0.97,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: _hovered ? AppTheme.elevated : AppTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: _hovered ? AppTheme.accent : AppTheme.borderStrong,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: AppTheme.quickCircleBg,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: AppTheme.glassBorderTop),
                        ),
                        child: Icon(
                          iconForMediaTool(widget.kind),
                          size: 21,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.background,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Text(
                          widget.badge,
                          style: AppTheme.monoStyle.copyWith(
                            fontSize: 9,
                            letterSpacing: 0.4,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    widget.kind.title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.kind.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolRowCard extends StatefulWidget {
  const _ToolRowCard({
    required this.kind,
    required this.onTap,
  });

  final MediaToolKind kind;
  final VoidCallback onTap;

  @override
  State<_ToolRowCard> createState() => _ToolRowCardState();
}

class _ToolRowCardState extends State<_ToolRowCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return TactileScale(
      pressedScale: 0.975,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: _hovered ? AppTheme.elevated : AppTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: _hovered ? AppTheme.accent : AppTheme.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.elevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.borderStrong),
                    ),
                    child: Icon(
                      iconForMediaTool(widget.kind),
                      size: 19,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.kind.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.kind.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            height: 1.35,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: AppTheme.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
