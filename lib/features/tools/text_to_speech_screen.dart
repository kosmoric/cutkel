import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/text_clip.dart';
import '../../services/providers.dart';
import '../../services/tts/offline_tts_service.dart';
import '../../services/tts/tts_voice_catalog.dart';
import '../../services/tts/tts_voice_manager.dart';
import '../shared/glass_widgets.dart';
import 'media_tools_logic.dart';
import 'media_tools_service.dart';
import 'tool_ui_scaffold.dart';

/// Standalone **Text to Speech (Male Voices Only)** tool inside Cutkel's
/// Tools Hub and Home Quick Tools. Downloads curated Piper male voice packs
/// on demand and synthesizes speech 100% offline forever.
class TextToSpeechScreen extends StatelessWidget {
  const TextToSpeechScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const OfflineToolScaffold(
      title: 'Text to Speech',
      subtitle: '100% offline male Piper voices · On-demand voice packs',
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 28),
        child: TtsSynthesisWorkbench(),
      ),
    );
  }
}

/// Reusable monochrome smoked-glass TTS workbench shared by both the
/// standalone [TextToSpeechScreen] and the Video Editor TTS sheet/dialog.
class TtsSynthesisWorkbench extends ConsumerStatefulWidget {
  const TtsSynthesisWorkbench({
    super.key,
    this.initialText,
    this.onAddToTimeline,
    this.compact = false,
  });

  /// Formats speech clip durations cleanly so sub-second and short clips
  /// show e.g. `0.5s` / `1.6s` instead of a misleading `00:00`.
  static String formatAudioDuration(int durationMs) {
    final safe = durationMs < 0 ? 0 : durationMs;
    if (safe < 10000) {
      return '${(safe / 1000.0).toStringAsFixed(1)}s';
    }
    return TimecodeFormatter.formatCompact(safe);
  }

  /// Formats playback timestamps for the inline preview player (`00:00.5` for
  /// clips under 10 seconds, `MM:SS` for longer clips).
  static String formatPlayerTimestamp(int ms, {required int totalMs}) {
    final safe = ms < 0 ? 0 : ms;
    if (totalMs < 10000) {
      final totalTenths = (safe / 100.0).round();
      final secs = totalTenths ~/ 10;
      final tenths = totalTenths % 10;
      return '00:${secs.toString().padLeft(2, '0')}.$tenths';
    }
    return TimecodeFormatter.formatCompact(safe);
  }

  /// Optional pre-filled text (e.g. from a selected [TextClip]).
  final String? initialText;

  /// When non-null, displays an **Add to Timeline** primary button instead of
  /// standalone Save / Share / Open Folder controls.
  final Future<void> Function(TtsSynthesisResult result)? onAddToTimeline;

  final bool compact;

  @override
  ConsumerState<TtsSynthesisWorkbench> createState() =>
      _TtsSynthesisWorkbenchState();
}

class _TtsSynthesisWorkbenchState extends ConsumerState<TtsSynthesisWorkbench> {
  late final TextEditingController _textCtrl;
  late final TtsVoiceManager _voiceManager;

  String? _selectedVoiceId;
  double _speed = TtsVoiceCatalog.defaultSpeed;
  bool _generating = false;
  bool _addingToTimeline = false;
  bool _savingToDevice = false;
  String? _savedNote;
  String? _error;
  TtsSynthesisResult? _result;

  // Lazy-created media_kit audio-only preview player.
  Player? _audioPlayer;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _completedSub;
  bool _isPlaying = false;
  bool _playbackCompleted = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _loadedPreviewPath;

  @override
  void initState() {
    super.initState();
    _textCtrl = TextEditingController(text: widget.initialText ?? '');
    _voiceManager = ref.read(ttsVoiceManagerProvider);
    _voiceManager.addListener(_onVoiceManagerChanged);
    unawaited(_initVoices());
  }

  Future<void> _initVoices() async {
    await _voiceManager.initialize();
    if (!mounted) return;
    _autoSelectInstalledVoice();
    setState(() {});
  }

  void _onVoiceManagerChanged() {
    if (!mounted) return;
    _autoSelectInstalledVoice();
    setState(() {});
  }

  void _autoSelectInstalledVoice() {
    if (_selectedVoiceId != null &&
        _voiceManager.stateFor(_selectedVoiceId!).isInstalled) {
      return;
    }
    final installed = _voiceManager.installedVoices;
    if (installed.isEmpty) {
      _selectedVoiceId = null;
      return;
    }
    final preferRtl = containsRtlCharacters(_textCtrl.text);
    if (preferRtl) {
      final rtlVoice = installed.where((v) => v.isRtl);
      if (rtlVoice.isNotEmpty) {
        _selectedVoiceId = rtlVoice.first.id;
        return;
      }
    }
    _selectedVoiceId = installed.first.id;
  }

