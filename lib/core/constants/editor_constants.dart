/// Global constants and bounds for Cutkel Phase 1 (MVP).
abstract final class EditorConstants {
  static const String appName = 'Cutkel';
  static const String appVersion = '1.2.4';
  static const int projectSchemaVersion = 2;

  // Clip duration bounds (milliseconds).
  static const int minClipDurationMs = 100;
  static const int defaultImageDurationMs = 5000;
  static const int defaultTextDurationMs = 4000;
  static const int maxImageDurationMs = 3600000; // 1 hour

  // Speed bounds (0.25x to 4.0x).
  static const double minSpeed = 0.25;
  static const double maxSpeed = 4.0;
  static const double defaultSpeed = 1.0;
  static const List<double> speedPresets = <double>[
    0.25,
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    2.0,
    3.0,
    4.0,
  ];

  // Volume bounds (0% to 200%).
  static const double minVolume = 0.0;
  static const double maxVolume = 2.0;
  static const double defaultVolume = 1.0;

  // Text overlay bounds (normalized font size relative to canvas height).
  static const double minFontSizeRatio = 0.02;
  static const double maxFontSizeRatio = 0.22;
  static const double defaultFontSizeRatio = 0.065;

  // Timeline viewport zoom bounds (pixels per second).
  static const double minPixelsPerSecond = 8.0;
  static const double maxPixelsPerSecond = 320.0;
  static const double defaultPixelsPerSecond = 64.0;

  // Snapping threshold in logical pixels on screen.
  static const double snapThresholdPx = 10.0;

  // Undo/redo history cap.
  static const int maxUndoStates = 50;

  // Supported file extensions for local media import.
  static const List<String> videoExtensions = <String>[
    'mp4',
    'mov',
    'mkv',
    'webm',
    'avi',
    'm4v',
    'wmv',
    'flv',
    'ts',
  ];

  static const List<String> imageExtensions = <String>[
    'png',
    'jpg',
    'jpeg',
    'webp',
    'bmp',
  ];

  static const List<String> audioExtensions = <String>[
    'mp3',
    'wav',
    'm4a',
    'aac',
    'flac',
    'ogg',
    'opus',
  ];

  static const List<String> allSupportedExtensions = <String>[
    ...videoExtensions,
    ...imageExtensions,
    ...audioExtensions,
  ];

  // Curated offline monochrome text color swatches (ARGB integers).
  static const List<int> textColorSwatches = <int>[
    0xFFFFFFFF, // Pure white
    0xFFE4E4E7, // Zinc 200
    0xFFA1A1AA, // Zinc 400
    0xFF71717A, // Zinc 500
    0xFF3F3F46, // Zinc 700
    0xFF18181B, // Zinc 900
    0xFF09090B, // Matte black
  ];

  // Curated offline monochrome background box color swatches (ARGB integers).
  static const List<int> boxColorSwatches = <int>[
    0xFF09090B, // Matte black
    0xFF111113, // Surface dark
    0xFF1C1C1F, // Elevated dark
    0xFF27272A, // Hairline gray
    0xFF52525B, // Mid gray
    0xFFA1A1AA, // Soft gray
    0xFFFFFFFF, // Pure white
  ];

  // Storage directory name inside the user's documents directory.
  static const String projectsFolderName = 'CutkelProjects';
  static const String settingsFileName = 'settings.json';
  static const String projectJsonFileName = 'project.json';
}
