enum MediaAssetType {
  video,
  image,
  audio;

  static MediaAssetType fromName(String? value) {
    for (final t in values) {
      if (t.name == value) return t;
    }
    return MediaAssetType.video;
  }
}

/// Immutable source media metadata imported from the user's local device.
class MediaAsset {
  const MediaAsset({
    required this.id,
    required this.type,
    required this.path,
    required this.displayName,
    required this.durationMs,
    this.width,
    this.height,
    this.fps,
    this.hasAudio = false,
    this.fileSizeBytes = 0,
    this.modifiedAtMs = 0,
    this.isMissing = false,
  });

  final String id;
  final MediaAssetType type;
  final String path;
  final String displayName;
  final int durationMs;
  final int? width;
  final int? height;
  final double? fps;
  final bool hasAudio;
  final int fileSizeBytes;
  final int modifiedAtMs;

  /// Transient runtime flag (not persisted) indicating the source file moved.
  final bool isMissing;

  bool get isVisual =>
      type == MediaAssetType.video || type == MediaAssetType.image;

  MediaAsset copyWith({
    String? id,
    MediaAssetType? type,
    String? path,
    String? displayName,
    int? durationMs,
    int? width,
    int? height,
    double? fps,
    bool? hasAudio,
    int? fileSizeBytes,
    int? modifiedAtMs,
    bool? isMissing,
  }) {
    return MediaAsset(
      id: id ?? this.id,
      type: type ?? this.type,
      path: path ?? this.path,
      displayName: displayName ?? this.displayName,
      durationMs: durationMs ?? this.durationMs,
      width: width ?? this.width,
      height: height ?? this.height,
      fps: fps ?? this.fps,
      hasAudio: hasAudio ?? this.hasAudio,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      modifiedAtMs: modifiedAtMs ?? this.modifiedAtMs,
      isMissing: isMissing ?? this.isMissing,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'type': type.name,
        'path': path,
        'displayName': displayName,
        'durationMs': durationMs,
        'width': width,
        'height': height,
        'fps': fps,
        'hasAudio': hasAudio,
        'fileSizeBytes': fileSizeBytes,
        'modifiedAtMs': modifiedAtMs,
      };

  factory MediaAsset.fromJson(Map<String, dynamic> json) => MediaAsset(
        id: json['id'] as String,
        type: MediaAssetType.fromName(json['type'] as String?),
        path: json['path'] as String,
        displayName: json['displayName'] as String? ?? 'Media',
        durationMs: (json['durationMs'] as num?)?.round() ?? 0,
        width: (json['width'] as num?)?.round(),
        height: (json['height'] as num?)?.round(),
        fps: (json['fps'] as num?)?.toDouble(),
        hasAudio: json['hasAudio'] as bool? ?? false,
        fileSizeBytes: (json['fileSizeBytes'] as num?)?.round() ?? 0,
        modifiedAtMs: (json['modifiedAtMs'] as num?)?.round() ?? 0,
      );
}
