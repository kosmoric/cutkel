import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../../domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import '../../domain/models/text_clip.dart';

/// Shared geometry/typography metrics for rendering a [TextClip] identically in
/// both the live Flutter preview widget and exported transparent PNG overlays.
abstract final class TextOverlayStyleHelper {
  static TextAlign toTextAlign(OverlayTextAlign align) => switch (align) {
        OverlayTextAlign.left => TextAlign.left,
        OverlayTextAlign.center => TextAlign.center,
        OverlayTextAlign.right => TextAlign.right,
      };

  static double fontSizeForHeight(TextClip clip, double canvasHeight) =>
      (clip.fontSizeRatio * canvasHeight).clamp(8.0, canvasHeight * 0.35);

  static EdgeInsets boxPaddingForFont(double fontSize) => EdgeInsets.symmetric(
        horizontal: fontSize * 0.42,
        vertical: fontSize * 0.22,
      );

  static double boxRadiusForFont(double fontSize) => fontSize * 0.18;
}

/// Rasterizes [TextClip] items into full-canvas transparent PNGs using Dart's
/// `Canvas` + `TextPainter` so FFmpeg's `overlay` filter produces 100%
/// pixel-identical WYSIWYG parity (safe with Unicode, emojis, RTL, quotes,
/// colons, `%`, and multi-line text).
class TextOverlayRasterizer {
  const TextOverlayRasterizer();

  Future<List<RasterizedTextOverlay>> rasterizeAll({
    required List<TextClip> clips,
    required int canvasWidth,
    required int canvasHeight,
    required String outputDir,
  }) async {
    if (clips.isEmpty) return const <RasterizedTextOverlay>[];
    await Directory(outputDir).create(recursive: true);

    final overlays = <RasterizedTextOverlay>[];
    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      if (clip.text.trim().isEmpty) continue;
      final outPath = p.join(outputDir, 'text_overlay_$i.png');
      await _renderClipToPng(
        clip: clip,
        canvasWidth: canvasWidth,
        canvasHeight: canvasHeight,
        outputPath: outPath,
      );
      overlays.add(RasterizedTextOverlay(clip: clip, pngPath: outPath));
    }
    return overlays;
  }

  Future<void> _renderClipToPng({
    required TextClip clip,
    required int canvasWidth,
    required int canvasHeight,
    required String outputPath,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      Rect.fromLTWH(0, 0, canvasWidth.toDouble(), canvasHeight.toDouble()),
    );

    final fontSize =
        TextOverlayStyleHelper.fontSizeForHeight(clip, canvasHeight.toDouble());
    final padding = TextOverlayStyleHelper.boxPaddingForFont(fontSize);
    final maxTextWidth = (canvasWidth * 0.88) - padding.horizontal;

    final painter = TextPainter(
      text: TextSpan(
        text: clip.text,
        style: TextStyle(
          fontFamily: 'Inter',
          fontSize: fontSize,
          fontWeight: clip.bold ? FontWeight.w700 : FontWeight.w500,
          color: Color(clip.textColorArgb),
          height: 1.2,
          shadows: clip.hasBackgroundBox
              ? null
              : <Shadow>[
                  Shadow(
                    color: const Color(0xCC000000),
                    blurRadius: fontSize * 0.14,
                    offset: Offset(0, fontSize * 0.05),
                  ),
                ],
        ),
      ),
      textAlign: TextOverlayStyleHelper.toTextAlign(clip.alignment),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxTextWidth > 20 ? maxTextWidth : 20);

    final boxWidth = painter.width + padding.horizontal;
    final boxHeight = painter.height + padding.vertical;

    final centerX = clip.positionX * canvasWidth;
    final centerY = clip.positionY * canvasHeight;
    final left = (centerX - boxWidth / 2)
        .clamp(0.0, (canvasWidth - boxWidth).clamp(0.0, double.infinity));
    final top = (centerY - boxHeight / 2)
        .clamp(0.0, (canvasHeight - boxHeight).clamp(0.0, double.infinity));

    if (clip.hasBackgroundBox) {
      final baseColor = Color(clip.boxColorArgb);
      final bgPaint = ui.Paint()
        ..color = baseColor.withValues(alpha: clip.boxOpacity.clamp(0.0, 1.0))
        ..style = ui.PaintingStyle.fill;
      final radius = TextOverlayStyleHelper.boxRadiusForFont(fontSize);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, boxWidth, boxHeight),
          Radius.circular(radius),
        ),
        bgPaint,
      );
    }

    painter.paint(canvas, Offset(left + padding.left, top + padding.top));

    final picture = recorder.endRecording();
    final image = await picture.toImage(canvasWidth, canvasHeight);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();

    if (byteData != null) {
      await File(outputPath)
          .writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    }
  }
}
