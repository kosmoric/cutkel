/// Target output/canvas aspect ratio presets for Cutkel projects.
enum AspectRatioPreset {
  landscape16x9(
    id: '16:9',
    label: '16:9',
    widthRatio: 16,
    heightRatio: 9,
  ),
  portrait9x16(
    id: '9:16',
    label: '9:16',
    widthRatio: 9,
    heightRatio: 16,
  ),
  square1x1(
    id: '1:1',
    label: '1:1',
    widthRatio: 1,
    heightRatio: 1,
  );

  const AspectRatioPreset({
    required this.id,
    required this.label,
    required this.widthRatio,
    required this.heightRatio,
  });

  final String id;
  final String label;
  final int widthRatio;
  final int heightRatio;

  double get ratio => widthRatio / heightRatio;

  static AspectRatioPreset fromId(String? id) {
    for (final preset in values) {
      if (preset.id == id) return preset;
    }
    return AspectRatioPreset.landscape16x9;
  }

  /// Returns exact export dimensions for a target short-side tier
  /// (`720`, `1080`, `1440` / 2K, or `2160` / 4K).
  ({int width, int height}) exportDimensions(int shortSideOrTier) {
    final tier = shortSideOrTier >= 2160
        ? 2160
        : (shortSideOrTier >= 1440
            ? 1440
            : (shortSideOrTier >= 1080 ? 1080 : 720));
    return switch (this) {
      AspectRatioPreset.landscape16x9 => switch (tier) {
          2160 => (width: 3840, height: 2160),
          1440 => (width: 2560, height: 1440),
          1080 => (width: 1920, height: 1080),
          _ => (width: 1280, height: 720),
        },
      AspectRatioPreset.portrait9x16 => switch (tier) {
          2160 => (width: 2160, height: 3840),
          1440 => (width: 1440, height: 2560),
          1080 => (width: 1080, height: 1920),
          _ => (width: 720, height: 1280),
        },
      AspectRatioPreset.square1x1 => (width: tier, height: tier),
    };
  }
}