  @override
  void dispose() {
    _voiceManager.removeListener(_onVoiceManagerChanged);
    _textCtrl.dispose();
    unawaited(_disposeAudioPlayer());
    super.dispose();
  }

  Future<void> _disposeAudioPlayer() async {
    await _playingSub?.cancel();
    await _posSub?.cancel();
    await _durSub?.cancel();
    await _completedSub?.cancel();
    _playingSub = null;
    _posSub = null;
    _durSub = null;
    _completedSub = null;
    final p = _audioPlayer;
    _audioPlayer = null;
    if (p != null) {
      await p.dispose();
    }
  }

  Future<Player> _ensureAudioPlayer() async {
    final existing = _audioPlayer;
    if (existing != null) return existing;

    final player = Player(
      configuration: const PlayerConfiguration(
        title: 'Cutkel TTS Preview',
      ),
    );
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('vid', 'no');
      await platform.setProperty('vo', 'null');
      await platform.setProperty('keep-open', 'yes');
    }

    _playingSub = player.stream.playing.listen((playing) {
      if (mounted) {
        setState(() {
          _isPlaying = playing;
          if (playing) _playbackCompleted = false;
        });
      }
    });
    _posSub = player.stream.position.listen((pos) {
      if (mounted && !_playbackCompleted) {
        setState(() => _position = pos);
      }
    });
    _durSub = player.stream.duration.listen((dur) {
      if (mounted && dur > Duration.zero) setState(() => _duration = dur);
    });
    _completedSub = player.stream.completed.listen((done) {
      if (done && mounted) {
        setState(() {
          _isPlaying = false;
          _playbackCompleted = true;
          _position = Duration.zero;
        });
      }
    });

