import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';

/// Complete, zero-dependency local localization bundle for Cutkel supporting:
/// - **English (`en`, LTR)**
/// - **کوردی سۆرانی (`ckb`, RTL)** — natural Central Kurdish terminology
/// - **العربية (`ar`, RTL)** — clean Arabic translations
///
/// Includes safe `MaterialLocalizations` / `CupertinoLocalizations` /
/// `WidgetsLocalizations` fallback delegates so selecting `Locale('ckb')`
/// NEVER throws `No MaterialLocalizations found` in dialogs, menus, or fields.
class CutkelLocalizations {
  const CutkelLocalizations(this.language);

  final AppLanguage language;

  bool get isRtl => language.isRtl;
  TextDirection get textDirection => language.textDirection;

  static const CutkelLocalizations english =
      CutkelLocalizations(AppLanguage.en);

  static CutkelLocalizations of(BuildContext context) {
    return Localizations.of<CutkelLocalizations>(
          context,
          CutkelLocalizations,
        ) ??
        english;
  }

  static const LocalizationsDelegate<CutkelLocalizations> delegate =
      _CutkelLocalizationsDelegate();

  /// Full list of localization delegates to pass into [MaterialApp].
  /// Places safe `ckb` fallback delegates right after Flutter's built-in
  /// global delegates so `Locale('ckb')` resolves RTL system widgets cleanly.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    _CkbMaterialLocalizationsFallbackDelegate(),
    _CkbCupertinoLocalizationsFallbackDelegate(),
    _CkbWidgetsLocalizationsFallbackDelegate(),
  ];

  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ckb'),
    Locale('ar'),
  ];

  String _pick({
    required String en,
    required String ckb,
    required String ar,
  }) =>
      switch (language) {
        AppLanguage.en => en,
        AppLanguage.ckb => ckb,
        AppLanguage.ar => ar,
      };

  // ---------------------------------------------------------------------------
  // Navigation & Shell
  // ---------------------------------------------------------------------------
  String get navHome => _pick(en: 'Home', ckb: 'سەرەکی', ar: 'الرئيسية');
  String get navProjects => _pick(en: 'Projects', ckb: 'پڕۆژەکان', ar: 'المشاريع');
  String get navTools => _pick(en: 'Tools', ckb: 'ئامرازەکان', ar: 'الأدوات');
  String get navSettings => _pick(en: 'Settings', ckb: 'ڕێکخستنەکان', ar: 'الإعدادات');

  String get badgeOnDevice => _pick(en: 'ON-DEVICE', ckb: 'لەسەر ئامێر', ar: 'على الجهاز');
  String get badgePrivateNoAds =>
      _pick(en: 'PRIVATE · NO ADS', ckb: 'تایبەت · بێ ڕیکلام', ar: 'خاص · بلا إعلانات');

  // ---------------------------------------------------------------------------
  // Common Actions
  // ---------------------------------------------------------------------------
  String get actionNew => _pick(en: 'New', ckb: 'نوێ', ar: 'جديد');
  String get actionNewProject =>
      _pick(en: 'New Project', ckb: 'پڕۆژەی نوێ', ar: 'مشروع جديد');
  String get actionNewProjectLower =>
      _pick(en: 'New project', ckb: 'پڕۆژەی نوێ', ar: 'مشروع جديد');
  String get actionImportMedia =>
      _pick(en: 'Import Media', ckb: 'هاوردەکردن', ar: 'استيراد وسائط');
  String get actionSave => _pick(en: 'Save', ckb: 'پاشەکەوتکردن', ar: 'حفظ');
  String get actionSaveToDevice =>
      _pick(en: 'Save to Device', ckb: 'پاشەکەوت لە ئامێر', ar: 'حفظ على الجهاز');
  String get actionShare => _pick(en: 'Share', ckb: 'هاوبەشکردن', ar: 'مشاركة');
  String get actionExport => _pick(en: 'Export', ckb: 'هەناردەکردن', ar: 'تصدير');
  String get actionCancel => _pick(en: 'Cancel', ckb: 'پاشگەزبوونەوە', ar: 'إلغاء');
  String get actionDelete => _pick(en: 'Delete', ckb: 'سڕینەوە', ar: 'حذف');
  String get actionRename => _pick(en: 'Rename', ckb: 'ناوگۆڕین', ar: 'إعادة تسمية');
  String get actionDuplicate =>
      _pick(en: 'Duplicate', ckb: 'دووبارەکردنەوە', ar: 'تكرار');
  String get actionDone => _pick(en: 'Done', ckb: 'تەواو', ar: 'تم');
  String get actionReset => _pick(en: 'Reset', ckb: 'ڕێکخستنەوە', ar: 'إعادة ضبط');
  String get actionRetry => _pick(en: 'Retry', ckb: 'دووبارە هەوڵدانەوە', ar: 'إعادة المحاولة');
  String get actionBack => _pick(en: 'Back', ckb: 'گەڕانەوە', ar: 'رجوع');
  String get actionAll => _pick(en: 'All', ckb: 'هەمووی', ar: 'الكل');
  String get actionViewAll => _pick(en: 'View All', ckb: 'بینینی هەمووی', ar: 'عرض الكل');
  String get actionOpen => _pick(en: 'Open', ckb: 'کردنەوە', ar: 'فتح');
  String get actionBrowse => _pick(en: 'Browse', ckb: 'گەڕان', ar: 'تصفح');
  String get actionRemove => _pick(en: 'Remove', ckb: 'لابردن', ar: 'إزالة');
  String get actionImport => _pick(en: 'Import', ckb: 'هاوردەکردن', ar: 'استيراد');
  String get actionDownload => _pick(en: 'Download', ckb: 'داگرتن', ar: 'تنزيل');

  // ---------------------------------------------------------------------------
  // Home & Projects Hub
  // ---------------------------------------------------------------------------
  String get searchHint => _pick(en: 'Search', ckb: 'گەڕان', ar: 'بحث');
  String get searchLocalProjectsHint => _pick(
        en: 'Search local projects...',
        ckb: 'گەڕان لە پڕۆژەکاندا...',
        ar: 'ابحث في المشاريع المحلية...',
      );
  String get recentsTitle => _pick(en: 'Recents', ckb: 'دوایینەکان', ar: 'الأخيرة');
  String get allProjects =>
      _pick(en: 'All Projects', ckb: 'هەموو پڕۆژەکان', ar: 'كل المشاريع');
  String allProjectsCount(int count) => _pick(
        en: 'All Projects ($count)',
        ckb: 'هەموو پڕۆژەکان ($count)',
        ar: 'كل المشاريع ($count)',
      );
  String get noLocalProjectsYet => _pick(
        en: 'No local projects yet',
        ckb: 'هێشتا هیچ پڕۆژەیەک نییە',
        ar: 'لا توجد مشاريع محلية بعد',
      );
  String get emptyProjectsSubtitle => _pick(
        en: 'Create a project or import local media to start editing. Everything stays on your device.',
        ckb: 'پڕۆژەیەکی نوێ دروست بکە یان ڤیدیۆ هاوردە بکە. هەموو شتێک لەسەر ئامێرەکەت دەمێنێتەوە.',
        ar: 'أنشئ مشروعًا أو استورد وسائط محلية لبدء التحرير. كل شيء يبقى على جهازك.',
      );
  String get sortLastModified =>
      _pick(en: 'Last modified', ckb: 'دوایین دەستکاری', ar: 'آخر تعديل');
  String get sortNameAsc =>
      _pick(en: 'Name (A–Z)', ckb: 'ناو (أ–ی)', ar: 'الاسم (أ–ي)');
  String get sortDuration =>
      _pick(en: 'Duration', ckb: 'ماوە', ar: 'المدة');
  String get deleteProjectTitle =>
      _pick(en: 'Delete Project?', ckb: 'سڕینەوەی پڕۆژە؟', ar: 'حذف المشروع؟');
  String deleteProjectConfirm(String name) => _pick(
        en: 'Remove "$name" and its local thumbnails/waveforms? Your original media files will NOT be deleted.',
        ckb: 'سڕینەوەی "$name" و کاشە ناوخۆییەکانی؟ فایلە سەرەکییەکانت ناسڕێنەوە.',
        ar: 'إزالة "$name" وملفات الذاكرة المؤقتة المحلية؟ لن يتم حذف ملفاتك الأصلية.',
      );
  String get renameProjectTitle =>
      _pick(en: 'Rename Project', ckb: 'گۆڕینی ناوی پڕۆژە', ar: 'إعادة تسمية المشروع');
  String get projectNameLabel =>
      _pick(en: 'Project name', ckb: 'ناوی پڕۆژە', ar: 'اسم المشروع');
  String get aspectRatioLabel =>
      _pick(en: 'Aspect ratio', ckb: 'ڕێژەی شاشە', ar: 'نسبة العرض');
  String get actionCreate =>
      _pick(en: 'Create', ckb: 'دروستکردن', ar: 'إنشاء');
  String get openFolder =>
      _pick(en: 'Open Folder', ckb: 'کردنەوەی فۆڵدەر', ar: 'فتح المجلد');
  String get cancelExport =>
      _pick(en: 'Cancel Export', ckb: 'وەستاندنی هەناردەکردن', ar: 'إلغاء التصدير');
  String get exportCompleteTitle =>
      _pick(en: 'Export Complete', ckb: 'هەناردەکردن تەواوبوو', ar: 'اكتمل التصدير');
  String get exportFormatLabel =>
      _pick(en: 'Format', ckb: 'فۆرمات', ar: 'الصيغة');
  String get toolReady => _pick(en: 'Ready', ckb: 'ئامادەیە', ar: 'جاهز');
  String get toolChange => _pick(en: 'Change', ckb: 'گۆڕین', ar: 'تغيير');
  String get toolSavedToDevice => _pick(
        en: 'Saved to device',
        ckb: 'پاشەکەوتکرا لە ئامێرەکە',
        ar: 'تم الحفظ على الجهاز',
      );
  String copiedLink(String url) => _pick(
        en: 'Copied $url',
        ckb: 'کۆپیکرا: $url',
        ar: 'تم النسخ: $url',
      );
  String get copyLinkTooltip =>
      _pick(en: 'Copy link', ckb: 'کۆپیکردنی بەستەر', ar: 'نسخ الرابط');
  String get recalculateStorageTooltip => _pick(
        en: 'Recalculate storage',
        ckb: 'هەژمارکردنەوەی بیرگە',
        ar: 'إعادة حساب التخزين',
      );
  String get collapseSidebar =>
      _pick(en: 'Collapse sidebar', ckb: 'بچووککردنەوەی پەڕەکە', ar: 'طي الشريط الجانبي');
  String get expandSidebar =>
      _pick(en: 'Expand sidebar', ckb: 'فراوانکردنی پەڕەکە', ar: 'توسيع الشريط الجانبي');
  String noProjectsMatch(String query) => _pick(
        en: 'No projects match "$query"',
        ckb: 'هیچ پڕۆژەیەک نەدۆزرایەوە بۆ "$query"',
        ar: 'لا توجد مشاريع تطابق "$query"',
      );

  // Home Quick Tools Short Labels
  String get quickTrimShort => _pick(en: 'Quick Trim', ckb: 'بڕینی خێرا', ar: 'قص سريع');
  String get quickCompressShort => _pick(en: 'Compress', ckb: 'پەستاندن', ar: 'ضغط');
  String get quickToAudioShort => _pick(en: 'To Audio', ckb: 'بۆ دەنگ', ar: 'إلى صوت');
  String get quickMergeShort => _pick(en: 'Merge', ckb: 'لێکدان', ar: 'دمج');

  // ---------------------------------------------------------------------------
  // Tools Hub & Categories
  // ---------------------------------------------------------------------------
  String get searchToolsHint =>
      _pick(en: 'Search tools...', ckb: 'گەڕان لە ئامرازەکان...', ar: 'ابحث في الأدوات...');
  String get catCompress => _pick(en: 'Compress', ckb: 'پەستاندن', ar: 'ضغط');
  String get catEdit => _pick(en: 'Edit', ckb: 'دەستکاری', ar: 'تحرير');
  String get catQuickEdit =>
      _pick(en: 'Quick Edit', ckb: 'دەستکاری خێرا', ar: 'تحرير سريع');
  String get catAudio => _pick(en: 'Audio', ckb: 'دەنگ', ar: 'صوت');
  String get catConvert => _pick(en: 'Convert', ckb: 'گۆڕین', ar: 'تحويل');

  String get toolCompressVideo =>
      _pick(en: 'Compress Video', ckb: 'پەستاندنی ڤیدیۆ', ar: 'ضغط الفيديو');
  String get toolCompressImage =>
      _pick(en: 'Compress Image', ckb: 'پەستاندنی وێنە', ar: 'ضغط الصور');
  String get toolQuickTrim =>
      _pick(en: 'Quick Trim', ckb: 'بڕینی خێرا', ar: 'قص سريع');
  String get toolVideoToAudio =>
      _pick(en: 'Video to Audio', ckb: 'ڤیدیۆ بۆ دەنگ', ar: 'فيديو إلى صوت');
  String get toolTextToSpeech =>
      _pick(en: 'Text to Speech', ckb: 'دەق بۆ دەنگ', ar: 'نص إلى كلام');
  String get toolMergeVideos =>
      _pick(en: 'Merge Videos', ckb: 'لێکدانی ڤیدیۆ', ar: 'دمج الفيديوهات');
  String get toolMuteVideo =>
      _pick(en: 'Mute Video', ckb: 'بێدەنگکردنی ڤیدیۆ', ar: 'كتم الفيديو');
  String get toolSpeedReverse =>
      _pick(en: 'Speed & Reverse', ckb: 'خێرایی و پێچەوانە', ar: 'السرعة والعكس');
  String get toolResize =>
      _pick(en: 'Resize', ckb: 'قەبارەگۆڕین', ar: 'تغيير الحجم');
  String get toolFormatConverter =>
      _pick(en: 'Format Converter', ckb: 'گۆڕینی فۆرمات', ar: 'محول الصيغ');
  String get toolExtractFrame =>
      _pick(en: 'Extract Frame', ckb: 'دەرهێنانی وێنە', ar: 'استخراج إطار');
  String get toolBurnSubtitles =>
      _pick(en: 'Burn Subtitles', ckb: 'ژێرنووس چەسپاندن', ar: 'دمج الترجمة');
  String get toolRemoveSilence =>
      _pick(en: 'Remove Silence', ckb: 'لابردنی بێدەنگی', ar: 'إزالة الصمت');

  // ---------------------------------------------------------------------------
  // Settings Screen
  // ---------------------------------------------------------------------------
  String get sectionLanguage =>
      _pick(en: 'LANGUAGE', ckb: 'زمان', ar: 'اللغة');
  String get sectionLocalStorage =>
      _pick(en: 'LOCAL STORAGE USED', ckb: 'بیرگەی بەکارهاتوو', ar: 'التخزين المحلي المستخدم');
  String get sectionAbout =>
      _pick(en: 'ABOUT', ckb: 'دەربارە', ar: 'حول التطبيق');
  String get sectionMoreByKosmoric =>
      _pick(en: 'MORE BY KOSMORIC', ckb: 'زیاتر لە کۆسمۆریک', ar: 'المزيد من Kosmoric');
  String get sectionFfmpegEngine =>
      _pick(en: 'FFMPEG ENGINE', ckb: 'بزوێنەری FFMPEG', ar: 'محرك FFMPEG');
  String get clearCache =>
      _pick(en: 'Clear Cache', ckb: 'پاککردنەوەی کاش', ar: 'مسح الذاكرة المؤقتة');
  String get clearingCache =>
      _pick(en: 'Clearing...', ckb: 'پاکدەکرێتەوە...', ar: 'جاري المسح...');
  String get calculating =>
      _pick(en: 'Calculating...', ckb: 'هەژماردەکرێت...', ar: 'جاري الحساب...');
  String get cacheCleared =>
      _pick(en: 'Cache cleared', ckb: 'کاش پاککرایەوە', ar: 'تم مسح الذاكرة المؤقتة');
  String get aboutTagline => _pick(
        en: 'Built by Kosmoric — Free, Open-Source & On-Device',
        ckb: 'دروستکراوە لەلایەن Kosmoric — بێبەرامبەر، سەرچاوە کراوە و لەسەر ئامێر',
        ar: 'من تطوير Kosmoric — مجاني، مفتوح المصدر وعلى جهازك',
      );
  String get aboutPrinciples => _pick(
        en: 'Zero ads · Zero watermarks · Zero accounts · Private on-device storage.',
        ckb: 'بێ ڕیکلام · بێ نیشانەی ئاوی · بێ هەژمار · بیرگەی تایبەت لەسەر ئامێرەکەت.',
        ar: 'بدون إعلانات · بدون علامة مائية · بدون حسابات · تخزين محلي خاص على جهازك.',
      );
  String get websiteLabel => _pick(en: 'Website', ckb: 'ماڵپەڕ', ar: 'الموقع الإلكتروني');
  String get githubLabel => _pick(en: 'GitHub', ckb: 'گیتهەب', ar: 'جيت هب');

  // ---------------------------------------------------------------------------
  // Editor Toolbars, Inspector & Pro Editing Features
  // ---------------------------------------------------------------------------
  String get edEdit => _pick(en: 'Edit', ckb: 'دەستکاری', ar: 'تحرير');
  String get edAudio => _pick(en: 'Audio', ckb: 'دەنگ', ar: 'صوت');
  String get edText => _pick(en: 'Text', ckb: 'دەق', ar: 'نص');
  String get edOverlay => _pick(en: 'Overlay', ckb: 'چین', ar: 'تراكب');
  String get edSubtitles => _pick(en: 'Subtitles', ckb: 'ژێرنووس', ar: 'ترجمة');
  String get edRatio => _pick(en: 'Ratio', ckb: 'ڕێژە', ar: 'النسبة');
  String get edCanvas => _pick(en: 'Canvas', ckb: 'پاشبنەما', ar: 'الخلفية');
  String get edAdjust => _pick(en: 'Adjust', ckb: 'ڕەنگ', ar: 'تعديل');
  String get edSplit => _pick(en: 'Split', ckb: 'بڕین', ar: 'تقسيم');
  String get edSpeed => _pick(en: 'Speed', ckb: 'خێرایی', ar: 'السرعة');
  String get edVolume => _pick(en: 'Volume', ckb: 'دەنگ', ar: 'الصوت');
  String get edFade => _pick(en: 'Fade', ckb: 'کاڵبوونەوە', ar: 'تلاشي');
  String get edOpacity => _pick(en: 'Opacity', ckb: 'ڕوونی', ar: 'الشفافية');
  String get edCrop => _pick(en: 'Crop', ckb: 'بڕینەوە', ar: 'اقتصاص');
  String get edRotate => _pick(en: 'Rotate', ckb: 'سووڕانەوە', ar: 'تدوير');
  String get edReorder => _pick(en: 'Reorder', ckb: 'ڕیزکردن', ar: 'ترتيب');
  String get edKeyframe => _pick(en: 'Keyframe', ckb: 'کیفرەیم', ar: 'إطار مفتاحي');
  String get edFreeze => _pick(en: 'Freeze', ckb: 'وەستاندن', ar: 'تجميد');
  String get edSnapshot => _pick(en: 'Snapshot', ckb: 'وێنەگرتن', ar: 'لقطة');
  String get edReverse => _pick(en: 'Reverse', ckb: 'پێچەوانە', ar: 'عكس');
  String get edReversed => _pick(en: 'Reversed', ckb: 'پێچەوانەکراو', ar: 'معكوس');
  String get edDetach => _pick(en: 'Detach', ckb: 'جیاکردنەوە', ar: 'فصل الصوت');
  String get edStyle => _pick(en: 'Style', ckb: 'شێواز', ar: 'النمط');
  String get edFont => _pick(en: 'Font', ckb: 'فۆنت', ar: 'الخط');
  String get edVoice => _pick(en: 'Voice', ckb: 'خوێندنەوە', ar: 'قراءة');
  String get edAnimate => _pick(en: 'Animate', ckb: 'جووڵە', ar: 'حركة');

  // Pro Non-AI Feature Labels (v1.5.0)
  String get edChromaKey =>
      _pick(en: 'Chroma', ckb: 'کرۆما کی', ar: 'كروما كي');
  String get edChromaKeyTitle =>
      _pick(en: 'Chroma Key', ckb: 'کرۆما کی (لابردنی ڕەنگ)', ar: 'مفتاح الكروما');
  String get edMask => _pick(en: 'Mask', ckb: 'ماسک', ar: 'قناع');
  String get edMaskTitle =>
      _pick(en: 'Overlay Mask', ckb: 'ماسکی چین', ar: 'قناع التراكب');
  String get edCornerRadius =>
      _pick(en: 'Corner Radius', ckb: 'چەمانەوەی گۆشە', ar: 'استدارة الزوايا');
  String get edMaskSharp => _pick(en: 'Sharp', ckb: 'تیژ', ar: 'حاد');
  String get edMaskRounded => _pick(en: 'Rounded', ckb: 'چەماوە', ar: 'دائري الزوايا');
  String get edMaskCircle => _pick(en: 'Circle', ckb: 'بازنەیی', ar: 'دائري');

  String get edKeyColor => _pick(en: 'Key Color', ckb: 'ڕەنگی سەرەکی', ar: 'لون الإزالة');
  String get edPresetGreen => _pick(en: 'Green', ckb: 'سەوز', ar: 'أخضر');
  String get edPresetBlue => _pick(en: 'Blue', ckb: 'شین', ar: 'أزرق');
  String get edPresetBlack => _pick(en: 'Black', ckb: 'ڕەش', ar: 'أسود');
  String get edSimilarity =>
      _pick(en: 'Similarity', ckb: 'هاوشێوەیی', ar: 'التشابه');
  String get edEdgeBlend =>
      _pick(en: 'Edge Blend', ckb: 'نەرمکردنی لێوار', ar: 'تنعيم الحواف');

  String get edBrightness => _pick(en: 'Brightness', ckb: 'ڕووناکی', ar: 'السطوع');
  String get edContrast => _pick(en: 'Contrast', ckb: 'تۆخی', ar: 'التباين');
  String get edSaturation => _pick(en: 'Saturation', ckb: 'تێری ڕەنگ', ar: 'التشبع');
  String get edExposure => _pick(en: 'Exposure', ckb: 'تیشکدانەوە', ar: 'التعرض');
  String get edTemperature => _pick(en: 'Temperature', ckb: 'گەرمی ڕەنگ', ar: 'الحرارة');
  String get edVignette => _pick(en: 'Vignette', ckb: 'تاریککردنی لێوار', ar: 'تعتيم الحواف');
  String get edSharpen => _pick(en: 'Sharpen', ckb: 'تیژکردن', ar: 'الحدة');
  String get edCubeLut => _pick(en: '3D LUT (.cube)', ckb: 'LUT (.cube)', ar: 'ملف LUT (.cube)');
  String get edImportLut =>
      _pick(en: 'Import .cube LUT', ckb: 'هاوردەکردنی .cube', ar: 'استيراد .cube LUT');
  String get edRemoveLut =>
      _pick(en: 'Remove LUT', ckb: 'لابردنی LUT', ar: 'إزالة LUT');

  String get edAudioDsp =>
      _pick(en: 'AUDIO CLEANUP (LOCAL DSP)', ckb: 'پاککردنەوەی دەنگ (ناوخۆیی)', ar: 'تنقية الصوت (معالجة محلية)');
  String get edDenoise => _pick(en: 'Denoise', ckb: 'لابردنی ژاوەژاو', ar: 'إزالة الضوضاء');
  String get edNormalize =>
      _pick(en: 'Normalize', ckb: 'هاوسەنگکردن', ar: 'موازنة الصوت');

  // Auto Silence Remover (v1.6.0)
  String get edRemoveSilence =>
      _pick(en: 'Silence', ckb: 'بێدەنگی', ar: 'الصمت');
  String get silenceRemoverTitle => _pick(
        en: 'Auto Silence Remover',
        ckb: 'لابردنی بێدەنگی خۆکار',
        ar: 'إزالة الصمت تلقائيًا',
      );
  String get silenceRemoverSubtitle => _pick(
        en: 'Local DSP — detects and cuts dead air cleanly',
        ckb: 'چارەسەری ناوخۆیی — بێدەنگی و بۆشاییە زیادەکان دەدۆزێتەوە و دەبڕێت',
        ar: 'معالجة صوتية محلية — كشف وقص الفراغات الصامتة بدقة',
      );
  String get silenceThreshold =>
      _pick(en: 'Silence Threshold', ckb: 'ئاستی بێدەنگی', ar: 'عتبة الصمت');
  String get minSilenceDuration => _pick(
        en: 'Min Silence Duration',
        ckb: 'کەمترین ماوەی بێدەنگی',
        ar: 'أقل مدة للصمت',
      );
  String get speechPadding =>
      _pick(en: 'Speech Padding', ckb: 'پەراوێزی قسەکردن', ar: 'هامش الكلام');
  String get speechPaddingHint => _pick(
        en: 'Keep before & after speech so words never clip',
        ckb: 'پێش و دوای قسەکردن دەهێڵێتەوە تا وشەکان نەبڕێن',
        ar: 'الإبقاء على هامش قبل وبعد الكلام لمنع قص الكلمات',
      );
  String get detectSilence =>
      _pick(en: 'Analyze Audio', ckb: 'شیکردنەوەی دەنگ', ar: 'تحليل الصوت');
  String get analyzingSilence => _pick(
        en: 'Analyzing audio levels...',
        ckb: 'شیکردنەوەی ئاستی دەنگ...',
        ar: 'جاري تحليل مستويات الصوت...',
      );
  String get applyRemoveSilence =>
      _pick(en: 'Remove Silence', ckb: 'لابردنی بێدەنگی', ar: 'إزالة الصمت');
  String get noSilenceDetected => _pick(
        en: 'No silence detected at current threshold.',
        ckb: 'هیچ بێدەنگییەک نەدۆزرایەوە لەم ئاستەدا.',
        ar: 'لم يتم اكتشاف أي صمت عند العتبة الحالية.',
      );
  String silenceSummary(
    int gapCount,
    String removedSec,
    String beforeDur,
    String afterDur,
  ) =>
      _pick(
        en: 'Found $gapCount silent ${gapCount == 1 ? 'gap' : 'gaps'} · Removes $removedSec ($beforeDur → $afterDur)',
        ckb: '$gapCount بۆشایی بێدەنگ دۆزرایەوە · $removedSec لادەبرێت ($beforeDur → $afterDur)',
        ar: 'تم العثور على $gapCount فجوة صامتة · إزالة $removedSec ($beforeDur → $afterDur)',
      );

  // Proxy Editing Mode (v1.6.0)
  String get sectionProxyEditing =>
      _pick(en: 'PROXY EDITING', ckb: 'مۆدی پڕۆکسی', ar: 'وضع البروكسي');
  String get proxyModeTitle =>
      _pick(en: 'Proxy Mode (540p Preview)', ckb: 'مۆدی پڕۆکسی (پیشاندانی 540p)', ar: 'وضع البروكسي (معاينة 540p)');
  String get proxyModeSubtitle => _pick(
        en: 'Play lightweight editing proxies for smooth 4K scrubbing. Export always renders original full-resolution media.',
        ckb: 'فایلە سووکەکان بۆ گەڕانی نەرم لەسەر 4K بەکاردێنێت. هەناردەکردن هەمیشە بە کوالێتی سەرەکی دەمێنێتەوە.',
        ar: 'تشغيل نسخ خفيفة لتصفح سلس لملفات 4K. يتم التصدير دائمًا من الملفات الأصلية بالدقة الكاملة.',
      );
  String get autoProxyHighResTitle => _pick(
        en: 'Auto-generate for 4K / >1080p videos',
        ckb: 'دروستکردنی خۆکار بۆ ڤیدیۆی 4K / سەروو 1080p',
        ar: 'توليد تلقائي لفيديوهات 4K / أعلى من 1080p',
      );
  String get autoProxyHighResSubtitle => _pick(
        en: 'Automatically build editing proxies when importing high-res clips',
        ckb: 'دروستکردنی پڕۆکسی بە خۆکار لە کاتی هاوردەکردنی ڤیدیۆی کوالێتی بەرز',
        ar: 'إنشاء ملفات بروكسي تلقائيًا عند استيراد مقاطع عالية الدقة',
      );
  String get proxyPill => _pick(en: 'PROXY', ckb: 'پڕۆکسی', ar: 'بروكسي');
  String proxyGenerating(int done, int total) => _pick(
        en: 'PROXY $done/$total',
        ckb: 'پڕۆکسی $done/$total',
        ar: 'بروكسي $done/$total',
      );
  String get proxyTooltipOn => _pick(
        en: 'Proxy Mode ON — Preview uses 540p proxies; Export always uses original media',
        ckb: 'مۆدی پڕۆکسی چالاکە — پیشاندان بە 540p؛ هەناردەکردن هەمیشە بە کوالێتی سەرەکی',
        ar: 'وضع البروكسي مفعّل — المعاينة بدقة 540p والتصدير دائمًا بالجودة الأصلية',
      );
  String get proxyTooltipOff => _pick(
        en: 'Enable Proxy Mode for smoother 4K timeline playback',
        ckb: 'چالاککردنی مۆدی پڕۆکسی بۆ لێدانی نەرمتری 4K',
        ar: 'تفعيل وضع البروكسي لتشغيل أكثر سلاسة بدقة 4K',
      );

  // Desktop Pro Motion & Compositing (v1.7.0)
  String get edGraphEditor => _pick(
        en: 'EASING & GRAPH EDITOR',
        ckb: 'خاوکردنەوە و گراف ئێدیتەر',
        ar: 'التنعيم ومحرر المنحنيات',
      );
  String get edEasingLinear =>
      _pick(en: 'Linear', ckb: 'هێڵی', ar: 'خطي');
  String get edEasingEaseInOut =>
      _pick(en: 'Ease In-Out', ckb: 'نەرم ناو-دەرەوە', ar: 'سلس دخول-خروج');
  String get edEasingEaseOut =>
      _pick(en: 'Ease Out', ckb: 'خێرا بۆ خاو', ar: 'تباطؤ تدريجي');
  String get edEasingEaseIn =>
      _pick(en: 'Ease In', ckb: 'خاو بۆ خێرا', ar: 'تسارع تدريجي');
  String get edEasingFastSlowFast =>
      _pick(en: 'Fast-Slow-Fast', ckb: 'خێرا-خاو-خێرا', ar: 'سريع-بطيء-سريع');
  String get edEasingOvershoot =>
      _pick(en: 'Overshoot', ckb: 'تێپەڕاندن', ar: 'تجاوز ارتدادي');
  String get edEasingCustom =>
      _pick(en: 'Custom', ckb: 'تایبەت', ar: 'مخصّص');

  String get edBlendModeTitle => _pick(
        en: 'Blend Mode',
        ckb: 'مۆدی تێکەڵکردن',
        ar: 'وضع الدمج',
      );
  String get edBlendNormal =>
      _pick(en: 'Normal', ckb: 'ئاسایی', ar: 'عادي');
  String get edBlendScreen =>
      _pick(en: 'Screen', ckb: 'سکرین', ar: 'شاشة');
  String get edBlendAdd =>
      _pick(en: 'Add', ckb: 'زیادکردن', ar: 'إضافة');
  String get edBlendMultiply =>
      _pick(en: 'Multiply', ckb: 'لێکدان', ar: 'ضرب');
  String get edBlendOverlay =>
      _pick(en: 'Overlay', ckb: 'ئۆڤەرلەی', ar: 'تراكب');
  String get edBlendLighten =>
      _pick(en: 'Lighten', ckb: 'ڕووناککردنەوە', ar: 'تفتيح');
  String get edBlendDarken =>
      _pick(en: 'Darken', ckb: 'تاریککردنەوە', ar: 'تعتيم');

  String get edAdjustmentLayer => _pick(
        en: 'Adjustment Layer',
        ckb: 'چینی ڕێکخستن',
        ar: 'طبقة تعديل',
      );
  String get edAdjustmentShort => _pick(
        en: 'Adjust',
        ckb: 'ڕێکخستن',
        ar: 'تعديل',
      );
  String get edAddAdjustmentLayer => _pick(
        en: 'Add Adjustment Layer',
        ckb: 'زیادکردنی چینی ڕێکخستن',
        ar: 'إضافة طبقة تعديل',
      );
  String get edAdjustmentLaneHint => _pick(
        en: 'Adjustment layers grade & shake all video + overlays below',
        ckb: 'چینەکانی ڕێکخستن ڕەنگ و لەرزین دەدەن بە هەموو ڤیدیۆ و ئۆڤەرلەییەکانی خوارەوە',
        ar: 'تطبّق طبقات التعديل الألوان واهتزاز الكاميرا على الفيديو والتراكبات أسفلها',
      );
  String get edAdjustmentScopeHint => _pick(
        en: 'Applies grading, 3D LUTs & Camera Shake to all Video + Overlays underneath.',
        ckb: 'ڕێکخستنی ڕەنگ، LUT و لەرزینی کامێرا دەدات بە هەموو ڤیدیۆ و ئۆڤەرلەییەکانی خوارەوە.',
        ar: 'تطبّق تدرج الألوان وملفات LUT واهتزاز الكاميرا على كل الفيديو والتراكبات أسفلها.',
      );
  String get edAdjustmentStrength => _pick(
        en: 'Strength',
        ckb: 'هێز',
        ar: 'القوة',
      );
  String get edCameraShakeTitle => _pick(
        en: 'Camera Shake',
        ckb: 'لەرزینی کامێرا',
        ar: 'اهتزاز الكاميرا',
      );
  String get edShakeIntensity => _pick(
        en: 'Intensity',
        ckb: 'توندی',
        ar: 'الشدة',
      );
  String get edShakeFrequency => _pick(
        en: 'Frequency',
        ckb: 'لەرەلەر',
        ar: 'التردد',
      );
  String get edShakeRotation => _pick(
        en: 'Rotation',
        ckb: 'سوڕانەوە',
        ar: 'الدوران',
      );
  String get edTransitionFadeWhite => _pick(
        en: 'Fade to White',
        ckb: 'کاڵبوونەوە بۆ سپی',
        ar: 'تلاشي إلى الأبيض',
      );

  // Desktop Pro Phase 2: Speed Ramping & Visual Effects (v1.8.0)
  String get edSpeedRampTitle => _pick(
        en: 'SPEED RAMP (VELOCITY CURVE)',
        ckb: 'خێرایی گۆڕاو (چەماوەی خێرایی)',
        ar: 'منحنى السرعة المتغير',
      );
  String get edRampNone =>
      _pick(en: 'Constant', ckb: 'جێگیر', ar: 'ثابت');
  String get edRampMontage =>
      _pick(en: 'Montage', ckb: 'مۆنتاژ', ar: 'مونتاج');
  String get edRampHero =>
      _pick(en: 'Hero', ckb: 'قارەمان', ar: 'بطولي');
  String get edRampBullet =>
      _pick(en: 'Bullet', ckb: 'گوللە', ar: 'رصاصة');
  String get edRampJumpCut =>
      _pick(en: 'Jump Cut', ckb: 'بڕینی خێرا', ar: 'قفزة سريعة');
  String get edRampFlashIn =>
      _pick(en: 'Flash In', ckb: 'خێرا لە سەرەتا', ar: 'اندفاع بداية');
  String get edRampFlashOut =>
      _pick(en: 'Flash Out', ckb: 'خێرا لە کۆتایی', ar: 'اندفاع نهاية');
  String get edRampCustom =>
      _pick(en: 'Custom', ckb: 'تایبەت', ar: 'مخصّص');

  String get edVisualEffectsTitle => _pick(
        en: 'VISUAL EFFECTS',
        ckb: 'کاریگەرییە بینراوەکان',
        ar: 'المؤثرات البصرية',
      );
  String get edEffectBlur => _pick(
        en: 'Gaussian Blur',
        ckb: 'تەڵخکردن (Blur)',
        ar: 'تمويه ضبابي',
      );
  String get edEffectGlowIntensity => _pick(
        en: 'Glow Intensity',
        ckb: 'توندی درەوشانەوە',
        ar: 'شدة التوهج',
      );
  String get edEffectGlowRadius => _pick(
        en: 'Glow Radius',
        ckb: 'بازنەی درەوشانەوە',
        ar: 'نطاق التوهج',
      );
  String get edEffectRgbSplit => _pick(
        en: 'RGB Split',
        ckb: 'دابەشکردنی RGB',
        ar: 'انقسام RGB',
      );
}

