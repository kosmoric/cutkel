import 'package:flutter/foundation.dart';

/// App-level offline preferences persisted locally to `settings.json`.
class CutkelSettings {
  const CutkelSettings({
    this.customFfmpegPath,
    this.customFfprobePath,
    this.defaultExportDirectory,
    this.snapEnabled = true,
  });

  final String? customFfmpegPath;
  final String? customFfprobePath;
  final String? defaultExportDirectory;
  final bool snapEnabled;

  CutkelSettings copyWith({
    String? customFfmpegPath,
    bool clearCustomFfmpegPath = false,
    String? customFfprobePath,
    bool clearCustomFfprobePath = false,
    String? defaultExportDirectory,
    bool clearDefaultExportDirectory = false,
    bool? snapEnabled,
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
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'customFfmpegPath': customFfmpegPath,
        'customFfprobePath': customFfprobePath,
        'defaultExportDirectory': defaultExportDirectory,
        'snapEnabled': snapEnabled,
      };

  factory CutkelSettings.fromJson(Map<String, dynamic> json) => CutkelSettings(
        customFfmpegPath: json['customFfmpegPath'] as String?,
        customFfprobePath: json['customFfprobePath'] as String?,
        defaultExportDirectory: json['defaultExportDirectory'] as String?,
        snapEnabled: json['snapEnabled'] as bool? ?? true,
      );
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
