import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/errors/cutkel_exception.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/media_import/media_picker_service.dart';
import '../shared/glass_widgets.dart';
import 'media_tools_logic.dart';
import 'media_tools_service.dart';
import 'tool_ui_scaffold.dart';

class ImageCompressorScreen extends ConsumerStatefulWidget {
  const ImageCompressorScreen({super.key});

  @override
  ConsumerState<ImageCompressorScreen> createState() =>
      _ImageCompressorScreenState();
}

class _ImageCompressorScreenState extends ConsumerState<ImageCompressorScreen> {
  final TextEditingController _targetKbCtrl =
      TextEditingController(text: '500');

  List<String> _sourcePaths = <String>[];
  ImageCompressionTier _tier = ImageCompressionTier.balanced;
  ImageOutputFormat _format = ImageOutputFormat.jpg;
  bool _useTargetKb = false;

  bool _isWorking = false;
  int _batchDone = 0;
  bool _comparingOriginal = false;
  String? _error;
  String? _savedBanner;

  ImageCompressionItemResult? _singleResult;
  List<ImageCompressionItemResult> _batchResults =
      <ImageCompressionItemResult>[];

  Timer? _previewDebounce;
  FfmpegCancelToken? _cancelToken;

  bool get _isBatch => _sourcePaths.length > 1;

  void _deleteTempOutput(String? path) {
    if (path == null || path.isEmpty) return;
    unawaited(
      File(path).delete().catchError((_) => File(path)),
    );
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _cancelToken?.cancel();
    _deleteTempOutput(_singleResult?.outputPath);
    _targetKbCtrl.dispose();
    super.dispose();
  }

  int? get _parsedTargetKb {
    if (!_useTargetKb) return null;
    final v = int.tryParse(_targetKbCtrl.text.trim());
    if (v == null || v < 20) return null;
    return v.clamp(20, 50000);
  }

  Future<void> _pickImages({bool append = false}) async {
    final service = ref.read(mediaToolsServiceProvider);
    final picked = await service.picker.pickMediaFiles(
      filter: MediaImportFilter.image,
    );
    if (picked.isEmpty || !mounted) return;
    _cancelToken?.cancel();
    _deleteTempOutput(_singleResult?.outputPath);
    setState(() {
      if (append) {
        final merged = <String>{..._sourcePaths, ...picked}.toList();
        _sourcePaths = merged;
      } else {
        _sourcePaths = picked;
      }
      _singleResult = null;
      _batchResults = <ImageCompressionItemResult>[];
      _error = null;
      _savedBanner = null;
    });
    if (!_isBatch) {
      _scheduleSingleAutoPreview();
    }
  }

  void _onSettingsChanged() {
    setState(() {
      _savedBanner = null;
      _error = null;
      if (_isBatch) {
        _batchResults = <ImageCompressionItemResult>[];
      }
    });
    if (_sourcePaths.length == 1) {
      _scheduleSingleAutoPreview();
    }
  }

