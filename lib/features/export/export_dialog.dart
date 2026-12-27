import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/errors/cutkel_exception.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/project.dart';
import '../../domain/models/video_clip.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/providers.dart';
import '../../services/storage/settings_models.dart';
import '../shared/glass_widgets.dart';

/// Sanitizes a user-entered export filename stem so invalid path separators
/// or reserved characters never break export paths on Windows/Linux/Android.
String sanitizeExportFileBaseName(String rawName) {
  var baseName = rawName.trim();
  for (final oldExt in const <String>['.mp4', '.gif', '.mp3', '.wav']) {
    if (baseName.toLowerCase().endsWith(oldExt)) {
      baseName = baseName.substring(0, baseName.length - oldExt.length);
    }
  }
  baseName = baseName
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'^\.+|\.+$'), '')
      .trim();
  return baseName.isEmpty ? 'cutkel_export' : baseName;
}

Future<void> showExportDialog({
  required BuildContext context,
  required CutkelProject project,
  required String projectDir,
}) {
  return showKosmoricDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ExportDialog(project: project, projectDir: projectDir),
  );
}

class _ExportDialog extends ConsumerStatefulWidget {
  const _ExportDialog({
    required this.project,
    required this.projectDir,
  });

  final CutkelProject project;
  final String projectDir;

  @override
  ConsumerState<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends ConsumerState<_ExportDialog> {
  ExportSettings _settings = const ExportSettings(
    format: ExportFormat.mp4,
    resolution: ExportResolution.fhd1080,
    fps: 30,
    gifFps: 15,
    quality: ExportQuality.balanced,
    customBitrateMbps: 10.0,
  );
  late final TextEditingController _fileNameCtrl;
  String? _outputDir;

  bool _isExporting = false;
  bool _isSavingToDevice = false;
  String? _savedStatus;
  ExportProgress? _progress;
  ExportResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    final sanitized = widget.project.name
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .trim();
    _fileNameCtrl = TextEditingController(
      text: sanitized.isEmpty ? 'cutkel_export' : sanitized,
    );
    _initDefaultDir();
  }

  Future<void> _initDefaultDir() async {
    if (Platform.isAndroid) {
      final exports =
          ref.read(cacheManagerProvider).stagedExportsDir(widget.projectDir);
      if (mounted) setState(() => _outputDir = exports);
      return;
    }
    final settings = await ref.read(settingsProvider.future);
    final configured = settings.defaultExportDirectory;
    if (configured != null && Directory(configured).existsSync()) {
      if (mounted) setState(() => _outputDir = configured);
      return;
    }
    final docs = await ref.read(projectRepositoryProvider).projectsRootPath();
    final exports = p.join(p.dirname(docs), 'CutkelExports');
    if (mounted) setState(() => _outputDir = exports);
  }

  @override
  void dispose() {
    _fileNameCtrl.dispose();
    super.dispose();
  }

