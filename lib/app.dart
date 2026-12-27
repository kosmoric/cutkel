import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/editor_constants.dart';
import 'core/theme/app_theme.dart';
import 'features/shell/cutkel_shell_screen.dart';

class CutkelApp extends StatelessWidget {
  const CutkelApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: MaterialApp(
        title: EditorConstants.appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.buildDarkTheme(),
        home: const CutkelShellScreen(),
      ),
    );
  }
}
