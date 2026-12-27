import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cutkel/features/tools/text_to_speech_screen.dart';
import 'package:cutkel/services/storage/cache_manager.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/tts/offline_tts_service.dart';
import 'package:cutkel/services/tts/tts_voice_catalog.dart';
import 'package:cutkel/services/tts/tts_voice_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<void> _seedFakeVoicePack(
  Directory voiceDir, {
  bool nested = true,
  String onnxName = 'en_US-ryan-medium.onnx',
}) async {
  final base = nested
      ? Directory(p.join(voiceDir.path, 'vits-piper-en_US-ryan-medium'))
      : voiceDir;
  await base.create(recursive: true);
  await File(p.join(base.path, onnxName))
      .writeAsBytes(Uint8List.fromList(List<int>.filled(1024, 7)));
  await File(p.join(base.path, 'tokens.txt')).writeAsString('a 0\nb 1\n');
  final espeakDir = Directory(p.join(base.path, 'espeak-ng-data'));
  await espeakDir.create(recursive: true);
  await File(p.join(espeakDir.path, 'phontab'))
      .writeAsBytes(const <int>[1, 2, 3, 4]);
  await File(p.join(espeakDir.path, 'phonindex'))
      .writeAsBytes(const <int>[5, 6, 7, 8]);
  await File(p.join(espeakDir.path, 'phondata'))
      .writeAsBytes(const <int>[9, 10, 11, 12]);
}

