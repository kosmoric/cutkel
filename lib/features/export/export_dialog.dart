import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/errors/cutkel_exception.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/project.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/providers.dart';
import '../../services/storage/settings_models.dart';

Future<void> showExportDialog({
  required BuildContext context,
  required CutkelProject project,
  required String projectDir,
}) {
  return showDialog<void>(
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
    resolution: ExportResolution.fhd1080,
    fps: 30,
  );
  late final TextEditingController _fileNameCtrl;
  String? _outputDir;

  bool _isExporting = false;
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

  @override
  Widget build(BuildContext context) {
    final dims = _settings.dimensionsFor(widget.project.aspectRatio);
    final canExport = widget.project.videoClips.isNotEmpty;

    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.ios_share, size: 19, color: AppTheme.textPrimary),
          SizedBox(width: 9),
          Text('Export MP4'),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: _result != null
            ? _buildDoneView(_result!)
            : (_isExporting
                ? _buildProgressView()
                : _buildConfigView(dims, canExport)),
      ),
      actions: _buildActions(canExport),
    );
  }

  Widget _buildConfigView(({int width, int height}) dims, bool canExport) {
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
            child: const Row(
              children: <Widget>[
                Icon(Icons.info_outline, size: 16, color: AppTheme.textPrimary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Your video track is empty. Add at least one video or image clip before exporting.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        _label('Resolution'),
        const SizedBox(height: 7),
        Row(
          children: ExportResolution.values.map((res) {
            final selected = _settings.resolution == res;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: _choiceButton(
                  title: res.label,
                  subtitle: res == ExportResolution.hd720
                      ? 'Fast & smaller'
                      : 'Full HD sharp',
                  selected: selected,
                  onTap: () => setState(
                    () => _settings = _settings.copyWith(resolution: res),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 18),
        _label('Frame Rate'),
        const SizedBox(height: 7),
        Row(
          children: <int>[30, 60].map((fps) {
            final selected = _settings.fps == fps;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: _choiceButton(
                  title: '$fps FPS',
                  subtitle: fps == 30 ? 'Standard' : 'Smooth motion',
                  selected: selected,
                  onTap: () => setState(
                    () => _settings = _settings.copyWith(fps: fps),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 18),
        _label('Output File Name'),
        const SizedBox(height: 7),
        TextField(
          controller: _fileNameCtrl,
          decoration: const InputDecoration(suffixText: '.mp4'),
        ),
        const SizedBox(height: 14),
        _label('Output Folder'),
        const SizedBox(height: 7),
        Row(
          children: <Widget>[
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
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
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppTheme.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                '${dims.width} × ${dims.height} • ${_settings.fps} fps • H.264 / AAC',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 11,
                  color: AppTheme.textSecondary,
                ),
              ),
              Text(
                TimecodeFormatter.formatCompact(widget.project.videoDurationMs),
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 11,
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
          prog?.stage ?? 'Preparing text overlays...',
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
                if (prog?.fps != null) '${prog!.fps!.toStringAsFixed(0)} fps',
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
    final sizeMb = (res.fileSizeBytes / (1024 * 1024)).toStringAsFixed(2);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Row(
          children: <Widget>[
            Icon(
              Icons.check_circle_outline,
              color: AppTheme.textPrimary,
              size: 22,
            ),
            SizedBox(width: 9),
            Text(
              'Export Complete',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
                res.outputPath,
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 11,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '$sizeMb MB • ${TimecodeFormatter.formatCompact(res.durationMs)} • rendered in ${res.elapsed.inSeconds}s',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildActions(bool canExport) {
    if (_result != null) {
      return <Widget>[
        OutlinedButton.icon(
          onPressed: () => _openFolder(p.dirname(_result!.outputPath)),
          icon: const Icon(Icons.folder_outlined, size: 16),
          label: const Text('Open Folder'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ];
    }

    if (_isExporting) {
      return <Widget>[
        OutlinedButton(
          onPressed: () => _cancelToken?.cancel(),
          child: const Text('Cancel Export'),
        ),
      ];
    }

    return <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: canExport && _outputDir != null ? _startExport : null,
        icon: const Icon(Icons.ios_share, size: 16),
        label: const Text('Export MP4'),
      ),
    ];
  }

  Widget _label(String text) => Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: AppTheme.textSecondary,
        ),
      );

  Widget _choiceButton({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? AppTheme.accent : AppTheme.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? AppTheme.accent : AppTheme.border,
          ),
        ),
        child: Column(
          children: <Widget>[
            Text(
              title,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: selected ? AppTheme.onAccent : AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 10.5,
                color: selected ? AppTheme.onAccent : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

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

    final rawName = _fileNameCtrl.text.trim();
    final baseName = rawName.isEmpty ? 'cutkel_export' : rawName;
    final safeName = baseName.toLowerCase().endsWith('.mp4')
        ? baseName
        : '$baseName.mp4';
    final outputPath = p.join(dir, safeName);

    final cancelToken = FfmpegCancelToken();
    setState(() {
      _isExporting = true;
      _error = null;
      _progress = null;
      _cancelToken = cancelToken;
    });

    final cache = ref.read(cacheManagerProvider);
    final tempDir = cache.tempExportDir(widget.projectDir);

    try {
      final dims = _settings.dimensionsFor(widget.project.aspectRatio);
      final rasterizer = ref.read(textOverlayRasterizerProvider);
      final overlays = await rasterizer.rasterizeAll(
        clips: widget.project.textClips,
        canvasWidth: dims.width,
        canvasHeight: dims.height,
        outputDir: p.join(tempDir, 'text'),
      );

      final executor = ref.read(ffmpegExecutorProvider);
      final result = await executor.exportProject(
        project: widget.project,
        settings: _settings,
        outputPath: outputPath,
        tempWorkDir: tempDir,
        textOverlays: overlays,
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

  Future<void> _openFolder(String folderPath) async {
    try {
      if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          <String>[folderPath],
          runInShell: false,
        );
      } else if (Platform.isMacOS) {
        await Process.start('open', <String>[folderPath], runInShell: false);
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
