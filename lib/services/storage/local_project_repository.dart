import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/editor_constants.dart';
import '../../core/errors/cutkel_exception.dart';
import '../../core/logging/local_logger.dart';
import '../../core/utils/atomic_file_writer.dart';
import '../../domain/models/aspect_ratio_preset.dart';
import '../../domain/models/project.dart';
import 'project_repository.dart';
import 'settings_models.dart';

class LocalProjectRepository implements ProjectRepository {
  LocalProjectRepository({
    LocalLogger? logger,
    this._rootOverridePath,
  }) : _logger = logger ?? LocalLogger();

  final LocalLogger _logger;
  final String? _rootOverridePath;
  final Uuid _uuid = const Uuid();
  String? _cachedRoot;

  @override
  Future<String> projectsRootPath() async {
    if (_cachedRoot != null) return _cachedRoot!;
    if (_rootOverridePath != null) {
      await Directory(_rootOverridePath).create(recursive: true);
      _cachedRoot = _rootOverridePath;
      return _cachedRoot!;
    }
    final docs = await getApplicationDocumentsDirectory();
    final root = p.join(docs.path, EditorConstants.projectsFolderName);
    await Directory(root).create(recursive: true);
    _cachedRoot = root;
    return root;
  }

  @override
  Future<String> projectDirectoryPath(String projectId) async {
    final root = await projectsRootPath();
    return p.join(root, projectId);
  }

  Future<String> _settingsPath() async {
    final root = await projectsRootPath();
    return p.join(root, EditorConstants.settingsFileName);
  }

  @override
  Future<List<ProjectSummary>> listProjects() async {
    final root = await projectsRootPath();
    final rootDir = Directory(root);
    if (!await rootDir.exists()) return const <ProjectSummary>[];

    final summaries = <ProjectSummary>[];
    await for (final entity in rootDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final projectFile = File(
        p.join(entity.path, EditorConstants.projectJsonFileName),
      );
      if (!await projectFile.exists()) continue;

      try {
        final raw = await projectFile.readAsString();
        final json = jsonDecode(raw) as Map<String, dynamic>;
        final project = CutkelProject.fromJson(json);
        final coverFile = File(p.join(entity.path, 'cache', 'cover.jpg'));
        final coverPath = await coverFile.exists() ? coverFile.path : null;
        summaries.add(project.toSummary(coverPath: coverPath));
      } catch (e) {
        _logger.warn('Storage', 'Skipping unreadable project at ${entity.path}: $e');
      }
    }

    summaries.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return summaries;
  }

