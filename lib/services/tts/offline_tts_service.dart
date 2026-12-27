import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

import '../../core/logging/local_logger.dart';
import 'tts_voice_catalog.dart';

/// Prepares user text for natural Piper VITS synthesis.
abstract final class TtsTextNormalizer {
  static final RegExp _terminalPunctuation = RegExp(
    r'[.!?\u061F\u06D4\u2026\u3002]$',
  );

  /// Trims whitespace and appends a subtle trailing period when the text does
  /// not end with sentence punctuation (`.`, `!`, `?`, `؟`, etc.) so single
  /// words and short phrases like `"Hi"` synthesize with natural, unclipped
  /// intonation instead of cutting off mid-phoneme.
  static String prepareForSynthesis(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return '';
    if (_terminalPunctuation.hasMatch(trimmed)) {
      return trimmed;
    }
    return '$trimmed.';
  }
}

/// Pure-Dart 16-bit PCM mono WAV encoder so generated speech writes cleanly
/// across Windows, Linux, and Android (including Unicode file paths) and is
/// directly unit-testable without native binaries.
abstract final class WavEncoder {
  static const int defaultLeadingSilenceMs = 80;
  static const int defaultTrailingSilenceMs = 220;

  /// Pads mono float32 [samples] with clean [leadingMs] leading silence and
  /// [trailingMs] trailing silence (plus a subtle 3ms edge de-click ramp) so
  /// Android/desktop audio sinks never clip the opening consonant or tail of
  /// short spoken words.
  static Float32List padSilence(
    Float32List samples, {
    required int sampleRate,
    int leadingMs = defaultLeadingSilenceMs,
    int trailingMs = defaultTrailingSilenceMs,
  }) {
    if (sampleRate <= 0) {
      throw ArgumentError.value(sampleRate, 'sampleRate', 'Must be positive');
    }
    final leadSamples =
        leadingMs <= 0 ? 0 : (sampleRate * leadingMs / 1000.0).round();
    final tailSamples =
        trailingMs <= 0 ? 0 : (sampleRate * trailingMs / 1000.0).round();
    if (leadSamples == 0 && tailSamples == 0) {
      return Float32List.fromList(samples);
    }

    final padded = Float32List(leadSamples + samples.length + tailSamples);
    if (samples.isEmpty) return padded;

    padded.setRange(leadSamples, leadSamples + samples.length, samples);

    // Gentle 3ms de-click ramp on speech boundaries to avoid clicks between
    // zero-padded silence and non-zero VITS edge samples.
    final rampSamples = math.min(
      (sampleRate * 0.003).round(),
      samples.length ~/ 2,
    );
    if (rampSamples > 1) {
      for (var i = 0; i < rampSamples; i++) {
        final gain = i / rampSamples;
        padded[leadSamples + i] *= gain;
        padded[leadSamples + samples.length - 1 - i] *= gain;
      }
    }
    return padded;
  }
  /// Encodes normalized mono float32 samples (`[-1.0, 1.0]`) into a standard
  /// 44-byte RIFF/WAVE PCM16 buffer.
  static Uint8List encodePcm16Mono(
    Float32List samples, {
    required int sampleRate,
  }) {
    if (sampleRate <= 0) {
      throw ArgumentError.value(sampleRate, 'sampleRate', 'Must be positive');
    }

    const numChannels = 1;
    const bitsPerSample = 16;
    const bytesPerSample = bitsPerSample ~/ 8;
    final dataByteLength = samples.length * bytesPerSample;
    final byteRate = sampleRate * numChannels * bytesPerSample;
    const blockAlign = numChannels * bytesPerSample;
    final totalSize = 44 + dataByteLength;

    final out = Uint8List(totalSize);
    final bd = ByteData.sublistView(out);

    // RIFF header
    out.setRange(0, 4, const <int>[0x52, 0x49, 0x46, 0x46]); // "RIFF"
    bd.setUint32(4, 36 + dataByteLength, Endian.little);
    out.setRange(8, 12, const <int>[0x57, 0x41, 0x56, 0x45]); // "WAVE"

    // fmt subchunk
    out.setRange(12, 16, const <int>[0x66, 0x6D, 0x74, 0x20]); // "fmt "
    bd.setUint32(16, 16, Endian.little); // Subchunk1Size (PCM)
    bd.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
    bd.setUint16(22, numChannels, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, blockAlign, Endian.little);
    bd.setUint16(34, bitsPerSample, Endian.little);

    // data subchunk
    out.setRange(36, 40, const <int>[0x64, 0x61, 0x74, 0x61]); // "data"
    bd.setUint32(40, dataByteLength, Endian.little);

    var offset = 44;
    for (var i = 0; i < samples.length; i++) {
      final raw = samples[i];
      final clamped = raw.isFinite ? raw.clamp(-1.0, 1.0) : 0.0;
      final pcm = (clamped * 32767.0).round().clamp(-32768, 32767);
      bd.setInt16(offset, pcm, Endian.little);
      offset += 2;
    }

    return out;
  }

