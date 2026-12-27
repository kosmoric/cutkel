import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../core/constants/editor_constants.dart';
import '../../domain/models/media_asset.dart';

enum MediaImportFilter { all, video, image, audio }

/// Local offline media picker:
/// - On Android for visual media (`all`, `video`, `image`): opens the clean
///   native Android System Photo Picker (`PickVisualMedia`, zero extra
///   storage permissions on Android 11+).
/// - On desktop (Windows & Linux) and for non-visual Android files (audio,
///   `.srt` subtitles, `.ttf`/`.otf` fonts): uses `file_picker`.
class MediaPickerService {
  const MediaPickerService();

  Future<List<String>> pickMediaFiles({
    MediaImportFilter filter = MediaImportFilter.all,
  }) async {
    if (Platform.isAndroid && filter != MediaImportFilter.audio) {
      final picker = ImagePicker();
      switch (filter) {
        case MediaImportFilter.all:
          final items = await picker.pickMultipleMedia();
          return items
              .map((f) => f.path)
              .where((path) => path.isNotEmpty)
              .toList();
        case MediaImportFilter.image:
          final items = await picker.pickMultiImage();
          return items
              .map((f) => f.path)
              .where((path) => path.isNotEmpty)
              .toList();
        case MediaImportFilter.video:
          final item = await picker.pickVideo(source: ImageSource.gallery);
          return item == null || item.path.isEmpty
              ? const <String>[]
              : <String>[item.path];
        case MediaImportFilter.audio:
          break;
      }
    }

    final extensions = switch (filter) {
      MediaImportFilter.all => EditorConstants.allSupportedExtensions,
      MediaImportFilter.video => EditorConstants.videoExtensions,
      MediaImportFilter.image => EditorConstants.imageExtensions,
      MediaImportFilter.audio => EditorConstants.audioExtensions,
    };

    final files = await FilePicker.pickFiles(
      dialogTitle: 'Import Local Media',
      type: FileType.custom,
      allowedExtensions: extensions,
    );

    return files
        .map((f) => f.path)
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .toList();
  }

  Future<String?> pickExecutable({required String title}) async {
    final file = await FilePicker.pickFile(
      dialogTitle: title,
      type: FileType.any,
    );
    return file?.path;
  }

