import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import '../../core/constants/editor_constants.dart';
import '../../domain/models/media_asset.dart';

enum MediaImportFilter { all, video, image, audio }

/// Wraps `file_picker` v13 static APIs strictly for local offline file picks.
class MediaPickerService {
  const MediaPickerService();

  Future<List<String>> pickMediaFiles({
    MediaImportFilter filter = MediaImportFilter.all,
  }) async {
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
