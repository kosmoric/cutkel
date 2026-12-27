import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/editor_constants.dart';
import 'core/l10n/app_language.dart';
import 'core/l10n/app_localizations.dart';
import 'core/theme/app_theme.dart';
import 'features/shell/cutkel_shell_screen.dart';
import 'services/providers.dart';

class CutkelApp extends ConsumerWidget {
  const CutkelApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final langCode = ref.watch(
      settingsProvider.select((s) => s.asData?.value.languageCode ?? 'en'),
    );
    final language = AppLanguage.fromCode(langCode);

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
        locale: language.locale,
        supportedLocales: CutkelLocalizations.supportedLocales,
        localizationsDelegates: CutkelLocalizations.localizationsDelegates,
        builder: (context, child) {
          return Directionality(
            textDirection: language.textDirection,
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: const CutkelShellScreen(),
      ),
    );
  }
}