  @override
  Future<CutkelProject> createProject({
    required String name,
    AspectRatioPreset aspectRatio = AspectRatioPreset.landscape16x9,
    int? customAspectWidth,
    int? customAspectHeight,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cleanName = name.trim().isEmpty ? 'Untitled Project' : name.trim();
    final id = _uuid.v4();
    final dirPath = await projectDirectoryPath(id);
    await Directory(p.join(dirPath, 'cache', 'thumbnails'))
        .create(recursive: true);
    await Directory(p.join(dirPath, 'cache', 'waveforms'))
        .create(recursive: true);

    final project = CutkelProject(
      id: id,
      name: cleanName,
      createdAtMs: now,
      updatedAtMs: now,
      aspectRatio: aspectRatio,
      customAspectWidth: customAspectWidth,
      customAspectHeight: customAspectHeight,
    );
    await saveProject(project);
    _logger.info('Storage', 'Created project "$cleanName" ($id)');
    return project;
  }

  @override
  Future<CutkelProject> loadProject(String projectId) async {
    final dirPath = await projectDirectoryPath(projectId);
    final file = File(p.join(dirPath, EditorConstants.projectJsonFileName));
    if (!await file.exists()) {
      throw CutkelException(
        CutkelErrorCode.projectNotFound,
        'Project could not be found on disk.',
        details: file.path,
      );
    }

    try {
      final raw = await file.readAsString();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final project = CutkelProject.fromJson(json);
      // Re-verify whether referenced local source files still exist.
      final checkedAssets = project.assets.map((asset) {
        final exists = File(asset.path).existsSync();
        return asset.copyWith(isMissing: !exists);
      }).toList();
      return project.copyWith(assets: checkedAssets);
    } catch (e) {
      throw CutkelException(
        CutkelErrorCode.invalidProjectData,
        'Failed to parse project file.',
        details: e.toString(),
      );
    }
  }

  @override
  Future<void> saveProject(CutkelProject project) async {
    try {
      final dirPath = await projectDirectoryPath(project.id);
      final target = p.join(dirPath, EditorConstants.projectJsonFileName);
      final stamped = project.copyWith(
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final encoded = const JsonEncoder.withIndent('  ').convert(stamped.toJson());
      await writeFileAtomic(target, encoded);
    } catch (e) {
      throw CutkelException(
        CutkelErrorCode.storageWriteFailed,
        'Could not save project to local storage.',
        details: e.toString(),
      );
    }
  }

  @override
  Future<CutkelProject> renameProject(String projectId, String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) {
      throw const CutkelException(
        CutkelErrorCode.invalidProjectData,
        'Project name cannot be empty.',
      );
    }
    final project = await loadProject(projectId);
    final updated = project.copyWith(
      name: cleanName,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await saveProject(updated);
    return updated;
  }

  @override
  Future<CutkelProject> duplicateProject(String projectId) async {
    final original = await loadProject(projectId);
    final srcDir = p.normalize(await projectDirectoryPath(projectId));
    final newId = _uuid.v4();
    final dstDir = p.normalize(await projectDirectoryPath(newId));
    final now = DateTime.now().millisecondsSinceEpoch;

    await Directory(p.join(dstDir, 'cache', 'thumbnails'))
        .create(recursive: true);
    await Directory(p.join(dstDir, 'cache', 'waveforms'))
        .create(recursive: true);

    // Clone project-local media (e.g. recorded voiceovers, freeze frames,
    // Android cached imports) so editing or deleting either project stays safe.
    final srcMediaDir = Directory(p.join(srcDir, 'media'));
    if (await srcMediaDir.exists()) {
      final dstMediaDir = Directory(p.join(dstDir, 'media'));
      await dstMediaDir.create(recursive: true);
      await for (final entity
          in srcMediaDir.list(recursive: true, followLinks: false)) {
        final rel = p.relative(entity.path, from: srcMediaDir.path);
        final target = p.join(dstMediaDir.path, rel);
        if (entity is Directory) {
          await Directory(target).create(recursive: true);
        } else if (entity is File) {
          await File(target).parent.create(recursive: true);
          await entity.copy(target);
        }
      }
    }

    // Clone project-local 3D LUTs (`luts/`) so duplicated projects stay 100%
    // independent if the original project is later deleted.
    final srcLutsDir = Directory(p.join(srcDir, 'luts'));
    if (await srcLutsDir.exists()) {
      final dstLutsDir = Directory(p.join(dstDir, 'luts'));
      await dstLutsDir.create(recursive: true);
      await for (final entity
          in srcLutsDir.list(recursive: true, followLinks: false)) {
        final rel = p.relative(entity.path, from: srcLutsDir.path);
        final target = p.join(dstLutsDir.path, rel);
        if (entity is Directory) {
          await Directory(target).create(recursive: true);
        } else if (entity is File) {
          await File(target).parent.create(recursive: true);
          await entity.copy(target);
        }
      }
    }

    // Copy cover thumbnail so the duplicated project card renders immediately.
    final srcCover = File(p.join(srcDir, 'cache', 'cover.jpg'));
    if (await srcCover.exists()) {
      await srcCover.copy(p.join(dstDir, 'cache', 'cover.jpg'));
    }

    String? rewriteProjectPath(String? rawPath) {
      if (rawPath == null || rawPath.trim().isEmpty) return rawPath;
      final normPath = p.normalize(rawPath);
      if (p.isWithin(srcDir, normPath)) {
        final rel = p.relative(normPath, from: srcDir);
        return p.join(dstDir, rel);
      }
      return rawPath;
    }

    final rewrittenAssets = original.assets.map((asset) {
      final nextPath = rewriteProjectPath(asset.path) ?? asset.path;
      if (nextPath != asset.path) {
        return asset.copyWith(
          path: nextPath,
          isMissing: !File(nextPath).existsSync(),
        );
      }
      return asset;
    }).toList();

    final cleanedVideos = original.videoClips.map((c) {
      final nextLut = rewriteProjectPath(c.colorAdjustments.lutPath);
      return c.copyWith(
        clearReversedCache: true,
        colorAdjustments: nextLut != c.colorAdjustments.lutPath
            ? c.colorAdjustments.copyWith(lutPath: nextLut)
            : null,
      );
    }).toList();

    final rewrittenOverlays = original.overlayClips.map((o) {
      final nextLut = rewriteProjectPath(o.colorAdjustments.lutPath);
      return nextLut != o.colorAdjustments.lutPath
          ? o.copyWith(
              colorAdjustments: o.colorAdjustments.copyWith(lutPath: nextLut),
            )
          : o;
    }).toList();

    final rewrittenAdjustments = original.adjustmentClips.map((adj) {
      final nextLut = rewriteProjectPath(adj.colorAdjustments.lutPath);
      return nextLut != adj.colorAdjustments.lutPath
          ? adj.copyWith(
              colorAdjustments: adj.colorAdjustments.copyWith(lutPath: nextLut),
            )
          : adj;
    }).toList();

    final copyName = original.name.endsWith(' Copy')
        ? '${original.name} 2'
        : '${original.name} Copy';

    final duplicated = original.copyWith(
      id: newId,
      name: copyName,
      createdAtMs: now,
      updatedAtMs: now,
      assets: rewrittenAssets,
      videoClips: cleanedVideos,
      overlayClips: rewrittenOverlays,
      adjustmentClips: rewrittenAdjustments,
    );
    await saveProject(duplicated);
    _logger.info('Storage', 'Duplicated project "${original.name}" -> "$copyName" ($newId)');
    return duplicated;
  }

  @override
  Future<void> deleteProject(String projectId) async {
    final dirPath = await projectDirectoryPath(projectId);
    final dir = Directory(dirPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
      _logger.info('Storage', 'Deleted project $projectId');
    }
  }

  @override
  Future<CutkelSettings> loadSettings() async {
    final path = await _settingsPath();
    final file = File(path);
    if (!await file.exists()) {
      return const CutkelSettings();
    }
    try {
      final raw = await file.readAsString();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return CutkelSettings.fromJson(json);
    } catch (e) {
      _logger.warn('Storage', 'Resetting unreadable settings.json: $e');
      return const CutkelSettings();
    }
  }

  @override
  Future<void> saveSettings(CutkelSettings settings) async {
    final path = await _settingsPath();
    final encoded =
        const JsonEncoder.withIndent('  ').convert(settings.toJson());
    await writeFileAtomic(path, encoded);
  }
}
