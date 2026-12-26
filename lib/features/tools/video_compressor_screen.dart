import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/cutkel_exception.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../shared/glass_widgets.dart';
import 'media_tools_logic.dart';
import 'media_tools_service.dart';
import 'tool_ui_scaffold.dart';

class VideoCompressorScreen extends ConsumerStatefulWidget {
  const VideoCompressorScreen({super.key});

  @override
  ConsumerState<VideoCompressorScreen> createState() =>
      _VideoCompressorScreenState();
}

class _VideoCompressorScreenState extends ConsumerState<VideoCompressorScreen> {
  final TextEditingController _targetMbCtrl = TextEditingController(text: '25');

  MediaAsset? _asset;
  bool _probing = false;
  VideoCompressionTier _tier = VideoCompressionTier.balanced;
  bool _useTargetMb = false;

  bool _isWorking = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    _targetMbCtrl.dispose();
    super.dispose();
  }

  double? get _parsedTargetMb {
    if (!_useTargetMb) return null;
    final val = double.tryParse(_targetMbCtrl.text.trim());
    if (val == null || val < 0.5) return null;
    return val.clamp(0.5, 10000.0);
  }

  Future<void> _pickVideo() async {
    final service = ref.read(mediaToolsServiceProvider);
    final path = await service.picker.pickSingleVideo();
    if (path == null || !mounted) return;
    setState(() {
      _probing = true;
      _error = null;
      _result = null;
    });
    try {
      final asset = await service.probeFile(path);
      if (!mounted) return;
      setState(() {
        _asset = asset;
        _probing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _compress() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;

    setState(() {
      _isWorking = true;
      _progress = null;
      _result = null;
      _error = null;
    });

    try {
      final res = await ref.read(mediaToolsServiceProvider).compressVideo(
            asset: asset,
            tier: _tier,
            targetSizeMb: _parsedTargetMb,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (!mounted) return;
      setState(() {
        _isWorking = false;
        _result = res;
      });
    } on CutkelException catch (e) {
      if (!mounted) return;
      setState(() {
        _isWorking = false;
        if (e.code != CutkelErrorCode.ffmpegCancelled) {
          _error = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isWorking = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;

    return OfflineToolScaffold(
      title: 'Video Compressor',
      subtitle: '4 graduated tiers or exact target MB · 100% offline',
      body: _probing
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.accent),
            )
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.video_file_outlined,
                  title: 'Compress Video Offline',
                  description:
                      'Shrink large phone or camera videos dramatically using local FFmpeg H.264/AAC encoding with zero cloud uploads.',
                  buttonLabel: 'Select Video',
                  onPick: _pickVideo,
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ToolSourceInfoCard(
                        asset: asset,
                        onChangeFile: _isWorking ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      _buildConfigCard(asset),
                      const SizedBox(height: 16),
                      if (_isWorking)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                          fallbackStage: 'Compressing video...',
                        )
                      else ...<Widget>[
                        TactileScale(
                          child: FilledButton.icon(
                            onPressed: _useTargetMb && _parsedTargetMb == null
                                ? null
                                : _compress,
                            icon: const Icon(Icons.compress_outlined, size: 17),
                            label: Text(
                              _result == null
                                  ? 'Compress Video'
                                  : 'Compress Again',
                            ),
                          ),
                        ),
                      ],
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.elevated,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: AppTheme.borderStrong),
                          ),
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(
                          result: _result!,
                          service: service,
                          showSavingsBadge: true,
                        ),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _buildConfigCard(MediaAsset asset) {
    final targetMb = _parsedTargetMb;
    final targetPlan = targetMb != null
        ? VideoTargetBitratePlan.calculate(
            targetMb: targetMb,
            durationMs: asset.durationMs,
            hasAudio: asset.hasAudio,
          )
        : null;
    final estBytes = targetPlan?.estimatedBytes ??
        MediaToolsLogic.estimateTierVideoBytes(
          tier: _tier,
          durationMs: asset.durationMs,
          originalSizeBytes: asset.fileSizeBytes,
          hasAudio: asset.hasAudio,
        );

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
          GlidingGlassSegmentedControl<VideoCompressionTier>(
            enableBlur: false,
            borderRadius: 9,
            segmentPadding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            fontSize: 12,
            subtitleFontSize: 9.5,
            selectedValue: _tier,
            onSelected: (next) => setState(() => _tier = next),
            segments: VideoCompressionTier.values
                .map(
                  (t) => GlidingSegment<VideoCompressionTier>(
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
          Row(
            children: <Widget>[
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Target Size (MB)',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Calculates exact video & audio bitrate for chat/email limits',
                      style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _useTargetMb,
                onChanged: (v) => setState(() => _useTargetMb = v),
              ),
            ],
          ),
          if (_useTargetMb) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _targetMbCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Target Size',
                      suffixText: 'MB',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                for (final mb in const <int>[10, 25, 50]) ...<Widget>[
                  TactileScale(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () {
                        _targetMbCtrl.text = '$mb';
                        setState(() {});
                      },
                      child: Text(
                        '${mb}MB',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
            if (targetPlan != null && targetPlan.wasClampedToMinimum) ...<Widget>[
              const SizedBox(height: 8),
              const Text(
                'Target MB is very low for this duration; clamped to safe minimum 120 kbps video bitrate.',
                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  targetPlan != null
                      ? '${(targetPlan.videoBitrateKbps / 1000).toStringAsFixed(2)} Mbps video · ${targetPlan.audioBitrateKbps}k audio'
                      : 'CRF ${_tier.crf} · ${_tier.maxHeight != null ? '≤${_tier.maxHeight}p' : 'Original res'}',
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 10.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
                Text(
                  'Est. ~${MediaToolsLogic.formatBytes(estBytes)}',
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
