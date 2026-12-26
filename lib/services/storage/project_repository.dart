import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/project.dart';
import 'settings_models.dart';

abstract class ProjectRepository {
  Future<List<ProjectSummary>> listProjects();
  Future<CutkelProject> createProject({
    required String name,
    AspectRatioPreset aspectRatio = AspectRatioPreset.landscape16x9,
    int? customAspectWidth,
    int? customAspectHeight,
  });
  Future<CutkelProject> loadProject(String projectId);
  Future<void> saveProject(CutkelProject project);
  Future<CutkelProject> renameProject(String projectId, String newName);
  Future<CutkelProject> duplicateProject(String projectId);
  Future<void> deleteProject(String projectId);
  Future<String> projectDirectoryPath(String projectId);
  Future<String> projectsRootPath();

  Future<CutkelSettings> loadSettings();
  Future<void> saveSettings(CutkelSettings settings);
}
