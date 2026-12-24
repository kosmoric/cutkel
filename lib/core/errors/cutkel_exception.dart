/// Error categories surfaced within Cutkel (100% local, zero telemetry).
enum CutkelErrorCode {
  ffmpegNotFound,
  ffmpegFailed,
  ffmpegCancelled,
  mediaProbeFailed,
  mediaMissing,
  unsupportedMedia,
  storageReadFailed,
  storageWriteFailed,
  projectNotFound,
  invalidProjectData,
  exportInvalidTimeline,
  previewFailed,
}

class CutkelException implements Exception {
  const CutkelException(
    this.code,
    this.message, {
    this.details,
  });

  final CutkelErrorCode code;
  final String message;
  final String? details;

  @override
  String toString() {
    if (details == null || details!.isEmpty) {
      return 'CutkelException(${code.name}): $message';
    }
    return 'CutkelException(${code.name}): $message — $details';
  }
}