void main() {
  group('TtsVoiceCatalog (Male Voices Only)', () {
    test('contains only curated verified male Piper voices with valid URLs', () {
      const voices = TtsVoiceCatalog.maleVoices;
      expect(voices.length, 4);

      final ids = <String>{};
      final urls = <String>{};

      for (final voice in voices) {
        expect(voice.gender, TtsVoiceGender.male);
        expect(voice.isMale, isTrue);
        expect(voice.id, isNotEmpty);
        expect(voice.name, isNotEmpty);
        expect(ids.add(voice.id), isTrue, reason: 'Duplicate voice ID');
        expect(urls.add(voice.downloadUrl), isTrue, reason: 'Duplicate URL');

        final uri = Uri.parse(voice.downloadUrl);
        expect(uri.scheme, 'https');
        expect(uri.host, 'github.com');
        expect(
          voice.downloadUrl.startsWith(TtsVoiceCatalog.officialReleaseBaseUrl),
          isTrue,
        );
        expect(voice.downloadUrl.endsWith('.tar.bz2'), isTrue);
        expect(voice.approxArchiveBytes, greaterThan(10 * 1024 * 1024));
        expect(TtsVoiceCatalog.byId(voice.id), voice);

        // Guardrail: never include known female voice identifiers/labels.
        final combined =
            '${voice.id} ${voice.name} ${voice.accent} ${voice.archiveFileName}'
                .toLowerCase();
        expect(combined.contains('female'), isFalse);
        expect(combined.contains('amy'), isFalse);
        expect(combined.contains('lessac'), isFalse);
        expect(combined.contains('kristin'), isFalse);
        expect(combined.contains('jenny'), isFalse);
      }

      expect(
        voices.map((v) => v.name).toList(),
        const <String>['Ryan', 'Joe', 'Alan', 'Kareem'],
      );
      expect(TtsVoiceCatalog.byId('ar_jo_kareem')?.isRtl, isTrue);
      expect(TtsVoiceCatalog.byId('en_us_ryan')?.isRtl, isFalse);
      expect(TtsVoiceCatalog.byId('nonexistent'), isNull);
    });

    test('resolveInstalledFiles handles both flat and nested extracted layouts',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_tts_resolve_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final nestedDir = Directory(p.join(tmp.path, 'nested'));
      await _seedFakeVoicePack(nestedDir, nested: true);
      final nestedResolved =
          await TtsVoiceCatalog.resolveInstalledFiles(nestedDir);
      expect(nestedResolved, isNotNull);
      expect(nestedResolved!.modelPath.endsWith('.onnx'), isTrue);
      expect(p.basename(nestedResolved.tokensPath), 'tokens.txt');
      expect(p.basename(nestedResolved.dataDir), 'espeak-ng-data');
      expect(nestedResolved.existsSync(), isTrue);

      final flatDir = Directory(p.join(tmp.path, 'flat'));
      await _seedFakeVoicePack(
        flatDir,
        nested: false,
        onnxName: 'ar_JO-kareem-medium.onnx',
      );
      final flatResolved = await TtsVoiceCatalog.resolveInstalledFiles(flatDir);
      expect(flatResolved, isNotNull);
      expect(flatResolved!.modelPath.endsWith('ar_JO-kareem-medium.onnx'), isTrue);

      // Missing espeak-ng-data should fail validation cleanly.
      final brokenDir = Directory(p.join(tmp.path, 'broken'));
      await brokenDir.create(recursive: true);
      await File(p.join(brokenDir.path, 'voice.onnx'))
          .writeAsBytes(const <int>[1, 2, 3]);
      await File(p.join(brokenDir.path, 'tokens.txt')).writeAsString('a 0\n');
      expect(await TtsVoiceCatalog.resolveInstalledFiles(brokenDir), isNull);

      // Partial espeak-ng-data (missing phondata/phonindex) must also fail
      // validation so incomplete voice packs can be cleanly re-downloaded.
      final partialDir = Directory(p.join(tmp.path, 'partial'));
      await partialDir.create(recursive: true);
      await File(p.join(partialDir.path, 'voice.onnx'))
          .writeAsBytes(const <int>[1, 2, 3]);
      await File(p.join(partialDir.path, 'tokens.txt')).writeAsString('a 0\n');
      final partialEspeak = Directory(p.join(partialDir.path, 'espeak-ng-data'));
      await partialEspeak.create(recursive: true);
      await File(p.join(partialEspeak.path, 'phontab'))
          .writeAsBytes(const <int>[1, 2, 3]);
      expect(await TtsVoiceCatalog.resolveInstalledFiles(partialDir), isNull);
    });
  });

  group('TtsVoiceManager (Storage, Cache Isolation, Deletion & Extraction)', () {
    test('tracks local installed state, survives Clear Cache, deletes cleanly',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_tts_mgr_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final repo = LocalProjectRepository(rootOverridePath: tmp.path);
      final manager = TtsVoiceManager(repository: repo);
      addTearDown(manager.dispose);

      // Initially nothing downloaded.
      await manager.initialize();
      expect(manager.installedVoices, isEmpty);
      expect(manager.totalInstalledBytes, 0);
      expect(
        manager.stateFor('en_us_ryan').status,
        VoiceDownloadStatus.notDownloaded,
      );

      // Seed an installed voice + orphaned temp files + project cache files.
      final ryanDir = Directory(await manager.voiceDirectoryPath('en_us_ryan'));
      await _seedFakeVoicePack(ryanDir, nested: true);

      final dlTmp = File(
        p.join(await manager.voicesRootPath(), '.downloads', 'en_us_joe.tmp'),
      );
      await dlTmp.parent.create(recursive: true);
      await dlTmp.writeAsBytes(const <int>[9, 9, 9]);

      final cacheFile = File(p.join(tmp.path, '_tools_cache', 'temp.wav'));
      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsBytes(const <int>[1, 2, 3, 4]);

      await manager.cleanupTempDownloads();
      expect(await dlTmp.exists(), isFalse);

      await manager.refresh();
      final ryanState = manager.stateFor('en_us_ryan');
      expect(ryanState.isInstalled, isTrue);
      expect(ryanState.installedBytes, greaterThan(1024));
      expect(manager.installedVoices.map((v) => v.id), <String>['en_us_ryan']);
      expect(manager.totalInstalledBytes, ryanState.installedBytes);

      // Clear Cache MUST NOT delete downloaded voices in <root>/tts_voices/!
      const cacheManager = CacheManager();
      await cacheManager.clearAllCaches(tmp.path);
      expect(await cacheFile.exists(), isFalse);
      expect(await ryanDir.exists(), isTrue);

      await manager.refresh();
      expect(manager.stateFor('en_us_ryan').isInstalled, isTrue);

      // One-tap delete removes voice files and resets state.
      await manager.deleteVoice('en_us_ryan');
      expect(await ryanDir.exists(), isFalse);
      expect(
        manager.stateFor('en_us_ryan').status,
        VoiceDownloadStatus.notDownloaded,
      );
      expect(manager.installedVoices, isEmpty);
      expect(manager.totalInstalledBytes, 0);
    });

    test('extractTarBz2Sync unpacks nested tar.bz2 and blocks path traversal',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_tts_bz2_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final archive = Archive()
        ..addFile(
          ArchiveFile.bytes(
            'vits-piper-en_GB-alan-medium/en_GB-alan-medium.onnx',
            Uint8List.fromList(<int>[10, 20, 30, 40]),
          ),
        )
        ..addFile(
          ArchiveFile.string(
            'vits-piper-en_GB-alan-medium/tokens.txt',
            'a 0\nb 1\n',
          ),
        )
        ..addFile(
          ArchiveFile.bytes(
            'vits-piper-en_GB-alan-medium/espeak-ng-data/phontab',
            Uint8List.fromList(<int>[5, 6, 7]),
          ),
        )
        ..addFile(
          ArchiveFile.bytes(
            'vits-piper-en_GB-alan-medium/espeak-ng-data/phonindex',
            Uint8List.fromList(<int>[8, 9, 10]),
          ),
        )
        ..addFile(
          ArchiveFile.bytes(
            'vits-piper-en_GB-alan-medium/espeak-ng-data/phondata',
            Uint8List.fromList(<int>[11, 12, 13]),
          ),
        )
        ..addFile(
          ArchiveFile.string('../escaped_outside.txt', 'should be skipped'),
        );

      final tarBytes = TarEncoder().encode(archive);
      final bz2Bytes = BZip2Encoder().encode(tarBytes);
      final archivePath = p.join(tmp.path, 'alan.tar.bz2');
      await File(archivePath).writeAsBytes(bz2Bytes, flush: true);

      final destDir = Directory(p.join(tmp.path, 'extracted'));
      TtsVoiceManager.extractTarBz2Sync(archivePath, destDir.path);

      final resolved = await TtsVoiceCatalog.resolveInstalledFiles(destDir);
      expect(resolved, isNotNull);
      expect(resolved!.modelPath.endsWith('en_GB-alan-medium.onnx'), isTrue);
      expect(File(p.join(tmp.path, 'escaped_outside.txt')).existsSync(), isFalse);
    });
  });

  group('WavEncoder (PCM16 Mono WAV Output)', () {
    test('writes valid 44-byte RIFF/WAVE PCM16 header and clamps samples',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cutkel_tts_wav_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final samples = Float32List.fromList(<double>[
        0.0,
        1.0,
        -1.0,
        2.5, // clamps to +1.0 -> 32767
        -4.0, // clamps to -1.0 -> -32767
        double.nan, // sanitizes to 0
        double.infinity, // sanitizes to 0
      ]);

      final wavBytes = WavEncoder.encodePcm16Mono(samples, sampleRate: 22050);
      expect(wavBytes.length, 44 + samples.length * 2);

      // ASCII tags
      expect(String.fromCharCodes(wavBytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wavBytes.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(wavBytes.sublist(12, 16)), 'fmt ');
      expect(String.fromCharCodes(wavBytes.sublist(36, 40)), 'data');

      final bd = ByteData.sublistView(wavBytes);
      expect(bd.getUint32(4, Endian.little), 36 + samples.length * 2);
      expect(bd.getUint32(16, Endian.little), 16); // PCM fmt chunk size
      expect(bd.getUint16(20, Endian.little), 1); // AudioFormat PCM
      expect(bd.getUint16(22, Endian.little), 1); // Mono
      expect(bd.getUint32(24, Endian.little), 22050); // SampleRate
      expect(bd.getUint32(28, Endian.little), 44100); // ByteRate
      expect(bd.getUint16(32, Endian.little), 2); // BlockAlign
      expect(bd.getUint16(34, Endian.little), 16); // BitsPerSample
      expect(bd.getUint32(40, Endian.little), samples.length * 2);

      // Decoded PCM16 sample checks
      expect(bd.getInt16(44, Endian.little), 0);
      expect(bd.getInt16(46, Endian.little), 32767);
      expect(bd.getInt16(48, Endian.little), -32767);
      expect(bd.getInt16(50, Endian.little), 32767);
      expect(bd.getInt16(52, Endian.little), -32767);
      expect(bd.getInt16(54, Endian.little), 0);
      expect(bd.getInt16(56, Endian.little), 0);

      // Atomic file write check
      final outPath = p.join(tmp.path, 'speech.wav');
      final file = await WavEncoder.writeWavFile(
        outputPath: outPath,
        samples: samples,
        sampleRate: 22050,
      );
      expect(await file.exists(), isTrue);
      expect(await file.length(), wavBytes.length);
      expect(File('$outPath.tmp').existsSync(), isFalse);

      // Duration calculation
      expect(WavEncoder.durationMsForSamples(22050, 22050), 1000);
      expect(WavEncoder.durationMsForSamples(11025, 22050), 500);
      expect(WavEncoder.durationMsForSamples(0, 22050), 0);
    });

    test('padSilence adds 80ms lead + 220ms tail so short speech never clips',
        () {
      const sampleRate = 22050;
      // Simulate a short ~160ms raw spoken word ("Hi.")
      final raw = Float32List.fromList(
        List<double>.filled(3584, 0.5),
      );
      final padded = WavEncoder.padSilence(
        raw,
        sampleRate: sampleRate,
        leadingMs: 80,
        trailingMs: 220,
      );

      final expectedLead = (sampleRate * 0.08).round();
      final expectedTail = (sampleRate * 0.22).round();
      expect(padded.length, expectedLead + raw.length + expectedTail);

      // Leading and trailing margins are pure silence.
      for (var i = 0; i < expectedLead; i++) {
        expect(padded[i], 0.0);
      }
      for (var i = expectedLead + raw.length; i < padded.length; i++) {
        expect(padded[i], 0.0);
      }
      // Interior speech retains amplitude.
      expect(padded[expectedLead + 200], closeTo(0.5, 0.001));

      final wav = WavEncoder.encodePcm16Mono(padded, sampleRate: sampleRate);
      final durMs = WavEncoder.durationMsForSamples(padded.length, sampleRate);
      expect(wav.length, greaterThan(15 * 1024));
      expect(durMs, greaterThan(350));
    });

    test('TtsTextNormalizer appends trailing period only when missing', () {
      expect(TtsTextNormalizer.prepareForSynthesis('Hi'), 'Hi.');
      expect(TtsTextNormalizer.prepareForSynthesis('  Hi  '), 'Hi.');
      expect(TtsTextNormalizer.prepareForSynthesis('Hi.'), 'Hi.');
      expect(TtsTextNormalizer.prepareForSynthesis('Hi!'), 'Hi!');
      expect(TtsTextNormalizer.prepareForSynthesis('Hello?'), 'Hello?');
      expect(TtsTextNormalizer.prepareForSynthesis('مرحبا'), 'مرحبا.');
      expect(TtsTextNormalizer.prepareForSynthesis('كيف حالك؟'), 'كيف حالك؟');
      expect(TtsTextNormalizer.prepareForSynthesis('   '), '');
    });

    test('short duration & player timestamp formatters handle sub-second clips',
        () {
      expect(TtsSynthesisWorkbench.formatAudioDuration(470), '0.5s');
      expect(TtsSynthesisWorkbench.formatAudioDuration(1466), '1.5s');
      expect(TtsSynthesisWorkbench.formatAudioDuration(12400), '00:12');
      expect(
        TtsSynthesisWorkbench.formatPlayerTimestamp(0, totalMs: 470),
        '00:00.0',
      );
      expect(
        TtsSynthesisWorkbench.formatPlayerTimestamp(470, totalMs: 470),
        '00:00.5',
      );
      expect(
        TtsSynthesisWorkbench.formatPlayerTimestamp(960, totalMs: 960),
        '00:01.0',
      );
      expect(
        TtsSynthesisWorkbench.formatPlayerTimestamp(3200, totalMs: 12400),
        '00:03',
      );
    });
  });
}
