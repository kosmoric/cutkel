import 'package:cutkel/app.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:cutkel/features/editor/mobile/mobile_bottom_toolbar.dart';
import 'package:cutkel/features/export/export_dialog.dart';
import 'package:cutkel/features/projects/projects_controller.dart';
import 'package:cutkel/services/providers.dart';
import 'package:cutkel/services/storage/local_project_repository.dart';
import 'package:cutkel/services/storage/settings_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

  testWidgets('Project Hub respects Android status & gesture insets at 390px',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 34);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          projectListProvider.overrideWith(_EmptyProjectListNotifier.new),
        ],
        child: const CutkelApp(),
      ),
    );
    await tester.pumpAndSettle();

    final logoTop = tester.getTopLeft(find.text('Cutkel')).dy;
    final footerBottom = tester.getBottomLeft(find.text('Built by Kosmoric')).dy;
    final searchWidth = tester.getSize(find.byType(TextField)).width;

    expect(logoTop, greaterThanOrEqualTo(48));
    expect(footerBottom, lessThanOrEqualTo(844 - 34));
    expect(searchWidth, greaterThan(220));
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
    expect(find.text('v1.2.4 · MIT License'), findsOneWidget);
    expect(
      find.text('Built by Kosmoric — Free, Open-Source & Offline'),
      findsOneWidget,
    );
    expect(find.text('MORE BY KOSMORIC'), findsOneWidget);
    expect(find.text('Kynstel'), findsOneWidget);
    expect(find.text('Scankel'), findsOneWidget);
    expect(find.text('kosmoric.github.io/cutkel'), findsOneWidget);
    expect(find.text('github.com/kosmoric/cutkel'), findsOneWidget);
    expect(find.text('kosmoric.github.io/scankel'), findsOneWidget);
  });

  testWidgets('Pro Export Dialog fits cleanly on both desktop and mobile', (tester) async {
    final project = CutkelProject(
      id: 'p_exp',
      name: 'Export Layout Test',
      createdAtMs: 1,
      updatedAtMs: 1,
      assets: const <MediaAsset>[
        MediaAsset(
          id: 'v1',
          type: MediaAssetType.video,
          path: 'C:/fake/v.mp4',
          displayName: 'v.mp4',
          durationMs: 10000,
          hasAudio: true,
        ),
      ],
      videoClips: const <VideoClip>[
        VideoClip(id: 'vc1', assetId: 'v1', sourceInMs: 0, sourceOutMs: 10000),
      ],
    );

    for (final size in <Size>[const Size(1280, 720), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            projectRepositoryProvider.overrideWithValue(
              LocalProjectRepository(rootOverridePath: r'C:\Cutkel\build\test_tmp'),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () => showExportDialog(
                    context: ctx,
                    project: project,
                    projectDir: r'C:\Cutkel\build\test_tmp\p_exp',
                  ),
                  child: const Text('Open Export'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Export'));
      await tester.pumpAndSettle();

      expect(find.text('Export MP4'), findsWidgets);
      expect(find.text('2160p'), findsOneWidget);
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GIF'));
      await tester.pumpAndSettle();
      expect(find.text('Export GIF'), findsWidgets);
      await tester.tap(find.text('MP3'));
      await tester.pumpAndSettle();
      expect(find.text('Export MP3'), findsWidgets);
      await tester.tap(find.text('WAV'));
      await tester.pumpAndSettle();
      expect(find.text('Export WAV'), findsWidgets);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('New Project dialog shows 6 presets plus Custom W:H on mobile',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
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

    await tester.tap(find.text('Create First Project'));
    await tester.pumpAndSettle();

    for (final label in <String>['16:9', '9:16', '1:1', '4:5', '4:3', '21:9']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Custom Ratio (W : H)'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    // 0: search bar behind dialog, 1: project name, 2: width, 3: height
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.at(2), '3');
    await tester.enterText(fields.at(3), '2');
    await tester.pumpAndSettle();
    expect(find.text('3:2'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  test('AspectRatioPreset computes even dimensions for 4:5, 4:3, 21:9, and Custom',
      () {
    expect(AspectRatioPreset.portrait4x5.exportDimensions(1080), (width: 1080, height: 1350));
    expect(AspectRatioPreset.classic4x3.exportDimensions(1080), (width: 1440, height: 1080));
    expect(AspectRatioPreset.cinema21x9.exportDimensions(1080), (width: 2520, height: 1080));
    expect(
      AspectRatioPreset.custom.exportDimensions(1080, customWidth: 3, customHeight: 2),
      (width: 1620, height: 1080),
    );
    expect(
      AspectRatioPreset.custom.exportDimensions(1080, customWidth: 1080, customHeight: 1350),
      (width: 1080, height: 1350),
    );
    expect(
      AspectRatioPreset.custom.resolveLabel(customWidth: 1920, customHeight: 1080),
      '16:9',
    );
  });

  testWidgets('MobileBottomToolbar swaps cleanly between default and selected clip states',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: null,
            isReversed: false,
            canDetachAudio: false,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
    expect(find.text('Overlay'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: const SelectedClipRef(
              track: TrackKind.video,
              clipId: 'v1',
            ),
            isReversed: true,
            canDetachAudio: true,
            canReorderVideo: true,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.chevron_left), findsOneWidget);
    expect(find.text('Split'), findsOneWidget);
    expect(find.text('Speed'), findsOneWidget);
    expect(find.text('Fade'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Reorder'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Reorder'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Reversed'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Reversed'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MobileBottomToolbar(
            selection: const SelectedClipRef(
              track: TrackKind.text,
              clipId: 't1',
            ),
            isReversed: false,
            canDetachAudio: false,
            onDeselect: () {},
            onAction: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Style'), findsOneWidget);
    expect(find.text('Font'), findsOneWidget);
    expect(find.text('Animate'), findsOneWidget);
  });

  test('TextClip persists rotationDeg in JSON and toExportKeyframes', () {
    const clip = TextClip(
      id: 'txt_rot',
      timelineStartMs: 500,
      durationMs: 3000,
      text: 'سڵاو کوردستان',
      rotationDeg: -30.0,
      enterAnimation: TextAnimationType.fade,
    );

    final roundTrip = TextClip.fromJson(clip.toJson());
    expect(roundTrip.rotationDeg, -30.0);

    final wrapped = clip.copyWith(rotationDeg: 270.0);
    expect(wrapped.rotationDeg, -90.0);

    final exportKfs = roundTrip.toExportKeyframes();
    expect(exportKfs, isNotEmpty);
    for (final kf in exportKfs) {
      expect(kf.rotationDeg, -30.0);
    }
  });
}
