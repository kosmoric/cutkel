import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Manages per-project local cache files (filmstrip thumbnails, waveform peaks,
/// cover thumbnails, and temporary export scripts/overlays).
class CacheManager {
  const CacheManager();

  String thumbnailsDir(String projectDir, String assetId) =>
      p.join(projectDir, 'cache', 'thumbnails', assetId);

  String waveformPath(String projectDir, String assetId) =>
      p.join(projectDir, 'cache', 'waveforms', '$assetId.json');

  String coverPath(String projectDir) =>
      p.join(projectDir, 'cache', 'cover.jpg');

  String reversedDir(String projectDir) =>
      p.join(projectDir, 'cache', 'reversed');

  String proxiesDir(String projectDir) =>
      p.join(projectDir, 'cache', 'proxies');

  String proxyVideoPath(String projectDir, String assetId) =>
      p.join(proxiesDir(projectDir), '${assetId}_proxy.mp4');

  String reversedClipPath(
    String projectDir,
    String assetId,
    int sourceInMs,
    int sourceOutMs,
  ) =>
      p.join(
        reversedDir(projectDir),
        'rev_${assetId}_${sourceInMs}_$sourceOutMs.mp4',
      );

  String tempExportDir(String projectDir) =>
      p.join(projectDir, 'cache', 'export_tmp');

  /// Staged Android exports, snapshots, and `.srt` files awaiting Save/Share.
  String stagedExportsDir(String projectDir) =>
      p.join(projectDir, 'cache', 'exports');

  /// Temporary staging folder for standalone Offline Media Tools outputs.
  /// Stored under [projectsRoot] and wiped cleanly by [clearAllCaches].
  String toolsStagingDir(String projectsRoot) =>
      p.join(projectsRoot, '_tools_cache');

  Future<List<String>> listCachedThumbnails(
    String projectDir,
    String assetId,
  ) async {
    final dir = Directory(thumbnailsDir(projectDir, assetId));
    if (!await dir.exists()) return const <String>[];
    final files = await dir
        .list()
        .where((e) => e is File && e.path.toLowerCase().endsWith('.jpg'))
        .map((e) => e.path)
        .toList();
    files.sort();
    return files;
  }

  Future<List<double>?> loadWaveform(String projectDir, String assetId) async {
    final file = File(waveformPath(projectDir, assetId));
    if (!await file.exists()) return null;
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((v) => (v as num).toDouble().clamp(0.0, 1.0)).toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveWaveform(
    String projectDir,
    String assetId,
    List<double> peaks,
  ) async {
    final file = File(waveformPath(projectDir, assetId));
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(peaks), flush: true);
  }

  /// Computes total bytes used by Cutkel under [projectsRoot] (projects + caches).
  Future<int> computeTotalStorageBytes(String projectsRoot) async {
    final rootDir = Directory(projectsRoot);
    if (!await rootDir.exists()) return 0;
    var bytes = 0;
    await for (final f in rootDir.list(recursive: true, followLinks: false)) {
      if (f is File) {
        bytes += await f.length();
      }
    }
    return bytes;
  }

  /// Computes total clearable cache bytes across all projects and standalone
  /// tools cache (excludes preserved `cache/cover.jpg` thumbnails so the
  /// reported cache drops to `0 B` after [clearAllCaches]).
  Future<int> computeTotalCacheBytes(String projectsRoot) async {
    final rootDir = Directory(projectsRoot);
    if (!await rootDir.exists()) return 0;
    const clearableSubdirs = <String>[
      'thumbnails',
      'waveforms',
      'reversed',
      'proxies',
      'export_tmp',
      'exports',
    ];
    var bytes = 0;
    await for (final entry in rootDir.list(followLinks: false)) {
      if (entry is! Directory) continue;
      if (p.basename(entry.path) == '_tools_cache') {
        await for (final f
            in entry.list(recursive: true, followLinks: false)) {
          if (f is File) bytes += await f.length();
        }
        continue;
      }
      final cacheDir = Directory(p.join(entry.path, 'cache'));
      if (!await cacheDir.exists()) continue;
      for (final sub in clearableSubdirs) {
        final subDir = Directory(p.join(cacheDir.path, sub));
        if (!await subDir.exists()) continue;
        await for (final f
            in subDir.list(recursive: true, followLinks: false)) {
          if (f is File) {
            bytes += await f.length();
          }
        }
      }
    }
    return bytes;
  }

  /// Deletes all thumbnail, waveform, reversed, temp, staged export, and
  /// standalone tools caches while preserving `cache/cover.jpg` thumbnails.
  Future<void> clearAllCaches(String projectsRoot) async {
    final rootDir = Directory(projectsRoot);
    if (!await rootDir.exists()) return;
    const clearableSubdirs = <String>[
      'thumbnails',
      'waveforms',
      'reversed',
      'proxies',
      'export_tmp',
      'exports',
    ];
    await for (final entry in rootDir.list(followLinks: false)) {
      if (entry is! Directory) continue;
      if (p.basename(entry.path) == '_tools_cache') {
        await entry.delete(recursive: true);
        continue;
      }
      final cacheDir = Directory(p.join(entry.path, 'cache'));
      if (!await cacheDir.exists()) continue;
      for (final sub in clearableSubdirs) {
        final subDir = Directory(p.join(cacheDir.path, sub));
        if (await subDir.exists()) {
          await subDir.delete(recursive: true);
        }
      }
    }
  }

  Future<void> cleanupDirectory(String path) async {
    final dir = Directory(path);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
