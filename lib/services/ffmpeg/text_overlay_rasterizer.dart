import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../../domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import '../../domain/models/media_asset.dart';
import '../../domain/models/overlay_clip.dart';
import '../../domain/models/subtitle_entry.dart';
import '../../domain/models/text_clip.dart';

/// Shared geometry/typography metrics for rendering [TextClip] and
/// [SubtitleEntry] overlays identically in both live preview (Flutter HarfBuzz)
/// and exported transparent PNG overlays.
///
/// Supports full bidirectional & RTL shaping (Kurdish Sorani, Arabic, Persian,
/// mixed RTL/LTR), custom `.ttf`/`.otf` font families, outline/stroke,
/// line spacing, letter spacing, background box, and drop shadow.
abstract final class TextOverlayStyleHelper {
  static TextAlign toTextAlign(OverlayTextAlign align) => switch (align) {
        OverlayTextAlign.left => TextAlign.left,
        OverlayTextAlign.center => TextAlign.center,
        OverlayTextAlign.right => TextAlign.right,
      };

  static TextDirection toTextDirection(TextClip clip) =>
      clip.effectiveIsRtl ? TextDirection.rtl : TextDirection.ltr;

  static double fontSizeForHeight(TextClip clip, double canvasHeight) =>
      (clip.fontSizeRatio * canvasHeight).clamp(8.0, canvasHeight * 0.35);

  static EdgeInsets boxPaddingForFont(double fontSize) => EdgeInsets.symmetric(
        horizontal: fontSize * 0.42,
        vertical: fontSize * 0.22,
      );

  static double boxRadiusForFont(double fontSize) => fontSize * 0.18;

  static double strokeWidthForFont(TextClip clip, double fontSize) =>
      clip.strokeWidthRatio <= 0.001
          ? 0.0
          : (clip.strokeWidthRatio * fontSize).clamp(0.5, fontSize * 0.22);

  static List<Shadow>? shadowsFor(TextClip clip, double fontSize) {
    if (!clip.hasShadow || clip.shadowOpacity <= 0.01) return null;
    return <Shadow>[
      Shadow(
        color: Color(0xFF000000).withValues(alpha: clip.shadowOpacity),
        blurRadius: fontSize * 0.14,
        offset: Offset(0, fontSize * 0.055),
      ),
    ];
  }

  static TextStyle buildFillStyle(TextClip clip, double fontSize) => TextStyle(
        fontFamily: clip.fontFamily,
        fontSize: fontSize,
        fontWeight: clip.bold ? FontWeight.w700 : FontWeight.w500,
        color: Color(clip.textColorArgb),
        height: clip.lineSpacing,
        letterSpacing: clip.letterSpacing,
        shadows: clip.hasBackgroundBox ? null : shadowsFor(clip, fontSize),
      );

  static TextStyle buildStrokeStyle(TextClip clip, double fontSize) =>
      TextStyle(
        fontFamily: clip.fontFamily,
        fontSize: fontSize,
        fontWeight: clip.bold ? FontWeight.w700 : FontWeight.w500,
        height: clip.lineSpacing,
        letterSpacing: clip.letterSpacing,
        foreground: ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = strokeWidthForFont(clip, fontSize)
          ..strokeJoin = ui.StrokeJoin.round
          ..color = Color(clip.strokeColorArgb),
      );
}

/// Rasterizes styled [TextClip] and `.srt` [SubtitleEntry] layers into
/// high-resolution transparent PNGs using Flutter's native HarfBuzz shaping
/// engine — guaranteeing 100% pixel-identical Kurdish Sorani / Arabic / Persian
/// RTL rendering without raw FFmpeg `drawtext`.
class TextOverlayRasterizer {
  const TextOverlayRasterizer();

  Future<List<RasterizedTextOverlay>> rasterizeAll({
    required List<TextClip> clips,
    List<SubtitleEntry> subtitles = const <SubtitleEntry>[],
    SubtitleStyle subtitleStyle = SubtitleStyle.defaults,
    required int canvasWidth,
    required int canvasHeight,
    required String outputDir,
  }) async {
    final allClips = <TextClip>[
      ...clips,
      ...subtitles.map(subtitleStyle.toTextClip),
    ];
    if (allClips.isEmpty) return const <RasterizedTextOverlay>[];
    await Directory(outputDir).create(recursive: true);

    final overlays = <RasterizedTextOverlay>[];
    for (var i = 0; i < allClips.length; i++) {
      final clip = allClips[i];
      if (clip.text.trim().isEmpty) continue;
      final outPath = p.join(outputDir, 'text_overlay_$i.png');
      final isAnimated = clip.needsAnimatedExport;
      await _renderClipToPng(
        clip: clip,
        canvasWidth: canvasWidth,
        canvasHeight: canvasHeight,
        tightBox: isAnimated,
        outputPath: outPath,
      );
      overlays.add(
        RasterizedTextOverlay(
          clip: clip,
          pngPath: outPath,
          isTightBox: isAnimated,
        ),
      );
    }
    return overlays;
  }

