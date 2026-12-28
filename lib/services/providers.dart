import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logging/local_logger.dart';
import 'audio/silence_detector.dart';
import 'ffmpeg/cli_ffmpeg_executor.dart';
import 'ffmpeg/ffmpeg_executor.dart';
import 'ffmpeg/ffmpeg_kit_executor.dart';
import 'ffmpeg/ffmpeg_locator.dart';
import 'ffmpeg/text_overlay_rasterizer.dart';
import 'fonts/font_manager_service.dart';
import 'media_import/media_picker_service.dart';
import 'media_import/proxy_service.dart';
import 'storage/cache_manager.dart';
import 'storage/local_project_repository.dart';
import 'storage/project_repository.dart';
import 'storage/settings_models.dart';
import 'tts/offline_tts_service.dart';
import 'tts/tts_voice_manager.dart';

final localLoggerProvider = Provider<LocalLogger>((ref) => LocalLogger());

final cacheManagerProvider = Provider<CacheManager>((ref) => const CacheManager());

final ffmpegLocatorProvider = Provider<FfmpegLocator>((ref) => const FfmpegLocator());

final mediaPickerProvider =
    Provider<MediaPickerService>((ref) => const MediaPickerService());

final textOverlayRasterizerProvider = Provider<TextOverlayRasterizer>(
  (ref) => const TextOverlayRasterizer(),
);

final fontManagerProvider = Provider<FontManagerService>((ref) {
  final repo = ref.watch(projectRepositoryProvider);
  final logger = ref.watch(localLoggerProvider);
  return FontManagerService(repo: repo, logger: logger);
});

final ttsVoiceManagerProvider = Provider<TtsVoiceManager>((ref) {
  final repo = ref.watch(projectRepositoryProvider);
  final logger = ref.watch(localLoggerProvider);
  final manager = TtsVoiceManager(repository: repo, logger: logger);
  ref.onDispose(manager.dispose);
  return manager;
});

final offlineTtsServiceProvider = Provider<OfflineTtsService>((ref) {
  final logger = ref.watch(localLoggerProvider);
  return OfflineTtsService(logger: logger);
});

final projectRepositoryProvider = Provider<ProjectRepository>((ref) {
  final logger = ref.watch(localLoggerProvider);
  return LocalProjectRepository(logger: logger);
});

class SettingsNotifier extends AsyncNotifier<CutkelSettings> {
  @override
  Future<CutkelSettings> build() async {
    final repo = ref.watch(projectRepositoryProvider);
    return repo.loadSettings();
  }

  Future<void> updateSettings(CutkelSettings next) async {
    final repo = ref.read(projectRepositoryProvider);
    await repo.saveSettings(next);
    state = AsyncData(next);
  }
}

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, CutkelSettings>(
  SettingsNotifier.new,
);

final ffmpegStatusProvider = FutureProvider<FfmpegToolStatus>((ref) async {
  if (Platform.isAndroid || Platform.isIOS) {
    final logger = ref.watch(localLoggerProvider);
    return FfmpegKitExecutor(logger: logger).inspect();
  }
  final locator = ref.watch(ffmpegLocatorProvider);
  final settings = await ref.watch(settingsProvider.future);
  return locator.inspect(settings: settings);
});

final ffmpegExecutorProvider = Provider<FfmpegExecutor>((ref) {
  final logger = ref.watch(localLoggerProvider);
  if (Platform.isAndroid || Platform.isIOS) {
    return FfmpegKitExecutor(logger: logger);
  }
  final locator = ref.watch(ffmpegLocatorProvider);
  return CliFfmpegExecutor(
    locator: locator,
    settingsReader: () =>
        ref.read(settingsProvider).asData?.value ?? const CutkelSettings(),
    logger: logger,
  );
});

final silenceDetectorProvider = Provider<SilenceDetector>((ref) {
  final ffmpeg = ref.watch(ffmpegExecutorProvider);
  return SilenceDetector(ffmpeg: ffmpeg);
});

final proxyServiceProvider = Provider<ProxyService>((ref) {
  final ffmpeg = ref.watch(ffmpegExecutorProvider);
  final cache = ref.watch(cacheManagerProvider);
  final logger = ref.watch(localLoggerProvider);
  return ProxyService(ffmpeg: ffmpeg, cache: cache, logger: logger);
});
