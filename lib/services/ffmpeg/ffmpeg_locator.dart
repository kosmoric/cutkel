import 'dart:io';

import 'package:path/path.dart' as p;

import '../storage/settings_models.dart';

class ResolvedFfmpegPaths {
  const ResolvedFfmpegPaths({
    required this.ffmpegPath,
    required this.ffprobePath,
    required this.sourceLabel,
  });

  final String ffmpegPath;
  final String ffprobePath;
  final String sourceLabel;
}

/// Discovers local FFmpeg & FFprobe binaries strictly offline in order:
/// 1. App-bundled `<exe_dir>/bin/`
/// 2. User-configured custom path in Settings
/// 3. System `PATH`
/// 4. Well-known local dev path (`D:\dev\ffmpeg\...`) if present on Windows
class FfmpegLocator {
  const FfmpegLocator();

  String get _ffmpegName => Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
  String get _ffprobeName => Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';

  Future<ResolvedFfmpegPaths?> locate({CutkelSettings? settings}) async {
    // 1. Bundled alongside executable.
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final bundledFfmpeg = p.join(exeDir, 'bin', _ffmpegName);
    final bundledFfprobe = p.join(exeDir, 'bin', _ffprobeName);
    if (await File(bundledFfmpeg).exists() &&
        await File(bundledFfprobe).exists()) {
      return ResolvedFfmpegPaths(
        ffmpegPath: bundledFfmpeg,
        ffprobePath: bundledFfprobe,
        sourceLabel: 'Bundled',
      );
    }

    // 2. User-selected custom paths.
    final customFfmpeg = settings?.customFfmpegPath;
    if (customFfmpeg != null &&
        customFfmpeg.isNotEmpty &&
        await File(customFfmpeg).exists()) {
      final siblingProbe = p.join(p.dirname(customFfmpeg), _ffprobeName);
      final customProbe = settings?.customFfprobePath;
      final resolvedProbe = (customProbe != null &&
              customProbe.isNotEmpty &&
              await File(customProbe).exists())
          ? customProbe
          : (await File(siblingProbe).exists() ? siblingProbe : _ffprobeName);
      return ResolvedFfmpegPaths(
        ffmpegPath: customFfmpeg,
        ffprobePath: resolvedProbe,
        sourceLabel: 'Custom path',
      );
    }

    // 3. System PATH lookup.
    final pathFfmpeg = await _findOnPath(_ffmpegName);
    if (pathFfmpeg != null) {
      final pathFfprobe = await _findOnPath(_ffprobeName) ??
          p.join(p.dirname(pathFfmpeg), _ffprobeName);
      if (await File(pathFfprobe).exists()) {
        return ResolvedFfmpegPaths(
          ffmpegPath: pathFfmpeg,
          ffprobePath: pathFfprobe,
          sourceLabel: 'System PATH',
        );
      }
    }

    // 4. Windows fallback scan for portable winget / D:\dev\ffmpeg installs.
    if (Platform.isWindows) {
      final candidateDirs = <String>[
        r'D:\dev\ffmpeg',
        r'D:\dev\ffmpeg\bin',
        r'C:\ffmpeg\bin',
      ];
      for (final base in candidateDirs) {
        final found = await _findInDirShallow(base, _ffmpegName);
        if (found != null) {
          final probe = p.join(p.dirname(found), _ffprobeName);
          if (await File(probe).exists()) {
            return ResolvedFfmpegPaths(
              ffmpegPath: found,
              ffprobePath: probe,
              sourceLabel: 'Local install',
            );
          }
        }
      }
    }

    return null;
  }

  Future<FfmpegToolStatus> inspect({CutkelSettings? settings}) async {
    final resolved = await locate(settings: settings);
    if (resolved == null) {
      return const FfmpegToolStatus(
        isAvailable: false,
        sourceLabel: 'Not found',
        errorMessage:
            'FFmpeg & FFprobe were not found in bin/, custom settings, or PATH.',
      );
    }

    try {
      final versionRes = await Process.run(
        resolved.ffmpegPath,
        const <String>['-version'],
        runInShell: false,
      );
      if (versionRes.exitCode != 0) {
        return FfmpegToolStatus(
          isAvailable: false,
          ffmpegPath: resolved.ffmpegPath,
          ffprobePath: resolved.ffprobePath,
          sourceLabel: resolved.sourceLabel,
          errorMessage: 'FFmpeg exited with code ${versionRes.exitCode}.',
        );
      }

      final firstLine = versionRes.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .firstWhere((l) => l.trim().isNotEmpty, orElse: () => 'FFmpeg');

      final encodersRes = await Process.run(
        resolved.ffmpegPath,
        const <String>['-hide_banner', '-encoders'],
        runInShell: false,
      );
      final encodersText = encodersRes.stdout.toString();
      final hasLibx264 = encodersText.contains('libx264');
      final hasAac = RegExp(r'\baac\b').hasMatch(encodersText);

      return FfmpegToolStatus(
        isAvailable: true,
        ffmpegPath: resolved.ffmpegPath,
        ffprobePath: resolved.ffprobePath,
        sourceLabel: resolved.sourceLabel,
        versionLine: firstLine,
        hasLibx264: hasLibx264,
        hasAac: hasAac,
      );
    } catch (e) {
      return FfmpegToolStatus(
        isAvailable: false,
        ffmpegPath: resolved.ffmpegPath,
        ffprobePath: resolved.ffprobePath,
        sourceLabel: resolved.sourceLabel,
        errorMessage: e.toString(),
      );
    }
  }

  Future<String?> _findOnPath(String executableName) async {
    final envPath = Platform.environment['PATH'] ?? '';
    final sep = Platform.isWindows ? ';' : ':';
    for (final rawDir in envPath.split(sep)) {
      final dir = rawDir.trim();
      if (dir.isEmpty) continue;
      final candidate = p.join(dir, executableName);
      if (await File(candidate).exists()) {
        return candidate;
      }
    }
    return null;
  }

  Future<String?> _findInDirShallow(String root, String filename) async {
    final dir = Directory(root);
    if (!await dir.exists()) return null;
    final direct = File(p.join(root, filename));
    if (await direct.exists()) return direct.path;

    try {
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is Directory) {
          final binCandidate = File(p.join(entry.path, 'bin', filename));
          if (await binCandidate.exists()) return binCandidate.path;
          final childCandidate = File(p.join(entry.path, filename));
          if (await childCandidate.exists()) return childCandidate.path;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}
