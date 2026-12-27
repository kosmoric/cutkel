import 'package:flutter/foundation.dart';

/// App-level offline preferences persisted locally to `settings.json`.
class CutkelSettings {
  const CutkelSettings({
    this.customFfmpegPath,
    this.customFfprobePath,
    this.defaultExportDirectory,
    this.snapEnabled = true,
    this.languageCode = 'en',
  });

  final String? customFfmpegPath;
  final String? customFfprobePath;
  final String? defaultExportDirectory;
  final bool snapEnabled;

  /// UI language code: `'en'` (English), `'ckb'` (Kurdish Sorani), or `'ar'` (Arabic).
  final String languageCode;

  CutkelSettings copyWith({
    String? customFfmpegPath,
    bool clearCustomFfmpegPath = false,
    String? customFfprobePath,
    bool clearCustomFfprobePath = false,
    String? defaultExportDirectory,
    bool clearDefaultExportDirectory = false,
    bool? snapEnabled,
    String? languageCode,
  }) {
    return CutkelSettings(
      customFfmpegPath: clearCustomFfmpegPath
          ? null
          : (customFfmpegPath ?? this.customFfmpegPath),
      customFfprobePath: clearCustomFfprobePath
          ? null
          : (customFfprobePath ?? this.customFfprobePath),
      defaultExportDirectory: clearDefaultExportDirectory
          ? null
          : (defaultExportDirectory ?? this.defaultExportDirectory),
      snapEnabled: snapEnabled ?? this.snapEnabled,
      languageCode: languageCode ?? this.languageCode,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'customFfmpegPath': customFfmpegPath,
        'customFfprobePath': customFfprobePath,
        'defaultExportDirectory': defaultExportDirectory,
        'snapEnabled': snapEnabled,
        'languageCode': languageCode,
      };

  factory CutkelSettings.fromJson(Map<String, dynamic> json) => CutkelSettings(
        customFfmpegPath: json['customFfmpegPath'] as String?,
        customFfprobePath: json['customFfprobePath'] as String?,
        defaultExportDirectory: json['defaultExportDirectory'] as String?,
        snapEnabled: json['snapEnabled'] as bool? ?? true,
        languageCode: _normalizeLanguageCode(json['languageCode'] as String?),
      );

  static String _normalizeLanguageCode(String? raw) {
    return switch (raw?.toLowerCase().trim()) {
      'ckb' => 'ckb',
      'ar' => 'ar',
      _ => 'en',
    };
  }
}

@immutable
class FfmpegToolStatus {
  const FfmpegToolStatus({
    required this.isAvailable,
    this.ffmpegPath,
    this.ffprobePath,
    this.sourceLabel = 'Not found',
    this.versionLine,
    this.hasLibx264 = false,
    this.hasAac = false,
    this.errorMessage,
  });

  final bool isAvailable;
  final String? ffmpegPath;
  final String? ffprobePath;
  final String sourceLabel;
  final String? versionLine;
  final bool hasLibx264;
  final bool hasAac;
  final String? errorMessage;
}
