import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Cutkel TTS strictly ships curated, verified MALE voices only.
enum TtsVoiceGender {
  male,
}

/// Metadata for a single on-demand downloadable Piper ONNX male voice pack
/// hosted on the official `k2-fsa/sherpa-onnx` GitHub `tts-models` release.
@immutable
class TtsVoicePack {
  const TtsVoicePack({
    required this.id,
    required this.name,
    required this.language,
    required this.accent,
    required this.languageCode,
    required this.archiveFileName,
    required this.downloadUrl,
    required this.approxArchiveBytes,
    required this.approxSizeLabel,
    required this.samplePrompt,
    required this.displaySubtitle,
    this.gender = TtsVoiceGender.male,
    this.isRtl = false,
  });

  final String id;
  final String name;
  final String language;
  final String accent;
  final String languageCode;
  final String archiveFileName;
  final String downloadUrl;
  final int approxArchiveBytes;
  final String approxSizeLabel;
  final String samplePrompt;
  final String displaySubtitle;
  final TtsVoiceGender gender;
  final bool isRtl;

  bool get isMale => gender == TtsVoiceGender.male;
}

/// Verified on-disk paths resolved from an extracted Piper voice archive.
@immutable
class InstalledVoiceFiles {
  const InstalledVoiceFiles({
    required this.modelPath,
    required this.tokensPath,
    required this.dataDir,
  });

  final String modelPath;
  final String tokensPath;
  final String dataDir;

  static const List<String> requiredEspeakFiles = <String>[
    'phontab',
    'phonindex',
    'phondata',
  ];

  /// Returns `true` when [dataDir] is an existing `espeak-ng-data` directory
  /// containing non-empty `phontab`, `phonindex`, and `phondata` tables.
  static bool hasValidEspeakDataSync(String dataDir) {
    if (dataDir.trim().isEmpty) return false;
    final dir = Directory(dataDir);
    if (!dir.existsSync()) return false;
    for (final name in requiredEspeakFiles) {
      final f = File(p.join(dataDir, name));
      if (!f.existsSync() || f.lengthSync() <= 0) {
        return false;
      }
    }
    return true;
  }

  bool existsSync() {
    final modelFile = File(modelPath);
    final tokensFile = File(tokensPath);
    return modelFile.existsSync() &&
        modelFile.lengthSync() > 0 &&
        tokensFile.existsSync() &&
        tokensFile.lengthSync() > 0 &&
        hasValidEspeakDataSync(dataDir);
  }
}

/// Curated male-only Piper voice catalog for Cutkel's 100% local offline TTS.
abstract final class TtsVoiceCatalog {
  static const String officialReleaseBaseUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/';

  static const double minSpeed = 0.7;
  static const double maxSpeed = 1.5;
  static const double defaultSpeed = 1.0;

  static const List<TtsVoicePack> maleVoices = <TtsVoicePack>[
    TtsVoicePack(
      id: 'en_us_ryan',
      name: 'Ryan',
      language: 'English',
      accent: 'US · Natural Male',
      languageCode: 'en_US',
      archiveFileName: 'vits-piper-en_US-ryan-medium.tar.bz2',
      downloadUrl:
          '${officialReleaseBaseUrl}vits-piper-en_US-ryan-medium.tar.bz2',
      approxArchiveBytes: 67213722,
      approxSizeLabel: '~64 MB',
      samplePrompt: 'Welcome to Cutkel, your fast offline video editor.',
      displaySubtitle: 'US English · Natural',
      gender: TtsVoiceGender.male,
      isRtl: false,
    ),
    TtsVoicePack(
      id: 'en_us_joe',
      name: 'Joe',
      language: 'English',
      accent: 'US · Deep Male',
      languageCode: 'en_US',
      archiveFileName: 'vits-piper-en_US-joe-medium.tar.bz2',
      downloadUrl:
          '${officialReleaseBaseUrl}vits-piper-en_US-joe-medium.tar.bz2',
      approxArchiveBytes: 67213722,
      approxSizeLabel: '~64 MB',
      samplePrompt: 'Clean monochrome editing, completely on your device.',
      displaySubtitle: 'US English · Deep',
      gender: TtsVoiceGender.male,
      isRtl: false,
    ),
    TtsVoicePack(
      id: 'en_gb_alan',
      name: 'Alan',
      language: 'English',
      accent: 'UK · Male',
      languageCode: 'en_GB',
      archiveFileName: 'vits-piper-en_GB-alan-medium.tar.bz2',
      downloadUrl:
          '${officialReleaseBaseUrl}vits-piper-en_GB-alan-medium.tar.bz2',
      approxArchiveBytes: 67213722,
      approxSizeLabel: '~64 MB',
      samplePrompt: 'Every voice runs locally with zero cloud uploads.',
      displaySubtitle: 'UK English · Male',
      gender: TtsVoiceGender.male,
      isRtl: false,
    ),
    TtsVoicePack(
      id: 'ar_jo_kareem',
      name: 'Kareem',
      language: 'Arabic',
      accent: 'Male',
      languageCode: 'ar_JO',
      archiveFileName: 'vits-piper-ar_JO-kareem-medium.tar.bz2',
      downloadUrl:
          '${officialReleaseBaseUrl}vits-piper-ar_JO-kareem-medium.tar.bz2',
      approxArchiveBytes: 67213722,
      approxSizeLabel: '~64 MB',
      samplePrompt: 'مرحباً بك في كاتكل، محرر الفيديو المحلي.',
      displaySubtitle: 'Arabic · Male',
      gender: TtsVoiceGender.male,
      isRtl: true,
    ),
  ];

