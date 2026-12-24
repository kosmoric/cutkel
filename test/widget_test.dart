import 'dart:ui';

import 'package:cutkel/app.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/features/projects/projects_controller.dart';
import 'package:cutkel/services/providers.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyProjectListNotifier extends ProjectListNotifier {
  @override
  Future<List<ProjectSummary>> build() async => const <ProjectSummary>[];
}

void main() {
  testWidgets('Project Hub renders clean offline empty state', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cutkel'), findsOneWidget);
    expect(find.text('OFFLINE'), findsOneWidget);
    expect(find.text('No local projects yet'), findsOneWidget);
    expect(find.text('Create First Project'), findsOneWidget);
  });

  testWidgets('Project Hub top bar fits at narrow 800px width', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cutkel'), findsOneWidget);
    expect(find.text('No local projects yet'), findsOneWidget);
    expect(find.text('Built by Kosmoric'), findsOneWidget);
  });

  testWidgets('Tapping footer opens Settings & About screen', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
          projectRepositoryProvider.overrideWithValue(
            LocalProjectRepository(rootOverridePath: r'C:\Cutkel\build\test_tmp'),
          ),
          ffmpegStatusProvider.overrideWith(
            (ref) async => const FfmpegToolStatus(
              isAvailable: true,
              sourceLabel: 'Bundled',
              hasLibx264: true,
              hasAac: true,
            ),
          ),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Built by Kosmoric'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('LOCAL STORAGE USED'), findsOneWidget);
    expect(find.text('ABOUT'), findsOneWidget);
    expect(find.text('v1.0.0 · MIT License'), findsOneWidget);
    expect(
      find.text('Built by Kosmoric — Free, Open-Source & Offline'),
      findsOneWidget,
    );
    expect(find.text('MORE BY KOSMORIC'), findsOneWidget);
    expect(find.text('Kynstel'), findsOneWidget);
    expect(find.text('Scankel'), findsOneWidget);
    expect(find.text('github.com/kosmoric/cutkel'), findsOneWidget);
    expect(find.text('github.com/kosmoric/scankel'), findsOneWidget);
  });
}
