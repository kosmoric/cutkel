/// Background fill mode shown behind clips that do not fill the project
/// aspect ratio.
enum CanvasBackgroundMode {
  solidBlack(label: 'Black'),
  solidWhite(label: 'White'),
  blurredVideo(label: 'Blur');

  const CanvasBackgroundMode({required this.label});

  final String label;

  static CanvasBackgroundMode fromName(String? value) {
    for (final mode in values) {
      if (mode.name == value) return mode;
    }
    return CanvasBackgroundMode.solidBlack;
  }
}
