import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../shared/glass_widgets.dart';

/// Clean monochrome local Voiceover Recorder dialog with:
/// - 3-2-1 countdown before capture
/// - Optional synchronized timeline playback during recording
/// - Real-time monochrome microphone level meter
/// - Returns the recorded local `.wav` path + timeline start timestamp
Future<({String path, int startMs})?> showVoiceoverRecorderDialog({
  required BuildContext context,
  required String projectDir,
  required int startPlayheadMs,
  required VoidCallback onStartPlayback,
  required VoidCallback onStopPlayback,
}) {
  return showKosmoricDialog<({String path, int startMs})?>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _VoiceoverRecorderDialog(
      projectDir: projectDir,
      startPlayheadMs: startPlayheadMs,
      onStartPlayback: onStartPlayback,
      onStopPlayback: onStopPlayback,
    ),
  );
}

enum _RecPhase { ready, countdown, recording, error }

class _VoiceoverRecorderDialog extends StatefulWidget {
  const _VoiceoverRecorderDialog({
    required this.projectDir,
    required this.startPlayheadMs,
    required this.onStartPlayback,
    required this.onStopPlayback,
  });

  final String projectDir;
  final int startPlayheadMs;
  final VoidCallback onStartPlayback;
  final VoidCallback onStopPlayback;

  @override
  State<_VoiceoverRecorderDialog> createState() =>
      _VoiceoverRecorderDialogState();
}

class _VoiceoverRecorderDialogState extends State<_VoiceoverRecorderDialog> {
  final AudioRecorder _recorder = AudioRecorder();

  _RecPhase _phase = _RecPhase.ready;
  int _countdown = 3;
  int _elapsedMs = 0;
  double _level = 0.0;
  bool _playTimeline = true;
  String? _filePath;
  String? _error;

  Timer? _countdownTimer;
  Timer? _meterTimer;
  DateTime? _recStartedAt;

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _meterTimer?.cancel();
    unawaited(_recorder.dispose());
    super.dispose();
  }

  Future<void> _beginCountdown() async {
    try {
      final allowed = await _recorder.hasPermission();
      if (!allowed) {
        setState(() {
          _phase = _RecPhase.error;
          _error =
              'Microphone permission denied. Allow mic access in system settings and try again.';
        });
        return;
      }
    } catch (e) {
      setState(() {
        _phase = _RecPhase.error;
        _error = 'Microphone unavailable: $e';
      });
      return;
    }

    setState(() {
      _phase = _RecPhase.countdown;
      _countdown = 3;
      _error = null;
    });

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdown <= 1) {
        timer.cancel();
        unawaited(_startRecording());
      } else {
        setState(() => _countdown--);
      }
    });
  }

  Future<void> _startRecording() async {
    try {
      final mediaDir = Directory(p.join(widget.projectDir, 'media'));
      await mediaDir.create(recursive: true);
      final ts = DateTime.now().millisecondsSinceEpoch;
      final outPath = p.join(mediaDir.path, 'voiceover_$ts.wav');
      _filePath = outPath;

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 48000,
          numChannels: 1,
        ),
        path: outPath,
      );

      _recStartedAt = DateTime.now();
      if (_playTimeline) {
        widget.onStartPlayback();
      }

      if (mounted) {
        setState(() {
          _phase = _RecPhase.recording;
          _elapsedMs = 0;
          _level = 0.0;
        });
      }

      _meterTimer = Timer.periodic(const Duration(milliseconds: 60), (_) async {
        if (!mounted || _phase != _RecPhase.recording) return;
        try {
          final amp = await _recorder.getAmplitude();
          // Convert dBFS (-60..0) to normalized 0..1 level meter value.
          final norm = ((amp.current + 60.0) / 60.0).clamp(0.0, 1.0);
          final elapsed = _recStartedAt == null
              ? 0
              : DateTime.now().difference(_recStartedAt!).inMilliseconds;
          if (mounted) {
            setState(() {
              _level = norm;
              _elapsedMs = elapsed;
            });
          }
        } catch (_) {
          // Ignore transient meter poll errors.
        }
      });
    } catch (e) {
      setState(() {
        _phase = _RecPhase.error;
        _error = 'Failed to start recording: $e';
      });
    }
  }

  Future<void> _stopAndSave() async {
    _meterTimer?.cancel();
    if (_playTimeline) widget.onStopPlayback();
    final saved = await _recorder.stop();
    final finalPath = saved ?? _filePath;
    if (!mounted) return;
    if (finalPath != null && File(finalPath).existsSync()) {
      Navigator.of(context).pop((
        path: finalPath,
        startMs: widget.startPlayheadMs,
      ));
    } else {
      Navigator.of(context).pop(null);
    }
  }

  Future<void> _cancel() async {
    _countdownTimer?.cancel();
    _meterTimer?.cancel();
    if (_phase == _RecPhase.recording) {
      if (_playTimeline) widget.onStopPlayback();
      await _recorder.stop();
      if (_filePath != null) {
        final f = File(_filePath!);
        if (f.existsSync()) await f.delete();
      }
    }
    if (mounted) Navigator.of(context).pop(null);
  }

  @override
  Widget build(BuildContext context) {
    return KosmoricGlassDialog(
      maxWidth: 400,
      title: const Row(
        children: <Widget>[
          Icon(Icons.mic_none_outlined, size: 19, color: AppTheme.textPrimary),
          SizedBox(width: 9),
          Text('Voiceover Recorder'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
            Text(
              'Recording starts at ${TimecodeFormatter.formatTimecode(widget.startPlayheadMs)}',
              style: AppTheme.monoStyle.copyWith(
                fontSize: 11,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            if (_phase == _RecPhase.countdown) ...<Widget>[
              Center(
                child: Text(
                  '$_countdown',
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 54,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Center(
                child: Text(
                  'Get ready...',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ] else if (_phase == _RecPhase.recording) ...<Widget>[
              Center(
                child: Text(
                  TimecodeFormatter.formatTimecode(_elapsedMs),
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 30,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Monochrome real-time level meter (24 bars)
              Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List<Widget>.generate(24, (i) {
                    final threshold = (i + 1) / 24.0;
                    final active = _level >= threshold;
                    return Expanded(
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          color: active ? AppTheme.accent : AppTheme.elevated,
                          borderRadius: BorderRadius.circular(1.5),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ] else if (_phase == _RecPhase.error) ...<Widget>[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.elevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.borderStrong),
                ),
                child: Text(
                  _error ?? 'Recording error.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ] else ...<Widget>[
              const Text(
                'Record straight from your local microphone onto the Audio track. Nothing leaves your device.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'Play timeline while recording',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  Switch(
                    value: _playTimeline,
                    onChanged: (v) => setState(() => _playTimeline = v),
                  ),
                ],
              ),
            ],
          ],
        ),
      actions: <Widget>[
        TextButton(
          onPressed: _cancel,
          child: const Text('Cancel'),
        ),
        if (_phase == _RecPhase.ready || _phase == _RecPhase.error)
          TactileScale(
            child: FilledButton.icon(
              onPressed: _beginCountdown,
              icon: const Icon(Icons.mic_none_outlined, size: 16),
              label: const Text('Start Recording'),
            ),
          )
        else if (_phase == _RecPhase.recording)
          TactileScale(
            child: FilledButton.icon(
              onPressed: _stopAndSave,
              icon: const Icon(Icons.stop, size: 16),
              label: const Text('Stop & Add'),
            ),
          ),
      ],
    );
  }
}
