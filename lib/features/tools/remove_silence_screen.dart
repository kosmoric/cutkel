import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/cutkel_exception.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../services/audio/silence_detector.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../../services/media_import/media_picker_service.dart';
import '../../services/providers.dart';
import '../shared/glass_widgets.dart';
import 'media_tools_service.dart';
import 'tool_ui_scaffold.dart';

/// Standalone offline **Remove Silence** tool: pick any local video or audio
/// file, tune classic DSP threshold/duration/padding, preview exact dead-air
/// savings, and export a clean jump-cut file with Save to Device & Share.
class RemoveSilenceScreen extends ConsumerStatefulWidget {
  const RemoveSilenceScreen({super.key});

  @override
  ConsumerState<RemoveSilenceScreen> createState() =>
      _RemoveSilenceScreenState();
}

class _RemoveSilenceScreenState extends ConsumerState<RemoveSilenceScreen> {
  MediaAsset? _asset;
  bool _probing = false;

  SilenceDetectionConfig _config = const SilenceDetectionConfig();
  SilenceAnalysisResult? _analysis;
  bool _analyzing = false;

  bool _exporting = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;

  Timer? _analyzeDebounce;
  FfmpegCancelToken? _analyzeToken;
  FfmpegCancelToken? _exportToken;
  int _analyzeSeq = 0;

  @override
  void dispose() {
    _analyzeDebounce?.cancel();
    _analyzeToken?.cancel();
    _exportToken?.cancel();
    super.dispose();
  }

