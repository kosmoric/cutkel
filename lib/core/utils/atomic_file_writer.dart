import 'dart:io';

/// Writes text content atomically by writing to a sibling `.tmp` file first
/// and renaming it into place so crashes never leave half-written JSON files.
Future<void> writeFileAtomic(String targetPath, String content) async {
  final targetFile = File(targetPath);
  await targetFile.parent.create(recursive: true);

  final tmpFile = File('$targetPath.tmp');
  await tmpFile.writeAsString(content, flush: true);

  if (Platform.isWindows && await targetFile.exists()) {
    // On Windows, renaming over an existing file can fail on some filesystems
    // unless the target is removed or replaced cleanly.
    final backupPath = '$targetPath.bak';
    final backupFile = File(backupPath);
    if (await backupFile.exists()) {
      await backupFile.delete();
    }
    await targetFile.rename(backupPath);
    try {
      await tmpFile.rename(targetPath);
      if (await backupFile.exists()) {
        await backupFile.delete();
      }
    } catch (_) {
      if (await backupFile.exists() && !await targetFile.exists()) {
        await backupFile.rename(targetPath);
      }
      rethrow;
    }
  } else {
    await tmpFile.rename(targetPath);
  }
}
