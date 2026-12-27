/// Crop ratio presets offered in the Clip Inspector.
enum CropRatioPreset {
  free(label: 'Free', ratio: null),
  r16x9(label: '16:9', ratio: 16 / 9),
  r9x16(label: '9:16', ratio: 9 / 16),
  r1x1(label: '1:1', ratio: 1.0),
  r4x3(label: '4:3', ratio: 4 / 3),
  r4x5(label: '4:5', ratio: 4 / 5);

  const CropRatioPreset({
    required this.label,
    required this.ratio,
  });

  final String label;
  final double? ratio;
}

/// Per-clip spatial crop, rotation, and flip transform applied identically in
/// real-time preview and FFmpeg export.
class ClipTransform {
  const ClipTransform({
    this.cropLeft = 0.0,
    this.cropTop = 0.0,
    this.cropRight = 0.0,
    this.cropBottom = 0.0,
    this.rotationSteps90 = 0,
    this.fineRotationDeg = 0.0,
    this.flipHorizontal = false,
    this.flipVertical = false,
  });

  static const ClipTransform none = ClipTransform();

  /// Normalized edge crop fractions (`0.0` to `0.45`).
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;

  /// Discrete lossless 90° clockwise rotation steps (`0..3`).
  final int rotationSteps90;

  /// Fine straightening angle in degrees (`-45.0..45.0`).
  final double fineRotationDeg;

  final bool flipHorizontal;
  final bool flipVertical;

  double get totalRotationDeg => (rotationSteps90 * 90.0) + fineRotationDeg;

  bool get hasCrop =>
      cropLeft > 0.001 ||
      cropTop > 0.001 ||
      cropRight > 0.001 ||
      cropBottom > 0.001;

  bool get isIdentity =>
      !hasCrop &&
      (rotationSteps90 % 4) == 0 &&
      fineRotationDeg.abs() < 0.05 &&
      !flipHorizontal &&
      !flipVertical;

  ClipTransform copyWith({
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    int? rotationSteps90,
    double? fineRotationDeg,
    bool? flipHorizontal,
    bool? flipVertical,
  }) {
    return ClipTransform(
      cropLeft: (cropLeft ?? this.cropLeft).clamp(0.0, 0.45),
      cropTop: (cropTop ?? this.cropTop).clamp(0.0, 0.45),
      cropRight: (cropRight ?? this.cropRight).clamp(0.0, 0.45),
      cropBottom: (cropBottom ?? this.cropBottom).clamp(0.0, 0.45),
      rotationSteps90: (rotationSteps90 ?? this.rotationSteps90) % 4,
      fineRotationDeg:
          (fineRotationDeg ?? this.fineRotationDeg).clamp(-45.0, 45.0),
      flipHorizontal: flipHorizontal ?? this.flipHorizontal,
      flipVertical: flipVertical ?? this.flipVertical,
    );
  }

  /// Computes centered crop fractions matching [targetRatio] given source size.
  ClipTransform withCropRatio({
    required double targetRatio,
    required double sourceWidth,
    required double sourceHeight,
  }) {
    if (sourceWidth <= 0 || sourceHeight <= 0 || targetRatio <= 0) return this;
    final srcRatio = sourceWidth / sourceHeight;
    if ((srcRatio - targetRatio).abs() < 0.01) {
      return copyWith(cropLeft: 0, cropTop: 0, cropRight: 0, cropBottom: 0);
    }
    if (srcRatio > targetRatio) {
      // Source is wider — trim left and right evenly.
      final keepFrac = targetRatio / srcRatio;
      final side = ((1.0 - keepFrac) / 2.0).clamp(0.0, 0.45);
      return copyWith(
        cropLeft: side,
        cropRight: side,
        cropTop: 0,
        cropBottom: 0,
      );
    } else {
      // Source is taller — trim top and bottom evenly.
      final keepFrac = srcRatio / targetRatio;
      final vert = ((1.0 - keepFrac) / 2.0).clamp(0.0, 0.45);
      return copyWith(
        cropLeft: 0,
        cropRight: 0,
        cropTop: vert,
        cropBottom: vert,
      );
    }
  }