  Future<void> _pickMedia({required bool audioOnly}) async {
    final service = ref.read(mediaToolsServiceProvider);
    String? path;
    if (audioOnly) {
      final files = await service.picker.pickMediaFiles(
        filter: MediaImportFilter.audio,
      );
      path = files.isNotEmpty ? files.first : null;
    } else {
      path = await service.picker.pickSingleVideo();
    }
    if (path == null || !mounted) return;

    _analyzeToken?.cancel();
    _exportToken?.cancel();
    setState(() {
      _probing = true;
      _error = null;
      _analysis = null;
      _result = null;
    });

    try {
      final asset = await service.probeFile(path);
      if (!mounted) return;
      if (asset.type == MediaAssetType.video && !asset.hasAudio) {
        setState(() {
          _probing = false;
          _asset = null;
          _error = 'Selected video does not contain an audio stream.';
        });
        return;
      }
      setState(() {
        _asset = asset;
        _probing = false;
      });
      unawaited(_runAnalysis());
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  void _scheduleAnalysis() {
    _analyzeDebounce?.cancel();
    _analyzeDebounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted && _asset != null) {
        unawaited(_runAnalysis());
      }
    });
  }

  Future<void> _runAnalysis() async {
    final asset = _asset;
    if (asset == null) return;
    _analyzeToken?.cancel();
    final token = FfmpegCancelToken();
    _analyzeToken = token;
    final seq = ++_analyzeSeq;

    setState(() {
      _analyzing = true;
      _error = null;
      _result = null;
    });

    try {
      final res = await ref.read(silenceDetectorProvider).analyze(
            sourcePath: asset.path,
            sourceInMs: 0,
            sourceOutMs: asset.durationMs,
            config: _config,
            cancelToken: token,
          );
      if (!mounted || seq != _analyzeSeq || token.isCancelled) return;
      setState(() {
        _analysis = res;
        _analyzing = false;
      });
    } on CutkelException catch (e) {
      if (!mounted || seq != _analyzeSeq || token.isCancelled) return;
      if (e.code == CutkelErrorCode.ffmpegCancelled) return;
      setState(() {
        _analyzing = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || seq != _analyzeSeq || token.isCancelled) return;
      setState(() {
        _analyzing = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _exportJumpCut() async {
    final asset = _asset;
    final analysis = _analysis;
    if (asset == null || analysis == null || !analysis.hasRemovableSilence) {
      return;
    }

    _exportToken?.cancel();
    final token = FfmpegCancelToken();
    _exportToken = token;

    setState(() {
      _exporting = true;
      _progress = null;
      _result = null;
      _error = null;
    });

    try {
      final res = await ref.read(mediaToolsServiceProvider).removeSilenceJumpCut(
            asset: asset,
            keptSegments: analysis.keptSegments,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _exporting = false;
        _result = res;
      });
    } on CutkelException catch (e) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _error = e.code == CutkelErrorCode.ffmpegCancelled ? null : e.message;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _exporting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final service = ref.read(mediaToolsServiceProvider);
    final analysis = _analysis;
    final canExport = !_analyzing &&
        !_exporting &&
        analysis != null &&
        analysis.hasRemovableSilence;

    return OfflineToolScaffold(
      title: l10n.toolRemoveSilence,
      subtitle: l10n.silenceRemoverSubtitle,
      body: _probing
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.accent),
            )
          : _asset == null
              ? ToolFilePickerCard(
                  icon: Icons.graphic_eq_outlined,
                  title: l10n.silenceRemoverTitle,
                  description: l10n.silenceRemoverSubtitle,
                  buttonLabel: 'Select Local Video',
                  onPick: () => unawaited(_pickMedia(audioOnly: false)),
                  secondaryButton: TactileScale(
                    child: OutlinedButton.icon(
                      onPressed: () => unawaited(_pickMedia(audioOnly: true)),
                      icon: const Icon(Icons.audiotrack_outlined, size: 17),
                      label: const Text('Select Local Audio'),
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ToolSourceInfoCard(
                        asset: _asset!,
                        onChangeFile: () => unawaited(
                          _pickMedia(
                            audioOnly: _asset!.type == MediaAssetType.audio,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // DSP Parameters Card
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _slider(
                              label: l10n.silenceThreshold,
                              valueLabel: '${_config.thresholdDb.round()} dB',
                              value: _config.thresholdDb,
                              min: -45.0,
                              max: -15.0,
                              divisions: 30,
                              onChanged: (v) => setState(
                                () => _config = _config.copyWith(thresholdDb: v),
                              ),
                              onChangeEnd: (_) => _scheduleAnalysis(),
                            ),
                            const SizedBox(height: 8),
                            _slider(
                              label: l10n.minSilenceDuration,
                              valueLabel:
                                  '${(_config.minSilenceDurationMs / 1000.0).toStringAsFixed(2)}s',
                              value: _config.minSilenceDurationMs / 1000.0,
                              min: 0.2,
                              max: 2.0,
                              divisions: 36,
                              onChanged: (v) => setState(
                                () => _config = _config.copyWith(
                                  minSilenceDurationMs: (v * 1000).round(),
                                ),
                              ),
                              onChangeEnd: (_) => _scheduleAnalysis(),
                            ),
                            const SizedBox(height: 8),
                            _slider(
                              label: l10n.speechPadding,
                              valueLabel: '${_config.speechPaddingMs} ms',
                              value: _config.speechPaddingMs.toDouble(),
                              min: 0.0,
                              max: 300.0,
                              divisions: 30,
                              onChanged: (v) => setState(
                                () => _config = _config.copyWith(
                                  speechPaddingMs: v.round(),
                                ),
                              ),
                              onChangeEnd: (_) => _scheduleAnalysis(),
                            ),
                            Text(
                              l10n.speechPaddingHint,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Live Analysis Preview Card
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: canExport
                                ? AppTheme.borderStrong
                                : AppTheme.border,
                          ),
                        ),
                        child: _analyzing
                            ? Row(
                                children: <Widget>[
                                  const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppTheme.accent,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      l10n.analyzingSilence,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : analysis == null || !analysis.hasRemovableSilence
                                ? Text(
                                    l10n.noSilenceDetected,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.textSecondary,
                                    ),
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: <Widget>[
                                      Text(
                                        l10n.silenceSummary(
                                          analysis.silentGaps.length,
                                          analysis.formatRemovedDuration(),
                                          TimecodeFormatter.formatCompact(
                                            analysis.originalDurationMs,
                                          ),
                                          TimecodeFormatter.formatCompact(
                                            analysis.keptDurationMs,
                                          ),
                                        ),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(4),
                                        child: SizedBox(
                                          height: 10,
                                          child: CustomPaint(
                                            painter: _ToolSilenceBarPainter(
                                              analysis,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                      ),

                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),

                      if (_exporting)
                        ToolProgressCard(
                          progress: _progress,
                          fallbackStage: 'Removing silent gaps...',
                          onCancel: () => _exportToken?.cancel(),
                        )
                      else
                        TactileScale(
                          enabled: canExport,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(double.infinity, 46),
                            ),
                            onPressed: canExport
                                ? () => unawaited(_exportJumpCut())
                                : null,
                            icon: const Icon(Icons.content_cut, size: 17),
                            label: Text(l10n.applyRemoveSilence),
                          ),
                        ),

                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _slider({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            Text(
              valueLabel,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }
}

class _ToolSilenceBarPainter extends CustomPainter {
  const _ToolSilenceBarPainter(this.result);

  final SilenceAnalysisResult result;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF1F1F23),
    );
    final total = result.originalDurationMs;
    if (total <= 0) return;
    final speechPaint = Paint()..color = AppTheme.accent;
    for (final seg in result.keptSegments) {
      final left = ((seg.startMs - result.rangeStartMs) / total) * size.width;
      final right = ((seg.endMs - result.rangeStartMs) / total) * size.width;
      canvas.drawRect(
        Rect.fromLTRB(
          left.clamp(0.0, size.width),
          0,
          right.clamp(0.0, size.width),
          size.height,
        ),
        speechPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ToolSilenceBarPainter old) =>
      old.result != result;
}