  int get _effectiveDurationMs {
    final vidDur = widget.project.videoDurationMs;
    if (vidDur > 0) return vidDur;
    if (_settings.format.isAudioOnly) {
      return widget.project.audioClips.fold<int>(
        0,
        (maxVal, c) => c.timelineEndMs > maxVal ? c.timelineEndMs : maxVal,
      );
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final dims = _settings.dimensionsFor(
      widget.project.aspectRatio,
      customWidth: widget.project.customAspectWidth,
      customHeight: widget.project.customAspectHeight,
    );
    final hasVideo = widget.project.videoClips.isNotEmpty;
    final hasAudio = widget.project.audioClips.isNotEmpty;
    final canExport = _settings.format.isAudioOnly
        ? (hasVideo || hasAudio)
        : hasVideo;

    return KosmoricGlassDialog(
      maxWidth: 540,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Row(
        children: <Widget>[
          const Icon(Icons.ios_share, size: 19, color: AppTheme.textPrimary),
          const SizedBox(width: 9),
          Flexible(
            child: Text(
              '${context.l10n.actionExport} ${_settings.format.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 540),
        child: SingleChildScrollView(
          child: _result != null
              ? _buildDoneView(_result!)
              : (_isExporting
                  ? _buildProgressView()
                  : _buildConfigView(dims, canExport)),
        ),
      ),
      actions: _buildActions(canExport),
    );
  }

  Widget _buildConfigView(({int width, int height}) dims, bool canExport) {
    final fmt = _settings.format;
    final durMs = _effectiveDurationMs;
    final estSize = _settings.formatEstimatedSize(
      durationMs: durMs,
      aspectRatio: widget.project.aspectRatio,
      customWidth: widget.project.customAspectWidth,
      customHeight: widget.project.customAspectHeight,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!canExport)
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.borderStrong),
            ),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.info_outline,
                  size: 16,
                  color: AppTheme.textPrimary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    fmt.isAudioOnly
                        ? 'Your timeline has no clips with audio yet.'
                        : 'Your video track is empty. Add at least one video or image clip before exporting.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),

        // Format Selector (Gliding Glass Pill)
        _label(context.l10n.exportFormatLabel),
        const SizedBox(height: 7),
        GlidingGlassSegmentedControl<ExportFormat>(
          enableBlur: false,
          borderRadius: 9,
          segmentPadding:
              const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          fontSize: 12.5,
          subtitleFontSize: 9.5,
          selectedValue: fmt,
          onSelected: (option) => setState(
            () => _settings = _settings.copyWith(format: option),
          ),
          segments: ExportFormat.values
              .map(
                (option) => GlidingSegment<ExportFormat>(
                  value: option,
                  label: option.label,
                  subtitle: option.subtitle,
                ),
              )
              .toList(),
        ),

        // Resolution Selector (MP4 & GIF)
        if (!fmt.isAudioOnly) ...<Widget>[
          const SizedBox(height: 16),
          _label(
            fmt == ExportFormat.gif
                ? 'Source Scale (auto-capped for safe GIF memory)'
                : 'Resolution',
          ),
          const SizedBox(height: 7),
          GlidingGlassSegmentedControl<ExportResolution>(
            enableBlur: false,
            borderRadius: 9,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            fontSize: 12.5,
            subtitleFontSize: 9.5,
            selectedValue: _settings.resolution,
            onSelected: (res) => setState(
              () => _settings = _settings.copyWith(resolution: res),
            ),
            segments: ExportResolution.values
                .map(
                  (res) => GlidingSegment<ExportResolution>(
                    value: res,
                    label: res.label,
                    subtitle: res.subtitle,
                  ),
                )
                .toList(),
          ),
        ],

        // Frame Rate Selector
        if (fmt == ExportFormat.mp4) ...<Widget>[
          const SizedBox(height: 16),
          _label('Frame Rate'),
          const SizedBox(height: 7),
          GlidingGlassSegmentedControl<int>(
            enableBlur: false,
            borderRadius: 9,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            fontSize: 12.5,
            subtitleFontSize: 9.5,
            selectedValue: _settings.fps,
            onSelected: (fps) => setState(
              () => _settings = _settings.copyWith(fps: fps),
            ),
            segments: const <GlidingSegment<int>>[
              GlidingSegment<int>(
                value: 24,
                label: '24 FPS',
                subtitle: 'Cinema',
              ),
              GlidingSegment<int>(
                value: 30,
                label: '30 FPS',
                subtitle: 'Standard',
              ),
              GlidingSegment<int>(
                value: 60,
                label: '60 FPS',
                subtitle: 'Smooth',
              ),
            ],
          ),
        ] else if (fmt == ExportFormat.gif) ...<Widget>[
          const SizedBox(height: 16),
          _label('GIF Frame Rate'),
          const SizedBox(height: 7),
          GlidingGlassSegmentedControl<int>(
            enableBlur: false,
            borderRadius: 9,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            fontSize: 12.5,
            subtitleFontSize: 9.5,
            selectedValue: _settings.gifFps,
            onSelected: (fps) => setState(
              () => _settings = _settings.copyWith(gifFps: fps),
            ),
            segments: const <GlidingSegment<int>>[
              GlidingSegment<int>(
                value: 10,
                label: '10 FPS',
                subtitle: 'Smallest',
              ),
              GlidingSegment<int>(
                value: 15,
                label: '15 FPS',
                subtitle: 'Balanced',
              ),
              GlidingSegment<int>(
                value: 24,
                label: '24 FPS',
                subtitle: 'Fluid',
              ),
            ],
          ),
        ],

        // Quality / Bitrate Control (MP4 & MP3)
        if (fmt == ExportFormat.mp4 || fmt == ExportFormat.mp3) ...<Widget>[
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              _label('Quality / Bitrate'),
              Text(
                fmt == ExportFormat.mp4
                    ? '${(_settings.videoBitrateKbps / 1000).toStringAsFixed(1)} Mbps video · ${_settings.audioBitrateKbps} kbps audio'
                    : '${_settings.audioBitrateKbps} kbps MP3',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10.5,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          GlidingGlassSegmentedControl<ExportQuality>(
            enableBlur: false,
            borderRadius: 8,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            fontSize: 11.5,
            selectedValue: fmt != ExportFormat.mp4 &&
                    _settings.quality == ExportQuality.custom
                ? ExportQuality.balanced
                : _settings.quality,
            onSelected: (q) => setState(
              () => _settings = _settings.copyWith(quality: q),
            ),
            segments: ExportQuality.values
                .where(
                  (q) => fmt == ExportFormat.mp4 || q != ExportQuality.custom,
                )
                .map(
                  (q) => GlidingSegment<ExportQuality>(
                    value: q,
                    label: q.label,
                  ),
                )
                .toList(),
          ),
          if (fmt == ExportFormat.mp4 &&
              _settings.quality == ExportQuality.custom) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: Slider(
                    value: _settings.customBitrateMbps.clamp(1.0, 80.0),
                    min: 1.0,
                    max: 80.0,
                    divisions: 79,
                    onChanged: (v) => setState(
                      () => _settings =
                          _settings.copyWith(customBitrateMbps: v),
                    ),
                  ),
                ),
                SizedBox(
                  width: 68,
                  child: Text(
                    '${_settings.customBitrateMbps.round()} Mbps',
                    textAlign: TextAlign.right,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 11.5,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],

        const SizedBox(height: 16),
        _label('Output File Name'),
        const SizedBox(height: 7),
        TextField(
          controller: _fileNameCtrl,
          decoration: InputDecoration(suffixText: '.${fmt.extension}'),
        ),
        if (!Platform.isAndroid) ...<Widget>[
          const SizedBox(height: 12),
          _label('Output Folder'),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.elevated,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Text(
                    _outputDir ?? 'Loading...',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _pickFolder,
                child: const Text('Browse'),
              ),
            ],
          ),
        ] else ...<Widget>[
          const SizedBox(height: 10),
          const Text(
            'After export completes, tap Save to Device or Share to store it in Gallery or Files.',
            style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ],
        const SizedBox(height: 16),

        // Live summary & estimated size readout
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppTheme.border),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 4,
            children: <Widget>[
              Text(
                switch (fmt) {
                  ExportFormat.mp4 =>
                    '${dims.width}×${dims.height} · ${_settings.fps} fps · H.264 / AAC',
                  ExportFormat.gif =>
                    '${dims.width}×${dims.height} · ${_settings.gifFps} fps · Palette GIF',
                  ExportFormat.mp3 =>
                    '48 kHz Stereo · ${_settings.audioBitrateKbps} kbps MP3',
                  ExportFormat.wav => '48 kHz · 16-bit Stereo PCM WAV',
                },
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10.5,
                  color: AppTheme.textSecondary,
                ),
              ),
              Text(
                '${TimecodeFormatter.formatCompact(durMs)} · $estSize',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
        ],
      ],
    );
  }

