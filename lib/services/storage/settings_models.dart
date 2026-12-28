import 'package:flutter/foundation.dart';

/// App-level offline preferences persisted locally to `settings.json`.
class CutkelSettings {
  const CutkelSettings({
    this.customFfmpegPath,
    this.customFfprobePath,
    this.defaultExportDirectory,
    this.snapEnabled = true,
    this.languageCode = 'en',
    this.proxyModeEnabled = false,
    this.autoGenerateHighResProxies = true,
  });

  final String? customFfmpegPath;
  final String? customFfprobePath;
  final String? defaultExportDirectory;
  final bool snapEnabled;

  /// UI language code: `'en'` (English), `'ckb'` (Kurdish Sorani), or `'ar'` (Arabic).
  final String languageCode;

  /// When `true`, live preview seamlessly plays lightweight 540p editing
  /// proxies when available while Export ALWAYS renders from original media.
  final bool proxyModeEnabled;

  /// When `true` alongside [proxyModeEnabled], automatically builds editing
  /// proxies for imported `>1080p` (2K/4K) videos in the background.
  final bool autoGenerateHighResProxies;

  CutkelSettings copyWith({
    String? customFfmpegPath,
    bool clearCustomFfmpegPath = false,
    String? customFfprobePath,
    bool clearCustomFfprobePath = false,
    String? defaultExportDirectory,
    bool clearDefaultExportDirectory = false,
    bool? snapEnabled,
    String? languageCode,
    bool? proxyModeEnabled,
    bool? autoGenerateHighResProxies,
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
      proxyModeEnabled: proxyModeEnabled ?? this.proxyModeEnabled,
      autoGenerateHighResProxies:
          autoGenerateHighResProxies ?? this.autoGenerateHighResProxies,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'customFfmpegPath': customFfmpegPath,
        'customFfprobePath': customFfprobePath,
        'defaultExportDirectory': defaultExportDirectory,
        'snapEnabled': snapEnabled,
        'languageCode': languageCode,
        'proxyModeEnabled': proxyModeEnabled,
        'autoGenerateHighResProxies': autoGenerateHighResProxies,
      };

  factory CutkelSettings.fromJson(Map<String, dynamic> json) => CutkelSettings(
        customFfmpegPath: json['customFfmpegPath'] as String?,
        customFfprobePath: json['customFfprobePath'] as String?,
        defaultExportDirectory: json['defaultExportDirectory'] as String?,
        snapEnabled: json['snapEnabled'] as bool? ?? true,
        languageCode: _normalizeLanguageCode(json['languageCode'] as String?),
        proxyModeEnabled: json['proxyModeEnabled'] as bool? ?? false,
        autoGenerateHighResProxies:
            json['autoGenerateHighResProxies'] as bool? ?? true,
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
