import '../../core/constants/editor_constants.dart';
import 'text_clip.dart';

/// Manual `.srt` subtitle entry positioned on the Subtitle track (zero AI).
class SubtitleEntry {
  const SubtitleEntry({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  final String id;
  final int startMs;
  final int endMs;
  final String text;

  int get durationMs => endMs > startMs ? endMs - startMs : 0;

  SubtitleEntry copyWith({
    String? id,
    int? startMs,
    int? endMs,
    String? text,
  }) {
    final s = (startMs ?? this.startMs) < 0 ? 0 : (startMs ?? this.startMs);
    final e = (endMs ?? this.endMs) < s + EditorConstants.minClipDurationMs
        ? s + EditorConstants.minClipDurationMs
        : (endMs ?? this.endMs);
    return SubtitleEntry(
      id: id ?? this.id,
      startMs: s,
      endMs: e,
      text: text ?? this.text,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'startMs': startMs,
        'endMs': endMs,
        'text': text,
      };

  factory SubtitleEntry.fromJson(Map<String, dynamic> json) {
    final start = (json['startMs'] as num?)?.round() ?? 0;
    final end = (json['endMs'] as num?)?.round() ?? (start + 2000);
    return SubtitleEntry(
      id: json['id'] as String,
      startMs: start < 0 ? 0 : start,
      endMs: end > start ? end : start + EditorConstants.minClipDurationMs,
      text: json['text'] as String? ?? '',
    );
  }
}

/// Global styling shared across every entry in the Subtitle track.
class SubtitleStyle {
  const SubtitleStyle({
    this.fontFamily = 'Inter',
    this.fontSizeRatio = 0.048,
    this.textColorArgb = 0xFFFFFFFF,
    this.hasBackgroundBox = true,
    this.boxColorArgb = 0xFF09090B,
    this.boxOpacity = 0.78,
    this.strokeColorArgb = 0xFF000000,
    this.strokeWidthRatio = 0.0,
    this.hasShadow = true,
    this.positionY = 0.88,
    this.bold = true,
    this.isRtl,
    this.lineSpacing = 1.25,
    this.letterSpacing = 0.0,
  });

  final String fontFamily;
  final double fontSizeRatio;
  final int textColorArgb;
  final bool hasBackgroundBox;
  final int boxColorArgb;
  final double boxOpacity;
  final int strokeColorArgb;
  final double strokeWidthRatio;
  final bool hasShadow;
  final double positionY;
  final bool bold;

  /// `null` = auto-detect RTL/LTR from text (supports Kurdish Sorani, Arabic, Persian).
  final bool? isRtl;
  final double lineSpacing;
  final double letterSpacing;

  static const SubtitleStyle defaults = SubtitleStyle();

  /// Converts a subtitle entry into an equivalent [TextClip] so preview &
  /// FFmpeg PNG rasterization reuse the exact same HarfBuzz/RTL renderer.
  TextClip toTextClip(SubtitleEntry entry) => TextClip(
        id: 'sub_${entry.id}',
        timelineStartMs: entry.startMs,
        durationMs: entry.durationMs,
        text: entry.text,
        fontFamily: fontFamily,
        fontSizeRatio: fontSizeRatio,
        textColorArgb: textColorArgb,
        hasBackgroundBox: hasBackgroundBox,
        boxColorArgb: boxColorArgb,
        boxOpacity: boxOpacity,
        strokeColorArgb: strokeColorArgb,
        strokeWidthRatio: strokeWidthRatio,
        hasShadow: hasShadow,
        positionX: 0.5,
        positionY: positionY,
        alignment: OverlayTextAlign.center,
        bold: bold,
        isRtl: isRtl,
        lineSpacing: lineSpacing,
        letterSpacing: letterSpacing,
      );

  SubtitleStyle copyWith({
    String? fontFamily,
    double? fontSizeRatio,
    int? textColorArgb,
    bool? hasBackgroundBox,
    int? boxColorArgb,
    double? boxOpacity,
    int? strokeColorArgb,
    double? strokeWidthRatio,
    bool? hasShadow,
    double? positionY,
    bool? bold,
    bool? isRtl,
    bool clearIsRtl = false,
    double? lineSpacing,
    double? letterSpacing,
  }) {
    return SubtitleStyle(
      fontFamily: fontFamily ?? this.fontFamily,
      fontSizeRatio: (fontSizeRatio ?? this.fontSizeRatio).clamp(0.025, 0.14),
      textColorArgb: textColorArgb ?? this.textColorArgb,
      hasBackgroundBox: hasBackgroundBox ?? this.hasBackgroundBox,
      boxColorArgb: boxColorArgb ?? this.boxColorArgb,
      boxOpacity: (boxOpacity ?? this.boxOpacity).clamp(0.0, 1.0),
      strokeColorArgb: strokeColorArgb ?? this.strokeColorArgb,
      strokeWidthRatio:
          (strokeWidthRatio ?? this.strokeWidthRatio).clamp(0.0, 0.15),
      hasShadow: hasShadow ?? this.hasShadow,
      positionY: (positionY ?? this.positionY).clamp(0.08, 0.94),
      bold: bold ?? this.bold,
      isRtl: clearIsRtl ? null : (isRtl ?? this.isRtl),
      lineSpacing: (lineSpacing ?? this.lineSpacing).clamp(0.8, 2.5),
      letterSpacing: (letterSpacing ?? this.letterSpacing).clamp(-2.0, 12.0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fontFamily': fontFamily,
        'fontSizeRatio': fontSizeRatio,
        'textColorArgb': textColorArgb,
        'hasBackgroundBox': hasBackgroundBox,
        'boxColorArgb': boxColorArgb,
        'boxOpacity': boxOpacity,
        'strokeColorArgb': strokeColorArgb,
        'strokeWidthRatio': strokeWidthRatio,
        'hasShadow': hasShadow,
        'positionY': positionY,
        'bold': bold,
        'isRtl': isRtl,
        'lineSpacing': lineSpacing,
        'letterSpacing': letterSpacing,
      };

  factory SubtitleStyle.fromJson(Map<String, dynamic>? json) {
    if (json == null) return defaults;
    return SubtitleStyle(
      fontFamily: json['fontFamily'] as String? ?? 'Inter',
      fontSizeRatio:
          ((json['fontSizeRatio'] as num?)?.toDouble() ?? 0.048).clamp(0.025, 0.14),
      textColorArgb: (json['textColorArgb'] as num?)?.round() ?? 0xFFFFFFFF,
      hasBackgroundBox: json['hasBackgroundBox'] as bool? ?? true,
      boxColorArgb: (json['boxColorArgb'] as num?)?.round() ?? 0xFF09090B,
      boxOpacity:
          ((json['boxOpacity'] as num?)?.toDouble() ?? 0.78).clamp(0.0, 1.0),
      strokeColorArgb: (json['strokeColorArgb'] as num?)?.round() ?? 0xFF000000,
      strokeWidthRatio: ((json['strokeWidthRatio'] as num?)?.toDouble() ?? 0.0)
          .clamp(0.0, 0.15),
      hasShadow: json['hasShadow'] as bool? ?? true,
      positionY:
          ((json['positionY'] as num?)?.toDouble() ?? 0.88).clamp(0.08, 0.94),
      bold: json['bold'] as bool? ?? true,
      isRtl: json['isRtl'] as bool?,
      lineSpacing:
          ((json['lineSpacing'] as num?)?.toDouble() ?? 1.25).clamp(0.8, 2.5),
      letterSpacing: ((json['letterSpacing'] as num?)?.toDouble() ?? 0.0)
          .clamp(-2.0, 12.0),
    );
  }
}