  void _scheduleSingleAutoPreview() {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted && _sourcePaths.length == 1) {
        unawaited(_runSingleCompression());
      }
    });
  }

  Future<void> _runSingleCompression() async {
    if (_sourcePaths.isEmpty) return;
    _cancelToken?.cancel();
    final token = FfmpegCancelToken();
    _cancelToken = token;

    setState(() {
      _isWorking = true;
      _error = null;
      _savedBanner = null;
    });

    try {
      final res = await ref.read(mediaToolsServiceProvider).compressImage(
            sourcePath: _sourcePaths.first,
            tier: _tier,
            format: _format,
            targetSizeKb: _parsedTargetKb,
            cancelToken: token,
          );
      if (!mounted || token.isCancelled) {
        _deleteTempOutput(res.outputPath);
        return;
      }
      final prevPath = _singleResult?.outputPath;
      setState(() {
        _singleResult = res;
        _isWorking = false;
      });
      if (prevPath != res.outputPath) {
        _deleteTempOutput(prevPath);
      }
    } on CutkelException catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isWorking = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _isWorking = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _runBatchCompression() async {
    if (_sourcePaths.isEmpty) return;
    _cancelToken?.cancel();
    final token = FfmpegCancelToken();
    _cancelToken = token;

    setState(() {
      _isWorking = true;
      _batchDone = 0;
      _batchResults = <ImageCompressionItemResult>[];
      _error = null;
      _savedBanner = null;
    });

    final service = ref.read(mediaToolsServiceProvider);
    final results = <ImageCompressionItemResult>[];
    try {
      for (var i = 0; i < _sourcePaths.length; i++) {
        if (token.isCancelled) break;
        final res = await service.compressImage(
          sourcePath: _sourcePaths[i],
          tier: _tier,
          format: _format,
          targetSizeKb: _parsedTargetKb,
          cancelToken: token,
        );
        results.add(res);
        if (mounted) {
          setState(() {
            _batchDone = i + 1;
            _batchResults = List<ImageCompressionItemResult>.from(results);
          });
        }
      }
      if (mounted) {
        setState(() => _isWorking = false);
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _isWorking = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isWorking = false;
          _error = e.toString();
        });
      }
    }
  }

  ImageOutputFormat _formatForOutputPath(String path) {
    return p.extension(path).toLowerCase() == '.webp'
        ? ImageOutputFormat.webp
        : ImageOutputFormat.jpg;
  }

  Future<void> _saveSingle(ImageCompressionItemResult res) async {
    final service = ref.read(mediaToolsServiceProvider);
    final fmt = _formatForOutputPath(res.outputPath);
    final name =
        '${p.basenameWithoutExtension(res.sourcePath)}_compressed.${fmt.extension}';
    final saved = await service.picker.saveFileToDevice(
      sourcePath: res.outputPath,
      fileName: name,
      mimeType: fmt.mimeType,
      dialogTitle: 'Save Compressed Image',
    );
    if (saved != null && mounted) {
      setState(() => _savedBanner = 'Saved $name');
    }
  }

  Future<void> _saveAllBatch() async {
    if (_batchResults.isEmpty) return;
    final service = ref.read(mediaToolsServiceProvider);
    if (!Platform.isAndroid && !Platform.isIOS) {
      final dir = await service.picker.pickExportDirectory();
      if (dir == null || !mounted) return;
      var savedCount = 0;
      for (final item in _batchResults) {
        final fmt = _formatForOutputPath(item.outputPath);
        final name =
            '${p.basenameWithoutExtension(item.sourcePath)}_compressed.${fmt.extension}';
        await File(item.outputPath).copy(p.join(dir, name));
        savedCount++;
      }
      if (mounted) {
        setState(() => _savedBanner = 'Saved $savedCount images to $dir');
      }
      return;
    }
    var savedCount = 0;
    for (final item in _batchResults) {
      final fmt = _formatForOutputPath(item.outputPath);
      final name =
          '${p.basenameWithoutExtension(item.sourcePath)}_compressed.${fmt.extension}';
      final uri = await service.picker.saveFileToDevice(
        sourcePath: item.outputPath,
        fileName: name,
        mimeType: fmt.mimeType,
        dialogTitle: 'Save $name',
      );
      if (uri != null) savedCount++;
    }
    if (mounted && savedCount > 0) {
      setState(() => _savedBanner = 'Saved $savedCount of ${_batchResults.length} images');
    }
  }

  @override
  Widget build(BuildContext context) {
    return OfflineToolScaffold(
      title: 'Image Compressor',
      subtitle: 'Single or batch · JPG / WebP · 100% offline',
      trailingAction: _sourcePaths.isEmpty
          ? null
          : TactileScale(
              child: TextButton.icon(
                onPressed: () => _pickImages(append: false),
                icon: const Icon(Icons.photo_library_outlined, size: 16),
                label: const Text('Pick New'),
              ),
            ),
      body: _sourcePaths.isEmpty
          ? ToolFilePickerCard(
              icon: Icons.compress_outlined,
              title: 'Compress Photos Offline',
              description:
                  'Select one photo for instant pinch-to-zoom quality comparison, or select multiple images for fast batch compression.',
              buttonLabel: 'Select Image(s)',
              onPick: () => _pickImages(append: false),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (!_isBatch)
                    _buildSinglePreviewArea()
                  else
                    _buildBatchHeaderCard(),
                  const SizedBox(height: 16),
                  _buildControlsCard(),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 12),
                    _errorCard(_error!),
                  ],
                  if (_savedBanner != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.elevated,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: AppTheme.accent),
                      ),
                      child: Text(
                        _savedBanner!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (!_isBatch && _singleResult != null)
                    _buildSingleActions(_singleResult!)
                  else if (_isBatch)
                    _buildBatchSection(),
                ],
              ),
            ),
    );
  }

  Widget _buildSinglePreviewArea() {
    final srcPath = _sourcePaths.first;
    final res = _singleResult;
    final displayPath =
        (_comparingOriginal || res == null) ? srcPath : res.outputPath;
    final origBytes = res?.originalBytes ??
        (File(srcPath).existsSync() ? File(srcPath).lengthSync() : 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Live Before -> After savings pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: res != null ? AppTheme.borderStrong : AppTheme.border,
            ),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      p.basename(srcPath),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      res == null
                          ? 'Original: ${MediaToolsLogic.formatBytes(origBytes)}'
                          : MediaToolsLogic.formatBeforeAfter(
                              res.originalBytes,
                              res.compressedBytes,
                            ),
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (res != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.elevated,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.borderStrong),
                  ),
                  child: Text(
                    'Q${res.usedQuality} · ${_format.label}',
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 10.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Matte black pinch-to-zoom preview + floating smoked-glass Compare Original pill
        Container(
          height: 290,
          decoration: BoxDecoration(
            color: AppTheme.canvasBlack,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              InteractiveViewer(
                minScale: 1.0,
                maxScale: 5.0,
                child: Center(
                  child: Image.file(
                    File(displayPath),
                    key: ValueKey<String>(
                      '${displayPath}_${res?.compressedBytes ?? 0}',
                    ),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              Positioned(
                left: 10,
                top: 10,
                child: IgnorePointer(
                  child: KosmoricGlass(
                    borderRadius: BorderRadius.circular(8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    sigma: 12,
                    showShadow: false,
                    child: Text(
                      _comparingOriginal || res == null
                          ? 'ORIGINAL'
                          : 'COMPRESSED',
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ),
              ),
              if (_isWorking)
                Positioned(
                  right: 10,
                  top: 10,
                  child: KosmoricGlass(
                    borderRadius: BorderRadius.circular(8),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    sigma: 12,
                    showShadow: false,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: AppTheme.accent,
                          ),
                        ),
                        SizedBox(width: 7),
                        Text(
                          'Updating...',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (res != null)
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: Listener(
                    onPointerDown: (_) =>
                        setState(() => _comparingOriginal = true),
                    onPointerUp: (_) =>
                        setState(() => _comparingOriginal = false),
                    onPointerCancel: (_) =>
                        setState(() => _comparingOriginal = false),
                    child: TactileScale(
                      child: KosmoricGlass(
                        borderRadius: BorderRadius.circular(999),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        sigma: 12,
                        topBorderColor: _comparingOriginal
                            ? AppTheme.accent
                            : AppTheme.glassBorderTop,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(
                              Icons.compare_outlined,
                              size: 14,
                              color: AppTheme.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _comparingOriginal
                                  ? 'Showing Original'
                                  : 'Hold to Compare',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBatchHeaderCard() {
    var totalOrig = 0;
    for (final path in _sourcePaths) {
      final f = File(path);
      if (f.existsSync()) totalOrig += f.lengthSync();
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: AppTheme.borderStrong),
            ),
            child: const Icon(
              Icons.collections_outlined,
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
                  '${_sourcePaths.length} images selected (Batch Mode)',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Total original size: ${MediaToolsLogic.formatBytes(totalOrig)}',
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TactileScale(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: () => _pickImages(append: true),
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Add More', style: TextStyle(fontSize: 11.5)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Compression Tier',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          GlidingGlassSegmentedControl<ImageCompressionTier>(
            enableBlur: false,
            borderRadius: 9,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            fontSize: 12,
            subtitleFontSize: 9.5,
            selectedValue: _tier,
            onSelected: (next) {
              _tier = next;
              _onSettingsChanged();
            },
            segments: ImageCompressionTier.values
                .map(
                  (t) => GlidingSegment<ImageCompressionTier>(
                    value: t,
                    label: t.label,
                    subtitle: t.subtitle,
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 8),
          Text(
            _tier.detail,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
          ),
          const SizedBox(height: 16),
          const Text(
            'Output Format',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          GlidingGlassSegmentedControl<ImageOutputFormat>(
            enableBlur: false,
            borderRadius: 9,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            fontSize: 12.5,
            selectedValue: _format,
            onSelected: (next) {
              _format = next;
              _onSettingsChanged();
            },
            segments: ImageOutputFormat.values
                .map(
                  (f) => GlidingSegment<ImageOutputFormat>(
                    value: f,
                    label: f.label,
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Target Size (KB)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Automatically finds highest quality under your KB limit',
                      style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _useTargetKb,
                onChanged: (v) {
                  _useTargetKb = v;
                  _onSettingsChanged();
                },
              ),
            ],
          ),
          if (_useTargetKb) ...<Widget>[
            const SizedBox(height: 10),
            TextField(
              controller: _targetKbCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => _onSettingsChanged(),
              decoration: const InputDecoration(
                labelText: 'Max Size',
                suffixText: 'KB',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final preset in const <int>[200, 500, 1000])
                  TactileScale(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: () {
                        _targetKbCtrl.text = '$preset';
                        _onSettingsChanged();
                      },
                      child: Text(
                        preset >= 1000 ? '1 MB' : '${preset}K',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSingleActions(ImageCompressionItemResult res) {
    final service = ref.read(mediaToolsServiceProvider);
    final l10n = context.l10n;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: <Widget>[
        TactileScale(
          child: FilledButton.icon(
            onPressed: _isWorking ? null : () => _saveSingle(res),
            icon: const Icon(Icons.download_outlined, size: 17),
            label: Text(l10n.actionSaveToDevice),
          ),
        ),
        TactileScale(
          child: OutlinedButton.icon(
            onPressed: _isWorking
                ? null
                : () => service.picker.shareFile(res.outputPath),
            icon: const Icon(Icons.share_outlined, size: 17),
            label: Text(l10n.actionShare),
          ),
        ),
        if (!Platform.isAndroid && !Platform.isIOS)
          TactileScale(
            child: OutlinedButton.icon(
              onPressed: () => service.openContainingFolder(res.outputPath),
              icon: const Icon(Icons.folder_outlined, size: 17),
              label: Text(l10n.openFolder),
            ),
          ),
      ],
    );
  }

  Widget _buildBatchSection() {
    final service = ref.read(mediaToolsServiceProvider);
    final totalOrig = _batchResults.fold<int>(0, (s, r) => s + r.originalBytes);
    final totalAfter =
        _batchResults.fold<int>(0, (s, r) => s + r.compressedBytes);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (_isWorking)
          Container(
            padding: const EdgeInsets.all(14),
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
                    Text(
                      'Compressing $_batchDone / ${_sourcePaths.length}...',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    OutlinedButton(
                      onPressed: () => _cancelToken?.cancel(),
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: _sourcePaths.isEmpty
                      ? null
                      : _batchDone / _sourcePaths.length,
                ),
              ],
            ),
          )
        else
          TactileScale(
            child: FilledButton.icon(
              onPressed: _runBatchCompression,
              icon: const Icon(Icons.compress_outlined, size: 17),
              label: Text(
                _batchResults.isEmpty
                    ? 'Compress All (${_sourcePaths.length})'
                    : 'Re-Compress All (${_sourcePaths.length})',
              ),
            ),
          ),
        if (_batchResults.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.accent.withValues(alpha: 0.7)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  MediaToolsLogic.formatBeforeAfter(totalOrig, totalAfter),
                  textAlign: TextAlign.center,
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: <Widget>[
                    TactileScale(
                      child: FilledButton.icon(
                        onPressed: _saveAllBatch,
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('Save to Device'),
                      ),
                    ),
                    TactileScale(
                      child: OutlinedButton.icon(
                        onPressed: () => service.picker.shareFiles(
                          _batchResults.map((r) => r.outputPath).toList(),
                        ),
                        icon: const Icon(Icons.share_outlined, size: 16),
                        label: const Text('Share All'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(color: AppTheme.border),
                const SizedBox(height: 6),
                for (final item in _batchResults)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                p.basename(item.sourcePath),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              Text(
                                MediaToolsLogic.formatBeforeAfter(
                                  item.originalBytes,
                                  item.compressedBytes,
                                ),
                                style: AppTheme.monoStyle.copyWith(
                                  fontSize: 10.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Save image',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _saveSingle(item),
                          icon: const Icon(
                            Icons.download_outlined,
                            size: 17,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _errorCard(String message) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.elevated,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: AppTheme.borderStrong),
        ),
        child: Text(
          message,
          style: const TextStyle(fontSize: 12, color: AppTheme.textPrimary),
        ),
      );
}
