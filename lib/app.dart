import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/editor_constants.dart';
import 'core/theme/app_theme.dart';
import 'features/projects/project_hub_screen.dart';

class CutkelApp extends StatelessWidget {
  const CutkelApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: AppTheme.surface,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: AppTheme.background,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: AppTheme.border,
      ),
      child: MaterialApp(
        title: EditorConstants.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.buildDarkTheme(),
        home: const ProjectHubScreen(),
      ),
    );
  }
}
