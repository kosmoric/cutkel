import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../shared/glass_widgets.dart';
import 'media_tools_logic.dart';
import 'media_tools_service.dart';

/// Shared monochrome smoked-glass screen shell for all 12 standalone offline
/// Media Tools screens. Keeps top bar, spacing, progress cards, and streaming
/// Save/Share/Open Folder actions uniform across Windows, Linux, and Android.
class OfflineToolScaffold extends StatelessWidget {
  const OfflineToolScaffold({
    super.key,
    required this.title,
    required this.subtitle,
    required this.body,
    this.trailingAction,
  });

  final String title;
  final String subtitle;
  final Widget body;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Column(
        children: <Widget>[
          KosmoricGlass(
            borderRadius: BorderRadius.zero,
            bottomEdgeOnly: true,
            showShadow: false,
            sigma: 14,
            tint: AppTheme.glassSurface,
            child: SafeArea(
              bottom: false,
              child: Container(
                height: 60,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: <Widget>[
                    TactileScale(
                      child: IconButton(
                        tooltip: 'Back',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.arrow_back,
                          size: 20,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.25,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ?trailingAction,
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 740),
                  child: body,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean empty-state picker card for offline tools.
class ToolFilePickerCard extends StatelessWidget {
  const ToolFilePickerCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.buttonLabel,
    required this.onPick,
    this.secondaryButton,
  });

  final IconData icon;
  final String title;
  final String description;
  final String buttonLabel;
  final VoidCallback onPick;
  final Widget? secondaryButton;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 34),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: AppTheme.elevated,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.borderStrong),
                ),
                child: Icon(icon, size: 24, color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  TactileScale(
                    child: FilledButton.icon(
                      onPressed: onPick,
                      icon: const Icon(Icons.folder_open_outlined, size: 17),
                      label: Text(buttonLabel),
                    ),
                  ),
                  ?secondaryButton,
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact source media summary banner displayed at the top of a tool workspace.
class ToolSourceInfoCard extends StatelessWidget {
  const ToolSourceInfoCard({
    super.key,
    required this.asset,
    required this.onChangeFile,
    this.extraMeta,
  });

  final MediaAsset asset;
  final VoidCallback onChangeFile;
  final String? extraMeta;

  @override
  Widget build(BuildContext context) {
    final parts = <String>[
      if (asset.width != null && asset.height != null)
        '${asset.width}×${asset.height}',
      if (asset.type != MediaAssetType.image)
        TimecodeFormatter.formatCompact(asset.durationMs),
      MediaToolsLogic.formatBytes(asset.fileSizeBytes),
      ?extraMeta,
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: AppTheme.borderStrong),
            ),
            child: Icon(
              asset.type == MediaAssetType.image
                  ? Icons.image_outlined
                  : Icons.movie_outlined,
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
                  asset.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  parts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TactileScale(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                minimumSize: const Size(0, 32),
              ),
              onPressed: onChangeFile,
              child: Text(
                context.l10n.toolChange,
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Live FFmpeg progress card with percentage, speed, ETA, and Cancel button.
class ToolProgressCard extends StatelessWidget {
  const ToolProgressCard({
    super.key,
    required this.progress,
    required this.onCancel,
    this.fallbackStage = 'Processing locally...',
  });

  final ExportProgress? progress;
  final VoidCallback onCancel;
  final String fallbackStage;

  @override
  Widget build(BuildContext context) {
    final frac = (progress?.fraction ?? 0.0).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  progress?.stage ?? fallbackStage,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '${progress?.percent ?? 0}%',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 7,
              value: progress == null ? null : frac,
              backgroundColor: AppTheme.elevated,
              color: AppTheme.accent,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  [
                    if (progress?.fps != null)
                      '${progress!.fps!.toStringAsFixed(0)} fps',
                    if (progress?.speedLabel != null) progress!.speedLabel!,
                    TimecodeFormatter.formatEta(progress?.eta),
                  ].join(' · '),
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 10.5,
                    color: AppTheme.textMuted,
                  ),
                ),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: onCancel,
                child: Text(
                  context.l10n.actionCancel,
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Completed output card showing optional `Before → After · -XX%` savings badge,
/// streaming `Save to Device` (`saveFileFromStream`), `Share`, and desktop `Open Folder`.
class ToolResultCard extends StatefulWidget {
  const ToolResultCard({
    super.key,
    required this.result,
    required this.service,
    this.showSavingsBadge = false,
  });

  final ToolOutputResult result;
  final MediaToolsService service;
  final bool showSavingsBadge;

  @override
  State<ToolResultCard> createState() => _ToolResultCardState();
}

class _ToolResultCardState extends State<ToolResultCard> {
  bool _saving = false;
  String? _savedNote;

  Future<void> _saveToDevice() async {
    setState(() {
      _saving = true;
      _savedNote = null;
    });
    try {
      final saved = await widget.service.picker.saveFileToDevice(
        sourcePath: widget.result.outputPath,
        fileName: widget.result.fileName,
        mimeType: widget.result.mimeType,
        dialogTitle: 'Save ${widget.result.fileName}',
      );
      if (mounted) {
        setState(() {
          _saving = false;
          _savedNote = saved != null ? context.l10n.toolSavedToDevice : null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _savedNote = 'Could not save: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final res = widget.result;
    final hasBefore =
        widget.showSavingsBadge && res.originalBytes != null && res.originalBytes! > 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(
                Icons.check_circle_outline,
                size: 19,
                color: AppTheme.accent,
              ),
              const SizedBox(width: 8),
              Text(
                context.l10n.toolReady,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              if (res.elapsed != null)
                Text(
                  res.elapsed!.inMilliseconds < 1000
                      ? '${res.elapsed!.inMilliseconds}ms'
                      : '${(res.elapsed!.inMilliseconds / 1000).toStringAsFixed(1)}s',
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 11,
                    color: AppTheme.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (hasBefore) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.elevated,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppTheme.borderStrong),
              ),
              child: Text(
                MediaToolsLogic.formatBeforeAfter(
                  res.originalBytes!,
                  res.outputBytes,
                ),
                textAlign: TextAlign.center,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Text(
            res.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.monoStyle.copyWith(
              fontSize: 11.5,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            [
              MediaToolsLogic.formatBytes(res.outputBytes),
              if (res.durationMs != null && res.durationMs! > 0)
                TimecodeFormatter.formatCompact(res.durationMs!),
              if (res.summaryNote != null) res.summaryNote!,
            ].join(' · '),
            style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
          ),
          if (_savedNote != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _savedNote!,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              TactileScale(
                enabled: !_saving,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _saveToDevice,
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.onAccent,
                          ),
                        )
                      : const Icon(Icons.download_outlined, size: 16),
                  label: Text(context.l10n.actionSaveToDevice),
                ),
              ),
              TactileScale(
                child: OutlinedButton.icon(
                  onPressed: () =>
                      widget.service.picker.shareFile(res.outputPath),
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: Text(context.l10n.actionShare),
                ),
              ),
              if (!Platform.isAndroid && !Platform.isIOS)
                TactileScale(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        widget.service.openContainingFolder(res.outputPath),
                    icon: const Icon(Icons.folder_outlined, size: 16),
                    label: Text(context.l10n.openFolder),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