    _audioPlayer = player;
    return player;
  }

  Future<void> _togglePreviewPlayback() async {
    final res = _result;
    if (res == null || !File(res.wavPath).existsSync()) return;
    try {
      final player = await _ensureAudioPlayer();
      if (_isPlaying) {
        await player.pause();
        return;
      }
      if (_loadedPreviewPath != res.wavPath) {
        _loadedPreviewPath = res.wavPath;
        _playbackCompleted = false;
        _duration = Duration(milliseconds: res.durationMs);
        _position = Duration.zero;
        await player.open(Media(res.wavPath), play: true);
      } else {
        final atEnd = _playbackCompleted ||
            (_duration > Duration.zero &&
                _position >= _duration - const Duration(milliseconds: 120));
        if (atEnd) {
          _playbackCompleted = false;
          _position = Duration.zero;
          if (player.state.duration == Duration.zero) {
            await player.open(Media(res.wavPath), play: true);
            return;
          }
          await player.seek(Duration.zero);
        }
        await player.play();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Audio preview failed: $e');
      }
    }
  }

  Future<void> _stopPreviewIfPlaying() async {
    final player = _audioPlayer;
    if (player != null) {
      await player.pause();
      await player.seek(Duration.zero);
    }
    if (mounted) {
      setState(() {
        _isPlaying = false;
        _playbackCompleted = false;
        _position = Duration.zero;
      });
    }
  }

  Future<void> _downloadVoice(TtsVoicePack voice) async {
    HapticFeedback.selectionClick();
    final ok = await _voiceManager.downloadVoice(voice.id);
    if (ok && mounted) {
      setState(() {
        _selectedVoiceId = voice.id;
        _error = null;
      });
    }
  }

  Future<void> _confirmAndDeleteVoice(VoicePackState state) async {
    HapticFeedback.selectionClick();
    final voice = state.voice;
    final bytes = state.installedBytes > 0
        ? state.installedBytes
        : voice.approxArchiveBytes;
    final sizeMb = (bytes / (1024 * 1024)).toStringAsFixed(1);

    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: AppTheme.scrim,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppTheme.border),
        ),
        title: const Text(
          'Delete Voice Pack?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimary,
          ),
        ),
        content: Text(
          'Are you sure you want to delete "${voice.name}" ($sizeMb MB)? You can re-download it anytime.',
          style: const TextStyle(
            fontSize: 13,
            height: 1.45,
            color: AppTheme.textSecondary,
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    await _voiceManager.deleteVoice(voice.id);
    if (!mounted) return;
    if (_selectedVoiceId == voice.id) {
      _selectedVoiceId = null;
      _autoSelectInstalledVoice();
    }
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text('Deleted ${voice.name} voice pack'),
        ),
      );
  }

  Future<void> _generate() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Enter some text to speak.');
      return;
    }

    final voiceId = _selectedVoiceId;
    if (voiceId == null) {
      setState(
        () => _error = 'Download and select a male voice pack first.',
      );
      return;
    }

    final voiceState = _voiceManager.stateFor(voiceId);
    if (!voiceState.isInstalled || voiceState.files == null) {
      setState(
        () => _error =
            'Download ${voiceState.voice.name} before generating speech.',
      );
      return;
    }

    await _stopPreviewIfPlaying();
    setState(() {
      _generating = true;
      _error = null;
      _savedNote = null;
    });

    try {
      final toolsService = ref.read(mediaToolsServiceProvider);
      final ttsService = ref.read(offlineTtsServiceProvider);
      final outPath = await toolsService.stagePath(
        'tts_${voiceState.voice.id}',
        'wav',
      );
      final res = await ttsService.synthesizeToFile(
        voice: voiceState.voice,
        files: voiceState.files!,
        text: text,
        outputPath: outPath,
        speed: _speed,
      );
      if (!mounted) return;
      _loadedPreviewPath = null;
      _playbackCompleted = false;
      setState(() {
        _generating = false;
        _result = res;
        _duration = Duration(milliseconds: res.durationMs);
        _position = Duration.zero;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _error = e.toString().replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
      });
    }
  }

  Future<void> _saveToDevice() async {
    final res = _result;
    if (res == null) return;
    setState(() {
      _savingToDevice = true;
      _savedNote = null;
    });
    try {
      final service = ref.read(mediaToolsServiceProvider);
      final fileName = p.basename(res.wavPath);
      final saved = await service.picker.saveFileToDevice(
        sourcePath: res.wavPath,
        fileName: fileName,
        mimeType: 'audio/wav',
        dialogTitle: 'Save $fileName',
      );
      if (mounted) {
        setState(() {
          _savingToDevice = false;
          _savedNote = saved != null ? 'Saved to device' : null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _savingToDevice = false;
          _savedNote = 'Could not save: $e';
        });
      }
    }
  }

  Future<void> _handleAddToTimeline() async {
    final res = _result;
    final cb = widget.onAddToTimeline;
    if (res == null || cb == null || _addingToTimeline) return;
    await _stopPreviewIfPlaying();
    setState(() => _addingToTimeline = true);
    try {
      await cb(res);
    } finally {
      if (mounted) setState(() => _addingToTimeline = false);
    }
  }

  bool get _isInputRtl {
    final txt = _textCtrl.text;
    if (txt.trim().isNotEmpty) {
      return containsRtlCharacters(txt);
    }
    if (_selectedVoiceId != null) {
      return _voiceManager.stateFor(_selectedVoiceId!).voice.isRtl;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final states = _voiceManager.allStates;
    final installedCount = _voiceManager.installedVoices.length;
    final installedBytes = _voiceManager.totalInstalledBytes;
    final hasSelectedVoice = _selectedVoiceId != null &&
        _voiceManager.stateFor(_selectedVoiceId!).isInstalled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 1) Text input card (auto English LTR / Arabic RTL)
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  _sectionLabel('TEXT TO SPEAK'),
                  const Spacer(),
                  if (_textCtrl.text.isEmpty && hasSelectedVoice)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        minimumSize: const Size(0, 24),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        final voice =
                            _voiceManager.stateFor(_selectedVoiceId!).voice;
                        _textCtrl.text = voice.samplePrompt;
                        setState(() => _error = null);
                      },
                      child: const Text(
                        'Try Sample',
                        style: TextStyle(fontSize: 11),
                      ),
                    )
                  else if (_textCtrl.text.isNotEmpty)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        minimumSize: const Size(0, 24),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        _textCtrl.clear();
                        setState(() {});
                      },
                      child: const Text(
                        'Clear',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _textCtrl,
                minLines: widget.compact ? 2 : 3,
                maxLines: widget.compact ? 4 : 6,
                textDirection:
                    _isInputRtl ? TextDirection.rtl : TextDirection.ltr,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: _isInputRtl
                      ? 'اكتب النص العربي هنا...'
                      : 'Type English or Arabic text to convert to speech locally...',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2) Curated Male-Only Voice Pack Selector
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  _sectionLabel('MALE VOICES'),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.background,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Text(
                      installedCount == 0
                          ? 'ON-DEMAND PACKS'
                          : '$installedCount INSTALLED · ${MediaToolsLogic.formatBytes(installedBytes)}',
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 9.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Download only the voice(s) you want. Saved locally outside cache and runs 100% offline forever.',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  color: AppTheme.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < states.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 8),
                _buildVoiceCard(states[i]),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3) Speed slider (0.7x – 1.5x)
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  _sectionLabel('SPEECH SPEED'),
                  const Spacer(),
                  Text(
                    '${_speed.toStringAsFixed(2)}x',
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _speed.clamp(
                  TtsVoiceCatalog.minSpeed,
                  TtsVoiceCatalog.maxSpeed,
                ),
                min: TtsVoiceCatalog.minSpeed,
                max: TtsVoiceCatalog.maxSpeed,
                divisions: 16,
                onChanged: _generating
                    ? null
                    : (v) => setState(
                          () => _speed = double.parse(v.toStringAsFixed(2)),
                        ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: const <double>[0.75, 0.9, 1.0, 1.2, 1.4].map((val) {
                  final active = (_speed - val).abs() < 0.02;
                  return InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: _generating
                        ? null
                        : () => setState(() => _speed = val),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: active ? AppTheme.accent : AppTheme.elevated,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: active ? AppTheme.accent : AppTheme.border,
                        ),
                      ),
                      child: Text(
                        '${val.toStringAsFixed(val == 1.0 ? 1 : 2)}x',
                        style: AppTheme.monoStyle.copyWith(
                          fontSize: 11,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w400,
                          color: active
                              ? AppTheme.onAccent
                              : AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Error banner (strict monochrome)
        if (_error != null) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.borderStrong),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(
                  Icons.info_outline,
                  size: 16,
                  color: AppTheme.textPrimary,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 4) Primary Generate Speech button
        TactileScale(
          enabled: !_generating && hasSelectedVoice,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 46),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: (!_generating && hasSelectedVoice) ? _generate : null,
            icon: _generating
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.onAccent,
                    ),
                  )
                : const Icon(Icons.record_voice_over_outlined, size: 18),
            label: Text(
              _generating
                  ? 'Generating Speech Locally...'
                  : (hasSelectedVoice
                      ? 'Generate Speech (${_voiceManager.stateFor(_selectedVoiceId!).voice.name})'
                      : 'Download a Male Voice Above to Generate'),
            ),
          ),
        ),

        // 5) Generated Output Preview & Actions Card
        if (_result != null) ...<Widget>[
          const SizedBox(height: 16),
          _buildResultPlayerCard(_result!),
        ],
      ],
    );
  }

  Widget _buildVoiceCard(VoicePackState state) {
    final voice = state.voice;
    final isSelected = state.isInstalled && _selectedVoiceId == voice.id;
    final sizeLabel = state.isInstalled && state.installedBytes > 0
        ? MediaToolsLogic.formatBytes(state.installedBytes)
        : voice.approxSizeLabel;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: isSelected ? AppTheme.clipVideoBg : AppTheme.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isSelected ? AppTheme.accent : AppTheme.border,
          width: isSelected ? 1.2 : 1.0,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: state.isInstalled
            ? () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedVoiceId = voice.id;
                  _error = null;
                });
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isSelected ? AppTheme.accent : AppTheme.elevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color:
                            isSelected ? AppTheme.accent : AppTheme.borderStrong,
                      ),
                    ),
                    child: Icon(
                      isSelected
                          ? Icons.check
                          : Icons.record_voice_over_outlined,
                      size: 17,
                      color: isSelected
                          ? AppTheme.onAccent
                          : AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 7,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              voice.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Text(
                              sizeLabel,
                              maxLines: 1,
                              style: AppTheme.monoStyle.copyWith(
                                fontSize: 10,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          voice.displaySubtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (state.status == VoiceDownloadStatus.notDownloaded)
                    TactileScale(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                        ),
                        onPressed: () => _downloadVoice(voice),
                        icon: const Icon(Icons.download_outlined, size: 15),
                        label: const Text(
                          'Download',
                          style: TextStyle(fontSize: 11.5),
                        ),
                      ),
                    )
                  else if (state.status == VoiceDownloadStatus.installed)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.accent
                                : AppTheme.elevated,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: isSelected
                                  ? AppTheme.accent
                                  : AppTheme.borderStrong,
                            ),
                          ),
                          child: Text(
                            isSelected ? 'Selected' : 'Ready',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? AppTheme.onAccent
                                  : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Delete ${voice.name} voice pack',
                          visualDensity: VisualDensity.compact,
                          onPressed: _generating
                              ? null
                              : () => _confirmAndDeleteVoice(state),
                          icon: const Icon(
                            Icons.delete_outline,
                            size: 17,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    )
                  else if (state.status == VoiceDownloadStatus.downloading)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () => _voiceManager.cancelDownload(voice.id),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontSize: 11),
                      ),
                    )
                  else if (state.status == VoiceDownloadStatus.error)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () => _downloadVoice(voice),
                      icon: const Icon(Icons.refresh, size: 14),
                      label: const Text(
                        'Retry',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                ],
              ),
              if (state.status == VoiceDownloadStatus.downloading) ...<Widget>[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    value: state.progress.clamp(0.0, 1.0),
                    backgroundColor: AppTheme.elevated,
                    color: AppTheme.accent,
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: <Widget>[
                    Text(
                      '${(state.progress * 100).round()}%',
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 10.5,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${MediaToolsLogic.formatBytes(state.downloadedBytes)} / ${MediaToolsLogic.formatBytes(state.totalBytes)}',
                      style: AppTheme.monoStyle.copyWith(
                        fontSize: 10.5,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ] else if (state.status ==
                  VoiceDownloadStatus.extracting) ...<Widget>[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: const LinearProgressIndicator(
                    minHeight: 5,
                    backgroundColor: AppTheme.elevated,
                    color: AppTheme.accent,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Extracting offline voice pack...',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ] else if (state.status == VoiceDownloadStatus.error &&
                  state.errorMessage != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  state.errorMessage!,
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultPlayerCard(TtsSynthesisResult res) {
    final totalMs =
        _duration.inMilliseconds > 0 ? _duration.inMilliseconds : res.durationMs;
    final posMs = _position.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 1);
    final service = ref.read(mediaToolsServiceProvider);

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
                size: 18,
                color: AppTheme.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${res.voice.name} · ${TtsSynthesisWorkbench.formatAudioDuration(res.durationMs)}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '${MediaToolsLogic.formatBytes(res.fileSizeBytes)} · ${(res.sampleRate / 1000).toStringAsFixed(1)} kHz',
                style: AppTheme.monoStyle.copyWith(
                  fontSize: 10.5,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Inline Play / Pause audio preview bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.background,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: <Widget>[
                TactileScale(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _togglePreviewPlayback,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: AppTheme.accent,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 21,
                        color: AppTheme.onAccent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          minHeight: 4,
                          value: totalMs > 0
                              ? (posMs / totalMs).clamp(0.0, 1.0)
                              : 0.0,
                          backgroundColor: AppTheme.elevated,
                          color: AppTheme.accent,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: <Widget>[
                          Text(
                            TtsSynthesisWorkbench.formatPlayerTimestamp(
                              posMs,
                              totalMs: totalMs,
                            ),
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 10,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            TtsSynthesisWorkbench.formatPlayerTimestamp(
                              totalMs,
                              totalMs: totalMs,
                            ),
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 10,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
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

          if (widget.onAddToTimeline != null)
            TactileScale(
              enabled: !_addingToTimeline,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 42),
                ),
                onPressed: _addingToTimeline ? null : _handleAddToTimeline,
                icon: _addingToTimeline
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.onAccent,
                        ),
                      )
                    : const Icon(Icons.add_circle_outline, size: 17),
                label: Text(
                  _addingToTimeline ? 'Adding to Audio Track...' : 'Add to Timeline',
                ),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                TactileScale(
                  enabled: !_savingToDevice,
                  child: FilledButton.icon(
                    onPressed: _savingToDevice ? null : _saveToDevice,
                    icon: _savingToDevice
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.onAccent,
                            ),
                          )
                        : const Icon(Icons.download_outlined, size: 16),
                    label: const Text('Save to Device'),
                  ),
                ),
                TactileScale(
                  child: OutlinedButton.icon(
                    onPressed: () => service.picker.shareFile(res.wavPath),
                    icon: const Icon(Icons.share_outlined, size: 16),
                    label: const Text('Share'),
                  ),
                ),
                if (!Platform.isAndroid && !Platform.isIOS)
                  TactileScale(
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          service.openContainingFolder(res.wavPath),
                      icon: const Icon(Icons.folder_outlined, size: 16),
                      label: const Text('Open Folder'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: EdgeInsets.all(widget.compact ? 13 : 16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: child,
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
        color: AppTheme.textSecondary,
      ),
    );
  }
}