  static TtsVoicePack? byId(String id) {
    for (final voice in maleVoices) {
      if (voice.id == id) return voice;
    }
    return null;
  }

  /// Recursively locates the `.onnx` model, `tokens.txt`, and `espeak-ng-data/`
  /// inside [voiceDir], safely handling any top-level archive folder nesting
  /// (e.g. `<voiceDir>/vits-piper-en_US-ryan-medium/en_US-ryan-medium.onnx`).
  static Future<InstalledVoiceFiles?> resolveInstalledFiles(
    Directory voiceDir,
  ) async {
    if (!await voiceDir.exists()) return null;

    final onnxFiles = <File>[];
    final tokenFiles = <File>[];
    final espeakDirs = <Directory>[];

    await for (final entity
        in voiceDir.list(recursive: true, followLinks: false)) {
      final base = p.basename(entity.path).toLowerCase();
      if (entity is File) {
        if (base.endsWith('.onnx') && !base.endsWith('.onnx.json')) {
          if (await entity.length() > 0) {
            onnxFiles.add(entity);
          }
        } else if (base == 'tokens.txt') {
          if (await entity.length() > 0) {
            tokenFiles.add(entity);
          }
        }
      } else if (entity is Directory && base == 'espeak-ng-data') {
        espeakDirs.add(entity);
      }
    }

    if (onnxFiles.isEmpty || tokenFiles.isEmpty || espeakDirs.isEmpty) {
      return null;
    }

    // Prefer deterministic shallowest / lexicographically first model file,
    // then match sibling `tokens.txt` and `espeak-ng-data/` when present.
    onnxFiles.sort((a, b) => a.path.compareTo(b.path));
    final modelFile = onnxFiles.first;
    final modelParent = p.normalize(modelFile.parent.path);

    File? tokensFile;
    for (final f in tokenFiles) {
      if (p.normalize(f.parent.path) == modelParent) {
        tokensFile = f;
        break;
      }
    }
    tokensFile ??= (tokenFiles..sort((a, b) => a.path.compareTo(b.path))).first;

    Directory? dataDir;
    for (final d in espeakDirs) {
      if (p.normalize(d.parent.path) == modelParent) {
        dataDir = d;
        break;
      }
    }
    dataDir ??= (espeakDirs..sort((a, b) => a.path.compareTo(b.path))).first;

    // Verify espeak-ng-data contains the required phonemizer tables
    // (`phontab`, `phonindex`, `phondata`) so partial extractions can be
    // detected and cleanly re-downloaded.
    if (!InstalledVoiceFiles.hasValidEspeakDataSync(dataDir.path)) {
      return null;
    }

    return InstalledVoiceFiles(
      modelPath: modelFile.path,
      tokensPath: tokensFile.path,
      dataDir: dataDir.path,
    );
  }
}