  Future<String?> pickFontFile() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Import Custom Font (.ttf / .otf)',
      type: FileType.custom,
      allowedExtensions: const <String>['ttf', 'otf'],
    );
    return file?.path;
  }

  Future<String?> pickSrtFile() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Import Subtitles (.srt)',
      type: FileType.custom,
      allowedExtensions: const <String>['srt'],
    );
    return file?.path;
  }

  Future<String?> pickCubeLutFile() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Import 3D LUT (.cube)',
      type: FileType.custom,
      allowedExtensions: const <String>['cube'],
    );
    return file?.path;
  }

  Future<String?> pickExportDirectory({String? initialDirectory}) async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Choose Export Folder',
      initialDirectory: initialDirectory,
    );
    if (uri == null) return null;
    if (uri.scheme == 'file') {
      return uri.toFilePath();
    }
    return uri.path;
  }

  /// Maximum file size written atomically via `FilePicker.saveFile(bytes: ...)`.
  /// Images, snapshots, `.srt` subtitles, and small clips (`<= 15 MB`) write
  /// atomically in one buffer on Android so multi-chunk `saveFileFromStream`
  /// hops cannot drop or truncate trailing bytes (such as a JPEG's final MCU
  /// rows / `0xFF 0xD9` EOI marker). Larger files (`> 15 MB`, e.g. 1080p/4K
  /// MP4 exports) stream chunk-by-chunk to avoid Android OOM crashes.
  static const int maxAtomicSaveBytes = 15 * 1024 * 1024;

  /// Returns `true` when [fileSizeBytes] exceeds [maxAtomicSaveBytes] and
  /// should use chunked streaming saves instead of atomic byte-buffer saves.
  static bool shouldUseStreamingSave(int fileSizeBytes) =>
      fileSizeBytes > maxAtomicSaveBytes;

  /// Streams [sourcePath] into [destinationPath] chunk-by-chunk without
  /// buffering the full file into RAM.
  static Future<void> streamCopyFile(
    String sourcePath,
    String destinationPath,
  ) async {
    final src = File(sourcePath);
    final dst = File(destinationPath);
    await dst.parent.create(recursive: true);
    final sink = dst.openWrite();
    try {
      await sink.addStream(src.openRead());
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  /// Saves a local file at [sourcePath] via the system Save dialog.
  /// - On Windows & Linux: opens the native Save dialog with an empty byte
  ///   placeholder to pick the destination path, then stream-copies chunk-by-
  ///   chunk so large 1080p/4K videos are NEVER loaded into RAM.
  /// - On Android (`<= 15 MB`): uses atomic `FilePicker.saveFile(bytes: ...)`
  ///   to avoid SAF stream truncation on JPEGs/WebPs/PNGs/SRTs.
  /// - On Android (`> 15 MB`): uses chunked `saveFileFromStream` to prevent OOM.
  Future<Uri?> saveFileToDevice({
    required String sourcePath,
    required String fileName,
    required String mimeType,
    String? dialogTitle,
  }) async {
    final file = File(sourcePath);

    if (Platform.isWindows || Platform.isLinux) {
      final savedUri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: Uint8List(0),
        mimeType: mimeType,
        dialogTitle: dialogTitle,
      );
      if (savedUri == null) return null;
      final destPath =
          savedUri.scheme == 'file' ? savedUri.toFilePath() : savedUri.path;
      if (p.canonicalize(destPath) != p.canonicalize(sourcePath)) {
        await streamCopyFile(sourcePath, destPath);
      }
      return savedUri;
    }

    final fileSize = await file.length();
    if (shouldUseStreamingSave(fileSize) &&
        FilePicker.supportsSaveFileFromStream) {
      final stream = file.openRead().map(Uint8List.fromList);
      return FilePicker.saveFileFromStream(
        fileName: fileName,
        data: stream,
        mimeType: mimeType,
        dialogTitle: dialogTitle,
      );
    }
    final bytes = await file.readAsBytes();
    return saveBytesToDevice(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
      dialogTitle: dialogTitle,
    );
  }

  /// Saves raw [bytes] via the system Save dialog (zero extra Android storage
  /// permissions required on Android 10+).
  Future<Uri?> saveBytesToDevice({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
  }) {
    return FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
      dialogTitle: dialogTitle,
    );
  }

  /// Picks one or more videos (on Android uses multi-select file picker so
  /// Merge Videos can pick multiple clips in one step; single-video pickers
  /// use [pickSingleVideo] with the native Android Photo Picker).
  Future<List<String>> pickMultipleVideos({
    List<String>? customExtensions,
  }) async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select Videos',
      type: customExtensions != null ? FileType.custom : FileType.video,
      allowedExtensions: customExtensions,
    );
    return files
        .map((f) => f.path)
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .toList();
  }

  /// Picks a single video (uses native Android Photo Picker on Android,
  /// or [FilePicker] when [allowExtendedContainers] is true for MKV/FLV/AVI/TS).
  Future<String?> pickSingleVideo({bool allowExtendedContainers = false}) async {
    if (Platform.isAndroid && !allowExtendedContainers) {
      final item = await ImagePicker().pickVideo(source: ImageSource.gallery);
      if (item == null || item.path.isEmpty) return null;
      return item.path;
    }
    const extended = <String>[
      'mp4',
      'mov',
      'mkv',
      'webm',
      'avi',
      'flv',
      'ts',
      'm4v',
      'm2ts',
      '3gp',
      'wmv',
    ];
    final file = await FilePicker.pickFile(
      dialogTitle: 'Select Local Video',
      type: FileType.custom,
      allowedExtensions:
          allowExtendedContainers ? extended : EditorConstants.videoExtensions,
    );
    return file?.path;
  }

  /// Opens the native offline share sheet for a single local file.
  Future<void> shareFile(String filePath) {
    return SharePlus.instance.share(
      ShareParams(files: <XFile>[XFile(filePath)]),
    );
  }

  /// Opens the native offline share sheet for multiple local files (batch tools).
  Future<void> shareFiles(List<String> filePaths) {
    if (filePaths.isEmpty) return Future<void>.value();
    return SharePlus.instance.share(
      ShareParams(files: filePaths.map(XFile.new).toList()),
    );
  }

  /// Classifies a local file path by its extension.
  static MediaAssetType? classifyExtension(String filePath) {
    final ext = p.extension(filePath).toLowerCase().replaceFirst('.', '');
    if (EditorConstants.videoExtensions.contains(ext)) {
      return MediaAssetType.video;
    }
    if (EditorConstants.imageExtensions.contains(ext)) {
      return MediaAssetType.image;
    }
    if (EditorConstants.audioExtensions.contains(ext)) {
      return MediaAssetType.audio;
    }
    return null;
  }
}
