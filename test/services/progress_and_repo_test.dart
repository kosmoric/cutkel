import 'dart:io';

import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/services/ffmpeg/ffmpeg_progress_parser.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('FfmpegProgressParser parses progress frames cleanly', () {
    final parser = FfmpegProgressParser(totalDurationMs: 10000);
    expect(parser.parseLine('out_time_us=5000000'), isNull);
    expect(parser.parseLine('fps=45.0'), isNull);
    expect(parser.parseLine('speed=1.50x'), isNull);
    final mid = parser.parseLine('progress=continue');
    expect(mid, isNotNull);
    expect(mid!.percent, 50);
    expect(mid.fps, 45.0);
    expect(mid.speedLabel, '1.50x');

    final done = parser.parseLine('progress=end');
    expect(done?.percent, 100);
  });

  test('LocalProjectRepository supports create, load, rename, delete', () async {
    final tempDir = await Directory.systemTemp.createTemp('cutkel_repo_test_');
    try {
      final repo = LocalProjectRepository(rootOverridePath: tempDir.path);
      final created = await repo.createProject(
        name: 'First Edit',
        aspectRatio: AspectRatioPreset.square1x1,
      );
      final list = await repo.listProjects();
      expect(list.length, 1);
      expect(list.first.name, 'First Edit');
      expect(list.first.aspectRatio, AspectRatioPreset.square1x1);

      final renamed = await repo.renameProject(created.id, 'Renamed Edit');
      expect(renamed.name, 'Renamed Edit');

      final loaded = await repo.loadProject(created.id);
      expect(loaded.name, 'Renamed Edit');

      await repo.deleteProject(created.id);
      expect(await repo.listProjects(), isEmpty);
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}