  /// Writes PCM16 mono WAV bytes atomically to [outputPath].
  static Future<File> writeWavFile({
    required String outputPath,
    required Float32List samples,
    required int sampleRate,
  }) async {
    final target = File(outputPath);
    await target.parent.create(recursive: true);
    final bytes = encodePcm16Mono(samples, sampleRate: sampleRate);
    final tmp = File('$outputPath.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    return tmp.rename(outputPath);
  }

  /// Computes exact playback duration in milliseconds for [sampleCount] at [sampleRate].
  static int durationMsForSamples(int sampleCount, int sampleRate) {
    if (sampleCount <= 0 || sampleRate <= 0) return 0;
    return ((sampleCount / sampleRate) * 1000.0).round();
  }
}

@immutable
class TtsSynthesisResult {
  const TtsSynthesisResult({
    required this.wavPath,
    required this.sampleRate,
    required this.durationMs,
    required this.fileSizeBytes,
    required this.elapsed,
    required this.voice,
  });

  final String wavPath;
  final int sampleRate;
  final int durationMs;
  final int fileSizeBytes;
  final Duration elapsed;
  final TtsVoicePack voice;
}

class _IsolateSynthesisRequest {
  const _IsolateSynthesisRequest({
    required this.modelPath,
    required this.tokensPath,
    required this.dataDir,
    required this.text,
    required this.speed,
    required this.outputPath,
    required this.numThreads,
  });

  final String modelPath;
  final String tokensPath;
  final String dataDir;
  final String text;
  final double speed;
  final String outputPath;
  final int numThreads;
}

class _IsolateSynthesisResponse {
  const _IsolateSynthesisResponse({
    required this.sampleRate,
    required this.sampleCount,
    required this.fileSizeBytes,
  });

  final int sampleRate;
  final int sampleCount;
  final int fileSizeBytes;
}

/// 100% offline speech synthesis service backed by `sherpa_onnx` Piper VITS
/// models running inside a background isolate so the UI never freezes.
class OfflineTtsService {
  OfflineTtsService({LocalLogger? logger}) : _logger = logger ?? LocalLogger();

  final LocalLogger _logger;

  /// Synthesizes [text] offline using the installed male voice [files] and
  /// writes a clean 16-bit PCM `.wav` file to [outputPath].
  Future<TtsSynthesisResult> synthesizeToFile({
    required TtsVoicePack voice,
    required InstalledVoiceFiles files,
    required String text,
    required String outputPath,
    double speed = TtsVoiceCatalog.defaultSpeed,
  }) async {
    final cleanText = TtsTextNormalizer.prepareForSynthesis(text);
    if (cleanText.isEmpty) {
      throw const FormatException('Enter some text before generating speech.');
    }
    if (!files.existsSync()) {
      throw FileSystemException(
        'Voice "${voice.name}" files are incomplete or missing espeak-ng-data. Re-download the voice pack.',
        files.modelPath,
      );
    }

    final clampedSpeed =
        speed.clamp(TtsVoiceCatalog.minSpeed, TtsVoiceCatalog.maxSpeed);
    final threads = math.min(4, math.max(1, Platform.numberOfProcessors ~/ 2));
    final sw = Stopwatch()..start();

    final req = _IsolateSynthesisRequest(
      modelPath: files.modelPath,
      tokensPath: files.tokensPath,
      dataDir: files.dataDir,
      text: cleanText,
      speed: clampedSpeed,
      outputPath: outputPath,
      numThreads: threads,
    );

    final res = await Isolate.run<_IsolateSynthesisResponse>(
      () => _runSynthesisInIsolate(req),
    );

    sw.stop();
    final durationMs =
        WavEncoder.durationMsForSamples(res.sampleCount, res.sampleRate);
    _logger.info(
      'TTS',
      'Synthesized ${durationMs}ms with ${voice.name} (${clampedSpeed.toStringAsFixed(2)}x) in ${sw.elapsedMilliseconds}ms',
    );

    return TtsSynthesisResult(
      wavPath: outputPath,
      sampleRate: res.sampleRate,
      durationMs: durationMs,
      fileSizeBytes: res.fileSizeBytes,
      elapsed: sw.elapsed,
      voice: voice,
    );
  }

