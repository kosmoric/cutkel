import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/local_logger.dart';
import '../../core/utils/atomic_file_writer.dart';
import '../storage/project_repository.dart';

class InstalledFont {
  const InstalledFont({
    required this.familyName,
    required this.filePath,
    this.isBuiltIn = false,
  });

  final String familyName;
  final String filePath;
  final bool isBuiltIn;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'familyName': familyName,
        'filePath': filePath,
      };

  factory InstalledFont.fromJson(Map<String, dynamic> json) => InstalledFont(
        familyName: json['familyName'] as String,
        filePath: json['filePath'] as String,
      );
}

/// Manages local user-imported `.ttf` / `.otf` fonts persisted inside
/// `<CutkelProjects>/fonts/` and registered dynamically via Flutter's
/// `FontLoader` for reuse across every project (100% offline).
class FontManagerService {
  FontManagerService({
    required this._repo,
    LocalLogger? logger,
  }) : _logger = logger ?? LocalLogger();

  final ProjectRepository _repo;
  final LocalLogger _logger;

  static const List<InstalledFont> builtInFonts = <InstalledFont>[
    InstalledFont(familyName: 'Inter', filePath: '', isBuiltIn: true),
    InstalledFont(familyName: 'JetBrainsMono', filePath: '', isBuiltIn: true),
  ];

  final List<InstalledFont> _customFonts = <InstalledFont>[];
  final Set<String> _loadedFamilies = <String>{'Inter', 'JetBrainsMono'};
  bool _initialized = false;

  List<InstalledFont> get availableFonts => <InstalledFont>[
        ...builtInFonts,
        ..._customFonts,
      ];

  Future<String> _fontsDirPath() async {
    final root = await _repo.projectsRootPath();
    final dir = p.join(root, 'fonts');
    await Directory(dir).create(recursive: true);
    return dir;
  }

  Future<String> _manifestPath() async {
    final dir = await _fontsDirPath();
    return p.join(dir, 'fonts.json');
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    final path = await _manifestPath();
    final file = File(path);
    if (!await file.exists()) return;

    try {
      final raw = await file.readAsString();
      final decoded = (jsonDecode(raw) as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(InstalledFont.fromJson)
          .toList();
      _customFonts.clear();
      for (final font in decoded) {
        if (await File(font.filePath).exists()) {
          await _loadIntoEngine(font.familyName, font.filePath);
          _customFonts.add(font);
        }
      }
    } catch (e) {
      _logger.warn('Fonts', 'Could not load custom font manifest: $e');
    }
  }

  /// Copies [sourcePath] (`.ttf` / `.otf`) into Cutkel's local fonts folder,
  /// registers it immediately with Flutter's HarfBuzz text shaper, and persists
  /// it for reuse across all projects.
  Future<InstalledFont> importFont(String sourcePath) async {
    await initialize();
    final ext = p.extension(sourcePath).toLowerCase();
    if (ext != '.ttf' && ext != '.otf') {
      throw FormatException('Unsupported font format "$ext". Select .ttf or .otf.');
    }

    final baseName = p.basenameWithoutExtension(sourcePath)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\- ]'), '')
        .trim();
    final familyName = baseName.isEmpty ? 'CustomFont' : baseName;

    final fontsDir = await _fontsDirPath();
    final destFileName = '${familyName.replaceAll(' ', '_')}$ext';
    final destPath = p.join(fontsDir, destFileName);
    await File(sourcePath).copy(destPath);
    await _loadIntoEngine(familyName, destPath);

    final installed = InstalledFont(familyName: familyName, filePath: destPath);
    _customFonts.removeWhere((f) => f.familyName == familyName);
    _customFonts.add(installed);
    await _saveManifest();
    _logger.info('Fonts', 'Imported custom font "$familyName"');
    return installed;
  }

  Future<void> removeFont(String familyName) async {
    await initialize();
    final idx = _customFonts.indexWhere((f) => f.familyName == familyName);
    if (idx < 0) return;
    final removed = _customFonts.removeAt(idx);
    final file = File(removed.filePath);
    if (await file.exists()) {
      await file.delete();
    }
    await _saveManifest();
  }

  Future<void> _saveManifest() async {
    final path = await _manifestPath();
    final encoded = const JsonEncoder.withIndent('  ')
        .convert(_customFonts.map((f) => f.toJson()).toList());
    await writeFileAtomic(path, encoded);
  }

  Future<void> _loadIntoEngine(String familyName, String filePath) async {
    if (_loadedFamilies.contains(familyName)) return;
    final bytes = await File(filePath).readAsBytes();
    final loader = FontLoader(familyName)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
    _loadedFamilies.add(familyName);
  }
}
