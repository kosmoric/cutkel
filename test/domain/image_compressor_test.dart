import 'dart:io';
import 'dart:typed_data';

import 'package:cutkel/core/logging/local_logger.dart';
import 'package:cutkel/features/tools/media_tools_logic.dart';
import 'package:cutkel/features/tools/media_tools_service.dart';
import 'package:cutkel/services/ffmpeg/cli_ffmpeg_executor.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_locator.dart';
import 'package:cutkel/services/ffmpeg/text_overlay_rasterizer.dart';
import 'package:cutkel/services/media_import/media_picker_service.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Image Compressor & Android Save Safeguards (Unit)', () {
    test('buildImageCompressArgs emits safe mapping, even Lanczos scale, and full-range JPEG flags',
        () {
      final jpgBalanced = MediaToolsLogic.buildImageCompressArgs(
        inputPath: '/tmp/photo.jpg',
        format: ImageOutputFormat.jpg,
        qualityPercent: ImageCompressionTier.balanced.jpgQuality,
        maxLongEdgePx: ImageCompressionTier.balanced.maxLongEdgePx,
      );
      expect(jpgBalanced, containsAllInOrder(<String>['-i', '/tmp/photo.jpg']));
      expect(jpgBalanced, containsAllInOrder(<String>['-map', '0:v:0']));
      expect(jpgBalanced, containsAllInOrder(<String>['-frames:v', '1']));
      expect(jpgBalanced, containsAllInOrder(<String>['-update', '1']));
      expect(jpgBalanced, containsAllInOrder(<String>['-map_metadata', '-1']));
      expect(jpgBalanced, containsAllInOrder(<String>['-threads', '1']));
      expect(jpgBalanced, containsAllInOrder(<String>['-c:v', 'mjpeg']));
      expect(jpgBalanced, containsAllInOrder(<String>['-pix_fmt', 'yuvj420p']));
      expect(jpgBalanced, containsAllInOrder(<String>['-strict', '-1']));

      final vfIndex = jpgBalanced.indexOf('-vf');
      expect(vfIndex, greaterThanOrEqualTo(0));
      final vf = jpgBalanced[vfIndex + 1];
      expect(vf, contains('flags=lanczos'));
      expect(vf, contains('out_range=full'));
      expect(vf, contains('trunc('));
      expect(vf, contains('format=yuvj420p'));
      expect(vf, isNot(contains('-2')));

      // Light tier (maxLongEdgePx == null) must STILL force even dimensions.
      final jpgLight = MediaToolsLogic.buildImageCompressArgs(
        inputPath: '/tmp/odd.jpg',
        format: ImageOutputFormat.jpg,
        qualityPercent: ImageCompressionTier.light.jpgQuality,
        maxLongEdgePx: ImageCompressionTier.light.maxLongEdgePx,
      );
      final lightVf = jpgLight[jpgLight.indexOf('-vf') + 1];
      expect(lightVf, contains('trunc(iw/2)*2'));
      expect(lightVf, contains('trunc(ih/2)*2'));
      expect(lightVf, contains('format=yuvj420p'));

      // Fallback RGB roundtrip path explicitly passes through rgb24.
      final jpgRgb = MediaToolsLogic.buildImageCompressArgs(
        inputPath: '/tmp/photo.jpg',
        format: ImageOutputFormat.jpg,
        qualityPercent: 76,
        maxLongEdgePx: 2400,
        forceRgbRoundtrip: true,
      );
      final rgbVf = jpgRgb[jpgRgb.indexOf('-vf') + 1];
      expect(rgbVf, contains('format=rgb24,format=yuvj420p'));

      // WebP path also maps 0:v:0 and writes a single updated frame.
      final webp = MediaToolsLogic.buildImageCompressArgs(
        inputPath: '/tmp/photo.png',
        format: ImageOutputFormat.webp,
        qualityPercent: 74,
        maxLongEdgePx: 2400,
      );
      expect(webp, containsAllInOrder(<String>['-map', '0:v:0']));
      expect(webp, containsAllInOrder(<String>['-frames:v', '1']));
      expect(webp, containsAllInOrder(<String>['-update', '1']));
      expect(webp, containsAllInOrder(<String>['-c:v', 'libwebp']));
    });

    test('isValidJpegBytes validates SOI (FFD8) and EOI (FFD9) markers strictly',
        () {
      expect(
        MediaToolsLogic.isValidJpegBytes(
          Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0xFF, 0xD9]),
        ),
        isTrue,
      );
      // Truncated JPEG missing EOI marker
      expect(
        MediaToolsLogic.isValidJpegBytes(
          Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x12, 0x34, 0x56]),
        ),
        isFalse,
      );
      // Invalid header / too short
      expect(
        MediaToolsLogic.isValidJpegBytes(Uint8List.fromList(<int>[0x89, 0x50, 0xFF, 0xD9])),
        isFalse,
      );
      expect(
        MediaToolsLogic.isValidJpegBytes(Uint8List.fromList(<int>[0xFF, 0xD8])),
        isFalse,
      );
    });

    test('MediaPickerService uses atomic saves <= 15 MB and streaming saves > 15 MB',
        () {
      expect(MediaPickerService.maxAtomicSaveBytes, 15 * 1024 * 1024);
      expect(MediaPickerService.shouldUseStreamingSave(134 * 1024), isFalse);
      expect(MediaPickerService.shouldUseStreamingSave(4 * 1024 * 1024), isFalse);
      expect(
        MediaPickerService.shouldUseStreamingSave(15 * 1024 * 1024),
        isFalse,
      );
      expect(
        MediaPickerService.shouldUseStreamingSave(15 * 1024 * 1024 + 1),
        isTrue,
      );
      expect(
        MediaPickerService.shouldUseStreamingSave(120 * 1024 * 1024),
        isTrue,
      );
    });
  });

  test(
    'End-to-end Image Compressor regression: 3000x4000 phone aspect & 1081x1921 odd dims have valid EOI and zero green bottom-edge artifacts',
    () async {
      const locator = FfmpegLocator();
      final status = await locator.inspect();
      if (!status.isAvailable || status.ffmpegPath == null) {
        markTestSkipped('FFmpeg is not installed locally.');
        return;
      }

      final tempDir =
          await Directory.systemTemp.createTemp('cutkel_img_comp_reg_');
      try {
        final executor = CliFfmpegExecutor(
          locator: locator,
          settingsReader: () => const CutkelSettings(),
          logger: LocalLogger(),
        );
        final repo = LocalProjectRepository(
          rootOverridePath: p.join(tempDir.path, 'projects'),
        );
        final service = MediaToolsService(
          ffmpeg: executor,
          picker: const MediaPickerService(),
          cache: const CacheManager(),
          repo: repo,
          rasterizer: TextOverlayRasterizer(),
        );

        Future<void> generateSolidJpeg(
          String outPath,
          int width,
          int height,
          String hexColor,
        ) async {
          final res = await Process.run(
            status.ffmpegPath!,
            <String>[
              '-y',
              '-hide_banner',
              '-loglevel',
              'error',
              '-f',
              'lavfi',
              '-i',
              'color=c=$hexColor:s=${width}x$height:d=0.1',
              '-frames:v',
              '1',
              '-update',
              '1',
              '-c:v',
              'mjpeg',
              '-pix_fmt',
              'yuvj420p',
              '-strict',
              '-1',
              '-q:v',
              '2',
              outPath,
            ],
            runInShell: false,
          );
          expect(
            res.exitCode,
            0,
            reason: 'Failed to create synthetic test JPEG: ${res.stderr}',
          );
        }

        Future<void> assertCleanOutput({
          required String outputPath,
          required bool expectJpegEoi,
          required int expectedWidth,
          required int expectedHeight,
        }) async {
          final file = File(outputPath);
          expect(await file.exists(), isTrue);
          final bytes = await file.readAsBytes();
          expect(bytes.length, greaterThan(512));

          if (expectJpegEoi) {
            expect(
              MediaToolsLogic.isValidJpegBytes(bytes),
              isTrue,
              reason: 'JPEG at $outputPath must start with FFD8 and end with FFD9',
            );
          }

          final probe = await executor.probeAsset(
            assetId: 'probe_${p.basename(outputPath)}',
            filePath: outputPath,
          );
          expect(probe.width, expectedWidth);
          expect(probe.height, expectedHeight);
          expect(probe.width! % 2, 0);
          expect(probe.height! % 2, 0);

          // Decode compressed image back to raw RGB24 bytes and inspect the
          // bottom 16 pixel rows (1 full 4:2:0 MCU row) for YUV(0,0,0) green.
          final decode = await Process.start(
            status.ffmpegPath!,
            <String>[
              '-hide_banner',
              '-loglevel',
              'error',
              '-i',
              outputPath,
              '-frames:v',
              '1',
              '-f',
              'rawvideo',
              '-pix_fmt',
              'rgb24',
              'pipe:1',
            ],
            runInShell: false,
          );
          final builder = BytesBuilder(copy: false);
          final stdoutDone = decode.stdout.listen(builder.add).asFuture<void>();
          final stderrBuf = StringBuffer();
          final stderrDone = decode.stderr
              .listen((chunk) => stderrBuf.write(String.fromCharCodes(chunk)))
              .asFuture<void>();
          await stdoutDone;
          await stderrDone;
          expect(
            await decode.exitCode,
            0,
            reason: 'FFmpeg failed to decode compressed output: $stderrBuf',
          );

          final rgb = builder.takeBytes();
          final w = probe.width!;
          final h = probe.height!;
          expect(rgb.length, w * h * 3);

          var greenArtifactPixels = 0;
          final startRow = h > 16 ? h - 16 : 0;
          for (var y = startRow; y < h; y++) {
            final rowOffset = y * w * 3;
            for (var x = 0; x < w; x++) {
              final i = rowOffset + x * 3;
              final r = rgb[i];
              final g = rgb[i + 1];
              final b = rgb[i + 2];
              // Classic YUV(0,0,0) missing MCU green is approximately RGB(0,135,0).
              if (r < 60 && g > 90 && b < 60) {
                greenArtifactPixels++;
              }
              // Our warm red/orange test photos must stay red-dominant on every
              // bottom-edge pixel too.
              expect(
                r,
                greaterThan(150),
                reason: 'Unexpected bottom-row pixel ($x,$y) RGB($r,$g,$b) in $outputPath',
              );
              expect(
                g,
                lessThan(130),
                reason: 'Unexpected green shift at ($x,$y) RGB($r,$g,$b) in $outputPath',
              );
            }
          }
          expect(greenArtifactPixels, 0);
        }

        // 1. Standard 3000x4000 phone camera JPEG (warm orange-red #D84A2A)
        final phoneJpg = p.join(tempDir.path, 'phone_3000x4000.jpg');
        await generateSolidJpeg(phoneJpg, 3000, 4000, '0xD84A2A');

        final phoneBalanced = await service.compressImage(
          sourcePath: phoneJpg,
          tier: ImageCompressionTier.balanced,
          format: ImageOutputFormat.jpg,
        );
        await assertCleanOutput(
          outputPath: phoneBalanced.outputPath,
          expectJpegEoi: true,
          expectedWidth: 1800,
          expectedHeight: 2400,
        );

        final phoneLight = await service.compressImage(
          sourcePath: phoneJpg,
          tier: ImageCompressionTier.light,
          format: ImageOutputFormat.jpg,
        );
        await assertCleanOutput(
          outputPath: phoneLight.outputPath,
          expectJpegEoi: true,
          expectedWidth: 3000,
          expectedHeight: 4000,
        );

        final phoneTargetKb = await service.compressImage(
          sourcePath: phoneJpg,
          tier: ImageCompressionTier.balanced,
          format: ImageOutputFormat.jpg,
          targetSizeKb: 150,
        );
        await assertCleanOutput(
          outputPath: phoneTargetKb.outputPath,
          expectJpegEoi: true,
          expectedWidth: 1800,
          expectedHeight: 2400,
        );

        // 2. Odd-dimension 1081x1921 JPEG (warm terracotta #C8553D)
        final oddJpg = p.join(tempDir.path, 'odd_1081x1921.jpg');
        await generateSolidJpeg(oddJpg, 1081, 1921, '0xC8553D');

        final oddLight = await service.compressImage(
          sourcePath: oddJpg,
          tier: ImageCompressionTier.light,
          format: ImageOutputFormat.jpg,
        );
        await assertCleanOutput(
          outputPath: oddLight.outputPath,
          expectJpegEoi: true,
          expectedWidth: 1080,
          expectedHeight: 1920,
        );

        final oddBalanced = await service.compressImage(
          sourcePath: oddJpg,
          tier: ImageCompressionTier.balanced,
          format: ImageOutputFormat.jpg,
        );
        await assertCleanOutput(
          outputPath: oddBalanced.outputPath,
          expectJpegEoi: true,
          expectedWidth: 1080,
          expectedHeight: 1920,
        );

        final oddMax = await service.compressImage(
          sourcePath: oddJpg,
          tier: ImageCompressionTier.maximum,
          format: ImageOutputFormat.jpg,
        );
        await assertCleanOutput(
          outputPath: oddMax.outputPath,
          expectJpegEoi: true,
          expectedWidth: 606,
          expectedHeight: 1080,
        );

        final oddWebp = await service.compressImage(
          sourcePath: oddJpg,
          tier: ImageCompressionTier.balanced,
          format: ImageOutputFormat.webp,
        );
        await assertCleanOutput(
          outputPath: oddWebp.outputPath,
          expectJpegEoi: false,
          expectedWidth: 1080,
          expectedHeight: 1920,
        );
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );
}
