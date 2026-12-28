import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/constants/editor_constants.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../domain/models/media_asset.dart';
import '../../../services/media_import/media_picker_service.dart';
import '../editor_controller.dart';

class MediaBinPanel extends StatefulWidget {
  const MediaBinPanel({
    super.key,
    required this.controller,
    required this.editorState,
    required this.activeTab,
    required this.onAddText,
    required this.onOpenVoiceover,
    this.onOpenTts,
    required this.currentPlayheadMs,
    this.fullWidth = false,
  });

  final EditorSessionController controller;
  final EditorState editorState;
  final int activeTab; // 0 = Media, 1 = Text, 2 = Audio
  final VoidCallback onAddText;
  final VoidCallback onOpenVoiceover;
  final VoidCallback? onOpenTts;
  final int Function() currentPlayheadMs;
  final bool fullWidth;

  @override
  State<MediaBinPanel> createState() => _MediaBinPanelState();
}

class _MediaBinPanelState extends State<MediaBinPanel> {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: widget.fullWidth ? double.infinity : 272,
      color: AppTheme.surface,
      child: switch (widget.activeTab) {
        1 => _buildTextToolPanel(),
        2 => _buildAudioPanel(),
        _ => _buildMediaBin(),
      },
    );
  }

  Widget _buildHeader(String title, Widget action) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          const Spacer(),
          action,
        ],
      ),
    );
  }

  Widget _buildMediaBin() {
    final assets = widget.editorState.project.assets;
    final visualAssets = assets.where((a) => a.isVisual).toList();
    final audioAssets =
        assets.where((a) => a.type == MediaAssetType.audio).toList();

    return Column(
      children: <Widget>[
        _buildHeader(
          'Media Bin',
          Text(
            '${assets.length}',
            style: AppTheme.monoStyle.copyWith(
              fontSize: 11,
              color: AppTheme.textMuted,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              FilledButton.icon(
                onPressed: widget.editorState.isImporting
                    ? null
                    : () => widget.controller.importMedia(
                          filter: MediaImportFilter.all,
                          autoAddToTimeline: false,
                          playheadMs: widget.currentPlayheadMs(),
                        ),
                icon: widget.editorState.isImporting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.onAccent,
                        ),
                      )
                    : const Icon(Icons.add, size: 17),
                label: Text(
                  widget.editorState.isImporting
                      ? 'Importing...'
                      : 'Import Local Media',
                ),
              ),
              if (!widget.fullWidth) ...<Widget>[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => widget.controller.addAdjustmentLayer(
                    atMs: widget.currentPlayheadMs(),
                  ),
                  icon: const Icon(Icons.auto_fix_high_outlined, size: 15),
                  label: Text(
                    context.l10n.edAddAdjustmentLayer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: assets.isEmpty
              ? _emptyBinHint(
                  Icons.perm_media_outlined,
                  'No media imported',
                  'Add videos, images, or audio files from your device.',
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  children: <Widget>[
                    if (visualAssets.isNotEmpty) ...<Widget>[
                      _subLabel('VIDEO & IMAGES'),
                      const SizedBox(height: 8),
                      for (final asset in visualAssets) _buildAssetTile(asset),
                    ],
                    if (audioAssets.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      _subLabel('USER AUDIO'),
                      const SizedBox(height: 8),
                      for (final asset in audioAssets) _buildAssetTile(asset),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildAudioPanel() {
    final audioAssets = widget.editorState.project.assets
        .where((a) => a.type == MediaAssetType.audio)
        .toList();

    return Column(
      children: <Widget>[
        _buildHeader('Audio Files', const SizedBox.shrink()),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              FilledButton.icon(
                onPressed: widget.editorState.isImporting
                    ? null
                    : () => widget.controller.importMedia(
                          filter: MediaImportFilter.audio,
                          autoAddToTimeline: true,
                          playheadMs: widget.currentPlayheadMs(),
                        ),
                icon: const Icon(Icons.audiotrack_outlined, size: 16),
                label: const Text('Import Audio File'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: widget.onOpenVoiceover,
                icon: const Icon(Icons.mic_none_outlined, size: 16),
                label: const Text('Record Voiceover (Mic)'),
              ),
              if (widget.onOpenTts != null) ...<Widget>[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: widget.onOpenTts,
                  icon: const Icon(Icons.record_voice_over_outlined, size: 16),
                  label: const Text('Text to Speech (Male Voice)'),
                ),
              ],
              const SizedBox(height: 10),
              const Text(
                'Cutkel includes no built-in music or stock audio. Use your own local audio files, mic recordings, or optional offline male Piper voices.',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppTheme.border),
        Expanded(
          child: audioAssets.isEmpty
              ? _emptyBinHint(
                  Icons.graphic_eq,
                  'No audio files yet',
                  'Import MP3, WAV, M4A, AAC, FLAC, or OGG files from disk.',
                )
              : ListView(
                  padding: const EdgeInsets.all(14),
                  children: audioAssets.map(_buildAssetTile).toList(),
                ),
        ),
      ],
    );
  }

  Widget _buildTextToolPanel() {
    return Column(
      children: <Widget>[
        _buildHeader('Text Overlay', const SizedBox.shrink()),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: widget.onAddText,
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('Add Text at Playhead'),
                ),
                const SizedBox(height: 14),
                const Text(
                  'After adding text, drag it directly on the preview canvas or fine-tune font size, color, background box, position, and duration in the Inspector on the right.',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 20),
                _subLabel('QUICK ADD'),
                const SizedBox(height: 8),
                _quickTextButton('Title Heading', 'Your Title', 0.085, 0.50),
                const SizedBox(height: 8),
                _quickTextButton('Lower Third', 'Caption text', 0.055, 0.84),
                const SizedBox(height: 8),
                _quickTextButton('Top Label', 'Note', 0.048, 0.14),
                const SizedBox(height: 18),
                const Divider(color: AppTheme.border),
                const SizedBox(height: 14),
                _subLabel('FONTS & SUBTITLES (.SRT)'),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: widget.controller.importCustomFont,
                  icon: const Icon(Icons.font_download_outlined, size: 15),
                  label: const Text('Import Font (.ttf / .otf)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => widget.controller.addSubtitleEntry(
                    atMs: widget.currentPlayheadMs(),
                  ),
                  icon: const Icon(Icons.subtitles_outlined, size: 15),
                  label: const Text('Add Subtitle Entry'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: widget.controller.importSrtFile,
                        child: const Text(
                          'Import .srt',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: widget.controller.exportSrtFile,
                        child: const Text(
                          'Export .srt',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Full RTL support (Kurdish Sorani, Arabic, Persian) via native shaping — zero AI auto-captions.',
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.4,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _quickTextButton(
    String label,
    String sample,
    double sizeRatio,
    double posY,
  ) {
    return OutlinedButton(
      onPressed: () {
        widget.controller.addTextOverlay(
          atMs: widget.currentPlayheadMs(),
          text: sample,
        );
        final clips = widget.controller.state?.project.textClips ?? const [];
        if (clips.isNotEmpty) {
          final latest = clips.last;
          widget.controller.updateTextClip(
            latest.id,
            fontSizeRatio: sizeRatio.clamp(
              EditorConstants.minFontSizeRatio,
              EditorConstants.maxFontSizeRatio,
            ),
            positionY: posY,
          );
        }
      },
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        backgroundColor: AppTheme.elevated,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.title, size: 15, color: AppTheme.textPrimary),
          const SizedBox(width: 8),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildAssetTile(MediaAsset asset) {
    final thumbs = widget.editorState.thumbnailsByAssetId[asset.id];
    final previewThumb = (thumbs != null && thumbs.isNotEmpty)
        ? thumbs.first
        : (asset.type == MediaAssetType.image ? asset.path : null);
    final hasThumb = previewThumb != null && File(previewThumb).existsSync();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppTheme.elevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: asset.isMissing ? AppTheme.textPrimary : AppTheme.border,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onDoubleTap: () => widget.controller.addAssetToTimeline(
          asset,
          atMs: widget.currentPlayheadMs(),
        ),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Row(
            children: <Widget>[
              Container(
                width: 48,
                height: 36,
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: AppTheme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasThumb
                    ? Image.file(
                        File(previewThumb),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _assetIcon(asset.type),
                      )
                    : _assetIcon(asset.type),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      asset.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      asset.isMissing
                          ? 'MISSING FILE'
                          : '${asset.type.name.toUpperCase()} • ${TimecodeFormatter.formatCompact(asset.durationMs)}',
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 10,
                        color: asset.isMissing
                            ? AppTheme.textPrimary
                            : AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (asset.isVisual)
                IconButton(
                  tooltip: 'Add as PiP overlay',
                  visualDensity: VisualDensity.compact,
                  onPressed: asset.isMissing
                      ? null
                      : () => widget.controller.addOverlayToTimeline(
                            asset,
                            atMs: widget.currentPlayheadMs(),
                          ),
                  icon: const Icon(
                    Icons.picture_in_picture_alt_outlined,
                    size: 16,
                    color: AppTheme.textSecondary,
                  ),
                ),
              IconButton(
                tooltip: 'Add to timeline',
                visualDensity: VisualDensity.compact,
                onPressed: asset.isMissing
                    ? null
                    : () => widget.controller.addAssetToTimeline(
                          asset,
                          atMs: widget.currentPlayheadMs(),
                        ),
                icon: const Icon(
                  Icons.add_circle_outline,
                  size: 18,
                  color: AppTheme.textPrimary,
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(
                  Icons.more_horiz,
                  size: 15,
                  color: AppTheme.textMuted,
                ),
                padding: EdgeInsets.zero,
                onSelected: (v) {
                  if (v == 'remove') {
                    widget.controller.removeAssetFromBin(asset.id);
                  }
                },
                itemBuilder: (_) => const <PopupMenuEntry<String>>[
                  PopupMenuItem(
                    value: 'remove',
                    child: Text('Remove from bin'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _assetIcon(MediaAssetType type) => Icon(
        switch (type) {
          MediaAssetType.video => Icons.videocam_outlined,
          MediaAssetType.image => Icons.image_outlined,
          MediaAssetType.audio => Icons.graphic_eq,
        },
        size: 17,
        color: AppTheme.textSecondary,
      );

  Widget _subLabel(String text) => Text(
        text,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: AppTheme.textMuted,
        ),
      );

  Widget _emptyBinHint(IconData icon, String title, String subtitle) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 28, color: AppTheme.textMuted),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11,
                height: 1.4,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
