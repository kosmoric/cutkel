import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

int _atomicWriteSeq = 0;
final Map<String, Future<void>> _inFlightByPath = <String, Future<void>>{};

/// Writes text content atomically by serializing per-path writes in-process,
/// writing to a unique sibling `.tmp` file first, and renaming into place so
/// concurrent callers or crashes never collide or leave half-written JSON.
Future<void> writeFileAtomic(String targetPath, String content) {
  final lockKey = p.normalize(targetPath).toLowerCase();
  final previous = _inFlightByPath[lockKey] ?? Future<void>.value();
  late final Future<void> current;
  current = previous.catchError((_) {}).then(
        (_) => _writeFileAtomicInternal(targetPath, content),
      );
  _inFlightByPath[lockKey] = current;
  current.whenComplete(() {
    if (identical(_inFlightByPath[lockKey], current)) {
      _inFlightByPath.remove(lockKey);
    }
  });
  return current;
}

Future<void> _writeFileAtomicInternal(String targetPath, String content) async {
  final targetFile = File(targetPath);
  await targetFile.parent.create(recursive: true);

  final token =
      '${pid}_${DateTime.now().microsecondsSinceEpoch}_${_atomicWriteSeq++}';
  final tmpFile = File('$targetPath.$token.tmp');
  try {
    await tmpFile.writeAsString(content, flush: true);

    if (Platform.isWindows && await targetFile.exists()) {
      // On Windows, renaming over an existing file can fail on some
      // filesystems unless the target is swapped via a unique backup file.
      final backupFile = File('$targetPath.$token.bak');
      await targetFile.rename(backupFile.path);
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
  } catch (_) {
    if (await tmpFile.exists()) {
      try {
        await tmpFile.delete();
      } catch (_) {}
    }
    rethrow;
  }
}