extension CutkelLocalizationsContext on BuildContext {
  CutkelLocalizations get l10n => CutkelLocalizations.of(this);
}

class _CutkelLocalizationsDelegate
    extends LocalizationsDelegate<CutkelLocalizations> {
  const _CutkelLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'en' ||
      locale.languageCode == 'ckb' ||
      locale.languageCode == 'ar';

  @override
  Future<CutkelLocalizations> load(Locale locale) {
    return SynchronousFuture<CutkelLocalizations>(
      CutkelLocalizations(AppLanguage.fromCode(locale.languageCode)),
    );
  }

  @override
  bool shouldReload(covariant _CutkelLocalizationsDelegate old) => false;
}

/// Safe MaterialLocalizations fallback for Central Kurdish (`ckb`) where
/// Flutter's built-in [GlobalMaterialLocalizations] does not provide `ckb`.
/// Falls back to Arabic (`ar`) RTL material strings (or default English if
/// unavailable) so dialogs, popups, tooltips, and text fields NEVER crash.
class _CkbMaterialLocalizationsFallbackDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _CkbMaterialLocalizationsFallbackDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';

  @override
  Future<MaterialLocalizations> load(Locale locale) async {
    try {
      if (GlobalMaterialLocalizations.delegate.isSupported(const Locale('ar'))) {
        return await GlobalMaterialLocalizations.delegate
            .load(const Locale('ar'));
      }
    } catch (_) {
      // Fall back to default material localizations safely.
    }
    return DefaultMaterialLocalizations.load(const Locale('en'));
  }

  @override
  bool shouldReload(
    covariant _CkbMaterialLocalizationsFallbackDelegate old,
  ) =>
      false;
}

class _CkbCupertinoLocalizationsFallbackDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _CkbCupertinoLocalizationsFallbackDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';

  @override
  Future<CupertinoLocalizations> load(Locale locale) async {
    try {
      if (GlobalCupertinoLocalizations.delegate
          .isSupported(const Locale('ar'))) {
        return await GlobalCupertinoLocalizations.delegate
            .load(const Locale('ar'));
      }
    } catch (_) {
      // Fall back cleanly.
    }
    return DefaultCupertinoLocalizations.load(const Locale('en'));
  }

  @override
  bool shouldReload(
    covariant _CkbCupertinoLocalizationsFallbackDelegate old,
  ) =>
      false;
}

class _CkbWidgetsLocalizationsFallbackDelegate
    extends LocalizationsDelegate<WidgetsLocalizations> {
  const _CkbWidgetsLocalizationsFallbackDelegate();

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';

  @override
  Future<WidgetsLocalizations> load(Locale locale) {
    return SynchronousFuture<WidgetsLocalizations>(
      const _RtlWidgetsLocalizations(),
    );
  }

  @override
  bool shouldReload(
    covariant _CkbWidgetsLocalizationsFallbackDelegate old,
  ) =>
      false;
}

class _RtlWidgetsLocalizations extends DefaultWidgetsLocalizations {
  const _RtlWidgetsLocalizations();

  @override
  TextDirection get textDirection => TextDirection.rtl;
}