  /// Resolves the native library directory on desktop bundles where the CWD
  /// might differ from the executable folder. Returns `null` on Android/iOS
  /// or when default dynamic lookup works directly.
  static String? _resolveDesktopLibraryDir() {
    try {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      if (Platform.isWindows) {
        if (File(p.join(exeDir, 'sherpa-onnx-c-api.dll')).existsSync()) {
          return exeDir;
        }
      } else if (Platform.isLinux) {
        final libDir = p.join(exeDir, 'lib');
        if (File(p.join(libDir, 'libsherpa-onnx-c-api.so')).existsSync()) {
          return libDir;
        }
      }
    } catch (_) {
      // Fall back to sherpa_onnx default resolution.
    }
    return null;
  }

  static _IsolateSynthesisResponse _runSynthesisInIsolate(
    _IsolateSynthesisRequest req,
  ) {
    final desktopDir = _resolveDesktopLibraryDir();
    if (desktopDir != null) {
      // Preload bundled onnxruntime from the app directory so Windows/Linux
      // never accidentally resolve a mismatched system onnxruntime binary.
      final ortPath = Platform.isWindows
          ? p.join(desktopDir, 'onnxruntime.dll')
          : p.join(desktopDir, 'libonnxruntime.so');
      if (File(ortPath).existsSync()) {
        try {
          ffi.DynamicLibrary.open(ortPath);
        } catch (_) {
          // Fall through to sherpa_onnx default loader.
        }
      }
    }
    sherpa_onnx.initBindings(desktopDir);

    if (!InstalledVoiceFiles.hasValidEspeakDataSync(req.dataDir)) {
      throw FileSystemException(
        'Voice espeak-ng-data directory is missing required phonemizer files (phontab/phonindex/phondata). Re-download this voice pack.',
        req.dataDir,
      );
    }

    final vits = sherpa_onnx.OfflineTtsVitsModelConfig(
      model: req.modelPath,
      tokens: req.tokensPath,
      dataDir: req.dataDir,
    );
    final modelConfig = sherpa_onnx.OfflineTtsModelConfig(
      vits: vits,
      numThreads: req.numThreads,
      debug: false,
      provider: 'cpu',
    );
    final config = sherpa_onnx.OfflineTtsConfig(
      model: modelConfig,
    );

    final tts = sherpa_onnx.OfflineTts(config);
    try {
      final audio = tts.generate(
        text: req.text,
        sid: 0,
        speed: req.speed,
      );
      if (audio.samples.isEmpty || audio.sampleRate <= 0) {
        throw StateError(
          'Speech engine returned empty audio. Try English text for English voices or Arabic text for Kareem.',
        );
      }

      final paddedSamples = WavEncoder.padSilence(
        audio.samples,
        sampleRate: audio.sampleRate,
        leadingMs: WavEncoder.defaultLeadingSilenceMs,
        trailingMs: WavEncoder.defaultTrailingSilenceMs,
      );

      final target = File(req.outputPath);
      target.parent.createSync(recursive: true);
      final wavBytes = WavEncoder.encodePcm16Mono(
        paddedSamples,
        sampleRate: audio.sampleRate,
      );
      final tmp = File('${req.outputPath}.tmp');
      tmp.writeAsBytesSync(wavBytes, flush: true);
      if (target.existsSync()) {
        target.deleteSync();
      }
      tmp.renameSync(req.outputPath);

      return _IsolateSynthesisResponse(
        sampleRate: audio.sampleRate,
        sampleCount: paddedSamples.length,
        fileSizeBytes: wavBytes.length,
      );
    } finally {
      tts.free();
    }
  }
}
