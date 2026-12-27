import 'dart:ui';

/// Supported offline UI languages in Cutkel (matching Scankel's Kosmoric suite).
enum AppLanguage {
  en(
    code: 'en',
    nativeName: 'English',
    subtitle: 'LTR',
    isRtl: false,
  ),
  ckb(
    code: 'ckb',
    nativeName: 'کوردی (سۆرانی)',
    subtitle: 'Kurdish Sorani · RTL',
    isRtl: true,
  ),
  ar(
    code: 'ar',
    nativeName: 'العربية',
    subtitle: 'Arabic · RTL',
    isRtl: true,
  );

  const AppLanguage({
    required this.code,
    required this.nativeName,
    required this.subtitle,
    required this.isRtl,
  });

  final String code;
  final String nativeName;
  final String subtitle;
  final bool isRtl;

  Locale get locale => Locale(code);

  TextDirection get textDirection =>
      isRtl ? TextDirection.rtl : TextDirection.ltr;

  static AppLanguage fromCode(String? code) => switch (code?.toLowerCase().trim()) {
        'ckb' => AppLanguage.ckb,
        'ar' => AppLanguage.ar,
        _ => AppLanguage.en,
      };
}