  /// Returns the post-crop and post-90°-transpose aspect ratio (`width / height`)
  /// given original source pixel dimensions.
  double postTransformAspectRatio(double sourceWidth, double sourceHeight) {
    if (sourceWidth <= 0 || sourceHeight <= 0) return 16.0 / 9.0;
    final keepW = (1.0 - cropLeft - cropRight).clamp(0.1, 1.0);
    final keepH = (1.0 - cropTop - cropBottom).clamp(0.1, 1.0);
    final croppedW = sourceWidth * keepW;
    final croppedH = sourceHeight * keepH;
    final swapped = (rotationSteps90 % 2) == 1;
    final outW = swapped ? croppedH : croppedW;
    final outH = swapped ? croppedW : croppedH;
    return outH > 0 ? (outW / outH) : (16.0 / 9.0);
  }

  /// Rectangular spatial filters (`crop`, `hflip`, `vflip`, `transpose`) that
  /// run before color grading / corner masking so vignette and rounded masks
  /// align with the cropped & 90°-rotated rectangle without losing alpha.
  String toPreMaskFfmpegFilter() {
    if (isIdentity) return '';
    final filters = <String>[];

    if (hasCrop) {
      final keepW = (1.0 - cropLeft - cropRight).clamp(0.1, 1.0);
      final keepH = (1.0 - cropTop - cropBottom).clamp(0.1, 1.0);
      filters.add(
        'crop=iw*${_fmt(keepW)}:ih*${_fmt(keepH)}:iw*${_fmt(cropLeft)}:ih*${_fmt(cropTop)}',
      );
    }
    if (flipHorizontal) filters.add('hflip');
    if (flipVertical) filters.add('vflip');

    final steps = rotationSteps90 % 4;
    if (steps == 1) {
      filters.add('transpose=1');
    } else if (steps == 2) {
      filters.add('transpose=1,transpose=1');
    } else if (steps == 3) {
      filters.add('transpose=2');
    }

    return filters.join(',');
  }

  /// Fine straightening rotation (`-45°..+45°`) preserving transparent corners
  /// via `format=rgba` + `fillcolor=none`. Must run AFTER `vignette` and
  /// overlay corner masks so transparent corners are never stripped or blackened.
  String toFineRotationFfmpegFilter() {
    if (fineRotationDeg.abs() < 0.05) return '';
    final rad = fineRotationDeg * 3.141592653589793 / 180.0;
    return 'format=rgba,rotate=${_fmt(rad)}:ow=rotw(${_fmt(rad)}):oh=roth(${_fmt(rad)}):fillcolor=none';
  }

  /// Emits FFmpeg video filters for crop, flip, 90° transpose, and fine angle.
  String toFfmpegFilter() {
    if (isIdentity) return '';
    final pre = toPreMaskFfmpegFilter();
    final fine = toFineRotationFfmpegFilter();
    return <String>[
      if (pre.isNotEmpty) pre,
      if (fine.isNotEmpty) fine,
    ].join(',');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cropLeft': cropLeft,
        'cropTop': cropTop,
        'cropRight': cropRight,
        'cropBottom': cropBottom,
        'rotationSteps90': rotationSteps90,
        'fineRotationDeg': fineRotationDeg,
        'flipHorizontal': flipHorizontal,
        'flipVertical': flipVertical,
      };

  factory ClipTransform.fromJson(Map<String, dynamic>? json) {
    if (json == null) return none;
    return ClipTransform(
      cropLeft: ((json['cropLeft'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 0.45),
      cropTop: ((json['cropTop'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 0.45),
      cropRight:
          ((json['cropRight'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 0.45),
      cropBottom:
          ((json['cropBottom'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 0.45),
      rotationSteps90: ((json['rotationSteps90'] as num?)?.round() ?? 0) % 4,
      fineRotationDeg: ((json['fineRotationDeg'] as num?)?.toDouble() ?? 0.0)
          .clamp(-45.0, 45.0),
      flipHorizontal: json['flipHorizontal'] as bool? ?? false,
      flipVertical: json['flipVertical'] as bool? ?? false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ClipTransform &&
      other.cropLeft == cropLeft &&
      other.cropTop == cropTop &&
      other.cropRight == cropRight &&
      other.cropBottom == cropBottom &&
      other.rotationSteps90 == rotationSteps90 &&
      other.fineRotationDeg == fineRotationDeg &&
      other.flipHorizontal == flipHorizontal &&
      other.flipVertical == flipVertical;

  @override
  int get hashCode => Object.hash(
        cropLeft,
        cropTop,
        cropRight,
        cropBottom,
        rotationSteps90,
        fineRotationDeg,
        flipHorizontal,
        flipVertical,
      );

  static String _fmt(double v) {
    final s = v.toStringAsFixed(4);
    return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
}
