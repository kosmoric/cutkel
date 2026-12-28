import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/errors/cutkel_exception.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../services/audio/silence_detector.dart';
import '../../../services/ffmpeg/ffmpeg_executor.dart';
import '../../shared/glass_widgets.dart';

/// Opens Cutkel's monochrome offline Auto Silence Remover dialog for a single
/// clip range `[sourceInMs, sourceOutMs]` and returns the confirmed
/// [SilenceAnalysisResult] when the user taps Apply (or `null` if cancelled).
Future<SilenceAnalysisResult?> showSilenceRemoverDialog({
  required BuildContext context,
  required SilenceDetector detector,
  required String clipTitle,
  required String sourcePath,
  required int sourceInMs,
  required int sourceOutMs,
}) {
  return showKosmoricDialog<SilenceAnalysisResult>(
    context: context,
    builder: (_) => _SilenceRemoverDialog(
      detector: detector,
      clipTitle: clipTitle,
      sourcePath: sourcePath,
      sourceInMs: sourceInMs,
      sourceOutMs: sourceOutMs,
    ),
  );
}

class _SilenceRemoverDialog extends StatefulWidget {
  const _SilenceRemoverDialog({
    required this.detector,
    required this.clipTitle,
    required this.sourcePath,
    required this.sourceInMs,
    required this.sourceOutMs,
  });

  final SilenceDetector detector;
  final String clipTitle;
  final String sourcePath;
  final int sourceInMs;
  final int sourceOutMs;

  @override
  State<_SilenceRemoverDialog> createState() => _SilenceRemoverDialogState();
}

class _SilenceRemoverDialogState extends State<_SilenceRemoverDialog> {
  SilenceDetectionConfig _config = const SilenceDetectionConfig();
  SilenceAnalysisResult? _result;
  bool _analyzing = true;
  String? _error;
  Timer? _debounce;
  FfmpegCancelToken? _cancelToken;
  int _runSeq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_runAnalysis());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cancelToken?.cancel();
    super.dispose();
  }

  void _scheduleAnalysis() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted) unawaited(_runAnalysis());
    });
  }

  Future<void> _runAnalysis() async {
    _cancelToken?.cancel();
    final token = FfmpegCancelToken();
    _cancelToken = token;
    final seq = ++_runSeq;

    setState(() {
      _analyzing = true;
      _error = null;
    });

    try {
      final res = await widget.detector.analyze(
        sourcePath: widget.sourcePath,
        sourceInMs: widget.sourceInMs,
        sourceOutMs: widget.sourceOutMs,
        config: _config,
        cancelToken: token,
      );
      if (!mounted || seq != _runSeq || token.isCancelled) return;
      setState(() {
        _result = res;
        _analyzing = false;
      });
    } on CutkelException catch (e) {
      if (!mounted || seq != _runSeq || token.isCancelled) return;
      if (e.code == CutkelErrorCode.ffmpegCancelled) return;
      setState(() {
        _analyzing = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || seq != _runSeq || token.isCancelled) return;
      setState(() {
        _analyzing = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final res = _result;
    final canApply = !_analyzing && res != null && res.hasRemovableSilence;

    return KosmoricGlassDialog(
      maxWidth: 460,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Row(
        children: <Widget>[
          const Icon(
            Icons.graphic_eq_outlined,
            size: 19,
            color: AppTheme.textPrimary,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              l10n.silenceRemoverTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              widget.clipTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.silenceRemoverSubtitle,
              style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 16),

            // 1. Silence Threshold (-45 dB .. -15 dB)
            _sliderRow(
              label: l10n.silenceThreshold,
              valueLabel: '${_config.thresholdDb.round()} dB',
              value: _config.thresholdDb,
              min: -45.0,
              max: -15.0,
              divisions: 30,
              onChanged: (v) {
                setState(() {
                  _config = _config.copyWith(thresholdDb: v);
                });
              },
              onChangeEnd: (_) => _scheduleAnalysis(),
            ),
            const SizedBox(height: 8),

            // 2. Min Silence Duration (0.2s .. 2.0s)
            _sliderRow(
              label: l10n.minSilenceDuration,
              valueLabel:
                  '${(_config.minSilenceDurationMs / 1000.0).toStringAsFixed(2)}s',
              value: _config.minSilenceDurationMs / 1000.0,
              min: 0.2,
              max: 2.0,
              divisions: 36,
              onChanged: (v) {
                setState(() {
                  _config = _config.copyWith(
                    minSilenceDurationMs: (v * 1000).round(),
                  );
                });
              },
              onChangeEnd: (_) => _scheduleAnalysis(),
            ),
            const SizedBox(height: 8),

            // 3. Speech Padding (0ms .. 300ms)
            _sliderRow(
              label: l10n.speechPadding,
              valueLabel: '${_config.speechPaddingMs} ms',
              value: _config.speechPaddingMs.toDouble(),
              min: 0.0,
              max: 300.0,
              divisions: 30,
              onChanged: (v) {
                setState(() {
                  _config = _config.copyWith(speechPaddingMs: v.round());
                });
              },
              onChangeEnd: (_) => _scheduleAnalysis(),
            ),
            Text(
              l10n.speechPaddingHint,
              style: const TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 16),

            // Live Detection Summary Card
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: AppTheme.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: canApply ? AppTheme.accent : AppTheme.border,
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
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    )
                  : _error != null
                      ? Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        )
                      : res == null || !res.hasRemovableSilence
                          ? Text(
                              l10n.noSilenceDetected,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Text(
                                  l10n.silenceSummary(
                                    res.silentGaps.length,
                                    res.formatRemovedDuration(),
                                    TimecodeFormatter.formatCompact(
                                      res.originalDurationMs,
                                    ),
                                    TimecodeFormatter.formatCompact(
                                      res.keptDurationMs,
                                    ),
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                _SilenceTimelineBar(result: res),
                              ],
                            ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(l10n.actionCancel),
        ),
        TactileScale(
          enabled: canApply,
          child: FilledButton.icon(
            onPressed: canApply ? () => Navigator.of(context).pop(res) : null,
            icon: const Icon(Icons.content_cut, size: 15),
            label: Text(l10n.applyRemoveSilence),
          ),
        ),
      ],
    );
  }

  Widget _sliderRow({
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
                  fontSize: 12,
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

/// Minimalist monochrome bar previewing kept speech (crisp white) vs removed
/// silence gaps (dark charcoal) across the clip range.
class _SilenceTimelineBar extends StatelessWidget {
  const _SilenceTimelineBar({required this.result});

  final SilenceAnalysisResult result;

  @override
  Widget build(BuildContext context) {
    final total = result.originalDurationMs;
    if (total <= 0) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 10,
        child: CustomPaint(
          painter: _SilenceBarPainter(result),
        ),
      ),
    );
  }
}

class _SilenceBarPainter extends CustomPainter {
  const _SilenceBarPainter(this.result);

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
  bool shouldRepaint(covariant _SilenceBarPainter old) => old.result != result;
}
