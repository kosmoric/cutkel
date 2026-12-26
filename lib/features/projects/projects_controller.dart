import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/project.dart';
import '../../services/providers.dart';

enum ProjectSortMode {
  recentFirst,
  nameAsc,
  longestFirst,
}

class ProjectListNotifier extends AsyncNotifier<List<ProjectSummary>> {
  @override
  Future<List<ProjectSummary>> build() async {
    final repo = ref.watch(projectRepositoryProvider);
    return repo.listProjects();
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    final repo = ref.read(projectRepositoryProvider);
    state = await AsyncValue.guard(repo.listProjects);
  }

  Future<CutkelProject> createProject({
    required String name,
    required AspectRatioPreset aspectRatio,
    int? customAspectWidth,
    int? customAspectHeight,
  }) async {
    final repo = ref.read(projectRepositoryProvider);
    final project = await repo.createProject(
      name: name,
      aspectRatio: aspectRatio,
      customAspectWidth: customAspectWidth,
      customAspectHeight: customAspectHeight,
    );
    await refresh();
    return project;
  }

  Future<void> renameProject(String projectId, String newName) async {
    final repo = ref.read(projectRepositoryProvider);
    await repo.renameProject(projectId, newName);
    await refresh();
  }

  Future<CutkelProject> duplicateProject(String projectId) async {
    final repo = ref.read(projectRepositoryProvider);
    final duplicated = await repo.duplicateProject(projectId);
    await refresh();
    return duplicated;
  }

  Future<void> deleteProject(String projectId) async {
    final repo = ref.read(projectRepositoryProvider);
    await repo.deleteProject(projectId);
    await refresh();
  }
}

final projectListProvider =
    AsyncNotifierProvider<ProjectListNotifier, List<ProjectSummary>>(
  ProjectListNotifier.new,
);
