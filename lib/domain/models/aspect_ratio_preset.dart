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

  /// Returns exact export dimensions for a target height tier (`720` or `1080`).
  ({int width, int height}) exportDimensions(int shortSideOrTier) {
    final is1080 = shortSideOrTier >= 1080;
    return switch (this) {
      AspectRatioPreset.landscape16x9 =>
        is1080 ? (width: 1920, height: 1080) : (width: 1280, height: 720),
      AspectRatioPreset.portrait9x16 =>
        is1080 ? (width: 1080, height: 1920) : (width: 720, height: 1280),
      AspectRatioPreset.square1x1 =>
        is1080 ? (width: 1080, height: 1080) : (width: 720, height: 720),
    };
  }
}