  Future<void> _renderClipToPng({
    required TextClip clip,
    required int canvasWidth,
    required int canvasHeight,
    required bool tightBox,
    required String outputPath,
  }) async {
    final fontSize =
        TextOverlayStyleHelper.fontSizeForHeight(clip, canvasHeight.toDouble());
    final padding = TextOverlayStyleHelper.boxPaddingForFont(fontSize);
    final strokeW = TextOverlayStyleHelper.strokeWidthForFont(clip, fontSize);
    final maxTextWidth = (canvasWidth * 0.88) - padding.horizontal;
    final direction = TextOverlayStyleHelper.toTextDirection(clip);
    final align = TextOverlayStyleHelper.toTextAlign(clip.alignment);

    final fillPainter = TextPainter(
      text: TextSpan(
        text: clip.text,
        style: TextOverlayStyleHelper.buildFillStyle(clip, fontSize),
      ),
      textAlign: align,
      textDirection: direction,
    )..layout(maxWidth: maxTextWidth > 20 ? maxTextWidth : 20);

    TextPainter? strokePainter;
    if (strokeW > 0.01) {
      strokePainter = TextPainter(
        text: TextSpan(
          text: clip.text,
          style: TextOverlayStyleHelper.buildStrokeStyle(clip, fontSize),
        ),
        textAlign: align,
        textDirection: direction,
      )..layout(maxWidth: maxTextWidth > 20 ? maxTextWidth : 20);
    }

    final boxWidth = fillPainter.width + padding.horizontal + strokeW;
    final boxHeight = fillPainter.height + padding.vertical + strokeW;

    final hasAnimatedRotation = clip.rotationDeg.abs() > 0.01 ||
        clip.keyframes.any((k) => k.rotationDeg.abs() > 0.01);
    final diagSize =
        math.sqrt((boxWidth * boxWidth) + (boxHeight * boxHeight)) + 16;

    final outW = tightBox
        ? (((hasAnimatedRotation ? diagSize : (boxWidth + 12)) / 2).ceil() * 2)
            .clamp(16, math.max(canvasWidth, canvasHeight) * 2)
        : canvasWidth;
    final outH = tightBox
        ? (((hasAnimatedRotation ? diagSize : (boxHeight + 12)) / 2).ceil() * 2)
            .clamp(16, math.max(canvasWidth, canvasHeight) * 2)
        : canvasHeight;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
    );

    final left = tightBox
        ? (outW - boxWidth) / 2
        : ((clip.positionX * canvasWidth) - boxWidth / 2)
            .clamp(0.0, (canvasWidth - boxWidth).clamp(0.0, double.infinity));
    final top = tightBox
        ? (outH - boxHeight) / 2
        : ((clip.positionY * canvasHeight) - boxHeight / 2)
            .clamp(0.0, (canvasHeight - boxHeight).clamp(0.0, double.infinity));

    final shouldRotateCanvas = !tightBox && clip.rotationDeg.abs() > 0.01;
    if (shouldRotateCanvas) {
      final cx = left + boxWidth / 2;
      final cy = top + boxHeight / 2;
      canvas.save();
      canvas.translate(cx, cy);
      canvas.rotate(clip.rotationDeg * math.pi / 180.0);
      canvas.translate(-cx, -cy);
    }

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

    final textOffset = Offset(
      left + padding.left + strokeW / 2,
      top + padding.top + strokeW / 2,
    );
    strokePainter?.paint(canvas, textOffset);
    fillPainter.paint(canvas, textOffset);

    if (shouldRotateCanvas) {
      canvas.restore();
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(outW, outH);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();

    if (byteData != null) {
      await File(outputPath)
          .writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    }
  }

  /// Rasterizes fast anti-aliased white-on-black rounded-rectangle / circle
  /// alpha mask PNGs for any [OverlayClip] with `cornerRadiusRatio > 0`,
  /// allowing FFmpeg `alphamerge` export at full real-time speed without `geq`.
  Future<List<RasterizedOverlayMask>> rasterizeOverlayMasks({
    required List<OverlayClip> overlays,
    required MediaAsset? Function(String assetId) assetResolver,
    required int canvasWidth,
    required String outputDir,
  }) async {
    final masked = overlays.where((o) => o.hasCornerMask).toList();
    if (masked.isEmpty) return const <RasterizedOverlayMask>[];
    await Directory(outputDir).create(recursive: true);

    final results = <RasterizedOverlayMask>[];
    for (var i = 0; i < masked.length; i++) {
      final clip = masked[i];
      final asset = assetResolver(clip.assetId);
      final baseW = (((canvasWidth * clip.scale) / 2).round() * 2).clamp(16, 4096);
      final rawW = (asset?.width != null && asset!.width! > 0)
          ? asset.width!.toDouble()
          : 16.0;
      final rawH = (asset?.height != null && asset!.height! > 0)
          ? asset.height!.toDouble()
          : 9.0;
      final aspect = clip.transform.postTransformAspectRatio(rawW, rawH);
      final baseH = (((baseW / aspect) / 2).round() * 2).clamp(16, 4096);
      final outPath = p.join(outputDir, 'overlay_mask_$i.png');
      await renderRoundedMaskPng(
        width: baseW,
        height: baseH,
        cornerRadiusRatio: clip.cornerRadiusRatio,
        outputPath: outPath,
      );
      results.add(
        RasterizedOverlayMask(
          overlayClipId: clip.id,
          pngPath: outPath,
        ),
      );
    }
    return results;
  }

  /// Renders a monochrome white-on-black anti-aliased rounded-rect or full
  /// circle/oval alpha mask PNG of exact pixel size `[width] x [height]`.
  Future<void> renderRoundedMaskPng({
    required int width,
    required int height,
    required double cornerRadiusRatio,
    required String outputPath,
  }) async {
    final w = width.clamp(16, 4096);
    final h = height.clamp(16, 4096);
    final ratio = cornerRadiusRatio.clamp(0.0, 0.5);
    final radius = math.min(w, h) * ratio;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = const Color(0xFF000000),
    );
    final maskPaint = ui.Paint()
      ..color = const Color(0xFFFFFFFF)
      ..isAntiAlias = true;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Radius.circular(radius),
      ),
      maskPaint,
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();

    if (byteData != null) {
      await File(outputPath)
          .writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    }
  }
}
