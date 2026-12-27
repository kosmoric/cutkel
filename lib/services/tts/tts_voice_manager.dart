import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/local_logger.dart';
import '../storage/project_repository.dart';
import 'tts_voice_catalog.dart';

enum VoiceDownloadStatus {
  notDownloaded,
  downloading,
  extracting,
  installed,
  error,
}

@immutable
class VoicePackState {
  const VoicePackState({
    required this.voice,
    this.status = VoiceDownloadStatus.notDownloaded,
    this.progress = 0.0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.installedBytes = 0,
    this.files,
    this.errorMessage,
  });

  final TtsVoicePack voice;
  final VoiceDownloadStatus status;
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
  final int installedBytes;
  final InstalledVoiceFiles? files;
  final String? errorMessage;

  bool get isInstalled =>
      status == VoiceDownloadStatus.installed && files != null;
  bool get isBusy =>
      status == VoiceDownloadStatus.downloading ||
      status == VoiceDownloadStatus.extracting;

  VoicePackState copyWith({
    VoiceDownloadStatus? status,
    double? progress,
    int? downloadedBytes,
    int? totalBytes,
    int? installedBytes,
    InstalledVoiceFiles? files,
    bool clearFiles = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return VoicePackState(
      voice: voice,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      installedBytes: installedBytes ?? this.installedBytes,
      files: clearFiles ? null : (files ?? this.files),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class _ActiveDownloadHandle {
  _ActiveDownloadHandle(this.client);

  final HttpClient client;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    client.close(force: true);
  }
}

/// Manages on-demand downloads, pure-Dart off-UI-thread `.tar.bz2` extraction,
/// persistent storage, and deletion for Cutkel's male-only Piper voice packs.
///
/// Installed voices live inside `<CutkelProjects>/tts_voices/<voiceId>/`
/// (strictly outside `<project>/cache/` and `_tools_cache/` so Settings ->
/// Clear Cache NEVER wipes downloaded voice packs).
class TtsVoiceManager extends ChangeNotifier {
  TtsVoiceManager({
    required ProjectRepository repository,
    LocalLogger? logger,
  })  : _repo = repository,
        _logger = logger ?? LocalLogger() {
    for (final voice in TtsVoiceCatalog.maleVoices) {
      _states[voice.id] = VoicePackState(
        voice: voice,
        totalBytes: voice.approxArchiveBytes,
      );
    }
  }

  static const String voicesFolderName = 'tts_voices';
  static const String _downloadsFolderName = '.downloads';
  static const String _stagingFolderName = '.staging';

  final ProjectRepository _repo;
  final LocalLogger _logger;

  final Map<String, VoicePackState> _states = <String, VoicePackState>{};
  final Map<String, _ActiveDownloadHandle> _activeDownloads =
      <String, _ActiveDownloadHandle>{};

  bool _initialized = false;
  bool _disposed = false;

  bool get isInitialized => _initialized;

  List<VoicePackState> get allStates => TtsVoiceCatalog.maleVoices
      .map((v) => _states[v.id] ?? VoicePackState(voice: v))
      .toList(growable: false);

  VoicePackState stateFor(String voiceId) {
    final existing = _states[voiceId];
    if (existing != null) return existing;
    final pack = TtsVoiceCatalog.byId(voiceId);
    if (pack == null) {
      throw ArgumentError.value(voiceId, 'voiceId', 'Unknown TTS voice ID');
    }
    return VoicePackState(voice: pack, totalBytes: pack.approxArchiveBytes);
  }

  List<TtsVoicePack> get installedVoices => allStates
      .where((s) => s.isInstalled)
      .map((s) => s.voice)
      .toList(growable: false);

  int get totalInstalledBytes => allStates.fold<int>(
        0,
        (sum, s) => sum + (s.isInstalled ? s.installedBytes : 0),
      );

  Future<String> voicesRootPath() async {
    final root = await _repo.projectsRootPath();
    return p.join(root, voicesFolderName);
  }

  Future<String> voiceDirectoryPath(String voiceId) async {
    final root = await voicesRootPath();
    return p.join(root, voiceId);
  }

  Future<String> _downloadsDirPath() async {
    final root = await voicesRootPath();
    return p.join(root, _downloadsFolderName);
  }

  Future<String> _stagingDirPath() async {
    final root = await voicesRootPath();
    return p.join(root, _stagingFolderName);
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await _cleanupOrphanTempFolders();
    await refresh();
  }

  /// Re-scans `<CutkelProjects>/tts_voices/` to update installed state & sizes.
  Future<void> refresh() async {
    for (final voice in TtsVoiceCatalog.maleVoices) {
      if (_activeDownloads.containsKey(voice.id)) continue;
      final dir = Directory(await voiceDirectoryPath(voice.id));
      final files = await TtsVoiceCatalog.resolveInstalledFiles(dir);
      if (files != null) {
        final sizeBytes = await computeDirectoryBytes(dir);
        _states[voice.id] = VoicePackState(
          voice: voice,
          status: VoiceDownloadStatus.installed,
          progress: 1.0,
          downloadedBytes: sizeBytes,
          totalBytes: sizeBytes,
          installedBytes: sizeBytes,
          files: files,
        );
      } else {
        final cur = _states[voice.id];
        if (cur == null || cur.status != VoiceDownloadStatus.error) {
          _states[voice.id] = VoicePackState(
            voice: voice,
            status: VoiceDownloadStatus.notDownloaded,
            totalBytes: voice.approxArchiveBytes,
          );
        }
      }
    }
    _safeNotify();
  }

  /// Streams a curated male Piper voice archive directly to a `.tmp` file on
  /// disk, extracts `.tar.bz2` in a background isolate, verifies the extracted
  /// `.onnx` + `tokens.txt` + `espeak-ng-data/`, and atomically moves it into
  /// `<CutkelProjects>/tts_voices/<voiceId>/`.
  Future<bool> downloadVoice(String voiceId) async {
    await initialize();
    final voice = TtsVoiceCatalog.byId(voiceId);
    if (voice == null) return false;
    if (_activeDownloads.containsKey(voiceId)) return false;

    final downloadsDir = Directory(await _downloadsDirPath());
    final stagingRoot = Directory(await _stagingDirPath());
    await downloadsDir.create(recursive: true);
    await stagingRoot.create(recursive: true);

    final tmpFile = File(p.join(downloadsDir.path, '$voiceId.tar.bz2.tmp'));
    final stagingDir = Directory(
      p.join(
        stagingRoot.path,
        '${voiceId}_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..autoUncompress = false;
    final handle = _ActiveDownloadHandle(client);
    _activeDownloads[voiceId] = handle;

    _updateState(
      voiceId,
      VoicePackState(
        voice: voice,
        status: VoiceDownloadStatus.downloading,
        progress: 0.0,
        downloadedBytes: 0,
        totalBytes: voice.approxArchiveBytes,
      ),
    );

    IOSink? sink;
    try {
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }

      final request = await client.getUrl(Uri.parse(voice.downloadUrl));
      request.followRedirects = true;
      request.maxRedirects = 8;
      request.headers.set(HttpHeaders.userAgentHeader, 'Cutkel-Offline-TTS');
      final response = await request.close();

      if (handle.cancelled) {
        await _cleanupTemp(tmpFile, stagingDir);
        _resetNotDownloaded(voice);
        return false;
      }

      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Server returned HTTP ${response.statusCode}.',
          uri: Uri.parse(voice.downloadUrl),
        );
      }

      final totalBytes = response.contentLength > 0
          ? response.contentLength
          : voice.approxArchiveBytes;
      var downloaded = 0;
      var lastEmitMs = 0;

      sink = tmpFile.openWrite(mode: FileMode.writeOnly);

      await for (final chunk in response) {
        if (handle.cancelled) {
          break;
        }
        sink.add(chunk);
        downloaded += chunk.length;

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 100 || downloaded >= totalBytes) {
          lastEmitMs = nowMs;
          final ratio =
              totalBytes > 0 ? (downloaded / totalBytes).clamp(0.0, 1.0) : 0.0;
          _updateState(
            voiceId,
            VoicePackState(
              voice: voice,
              status: VoiceDownloadStatus.downloading,
              progress: ratio,
              downloadedBytes: downloaded,
              totalBytes: totalBytes,
            ),
          );
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (handle.cancelled) {
        await _cleanupTemp(tmpFile, stagingDir);
        _resetNotDownloaded(voice);
        return false;
      }

      if (!await tmpFile.exists() || await tmpFile.length() == 0) {
        throw const FileSystemException('Downloaded archive was empty.');
      }

      // Transition to background-isolate extraction.
      _updateState(
        voiceId,
        VoicePackState(
          voice: voice,
          status: VoiceDownloadStatus.extracting,
          progress: 1.0,
          downloadedBytes: downloaded,
          totalBytes: totalBytes,
        ),
      );

      final tmpPath = tmpFile.path;
      final stagingPath = stagingDir.path;
      await Isolate.run<void>(
        () => extractTarBz2Sync(tmpPath, stagingPath),
      );

      if (handle.cancelled) {
        await _cleanupTemp(tmpFile, stagingDir);
        _resetNotDownloaded(voice);
        return false;
      }

      final verified = await TtsVoiceCatalog.resolveInstalledFiles(stagingDir);
      if (verified == null) {
        throw const FormatException(
          'Voice archive is missing model (.onnx), tokens.txt, or espeak-ng-data.',
        );
      }

      // Atomically move staging folder into final persistent voice directory.
      final destPath = await voiceDirectoryPath(voiceId);
      final destDir = Directory(destPath);
      await destDir.parent.create(recursive: true);
      if (await destDir.exists()) {
        await destDir.delete(recursive: true);
      }
      await _moveDirectoryAtomic(stagingDir, destDir);

      // Clean up temporary compressed archive.
      await _safeDeleteFile(tmpFile);

      final finalFiles = await TtsVoiceCatalog.resolveInstalledFiles(destDir);
      if (finalFiles == null) {
        throw const FileSystemException(
          'Failed to verify installed voice files after move.',
        );
      }
      final installedSize = await computeDirectoryBytes(destDir);

      _updateState(
        voiceId,
        VoicePackState(
          voice: voice,
          status: VoiceDownloadStatus.installed,
          progress: 1.0,
          downloadedBytes: installedSize,
          totalBytes: installedSize,
          installedBytes: installedSize,
          files: finalFiles,
        ),
      );
      _logger.info(
        'TTS',
        'Installed voice "${voice.name}" (${voice.id}) at ${finalFiles.modelPath}',
      );
      return true;
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      await _cleanupTemp(tmpFile, stagingDir);

      if (handle.cancelled) {
        _resetNotDownloaded(voice);
        return false;
      }

      final friendly = _friendlyDownloadError(e);
      _logger.warn('TTS', 'Voice download failed (${voice.id}): $e');
      _updateState(
        voiceId,
        VoicePackState(
          voice: voice,
          status: VoiceDownloadStatus.error,
          totalBytes: voice.approxArchiveBytes,
          errorMessage: friendly,
        ),
      );
      return false;
    } finally {
      client.close(force: false);
      _activeDownloads.remove(voiceId);
    }
  }

  /// Cancels an active download and cleans up partial `.tmp` files.
  Future<void> cancelDownload(String voiceId) async {
    final handle = _activeDownloads.remove(voiceId);
    if (handle != null) {
      handle.cancel();
    }
    final voice = TtsVoiceCatalog.byId(voiceId);
    if (voice != null) {
      final downloadsDir = await _downloadsDirPath();
      await _safeDeleteFile(File(p.join(downloadsDir, '$voiceId.tar.bz2.tmp')));
      _resetNotDownloaded(voice);
    }
  }

  /// Deletes a downloaded voice pack from `<CutkelProjects>/tts_voices/<voiceId>/`
  /// to immediately reclaim local storage.
  Future<void> deleteVoice(String voiceId) async {
    await cancelDownload(voiceId);
    final voice = TtsVoiceCatalog.byId(voiceId);
    if (voice == null) return;

    final dir = Directory(await voiceDirectoryPath(voiceId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    _logger.info('TTS', 'Deleted voice "${voice.name}" ($voiceId)');
    _resetNotDownloaded(voice);
  }

  /// Removes orphaned `.downloads` and `.staging` folders left behind if the
  /// app was force-closed mid-download or mid-extraction.
  Future<void> cleanupTempDownloads() => _cleanupOrphanTempFolders();

  Future<void> _cleanupOrphanTempFolders() async {
    if (_activeDownloads.isNotEmpty) return;
    try {
      final dl = Directory(await _downloadsDirPath());
      if (await dl.exists()) await dl.delete(recursive: true);
      final st = Directory(await _stagingDirPath());
      if (await st.exists()) await st.delete(recursive: true);
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  void _resetNotDownloaded(TtsVoicePack voice) {
    _updateState(
      voice.id,
      VoicePackState(
        voice: voice,
        status: VoiceDownloadStatus.notDownloaded,
        progress: 0.0,
        downloadedBytes: 0,
        totalBytes: voice.approxArchiveBytes,
        installedBytes: 0,
      ),
    );
  }

  void _updateState(String voiceId, VoicePackState next) {
    _states[voiceId] = next;
    _safeNotify();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static Future<int> computeDirectoryBytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  /// Extracts a `.tar.bz2` archive from [archivePath] into [destinationDir]
  /// using pure-Dart streaming `BZip2Decoder` + `TarDecoder` (no full archive
  /// buffered in RAM, safe against path traversal). Designed to run inside
  /// `Isolate.run(...)`.
  static void extractTarBz2Sync(String archivePath, String destinationDir) {
    final destRoot = Directory(destinationDir);
    destRoot.createSync(recursive: true);
    final normalizedDest = p.normalize(destRoot.absolute.path);

    final fileInput = InputFileStream(archivePath);
    try {
      final bzipStream = BZip2Decoder().decodeLazy(fileInput);
      TarDecoder().decodeStream(
        bzipStream,
        verify: false,
        throwOnError: true,
        keepEntries: false,
        callback: (ArchiveFile entry) {
          final rawName = entry.name.replaceAll('\\', '/');
          if (rawName.isEmpty ||
              rawName.startsWith('/') ||
              rawName.contains('..')) {
            return;
          }
          final cleanParts = rawName
              .split('/')
              .where((seg) => seg.isNotEmpty && seg != '.')
              .toList();
          if (cleanParts.isEmpty) return;

          final outPath = p.normalize(p.joinAll(<String>[
            normalizedDest,
            ...cleanParts,
          ]));
          if (!p.isWithin(normalizedDest, outPath)) {
            return;
          }

          if (entry.isDirectory || rawName.endsWith('/')) {
            Directory(outPath).createSync(recursive: true);
            return;
          }
          if (entry.isSymbolicLink) {
            return;
          }

          final outFile = File(outPath);
          outFile.parent.createSync(recursive: true);
          final outStream = OutputFileStream(outPath);
          try {
            entry.writeContent(outStream);
          } finally {
            outStream.closeSync();
          }
        },
      );
    } finally {
      fileInput.closeSync();
    }
  }

  static Future<void> _moveDirectoryAtomic(
    Directory source,
    Directory destination,
  ) async {
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      // Cross-device fallback: copy files recursively then remove source.
      await destination.create(recursive: true);
      await for (final entity
          in source.list(recursive: true, followLinks: false)) {
        final rel = p.relative(entity.path, from: source.path);
        final target = p.join(destination.path, rel);
        if (entity is Directory) {
          await Directory(target).create(recursive: true);
        } else if (entity is File) {
          await File(target).parent.create(recursive: true);
          await entity.copy(target);
        }
      }
      await source.delete(recursive: true);
    }
  }

  static Future<void> _cleanupTemp(File tmpFile, Directory stagingDir) async {
    await _safeDeleteFile(tmpFile);
    try {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    } catch (_) {}
  }

  static Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static String _friendlyDownloadError(Object error) {
    if (error is SocketException || error is HandshakeException) {
      return 'Offline or unable to reach GitHub. Connect once to download this voice pack, then use it 100% offline forever.';
    }
    if (error is TimeoutException) {
      return 'Download timed out. Check your connection and tap Retry.';
    }
    if (error is HttpException) {
      return 'Download failed (${error.message}). Tap Retry.';
    }
    if (error is FormatException) {
      return 'Voice pack verification failed. Tap Retry to re-download.';
    }
    return 'Could not download voice pack. Tap Retry.';
  }

  @override
  void dispose() {
    _disposed = true;
    for (final handle in _activeDownloads.values) {
      handle.cancel();
    }
    _activeDownloads.clear();
    super.dispose();
  }
}
