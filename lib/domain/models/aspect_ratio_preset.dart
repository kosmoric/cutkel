/// Target output/canvas aspect ratio presets for Cutkel projects,
/// including a flexible [custom] ratio mode (`W : H`).
enum AspectRatioPreset {
  landscape16x9(
    id: '16:9',
    label: '16:9',
    description: 'Landscape',
    widthRatio: 16,
    heightRatio: 9,
  ),
  portrait9x16(
    id: '9:16',
    label: '9:16',
    description: 'Vertical',
    widthRatio: 9,
    heightRatio: 16,
  ),
  square1x1(
    id: '1:1',
    label: '1:1',
    description: 'Square',
    widthRatio: 1,
    heightRatio: 1,
  ),
  portrait4x5(
    id: '4:5',
    label: '4:5',
    description: 'Social',
    widthRatio: 4,
    heightRatio: 5,
  ),
  classic4x3(
    id: '4:3',
    label: '4:3',
    description: 'Classic',
    widthRatio: 4,
    heightRatio: 3,
  ),
  cinema21x9(
    id: '21:9',
    label: '21:9',
    description: 'Cinema',
    widthRatio: 21,
    heightRatio: 9,
  ),
  custom(
    id: 'custom',
    label: 'Custom',
    description: 'Any W:H',
    widthRatio: 16,
    heightRatio: 9,
  );

  const AspectRatioPreset({
    required this.id,
    required this.label,
    required this.description,
    required this.widthRatio,
    required this.heightRatio,
  });

  final String id;
  final String label;
  final String description;
  final int widthRatio;
  final int heightRatio;

  double get ratio => widthRatio / heightRatio;

  /// Effective ratio honoring custom width/height when `this == custom`.
  double resolveRatio({int? customWidth, int? customHeight}) {
    if (this != AspectRatioPreset.custom) return ratio;
    final w = (customWidth ?? widthRatio).clamp(1, 10000);
    final h = (customHeight ?? heightRatio).clamp(1, 10000);
    return (w / h).clamp(0.2, 5.0);
  }

  /// Display badge label (e.g. `16:9`, `4:5`, or `3:2` for custom).
  String resolveLabel({int? customWidth, int? customHeight}) {
    if (this != AspectRatioPreset.custom) return label;
    final w = (customWidth ?? widthRatio).clamp(1, 10000);
    final h = (customHeight ?? heightRatio).clamp(1, 10000);
    final g = _gcd(w, h);
    final sw = w ~/ g;
    final sh = h ~/ g;
    if (sw <= 99 && sh <= 99) return '$sw:$sh';
    return '$w×$h';
  }

  static AspectRatioPreset fromId(String? id) {
    for (final preset in values) {
      if (preset.id == id) return preset;
    }
    return AspectRatioPreset.landscape16x9;
  }

  /// Returns exact even export dimensions for a target short-side tier
  /// (`720`, `1080`, `1440` / 2K, or `2160` / 4K).
  ({int width, int height}) exportDimensions(
    int shortSideOrTier, {
    int? customWidth,
    int? customHeight,
  }) {
    final tier = shortSideOrTier >= 2160
        ? 2160
        : (shortSideOrTier >= 1440
            ? 1440
            : (shortSideOrTier >= 1080 ? 1080 : 720));

    final r = resolveRatio(
      customWidth: customWidth,
      customHeight: customHeight,
    );

    if ((r - 1.0).abs() < 0.001) {
      return (width: tier, height: tier);
    }

    int roundEven(double v) => ((v / 2.0).round() * 2).clamp(160, 7680);
    if (r > 1.0) {
      return (width: roundEven(tier * r), height: tier);
    }
    return (width: tier, height: roundEven(tier / r));
  }

  static int _gcd(int a, int b) {
    var x = a.abs();
    var y = b.abs();
    while (y != 0) {
      final t = y;
      y = x % y;
      x = t;
    }
    return x == 0 ? 1 : x;
  }
}