  Widget _buildProgressView() {
    final prog = _progress;
    final fraction = (prog?.fraction ?? 0.0).clamp(0.0, 1.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          prog?.stage ??
              (_settings.format.isAudioOnly
                  ? 'Preparing audio mix...'
                  : 'Preparing overlays & filtergraph...'),
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            minHeight: 8,
            value: prog == null ? null : fraction,
            backgroundColor: AppTheme.elevated,
            color: AppTheme.accent,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              '${prog?.percent ?? 0}%',
              style: AppTheme.monoStyle.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            Text(
              [
                if (prog?.fps != null && !_settings.format.isAudioOnly)
                  '${prog!.fps!.toStringAsFixed(0)} fps',
                if (prog?.speedLabel != null) prog!.speedLabel!,
                TimecodeFormatter.formatEta(prog?.eta),
              ].join(' • '),
              style: AppTheme.monoStyle.copyWith(
                fontSize: 11,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDoneView(ExportResult res) {
    final sizeMb = res.fileSizeBytes < 1024 * 1024
        ? '${(res.fileSizeBytes / 1024).toStringAsFixed(0)} KB'
        : '${(res.fileSizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Icon(
              Icons.check_circle_outline,
              color: AppTheme.textPrimary,
              size: 22,
            ),
            const SizedBox(width: 9),
            Text(
              context.l10n.exportCompleteTitle,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: AppTheme.elevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                Platform.isAndroid ? p.basename(res.outputPath) : res.outputPath,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 11,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '$sizeMb • ${TimecodeFormatter.formatCompact(res.durationMs)} • rendered in ${res.elapsed.inSeconds}s',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textMuted,
                ),
              ),
              if (_savedStatus != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _savedStatus!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
              if (_error != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildActions(bool canExport) {
    final l10n = context.l10n;
    if (_result != null) {
      if (Platform.isAndroid) {
        return <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.actionDone),
          ),
          OutlinedButton.icon(
            onPressed: () => _shareExport(_result!),
            icon: const Icon(Icons.share_outlined, size: 16),
            label: Text(l10n.actionShare),
          ),
          FilledButton.icon(
            onPressed:
                _isSavingToDevice ? null : () => _saveToDevice(_result!),
            icon: _isSavingToDevice
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.onAccent,
                    ),
                  )
                : const Icon(Icons.download_outlined, size: 16),
            label: Text(l10n.actionSaveToDevice),
          ),
        ];
      }
      return <Widget>[
        OutlinedButton.icon(
          onPressed: () => _openFolder(p.dirname(_result!.outputPath)),
          icon: const Icon(Icons.folder_outlined, size: 16),
          label: Text(l10n.openFolder),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.actionDone),
        ),
      ];
    }

