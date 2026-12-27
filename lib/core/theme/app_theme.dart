import 'package:material_ui/material_ui.dart';

/// Centralized strict minimalist monochrome black-and-white design system
/// for Cutkel (Kosmoric / Kynstel / Scankel brand identity).
///
/// Every screen (Project Hub, Editor, Timeline, Inspector, Export, Settings,
/// and Dialogs) must read colors and styles strictly from [AppTheme].
abstract final class AppTheme {
  // Core surfaces
  static const Color background = Color(0xFF09090B); // Deep matte black
  static const Color surface = Color(0xFF111113); // Panels, bars, modals, cards
  static const Color elevated = Color(0xFF1C1C1F); // Controls, inputs, hover
  static const Color border = Color(0xFF27272A); // Crisp 1px hairline border
  static const Color borderStrong = Color(0xFF3F3F46); // Focused/hover divider

  // Primary monochrome accent
  static const Color accent = Color(0xFFFFFFFF); // Pure white
  static const Color onAccent = Color(0xFF09090B); // Deep matte black on white
  static const Color accentSoft = Color(0x1EFFFFFF); // Subtle white tint

  // Typography & iconography
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFA1A1AA);
  static const Color textMuted = Color(0xFF71717A);

  // Timeline monochrome tokens
  static const Color timelineTrackBg = Color(0xFF0D0D10);
  static const Color clipVideoBg = Color(0xFF18181B);
  static const Color clipVideoBorder = Color(0xFF2E2E32);
  static const Color clipOverlayBg = Color(0xFF1E1E21);
  static const Color clipOverlayBorder = Color(0xFF36363C);
  static const Color clipAudioBg = Color(0xFF222226);
  static const Color clipAudioBorder = Color(0xFF3A3A40);
  static const Color clipTextBg = Color(0xFF2A2A2F);
  static const Color clipTextBorder = Color(0xFF45454C);
  static const Color clipSelectedBorder = Color(0xFFFFFFFF);
  static const Color playhead = Color(0xFFFFFFFF);
  static const Color scrim = Color(0xB809090B);
  static const Color scrimSoft = Color(0x4009090B);
  static const Color canvasBlack = Color(0xFF000000);
  static const Color tooltipBg = Color(0xFF111113);

  // Obsidian Hub tokens (Scankel-parity true OLED monochrome hierarchy)
  static const Color hubBackground = Color(0xFF000000); // True pure black canvas
  static const Color hubSheetBg = Color(0xFF0F0F11); // Elevated rounded Recents sheet
  static const Color hubCardBg = Color(0xFF0B0B0D); // Obsidian card fill (Projects/Settings)
  static const Color hubInputBg = Color(0xFF151517); // Sleek dark search input fill
  static const Color hubHairline = Color(0xFF1F1F23); // Calm 1px hairline border/divider
  static const Color hubCircleBg = Color(0xFF141416); // Matte dark circular tool fill
  static const Color hubCircleBorder = Color(0xFF1E1E22); // Subtle circular tool outline
  static const Color hubCapsuleBg = Color(0xFF0A0A0C); // Category capsule dark track

  // Subtle Smoked Liquid Glass tokens (strictly monochrome obsidian + white specular)
  static const Color glassSurface = Color(0xD1141417); // #141417 @ ~0.82 alpha
  static const Color glassSurfaceSubtle = Color(0xE0101013); // #101013 @ ~0.88 alpha
  static const Color glassSurfaceDialog = Color(0xD6141417); // #141417 @ ~0.84 alpha
  static const Color glassDockSurface = Color(0xBA0E0E11); // #0E0E11 @ ~0.73 translucent obsidian glass
  static const Color glassBorderTop = Color(0x2EFFFFFF); // 18% white top specular rim
  static const Color glassBorderBottom = Color(0x14FFFFFF); // 8% white bottom specular rim
  static const Color glassPillFill = Color(0x0DFFFFFF); // 5% subtle clear glass lens
  static const Color glassPillDarkFill = Color(0x0DFFFFFF); // Clear smoked glass ring lens
  static const Color glassPillGradientTop = Color(0x18FFFFFF); // 9.5% subtle liquid glass top sheen
  static const Color glassPillGradientMid = Color(0x0BFFFFFF); // 4.5% mid glass body
  static const Color glassPillGradientBottom = Color(0x06FFFFFF); // 2.5% soft bottom fade
  static const Color glassPillBorderTop = Color(0x42FFFFFF); // 26% white pill top rim
  static const Color glassPillBorderBottom = Color(0x1AFFFFFF); // 10% white pill bottom rim
  static const Color glassInactiveIcon = Color(0xFF9A9AA0); // Clean neutral silver-gray inactive
  static const Color quickCircleBg = Color(0xFF141416); // Calm dark circle fill
  static const Color glassShadow = Color(0x52000000); // Soft ambient drop shadow

  /// Tabular monospace style for exact timecodes (`MM:SS.cc`).
  static const TextStyle monoStyle = TextStyle(
    fontFamily: 'JetBrainsMono',
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    color: textPrimary,
  );

  /// Builds Cutkel's global monochrome Material dark theme.
  static ThemeData buildDarkTheme() {
    const colorScheme = ColorScheme.dark(
      primary: accent,
      onPrimary: onAccent,
      secondary: textSecondary,
      onSecondary: onAccent,
      surface: surface,
      onSurface: textPrimary,
      error: textPrimary,
      onError: onAccent,
      outline: border,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      canvasColor: surface,
      cardColor: surface,
      dividerColor: border,
      fontFamily: 'Inter',
      iconTheme: const IconThemeData(color: textPrimary, size: 18),
      textTheme: const TextTheme(
        headlineSmall: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          color: textPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: textPrimary,
        ),
        titleSmall: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w400,
          color: textPrimary,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: textSecondary,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.3,
          color: textMuted,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: textPrimary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: border),
        ),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.5,
          color: textPrimary,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: elevated,
        contentTextStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 12.5,
          color: textPrimary,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: borderStrong),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 400),
        decoration: BoxDecoration(
          color: tooltipBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderStrong),
        ),
        textStyle: const TextStyle(
          color: textPrimary,
          fontSize: 11,
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 2.5,
        activeTrackColor: accent,
        inactiveTrackColor: border,
        thumbColor: accent,
        overlayColor: accentSoft,
        disabledActiveTrackColor: textMuted,
        disabledInactiveTrackColor: border,
        disabledThumbColor: textMuted,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return onAccent;
          return textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return elevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return borderStrong;
        }),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: elevated,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: elevated,
        contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: const BorderSide(color: accent, width: 1.1),
        ),
        hintStyle: const TextStyle(color: textMuted, fontSize: 12),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          disabledBackgroundColor: elevated,
          disabledForegroundColor: textMuted,
          elevation: 0,
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          backgroundColor: surface,
          disabledForegroundColor: textMuted,
          side: const BorderSide(color: border),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: textSecondary,
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: textSecondary,
          disabledForegroundColor: textMuted,
          hoverColor: elevated,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(borderStrong),
        radius: const Radius.circular(3),
        thickness: WidgetStateProperty.all(5),
      ),
    );
  }
}
