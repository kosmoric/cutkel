import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/constants/editor_constants.dart';
import '../../core/errors/cutkel_exception.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/timecode_formatter.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/canvas_background.dart';
import '../../domain/models/export_settings.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/subtitle_entry.dart';
import '../../domain/models/text_clip.dart';
import '../../domain/subtitles/srt_codec.dart';
import '../../services/ffmpeg/ffmpeg_executor.dart';
import '../shared/custom_ratio_dialog.dart';
import '../shared/glass_widgets.dart';
import 'media_tools_logic.dart';
import 'media_tools_service.dart';
import 'tool_ui_scaffold.dart';

// =============================================================================
// 1. QUICK TRIM (Fast Lossless `-c copy` + Frame-Exact Re-encode toggle)
// =============================================================================

class QuickTrimScreen extends ConsumerStatefulWidget {
  const QuickTrimScreen({super.key});

  @override
  ConsumerState<QuickTrimScreen> createState() => _QuickTrimScreenState();
}

class _QuickTrimScreenState extends ConsumerState<QuickTrimScreen> {
  MediaAsset? _asset;
  bool _probing = false;
  double _startMs = 0;
  double _endMs = 1000;
  bool _fastLossless = true;

  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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
        _startMs = 0;
        _endMs = asset.durationMs.toDouble();
        _probing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _runTrim() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).quickTrim(
            asset: asset,
            startMs: _startMs.round(),
            endMs: _endMs.round(),
            fastLossless: _fastLossless,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;

    return OfflineToolScaffold(
      title: 'Quick Trim',
      subtitle: 'Instant lossless cut or frame-exact re-encode',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.content_cut_outlined,
                  title: 'Trim a Video Quickly',
                  description:
                      'Cut start and end points locally in ~1 second using lossless stream copy, or switch to frame-exact re-encoding.',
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
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      _panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                _metric(
                                  'IN',
                                  TimecodeFormatter.formatTimecode(
                                    _startMs.round(),
                                  ),
                                ),
                                _metric(
                                  'DURATION',
                                  TimecodeFormatter.formatTimecode(
                                    (_endMs - _startMs).round(),
                                  ),
                                ),
                                _metric(
                                  'OUT',
                                  TimecodeFormatter.formatTimecode(
                                    _endMs.round(),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            RangeSlider(
                              values: RangeValues(
                                _startMs.clamp(
                                  0,
                                  math.max(100, asset.durationMs.toDouble()),
                                ),
                                _endMs.clamp(
                                  0,
                                  math.max(100, asset.durationMs.toDouble()),
                                ),
                              ),
                              min: 0,
                              max: math.max(100, asset.durationMs.toDouble()),
                              onChanged: (r) {
                                if (r.end - r.start < 200) return;
                                setState(() {
                                  _startMs = r.start;
                                  _endMs = r.end;
                                });
                              },
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Cut Mode',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            GlidingGlassSegmentedControl<bool>(
                              enableBlur: false,
                              borderRadius: 9,
                              segmentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              fontSize: 12,
                              subtitleFontSize: 9.5,
                              selectedValue: _fastLossless,
                              onSelected: (v) =>
                                  setState(() => _fastLossless = v),
                              segments: const <GlidingSegment<bool>>[
                                GlidingSegment<bool>(
                                  value: true,
                                  label: 'Fast Lossless',
                                  subtitle: 'Instant -c copy',
                                ),
                                GlidingSegment<bool>(
                                  value: false,
                                  label: 'Frame-Exact',
                                  subtitle: 'H.264 re-encode',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          child: FilledButton.icon(
                            onPressed: _runTrim,
                            icon: const Icon(Icons.content_cut, size: 17),
                            label: const Text('Trim Video'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// 2. VIDEO TO AUDIO (MP3 128/192/320k or WAV 48kHz stereo)
// =============================================================================

class VideoToAudioScreen extends ConsumerStatefulWidget {
  const VideoToAudioScreen({super.key});

  @override
  ConsumerState<VideoToAudioScreen> createState() => _VideoToAudioScreenState();
}

class _VideoToAudioScreenState extends ConsumerState<VideoToAudioScreen> {
  MediaAsset? _asset;
  bool _probing = false;
  bool _isWav = false;
  int _mp3Kbps = 192;

  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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
      if (mounted) {
        setState(() {
          _asset = asset;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _extract() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).extractAudio(
            asset: asset,
            isWav: _isWav,
            mp3BitrateKbps: _mp3Kbps,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;

    return OfflineToolScaffold(
      title: 'Video to Audio',
      subtitle: 'Extract clean MP3 or 48 kHz lossless WAV',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.audiotrack_outlined,
                  title: 'Extract Audio from Video',
                  description:
                      'Export a video\'s audio track locally to MP3 (128 / 192 / 320 kbps) or uncompressed 48 kHz stereo WAV.',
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
                        extraMeta: asset.hasAudio ? 'Has audio' : 'No audio',
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      if (!asset.hasAudio)
                        _errorBox('This video has no audio track to extract.')
                      else
                        _panel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                'Audio Format',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              GlidingGlassSegmentedControl<bool>(
                                enableBlur: false,
                                borderRadius: 9,
                                segmentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                fontSize: 12.5,
                                subtitleFontSize: 9.5,
                                selectedValue: _isWav,
                                onSelected: (v) => setState(() => _isWav = v),
                                segments: const <GlidingSegment<bool>>[
                                  GlidingSegment<bool>(
                                    value: false,
                                    label: 'MP3',
                                    subtitle: 'Compact stereo',
                                  ),
                                  GlidingSegment<bool>(
                                    value: true,
                                    label: 'WAV',
                                    subtitle: '48 kHz lossless PCM',
                                  ),
                                ],
                              ),
                              if (!_isWav) ...<Widget>[
                                const SizedBox(height: 14),
                                const Text(
                                  'MP3 Bitrate',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                GlidingGlassSegmentedControl<int>(
                                  enableBlur: false,
                                  borderRadius: 9,
                                  segmentPadding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                  fontSize: 12,
                                  selectedValue: _mp3Kbps,
                                  onSelected: (v) =>
                                      setState(() => _mp3Kbps = v),
                                  segments: const <GlidingSegment<int>>[
                                    GlidingSegment<int>(
                                      value: 128,
                                      label: '128 kbps',
                                    ),
                                    GlidingSegment<int>(
                                      value: 192,
                                      label: '192 kbps',
                                    ),
                                    GlidingSegment<int>(
                                      value: 320,
                                      label: '320 kbps',
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          enabled: asset.hasAudio,
                          child: FilledButton.icon(
                            onPressed: asset.hasAudio ? _extract : null,
                            icon: const Icon(Icons.graphic_eq, size: 17),
                            label: Text(_isWav ? 'Extract WAV' : 'Extract MP3'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// 3. MUTE VIDEO (Lossless `-c:v copy -an`)
// =============================================================================

class MuteVideoScreen extends ConsumerStatefulWidget {
  const MuteVideoScreen({super.key});

  @override
  ConsumerState<MuteVideoScreen> createState() => _MuteVideoScreenState();
}

class _MuteVideoScreenState extends ConsumerState<MuteVideoScreen> {
  MediaAsset? _asset;
  bool _probing = false;
  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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
      if (mounted) {
        setState(() {
          _asset = asset;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _mute() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).muteVideo(
            asset: asset,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;

    return OfflineToolScaffold(
      title: 'Mute Video',
      subtitle: 'Instant lossless audio removal (-c:v copy -an)',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.volume_off_outlined,
                  title: 'Remove Video Audio Losslessly',
                  description:
                      'Strip the audio track in under a second without re-encoding video frames or losing any quality.',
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
                        extraMeta: asset.hasAudio
                            ? 'Audio track detected'
                            : 'Already silent',
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          child: FilledButton.icon(
                            onPressed: _mute,
                            icon: const Icon(Icons.volume_off_outlined, size: 17),
                            label: const Text('Remove Audio Track'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// 4. MERGE VIDEOS (Pick 2+, reorder, normalized scale/audio MP4)
// =============================================================================

class MergeVideosScreen extends ConsumerStatefulWidget {
  const MergeVideosScreen({super.key});

  @override
  ConsumerState<MergeVideosScreen> createState() => _MergeVideosScreenState();
}

class _MergeVideosScreenState extends ConsumerState<MergeVideosScreen> {
  final List<MediaAsset> _clips = <MediaAsset>[];
  bool _probing = false;
  int? _heightCap = 1080; // null = match first clip
  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _addVideos({bool single = false}) async {
    final service = ref.read(mediaToolsServiceProvider);
    final paths = single
        ? <String>[
            ?(await service.picker.pickSingleVideo()),
          ]
        : await service.picker.pickMultipleVideos();
    if (paths.isEmpty || !mounted) return;
    setState(() {
      _probing = true;
      _error = null;
      _result = null;
    });
    try {
      for (final path in paths) {
        final asset = await service.probeFile(path);
        _clips.add(asset);
      }
      if (mounted) setState(() => _probing = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _merge() async {
    if (_clips.length < 2) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).mergeVideos(
            assets: List<MediaAsset>.from(_clips),
            targetHeightCap: _heightCap,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final totalMs = _clips.fold<int>(0, (s, c) => s + c.durationMs);

    return OfflineToolScaffold(
      title: 'Merge Videos',
      subtitle: 'Combine & reorder 2+ clips into one normalized MP4',
      body: _clips.isEmpty && !_probing
          ? ToolFilePickerCard(
              icon: Icons.merge_type_outlined,
              title: 'Merge Multiple Videos',
              description:
                  'Select 2 or more local clips, drag/reorder their sequence, and join them into one smooth MP4 even when resolutions differ.',
              buttonLabel: 'Select Videos',
              onPick: () => _addVideos(single: false),
              secondaryButton: TactileScale(
                child: OutlinedButton.icon(
                  onPressed: () => _addVideos(single: true),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add One by One'),
                ),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Text(
                              '${_clips.length} Clips · ${TimecodeFormatter.formatCompact(totalMs)}',
                              style: AppTheme.monoStyle.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            TactileScale(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: _working
                                    ? null
                                    : () => _addVideos(single: true),
                                icon: const Icon(Icons.add, size: 15),
                                label: const Text(
                                  'Add Clip',
                                  style: TextStyle(fontSize: 11.5),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_probing) ...<Widget>[
                          const SizedBox(height: 10),
                          const LinearProgressIndicator(),
                        ],
                        const SizedBox(height: 10),
                        for (var i = 0; i < _clips.length; i++)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.elevated,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: Row(
                              children: <Widget>[
                                Text(
                                  '${i + 1}',
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        _clips[i].displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      Text(
                                        '${_clips[i].width ?? '-'}×${_clips[i].height ?? '-'} · ${TimecodeFormatter.formatCompact(_clips[i].durationMs)}',
                                        style: AppTheme.monoStyle.copyWith(
                                          fontSize: 10.5,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Move up',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: i == 0 || _working
                                      ? null
                                      : () => setState(() {
                                            final c = _clips.removeAt(i);
                                            _clips.insert(i - 1, c);
                                          }),
                                  icon: const Icon(Icons.keyboard_arrow_up, size: 18),
                                ),
                                IconButton(
                                  tooltip: 'Move down',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: i == _clips.length - 1 || _working
                                      ? null
                                      : () => setState(() {
                                            final c = _clips.removeAt(i);
                                            _clips.insert(i + 1, c);
                                          }),
                                  icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                                ),
                                IconButton(
                                  tooltip: 'Remove',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: _working
                                      ? null
                                      : () => setState(() => _clips.removeAt(i)),
                                  icon: const Icon(Icons.close, size: 16),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 6),
                        const Text(
                          'Output Resolution Cap',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        GlidingGlassSegmentedControl<int?>(
                          enableBlur: false,
                          borderRadius: 9,
                          segmentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          fontSize: 12,
                          selectedValue: _heightCap,
                          onSelected: (v) => setState(() => _heightCap = v),
                          segments: const <GlidingSegment<int?>>[
                            GlidingSegment<int?>(value: null, label: 'Match 1st'),
                            GlidingSegment<int?>(value: 1080, label: '1080p'),
                            GlidingSegment<int?>(value: 720, label: '720p'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_working)
                    ToolProgressCard(
                      progress: _progress,
                      onCancel: () => _cancelToken?.cancel(),
                    )
                  else
                    TactileScale(
                      enabled: _clips.length >= 2,
                      child: FilledButton.icon(
                        onPressed: _clips.length >= 2 ? _merge : null,
                        icon: const Icon(Icons.merge_type_outlined, size: 17),
                        label: Text(
                          _clips.length < 2
                              ? 'Add at least 2 clips'
                              : 'Merge ${_clips.length} Clips',
                        ),
                      ),
                    ),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 12),
                    _errorBox(_error!),
                  ],
                  if (_result != null) ...<Widget>[
                    const SizedBox(height: 16),
                    ToolResultCard(result: _result!, service: service),
                  ],
                ],
              ),
            ),
    );
  }
}

// =============================================================================
// 5. SPEED & REVERSE
// =============================================================================

class SpeedReverseScreen extends ConsumerStatefulWidget {
  const SpeedReverseScreen({super.key});

  @override
  ConsumerState<SpeedReverseScreen> createState() => _SpeedReverseScreenState();
}

class _SpeedReverseScreenState extends ConsumerState<SpeedReverseScreen> {
  MediaAsset? _asset;
  bool _probing = false;
  double _speed = 1.0;
  bool _reverse = false;
  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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
      if (mounted) {
        setState(() {
          _asset = asset;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _process() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).speedAndReverse(
            asset: asset,
            speed: _speed,
            reverse: _reverse,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;
    final hasChange = (_speed - 1.0).abs() > 0.01 || _reverse;

    return OfflineToolScaffold(
      title: 'Speed & Reverse',
      subtitle: 'Change playback speed (0.25x–4x) and/or reverse clip',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.speed_outlined,
                  title: 'Speed Up, Slow Down, or Reverse',
                  description:
                      'Adjust video & audio speed smoothly from 0.25x to 4.0x and optionally play the entire clip backward.',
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
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      _panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                const Text(
                                  'Playback Speed',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  '${_speed.toStringAsFixed(2)}x · ${TimecodeFormatter.formatCompact((asset.durationMs / _speed).round())}',
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: _speed.clamp(
                                EditorConstants.minSpeed,
                                EditorConstants.maxSpeed,
                              ),
                              min: EditorConstants.minSpeed,
                              max: EditorConstants.maxSpeed,
                              onChanged: (v) => setState(
                                () => _speed =
                                    double.parse(v.toStringAsFixed(2)),
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: <double>[0.25, 0.5, 1.0, 1.5, 2.0, 4.0]
                                  .map((p) {
                                final active = (_speed - p).abs() < 0.01;
                                return TactileScale(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(7),
                                    onTap: () => setState(() => _speed = p),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? AppTheme.accent
                                            : AppTheme.elevated,
                                        borderRadius: BorderRadius.circular(7),
                                        border: Border.all(
                                          color: active
                                              ? AppTheme.accent
                                              : AppTheme.border,
                                        ),
                                      ),
                                      child: Text(
                                        '${p == p.roundToDouble() ? p.toInt() : p}x',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: active
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: active
                                              ? AppTheme.onAccent
                                              : AppTheme.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: <Widget>[
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        'Reverse Video & Audio',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Best for short/medium clips (buffers frames in RAM)',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: _reverse,
                                  onChanged: (v) =>
                                      setState(() => _reverse = v),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          enabled: hasChange,
                          child: FilledButton.icon(
                            onPressed: hasChange ? _process : null,
                            icon: const Icon(Icons.play_circle_outline, size: 17),
                            label: const Text('Apply & Render MP4'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// 6. RESIZE / ASPECT RATIO
// =============================================================================

class ResizeAspectScreen extends ConsumerStatefulWidget {
  const ResizeAspectScreen({super.key});

  @override
  ConsumerState<ResizeAspectScreen> createState() => _ResizeAspectScreenState();
}

class _ResizeAspectScreenState extends ConsumerState<ResizeAspectScreen> {
  MediaAsset? _asset;
  bool _probing = false;
  AspectRatioPreset _preset = AspectRatioPreset.portrait9x16;
  int _customW = 4;
  int _customH = 5;
  CanvasBackgroundMode _bg = CanvasBackgroundMode.blurredVideo;
  int _targetHeight = 1080;

  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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
      if (mounted) {
        setState(() {
          _asset = asset;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _runResize() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).resizeAspectRatio(
            asset: asset,
            preset: _preset,
            backgroundMode: _bg,
            targetHeight: _targetHeight,
            customWidth: _customW,
            customHeight: _customH,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;
    final dims = _preset.exportDimensions(
      _targetHeight,
      customWidth: _customW,
      customHeight: _customH,
    );

    return OfflineToolScaffold(
      title: 'Resize / Aspect Ratio',
      subtitle: 'Reframe video with Black, White, or Blurred background fill',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.aspect_ratio_outlined,
                  title: 'Change Video Aspect Ratio',
                  description:
                      'Convert any video cleanly to 16:9, 9:16, 1:1, 4:5, 4:3, 21:9, or Custom W:H with blurred video or solid canvas fill.',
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
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      _panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                const Text(
                                  'Target Aspect Ratio',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  '${dims.width}×${dims.height}',
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11.5,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: AspectRatioPreset.values.map((p) {
                                final active = _preset == p;
                                final label = p == AspectRatioPreset.custom &&
                                        active
                                    ? p.resolveLabel(
                                        customWidth: _customW,
                                        customHeight: _customH,
                                      )
                                    : p.label;
                                return TactileScale(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () async {
                                      if (p == AspectRatioPreset.custom) {
                                        final res =
                                            await showCustomAspectRatioDialog(
                                          context: context,
                                          initialWidth: _customW,
                                          initialHeight: _customH,
                                        );
                                        if (res != null && mounted) {
                                          setState(() {
                                            _preset = AspectRatioPreset.custom;
                                            _customW = res.width;
                                            _customH = res.height;
                                          });
                                        }
                                      } else {
                                        setState(() => _preset = p);
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? AppTheme.accent
                                            : AppTheme.elevated,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: active
                                              ? AppTheme.accent
                                              : AppTheme.border,
                                        ),
                                      ),
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: active
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: active
                                              ? AppTheme.onAccent
                                              : AppTheme.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Canvas Background Fill',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            GlidingGlassSegmentedControl<CanvasBackgroundMode>(
                              enableBlur: false,
                              borderRadius: 9,
                              segmentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              fontSize: 12,
                              selectedValue: _bg,
                              onSelected: (v) => setState(() => _bg = v),
                              segments: CanvasBackgroundMode.values
                                  .map(
                                    (m) => GlidingSegment<CanvasBackgroundMode>(
                                      value: m,
                                      label: m.label,
                                    ),
                                  )
                                  .toList(),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Output Resolution',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            GlidingGlassSegmentedControl<int>(
                              enableBlur: false,
                              borderRadius: 9,
                              segmentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              fontSize: 12,
                              selectedValue: _targetHeight,
                              onSelected: (v) =>
                                  setState(() => _targetHeight = v),
                              segments: const <GlidingSegment<int>>[
                                GlidingSegment<int>(value: 720, label: '720p'),
                                GlidingSegment<int>(
                                  value: 1080,
                                  label: '1080p',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          child: FilledButton.icon(
                            onPressed: _runResize,
                            icon: const Icon(Icons.aspect_ratio, size: 17),
                            label: const Text('Export Resized MP4'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// 7. FORMAT CONVERTER (MKV / MOV / WEBM / AVI / FLV / TS -> Universal MP4)
// =============================================================================

class FormatConverterScreen extends ConsumerStatefulWidget {
  const FormatConverterScreen({super.key});

  @override
  ConsumerState<FormatConverterScreen> createState() =>
      _FormatConverterScreenState();
}

class _FormatConverterScreenState extends ConsumerState<FormatConverterScreen> {
  MediaAsset? _asset;
  String? _videoCodec;
  String? _audioCodec;
  bool _canFastRemux = false;
  bool _useFastRemux = false;

  bool _probing = false;
  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    final service = ref.read(mediaToolsServiceProvider);
    final path =
        await service.picker.pickSingleVideo(allowExtendedContainers: true);
    if (path == null || !mounted) return;
    setState(() {
      _probing = true;
      _error = null;
      _result = null;
    });
    try {
      final asset = await service.probeFile(path);
      final codecs = await service.ffmpeg.probeCodecs(path);
      final remuxOk = MediaToolsLogic.canFastRemuxToMp4(
        videoCodec: codecs.videoCodec,
        audioCodec: codecs.audioCodec,
      );
      if (mounted) {
        setState(() {
          _asset = asset;
          _videoCodec = codecs.videoCodec;
          _audioCodec = codecs.audioCodec;
          _canFastRemux = remuxOk;
          _useFastRemux = remuxOk;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _convert() async {
    final asset = _asset;
    if (asset == null) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).convertToMp4(
            asset: asset,
            fastRemux: _canFastRemux && _useFastRemux,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;

    return OfflineToolScaffold(
      title: 'Format Converter',
      subtitle: 'Convert MKV, MOV, WEBM, AVI, FLV, or TS into universal MP4',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.transform_outlined,
                  title: 'Convert Video to Universal MP4',
                  description:
                      'Instant lossless remux when streams are already H.264/AAC, or clean H.264/AAC transcoding for maximum compatibility.',
                  buttonLabel: 'Select Video File',
                  onPick: _pickVideo,
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ToolSourceInfoCard(
                        asset: asset,
                        extraMeta:
                            '${(_videoCodec ?? '?').toUpperCase()} / ${(_audioCodec ?? 'none').toUpperCase()}',
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 16),
                      _panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              _canFastRemux
                                  ? 'H.264/AAC detected — eligible for instant lossless remux!'
                                  : 'Transcoding to universal H.264 + AAC (yuv420p) MP4.',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            if (_canFastRemux) ...<Widget>[
                              const SizedBox(height: 12),
                              GlidingGlassSegmentedControl<bool>(
                                enableBlur: false,
                                borderRadius: 9,
                                segmentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                                fontSize: 12,
                                subtitleFontSize: 9.5,
                                selectedValue: _useFastRemux,
                                onSelected: (v) =>
                                    setState(() => _useFastRemux = v),
                                segments: const <GlidingSegment<bool>>[
                                  GlidingSegment<bool>(
                                    value: true,
                                    label: 'Fast Remux',
                                    subtitle: 'Instant · zero loss',
                                  ),
                                  GlidingSegment<bool>(
                                    value: false,
                                    label: 'Re-Encode',
                                    subtitle: 'Fresh H.264 + AAC',
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          child: FilledButton.icon(
                            onPressed: _convert,
                            icon: const Icon(Icons.transform_outlined, size: 17),
                            label: const Text('Convert to MP4'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// 8. EXTRACT FRAME (Scrub & step through video -> lossless PNG)
// =============================================================================

class ExtractFrameScreen extends ConsumerStatefulWidget {
  const ExtractFrameScreen({super.key});

  @override
  ConsumerState<ExtractFrameScreen> createState() => _ExtractFrameScreenState();
}

class _ExtractFrameScreenState extends ConsumerState<ExtractFrameScreen> {
  MediaAsset? _asset;
  bool _probing = false;
  int _seekMs = 0;
  String? _previewJpgPath;
  bool _loadingPreview = false;
  bool _capturingPng = false;
  ToolOutputResult? _result;
  String? _error;
  Timer? _previewDebounce;

  void _deleteTempFile(String? path) {
    if (path == null || path.isEmpty) return;
    unawaited(
      File(path).delete().catchError((_) => File(path)),
    );
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _deleteTempFile(_previewJpgPath);
    super.dispose();
  }

  Future<void> _pickVideo() async {
    final service = ref.read(mediaToolsServiceProvider);
    final path = await service.picker.pickSingleVideo();
    if (path == null || !mounted) return;
    _deleteTempFile(_previewJpgPath);
    setState(() {
      _probing = true;
      _error = null;
      _result = null;
      _previewJpgPath = null;
    });
    try {
      final asset = await service.probeFile(path);
      if (!mounted) return;
      setState(() {
        _asset = asset;
        _seekMs = math.min(500, asset.durationMs ~/ 2);
        _probing = false;
      });
      _schedulePreviewFrame();
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  void _stepMs(int delta) {
    final asset = _asset;
    if (asset == null) return;
    setState(() {
      _seekMs = (_seekMs + delta).clamp(0, math.max(0, asset.durationMs - 1));
    });
    _schedulePreviewFrame();
  }

  void _schedulePreviewFrame() {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 160), () async {
      final asset = _asset;
      if (!mounted || asset == null) return;
      setState(() => _loadingPreview = true);
      try {
        final service = ref.read(mediaToolsServiceProvider);
        final outPath = await service.stagePath('frame_preview_$_seekMs', 'jpg');
        await service.ffmpeg.extractCoverFrame(
          sourcePath: asset.path,
          outputPath: outPath,
          isImage: false,
          seekMs: _seekMs,
        );
        if (mounted) {
          final previousPath = _previewJpgPath;
          setState(() {
            _previewJpgPath = outPath;
            _loadingPreview = false;
          });
          if (previousPath != outPath) {
            _deleteTempFile(previousPath);
          }
        } else {
          _deleteTempFile(outPath);
        }
      } catch (_) {
        if (mounted) setState(() => _loadingPreview = false);
      }
    });
  }

  Future<void> _capturePng() async {
    final asset = _asset;
    if (asset == null) return;
    setState(() {
      _capturingPng = true;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).extractFramePng(
            asset: asset,
            seekMs: _seekMs,
          );
      if (mounted) {
        setState(() {
          _capturingPng = false;
          _result = res;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _capturingPng = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;

    return OfflineToolScaffold(
      title: 'Extract Frame',
      subtitle: 'Scrub or step through video and capture lossless PNG',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.camera_alt_outlined,
                  title: 'Extract High-Res PNG Frame',
                  description:
                      'Pick a video, scrub or fine-step to the exact frame you want, and export a full-resolution lossless PNG.',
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
                        onChangeFile: _pickVideo,
                      ),
                      const SizedBox(height: 14),
                      Container(
                        height: 240,
                        decoration: BoxDecoration(
                          color: AppTheme.canvasBlack,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            if (_previewJpgPath != null &&
                                File(_previewJpgPath!).existsSync())
                              Image.file(
                                File(_previewJpgPath!),
                                key: ValueKey<String>(_previewJpgPath!),
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              )
                            else
                              const Center(
                                child: Icon(
                                  Icons.image_outlined,
                                  size: 32,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                            if (_loadingPreview)
                              const Positioned(
                                right: 10,
                                top: 10,
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.accent,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      _panel(
                        child: Column(
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                Text(
                                  TimecodeFormatter.formatTimecode(_seekMs),
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  TimecodeFormatter.formatTimecode(
                                    asset.durationMs,
                                  ),
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11.5,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: _seekMs
                                  .toDouble()
                                  .clamp(0, math.max(1, asset.durationMs.toDouble())),
                              min: 0,
                              max: math.max(1, asset.durationMs.toDouble()),
                              onChanged: (v) {
                                setState(() => _seekMs = v.round());
                                _schedulePreviewFrame();
                              },
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                _stepBtn('-1s', () => _stepMs(-1000)),
                                const SizedBox(width: 6),
                                _stepBtn('-0.1s', () => _stepMs(-100)),
                                const SizedBox(width: 6),
                                _stepBtn('+0.1s', () => _stepMs(100)),
                                const SizedBox(width: 6),
                                _stepBtn('+1s', () => _stepMs(1000)),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      TactileScale(
                        enabled: !_capturingPng,
                        child: FilledButton.icon(
                          onPressed: _capturingPng ? null : _capturePng,
                          icon: _capturingPng
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.onAccent,
                                  ),
                                )
                              : const Icon(Icons.camera_alt_outlined, size: 17),
                          label: const Text('Capture Lossless PNG'),
                        ),
                      ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _stepBtn(String label, VoidCallback onTap) {
    return TactileScale(
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: onTap,
        child: Text(label, style: AppTheme.monoStyle.copyWith(fontSize: 11)),
      ),
    );
  }
}

// =============================================================================
// 9. BURN SUBTITLES (.srt with Kurdish Sorani / Arabic RTL HarfBuzz shaping)
// =============================================================================

class BurnSubtitlesScreen extends ConsumerStatefulWidget {
  const BurnSubtitlesScreen({super.key});

  @override
  ConsumerState<BurnSubtitlesScreen> createState() =>
      _BurnSubtitlesScreenState();
}

class _BurnSubtitlesScreenState extends ConsumerState<BurnSubtitlesScreen> {
  MediaAsset? _asset;
  String? _srtName;
  List<SubtitleEntry> _entries = <SubtitleEntry>[];
  SubtitleStyle _style = SubtitleStyle.defaults;

  bool _probing = false;
  bool _working = false;
  ExportProgress? _progress;
  ToolOutputResult? _result;
  String? _error;
  FfmpegCancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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
      if (mounted) {
        setState(() {
          _asset = asset;
          _probing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _pickSrt() async {
    final service = ref.read(mediaToolsServiceProvider);
    final path = await service.picker.pickSrtFile();
    if (path == null || !mounted) return;
    try {
      final raw = await File(path).readAsString();
      var seq = 0;
      final parsed = SrtCodec.parse(raw, idGenerator: () => 'srt_${seq++}');
      if (parsed.isEmpty) {
        setState(() => _error = 'No valid subtitle entries found in .srt file.');
        return;
      }
      setState(() {
        _srtName = p.basename(path);
        _entries = parsed;
        _error = null;
        _result = null;
      });
    } catch (e) {
      setState(() => _error = 'Failed to read .srt file: $e');
    }
  }

  Future<void> _burn() async {
    final asset = _asset;
    if (asset == null || _entries.isEmpty) return;
    final token = FfmpegCancelToken();
    _cancelToken = token;
    setState(() {
      _working = true;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final res = await ref.read(mediaToolsServiceProvider).burnSubtitles(
            asset: asset,
            subtitles: _entries,
            style: _style,
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
            cancelToken: token,
          );
      if (mounted) {
        setState(() {
          _working = false;
          _result = res;
        });
      }
    } on CutkelException catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          if (e.code != CutkelErrorCode.ffmpegCancelled) _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _working = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(mediaToolsServiceProvider);
    final asset = _asset;
    final sampleText = _entries.isNotEmpty
        ? _entries.first.text
        : 'Subtitle preview · سڵاو کوردستان';
    final isRtl = containsRtlCharacters(sampleText);

    return OfflineToolScaffold(
      title: 'Burn Subtitles (.srt)',
      subtitle: 'Kurdish / Arabic RTL HarfBuzz shaping · 100% offline',
      body: _probing
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : asset == null
              ? ToolFilePickerCard(
                  icon: Icons.subtitles_outlined,
                  title: 'Burn .SRT Subtitles Into Video',
                  description:
                      'Select a video and a local UTF-8 .srt subtitle file. Styled via Flutter HarfBuzz PNGs so Kurdish Sorani, Arabic, and Persian render pixel-perfectly.',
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
                        onChangeFile: _working ? () {} : _pickVideo,
                      ),
                      const SizedBox(height: 12),
                      _panel(
                        child: Row(
                          children: <Widget>[
                            const Icon(
                              Icons.subtitles_outlined,
                              size: 19,
                              color: AppTheme.textPrimary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    _srtName ?? 'No .srt subtitle file selected',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (_entries.isNotEmpty)
                                    Text(
                                      '${_entries.length} caption cues loaded',
                                      style: AppTheme.monoStyle.copyWith(
                                        fontSize: 10.5,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            TactileScale(
                              child: OutlinedButton(
                                onPressed: _working ? null : _pickSrt,
                                child: Text(
                                  _srtName == null ? 'Pick .srt' : 'Change',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      // Live visual subtitle style preview
                      Container(
                        height: 140,
                        decoration: BoxDecoration(
                          color: AppTheme.canvasBlack,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Align(
                          alignment: Alignment(0, (_style.positionY * 2) - 1),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 18),
                            padding: _style.hasBackgroundBox
                                ? const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  )
                                : EdgeInsets.zero,
                            decoration: _style.hasBackgroundBox
                                ? BoxDecoration(
                                    color: Color(_style.boxColorArgb)
                                        .withValues(alpha: _style.boxOpacity),
                                    borderRadius: BorderRadius.circular(5),
                                  )
                                : null,
                            child: Text(
                              sampleText,
                              textAlign: TextAlign.center,
                              textDirection: isRtl
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: (_style.fontSizeRatio * 260)
                                    .clamp(11.0, 26.0),
                                fontWeight: _style.bold
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: Color(_style.textColorArgb),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      _panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                const Text(
                                  'Font Size',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  '${(_style.fontSizeRatio * 1080).round()} px',
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: _style.fontSizeRatio.clamp(0.025, 0.12),
                              min: 0.025,
                              max: 0.12,
                              onChanged: (v) => setState(
                                () => _style = _style.copyWith(fontSizeRatio: v),
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                const Text(
                                  'Vertical Position',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                Text(
                                  '${(_style.positionY * 100).round()}%',
                                  style: AppTheme.monoStyle.copyWith(
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: _style.positionY.clamp(0.10, 0.94),
                              min: 0.10,
                              max: 0.94,
                              onChanged: (v) => setState(
                                () => _style = _style.copyWith(positionY: v),
                              ),
                            ),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: SwitchListTile.adaptive(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text(
                                      'Background Box',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                    value: _style.hasBackgroundBox,
                                    onChanged: (v) => setState(
                                      () => _style =
                                          _style.copyWith(hasBackgroundBox: v),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: SwitchListTile.adaptive(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text(
                                      'Bold Text',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                    value: _style.bold,
                                    onChanged: (v) => setState(
                                      () => _style = _style.copyWith(bold: v),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_working)
                        ToolProgressCard(
                          progress: _progress,
                          onCancel: () => _cancelToken?.cancel(),
                        )
                      else
                        TactileScale(
                          enabled: _entries.isNotEmpty,
                          child: FilledButton.icon(
                            onPressed: _entries.isNotEmpty ? _burn : null,
                            icon: const Icon(Icons.subtitles_outlined, size: 17),
                            label: const Text('Burn Subtitles into MP4'),
                          ),
                        ),
                      if (_error != null) ...<Widget>[
                        const SizedBox(height: 12),
                        _errorBox(_error!),
                      ],
                      if (_result != null) ...<Widget>[
                        const SizedBox(height: 16),
                        ToolResultCard(result: _result!, service: service),
                      ],
                    ],
                  ),
                ),
    );
  }
}

// =============================================================================
// Shared tiny monochrome layout helpers
// =============================================================================

Widget _panel({required Widget child}) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      child: child,
    );

Widget _metric(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.7,
            color: AppTheme.textMuted,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTheme.monoStyle.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );

Widget _errorBox(String message) => Container(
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