    if (_isExporting) {
      return <Widget>[
        OutlinedButton(
          onPressed: () => _cancelToken?.cancel(),
          child: Text(l10n.cancelExport),
        ),
      ];
    }

    return <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(l10n.actionCancel),
      ),
      TactileScale(
        enabled: canExport && _outputDir != null,
        child: FilledButton.icon(
          onPressed: canExport && _outputDir != null ? _startExport : null,
          icon: const Icon(Icons.ios_share, size: 16),
          label: Text('${l10n.actionExport} ${_settings.format.label}'),
        ),
      ),
    ];
  }

  Widget _label(String text) => Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: AppTheme.textSecondary,
        ),
      );

  Future<void> _pickFolder() async {
    final dir = await ref
        .read(mediaPickerProvider)
        .pickExportDirectory(initialDirectory: _outputDir);
    if (dir == null || !mounted) return;
    setState(() => _outputDir = dir);
    final current =
        ref.read(settingsProvider).asData?.value ?? const CutkelSettings();
    await ref
        .read(settingsProvider.notifier)
        .updateSettings(current.copyWith(defaultExportDirectory: dir));
  }

  Future<void> _startExport() async {
    final dir = _outputDir;
    if (dir == null) return;

    final ext = _settings.format.extension;
    final baseName = sanitizeExportFileBaseName(_fileNameCtrl.text);
    final safeName = '$baseName.$ext';
    await Directory(dir).create(recursive: true);
    final outputPath = p.join(dir, safeName);

    final cancelToken = FfmpegCancelToken();
    setState(() {
      _isExporting = true;
      _error = null;
      _savedStatus = null;
      _progress = null;
      _cancelToken = cancelToken;
    });

    final cache = ref.read(cacheManagerProvider);
    final tempDir = cache.tempExportDir(widget.projectDir);
    if (Platform.isAndroid) {
      await cache.cleanupDirectory(dir);
    }
    await Directory(dir).create(recursive: true);

    try {
      final executor = ref.read(ffmpegExecutorProvider);

      // Pre-generate any stale/missing reversed video caches so export never
      // falls back to RAM-heavy inline `reverse` on long clips.
      var exportProject = widget.project;
      final staleRevClips = exportProject.videoClips.where((clip) {
        if (!clip.isReversed) return false;
        final asset = exportProject.assetById(clip.assetId);
        if (asset == null || asset.type != MediaAssetType.video) return false;
        return !clip.hasValidReversedCache ||
            !File(clip.reversedCachePath!).existsSync();
      }).toList();

      if (staleRevClips.isNotEmpty) {
        final updatedClips = List<VideoClip>.from(exportProject.videoClips);
        for (var i = 0; i < staleRevClips.length; i++) {
          if (cancelToken.isCancelled) {
            throw const CutkelException(
              CutkelErrorCode.ffmpegCancelled,
              'Export cancelled.',
            );
          }
          final clip = staleRevClips[i];
          final asset = exportProject.assetById(clip.assetId)!;
          if (mounted) {
            setState(() {
              _progress = ExportProgress(
                fraction: 0.0,
                processedMs: 0,
                totalMs: _effectiveDurationMs,
                stage:
                    'Preparing reversed clip ${i + 1} of ${staleRevClips.length}...',
              );
            });
          }
          final cachePath = cache.reversedClipPath(
            widget.projectDir,
            asset.id,
            clip.sourceInMs,
            clip.sourceOutMs,
          );
          final savedPath = File(cachePath).existsSync()
              ? cachePath
              : await executor.renderReversedClip(
                  sourcePath: asset.path,
                  outputPath: cachePath,
                  sourceInMs: clip.sourceInMs,
                  sourceOutMs: clip.sourceOutMs,
                  hasAudio: asset.hasAudio,
                  cancelToken: cancelToken,
                );
          final idx = updatedClips.indexWhere((c) => c.id == clip.id);
          if (idx >= 0) {
            updatedClips[idx] = updatedClips[idx].copyWith(
              reversedCachePath: savedPath,
              reversedInMs: clip.sourceInMs,
              reversedOutMs: clip.sourceOutMs,
            );
          }
        }
        exportProject = exportProject.copyWith(videoClips: updatedClips);
      }

      final dims = _settings.dimensionsFor(
        exportProject.aspectRatio,
        customWidth: exportProject.customAspectWidth,
        customHeight: exportProject.customAspectHeight,
      );
      final rasterizer = ref.read(textOverlayRasterizerProvider);
      final overlays = _settings.format.isAudioOnly
          ? const <RasterizedTextOverlay>[]
          : await rasterizer.rasterizeAll(
                clips: exportProject.textClips,
                subtitles: exportProject.subtitles,
                subtitleStyle: exportProject.subtitleStyle,
                canvasWidth: dims.width,
                canvasHeight: dims.height,
                outputDir: p.join(tempDir, 'text'),
              );
      final overlayMasks = _settings.format.isAudioOnly
          ? const <RasterizedOverlayMask>[]
          : await rasterizer.rasterizeOverlayMasks(
                overlays: exportProject.overlayClips,
                assetResolver: exportProject.assetById,
                canvasWidth: dims.width,
                outputDir: p.join(tempDir, 'masks'),
              );

      final result = await executor.exportProject(
        project: exportProject,
        settings: _settings,
        outputPath: outputPath,
        tempWorkDir: tempDir,
        textOverlays: overlays,
        overlayMasks: overlayMasks,
        cancelToken: cancelToken,
        onProgress: (progress) {
          if (mounted) {
            setState(() => _progress = progress);
          }
        },
      );

      if (mounted) {
        setState(() {
          _isExporting = false;
          _result = result;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _isExporting = false;
          _error = e.code == CutkelErrorCode.ffmpegCancelled
              ? 'Export cancelled.'
              : '${e.message}${e.details != null ? '\n${e.details}' : ''}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isExporting = false;
          _error = e.toString();
        });
      }
    } finally {
      await cache.cleanupDirectory(tempDir);
    }
  }

  String _mimeTypeFor(ExportFormat format) => switch (format) {
        ExportFormat.mp4 => 'video/mp4',
        ExportFormat.gif => 'image/gif',
        ExportFormat.mp3 => 'audio/mpeg',
        ExportFormat.wav => 'audio/wav',
      };

  Future<void> _saveToDevice(ExportResult res) async {
    setState(() {
      _isSavingToDevice = true;
      _error = null;
      _savedStatus = null;
    });
    try {
      final name = p.basename(res.outputPath);
      final savedUri = await ref.read(mediaPickerProvider).saveFileToDevice(
            sourcePath: res.outputPath,
            fileName: name,
            mimeType: _mimeTypeFor(_settings.format),
            dialogTitle: 'Save ${_settings.format.label}',
          );
      if (!mounted) return;
      setState(() {
        _isSavingToDevice = false;
        if (savedUri != null) {
          _savedStatus = 'Saved $name to device.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSavingToDevice = false;
        _error = 'Failed to save file: $e';
      });
    }
  }

  Future<void> _shareExport(ExportResult res) async {
    try {
      await ref.read(mediaPickerProvider).shareFile(res.outputPath);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Failed to open share sheet: $e');
    }
  }

  Future<void> _openFolder(String folderPath) async {
    try {
      if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          <String>[folderPath],
          runInShell: false,
        );
      } else if (Platform.isLinux) {
        await Process.start(
          'xdg-open',
          <String>[folderPath],
          runInShell: false,
        );
      }
    } catch (_) {
      // Non-fatal convenience action.
    }
  }
}
