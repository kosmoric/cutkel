import '../../core/constants/editor_constants.dart';

enum OverlayTextAlign {
  left,
  center,
  right;

  static OverlayTextAlign fromName(String? value) {
    for (final align in values) {
      if (align.name == value) return align;
    }
    return OverlayTextAlign.center;
  }
}

/// Overlay text clip placed freely on the Text track.
///
/// Font size and position are normalized to canvas dimensions (`0..1`),
/// guaranteeing WYSIWYG parity across preview, 720p, and 1080p exports.
class TextClip {
  const TextClip({
    required this.id,
    required this.timelineStartMs,
    required this.durationMs,
    required this.text,
    this.fontSizeRatio = EditorConstants.defaultFontSizeRatio,
    this.textColorArgb = 0xFFFFFFFF,
    this.hasBackgroundBox = true,
    this.boxColorArgb = 0xFF09090B,
    this.boxOpacity = 0.72,
    this.positionX = 0.5,
    this.positionY = 0.82,
    this.alignment = OverlayTextAlign.center,
    this.bold = true,
  });

  final String id;
  final int timelineStartMs;
  final int durationMs;
  final String text;
  final double fontSizeRatio;
  final int textColorArgb;
  final bool hasBackgroundBox;
  final int boxColorArgb;
  final double boxOpacity;
  final double positionX;
  final double positionY;
  final OverlayTextAlign alignment;
  final bool bold;

  int get timelineEndMs => timelineStartMs + durationMs;

  TextClip copyWith({
    String? id,
    int? timelineStartMs,
    int? durationMs,
    String? text,
    double? fontSizeRatio,
    int? textColorArgb,
    bool? hasBackgroundBox,
    int? boxColorArgb,
    double? boxOpacity,
    double? positionX,
    double? positionY,
    OverlayTextAlign? alignment,
    bool? bold,
  }) {
    return TextClip(
      id: id ?? this.id,
      timelineStartMs: timelineStartMs ?? this.timelineStartMs,
      durationMs: durationMs ?? this.durationMs,
      text: text ?? this.text,
      fontSizeRatio: (fontSizeRatio ?? this.fontSizeRatio).clamp(
        EditorConstants.minFontSizeRatio,
        EditorConstants.maxFontSizeRatio,
      ),
      textColorArgb: textColorArgb ?? this.textColorArgb,
      hasBackgroundBox: hasBackgroundBox ?? this.hasBackgroundBox,
      boxColorArgb: boxColorArgb ?? this.boxColorArgb,
      boxOpacity: (boxOpacity ?? this.boxOpacity).clamp(0.0, 1.0),
      positionX: (positionX ?? this.positionX).clamp(0.05, 0.95),
      positionY: (positionY ?? this.positionY).clamp(0.05, 0.95),
      alignment: alignment ?? this.alignment,
      bold: bold ?? this.bold,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'timelineStartMs': timelineStartMs,
        'durationMs': durationMs,
        'text': text,
        'fontSizeRatio': fontSizeRatio,
        'textColorArgb': textColorArgb,
        'hasBackgroundBox': hasBackgroundBox,
        'boxColorArgb': boxColorArgb,
        'boxOpacity': boxOpacity,
        'positionX': positionX,
        'positionY': positionY,
        'alignment': alignment.name,
        'bold': bold,
      };

  factory TextClip.fromJson(Map<String, dynamic> json) => TextClip(
        id: json['id'] as String,
        timelineStartMs: (json['timelineStartMs'] as num?)?.round() ?? 0,
        durationMs: (json['durationMs'] as num?)?.round() ??
            EditorConstants.defaultTextDurationMs,
        text: json['text'] as String? ?? 'Text',
        fontSizeRatio: ((json['fontSizeRatio'] as num?)?.toDouble() ??
                EditorConstants.defaultFontSizeRatio)
            .clamp(
          EditorConstants.minFontSizeRatio,
          EditorConstants.maxFontSizeRatio,
        ),
        textColorArgb: (json['textColorArgb'] as num?)?.round() ?? 0xFFFFFFFF,
        hasBackgroundBox: json['hasBackgroundBox'] as bool? ?? true,
        boxColorArgb: (json['boxColorArgb'] as num?)?.round() ?? 0xFF09090B,
        boxOpacity:
            ((json['boxOpacity'] as num?)?.toDouble() ?? 0.72).clamp(0.0, 1.0),
        positionX:
            ((json['positionX'] as num?)?.toDouble() ?? 0.5).clamp(0.05, 0.95),
        positionY:
            ((json['positionY'] as num?)?.toDouble() ?? 0.82).clamp(0.05, 0.95),
        alignment: OverlayTextAlign.fromName(json['alignment'] as String?),
        bold: json['bold'] as bool? ?? true,
      );
}
