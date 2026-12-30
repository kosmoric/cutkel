import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/editor_constants.dart';
import '../../core/l10n/app_language.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/theme/app_theme.dart';
import '../../services/providers.dart';
import '../../services/storage/settings_models.dart';
import '../shared/cutkel_logo.dart';
import '../shared/glass_widgets.dart';

/// Opens Cutkel's full minimalist monochrome Settings & About screen.
Future<void> openCutkelSettingsScreen(BuildContext context) {
  return pushKosmoricRoute<void>(
    context,
    const SettingsScreen(),
  );
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.embedded = false,
    this.isActive = true,
    this.bottomClearance = 24,
    this.showFfmpegEngineOverride,
  });

  /// When true, Settings is embedded as Tab 3 inside Cutkel's 4-tab shell
  /// (hides the back arrow and respects floating dock clearance).
  final bool embedded;

  /// Whether this tab is currently active inside the shell stack (triggers a
  /// fresh local storage calculation whenever the user switches to Settings).
  final bool isActive;
  final double bottomClearance;

  /// Optional test/layout override for desktop-only FFmpeg Engine diagnostics.
  /// Defaults to `Platform.isWindows || Platform.isLinux` (hidden on Android).
  final bool? showFfmpegEngineOverride;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String? _storagePath;
  int? _totalBytes;
  int? _cacheBytes;
  bool _calculatingStorage = true;
  bool _clearingCache = false;

  @override
  void initState() {
    super.initState();
    _refreshStorage();
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _refreshStorage();
    }
  }

  Future<void> _refreshStorage() async {
    if (mounted) {
      setState(() => _calculatingStorage = true);
    }
    try {
      final repo = ref.read(projectRepositoryProvider);
      final cache = ref.read(cacheManagerProvider);
      final root = await repo.projectsRootPath();
      final total = await cache.computeTotalStorageBytes(root);
      final cached = await cache.computeTotalCacheBytes(root);
      if (!mounted) return;
      setState(() {
        _storagePath = root;
        _totalBytes = total;
        _cacheBytes = cached;
        _calculatingStorage = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _calculatingStorage = false);
    }
  }

  Future<void> _clearCache() async {
    setState(() => _clearingCache = true);
    try {
      final repo = ref.read(projectRepositoryProvider);
      final cache = ref.read(cacheManagerProvider);
      final root = await repo.projectsRootPath();
      await cache.clearAllCaches(root);
      await _refreshStorage();
      if (mounted) _showToast(context.l10n.cacheCleared);
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  Future<void> _copyLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) _showToast(context.l10n.copiedLink(url));
  }

  Future<void> _openExternalUrl(String url) async {
    final fullUrl = url.startsWith('http://') || url.startsWith('https://')
        ? url
        : 'https://$url';
    try {
      if (Platform.isWindows) {
        await Process.start(
          'rundll32.exe',
          <String>['url.dll,FileProtocolHandler', fullUrl],
          runInShell: false,
        );
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', <String>[fullUrl], runInShell: false);
      } else {
        await _copyLink(fullUrl);
      }
    } catch (_) {
      await _copyLink(fullUrl);
    }
  }

  void _showToast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(message),
        ),
      );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final showFfmpegEngine = widget.showFfmpegEngineOverride ??
        (Platform.isWindows || Platform.isLinux);
    final settingsAsync = ref.watch(settingsProvider);
    final ffmpegAsync =
        showFfmpegEngine ? ref.watch(ffmpegStatusProvider) : null;
    final settings = settingsAsync.asData?.value ?? const CutkelSettings();
    final activeLanguage = AppLanguage.fromCode(settings.languageCode);
    final l10n = context.l10n;
    final safeBottom = widget.embedded ? MediaQuery.paddingOf(context).bottom : 0.0;

    final body = Column(
      children: <Widget>[
        _buildTopBar(context),
        Expanded(
          child: SafeArea(
            top: false,
            bottom: !widget.embedded,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                MediaQuery.sizeOf(context).width < 520 ? 16 : 24,
                widget.embedded ? 14 : 24,
                MediaQuery.sizeOf(context).width < 520 ? 16 : 24,
                widget.bottomClearance + safeBottom,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 1. LANGUAGE (Scankel-exact monochrome selector)
                      _sectionHeader(l10n.sectionLanguage),
                      const SizedBox(height: 10),
                      _buildLanguageCard(settings, activeLanguage),
                      const SizedBox(height: 28),

                      // 2. PROXY EDITING (Smooth 4K / High-Res Preview)
                      _sectionHeader(l10n.sectionProxyEditing),
                      const SizedBox(height: 10),
                      _buildProxyEditingCard(settings),
                      const SizedBox(height: 28),

                      // 3. LOCAL STORAGE USED
                      _sectionHeader(l10n.sectionLocalStorage),
                      const SizedBox(height: 10),
                      _buildStorageCard(),
                      const SizedBox(height: 28),

                      // 3. ABOUT
                      _sectionHeader(l10n.sectionAbout),
                      const SizedBox(height: 10),
                      _buildAboutCard(),
                      const SizedBox(height: 28),

                      // 4. MORE BY KOSMORIC
                      _sectionHeader(l10n.sectionMoreByKosmoric),
                      const SizedBox(height: 10),
                      _buildMoreByKosmoricCard(),

                      // 5. FFMPEG ENGINE (Desktop only — hidden on Android where FFmpegKit is embedded)
                      if (showFfmpegEngine && ffmpegAsync != null) ...<Widget>[
                        const SizedBox(height: 28),
                        _sectionHeader(l10n.sectionFfmpegEngine),
                        const SizedBox(height: 10),
                        ffmpegAsync.when(
                          loading: () => _cardContainer(
                            child: const Row(
                              children: <Widget>[
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppTheme.accent,
                                  ),
                                ),
                                SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Checking local FFmpeg binaries...',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          error: (e, _) => _cardContainer(
                            child: Text(
                              e.toString(),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                          data: (status) => _buildFfmpegCard(status, settings),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (widget.embedded) {
      return ColoredBox(color: AppTheme.hubBackground, child: body);
    }
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: body,
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final l10n = context.l10n;
    if (widget.embedded) {
      final padX = MediaQuery.sizeOf(context).width < 520 ? 16.0 : 28.0;
      return SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(padX, 16, padX, 6),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              l10n.navSettings,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.45,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
        ),
      );
    }

    return KosmoricGlass(
      borderRadius: BorderRadius.zero,
      bottomEdgeOnly: true,
      showShadow: false,
      sigma: 14,
      tint: AppTheme.glassSurface,
      child: SafeArea(
        bottom: false,
        child: Container(
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: <Widget>[
              IconButton(
                tooltip: l10n.actionBack,
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(
                  Icons.arrow_back,
                  size: 19,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                l10n.navSettings,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.35,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLanguageCard(
    CutkelSettings settings,
    AppLanguage activeLanguage,
  ) {
    return _cardContainer(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          for (var i = 0; i < AppLanguage.values.length; i++) ...<Widget>[
            if (i > 0) const Divider(height: 1, color: AppTheme.hubHairline),
            _buildLanguageOptionRow(
              language: AppLanguage.values[i],
              selected: activeLanguage == AppLanguage.values[i],
              onSelect: () {
                if (activeLanguage == AppLanguage.values[i]) return;
                HapticFeedback.selectionClick();
                ref.read(settingsProvider.notifier).updateSettings(
                      settings.copyWith(languageCode: AppLanguage.values[i].code),
                    );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLanguageOptionRow({
    required AppLanguage language,
    required bool selected,
    required VoidCallback onSelect,
  }) {
    return InkWell(
      key: ValueKey<String>('lang_option_${language.code}'),
      onTap: onSelect,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    language.nativeName,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    language.subtitle,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              const Icon(
                Icons.check,
                size: 19,
                color: AppTheme.accent,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStorageCard() {
    final totalLabel = _totalBytes == null
        ? '—'
        : _formatBytes(_totalBytes!);
    final cacheLabel = _cacheBytes == null
        ? '—'
        : _formatBytes(_cacheBytes!);

    return _cardContainer(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _calculatingStorage ? context.l10n.calculating : totalLabel,
                        style: AppTheme.monoStyle.copyWith(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'Projects & local cache (includes $cacheLabel cache)',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: context.l10n.recalculateStorageTooltip,
                  onPressed: _calculatingStorage ? null : _refreshStorage,
                  icon: _calculatingStorage
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: AppTheme.textPrimary,
                          ),
                        )
                      : const Icon(
                          Icons.refresh,
                          size: 19,
                          color: AppTheme.textPrimary,
                        ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.hubHairline),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.folder_outlined,
                  size: 16,
                  color: AppTheme.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _storagePath ?? 'Resolving local folder...',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: _clearingCache ? null : _clearCache,
                  child: Text(
                    _clearingCache
                        ? context.l10n.clearingCache
                        : context.l10n.clearCache,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAboutCard() {
    return _cardContainer(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const CutkelLogo(size: 46, showWordmark: false),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            EditorConstants.appName,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.3,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'v${EditorConstants.appVersion} · MIT License',
                            style: AppTheme.monoStyle.copyWith(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  context.l10n.aboutTagline,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  context.l10n.aboutPrinciples,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.hubHairline),
          _buildLinkRow(
            icon: Icons.language_outlined,
            title: context.l10n.websiteLabel,
            subtitle: 'kosmoric.github.io/cutkel',
            url: 'kosmoric.github.io/cutkel',
          ),
          const Divider(height: 1, color: AppTheme.hubHairline),
          _buildLinkRow(
            icon: Icons.code_outlined,
            title: context.l10n.githubLabel,
            subtitle: 'github.com/kosmoric/cutkel',
            url: 'github.com/kosmoric/cutkel',
          ),
        ],
      ),
    );
  }

  Widget _buildProxyEditingCard(CutkelSettings settings) {
    final l10n = context.l10n;
    return _cardContainer(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        l10n.proxyModeTitle,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        l10n.proxyModeSubtitle,
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Switch(
                  key: const ValueKey<String>('settings_proxy_mode_switch'),
                  value: settings.proxyModeEnabled,
                  onChanged: (enabled) => ref
                      .read(settingsProvider.notifier)
                      .updateSettings(
                        settings.copyWith(proxyModeEnabled: enabled),
                      ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTheme.hubHairline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        l10n.autoProxyHighResTitle,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.autoProxyHighResSubtitle,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Switch(
                  key: const ValueKey<String>('settings_auto_proxy_switch'),
                  value: settings.autoGenerateHighResProxies,
                  onChanged: (enabled) => ref
                      .read(settingsProvider.notifier)
                      .updateSettings(
                        settings.copyWith(autoGenerateHighResProxies: enabled),
                      ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMoreByKosmoricCard() {
    return _cardContainer(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          _buildEcosystemRow(
            assetPath: 'assets/icons/kynstel-icon.png',
            name: 'Kynstel',
            description: 'AI platform by Kosmoric',
            url: 'kynstel.pages.dev',
            iconPadding: 6.0,
          ),
          const Divider(height: 1, color: AppTheme.hubHairline),
          _buildEcosystemRow(
            assetPath: 'assets/icons/scankel-icon.png',
            name: 'Scankel',
            description: 'Free, open-source document scanner',
            url: 'kosmoric.github.io/scankel',
          ),
        ],
      ),
    );
  }

  Widget _buildLinkRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required String url,
  }) {
    return InkWell(
      onTap: () => _openExternalUrl(url),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: AppTheme.textPrimary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: context.l10n.copyLinkTooltip,
              visualDensity: VisualDensity.compact,
              onPressed: () => _copyLink(url),
              icon: const Icon(
                Icons.copy_outlined,
                size: 16,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEcosystemRow({
    required String assetPath,
    required String name,
    required String description,
    required String url,
    double iconPadding = 0.0,
  }) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 720;
    return InkWell(
      onTap: () => _openExternalUrl(url),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              padding: EdgeInsets.all(iconPadding),
              decoration: BoxDecoration(
                color: AppTheme.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(iconPadding > 0 ? 6 : 9),
                child: Image.asset(
                  assetPath,
                  width: 44 - (iconPadding * 2),
                  height: 44 - (iconPadding * 2),
                  fit: iconPadding > 0 ? BoxFit.contain : BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    name,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    url,
                    style: AppTheme.monoStyle.copyWith(
                      fontSize: 10.5,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: context.l10n.copyLinkTooltip,
              visualDensity: VisualDensity.compact,
              onPressed: () => _copyLink(url),
              icon: const Icon(
                Icons.copy_outlined,
                size: 16,
                color: AppTheme.textSecondary,
              ),
            ),
            if (isDesktop) ...<Widget>[
              const SizedBox(width: 4),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: () => _openExternalUrl(url),
                child: Text(
                  context.l10n.actionOpen,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFfmpegCard(FfmpegToolStatus status, CutkelSettings settings) {
    return _cardContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                status.isAvailable
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: 17,
                color: status.isAvailable
                    ? AppTheme.textPrimary
                    : AppTheme.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  status.isAvailable
                      ? 'FFmpeg Ready (${status.sourceLabel})'
                      : 'FFmpeg Not Found',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Re-check FFmpeg',
                onPressed: () => ref.invalidate(ffmpegStatusProvider),
                icon: const Icon(
                  Icons.refresh,
                  size: 17,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          if (status.versionLine != null) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              status.versionLine!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: AppTheme.textMuted,
              ),
            ),
          ],
          if (status.ffmpegPath != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              status.ffmpegPath!,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
          if (status.isAvailable) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: <Widget>[
                _codecChip('libx264', status.hasLibx264),
                _codecChip('aac', status.hasAac),
              ],
            ),
          ],
          if (status.errorMessage != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              status.errorMessage!,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => _pickCustomFfmpeg(settings),
                icon: const Icon(Icons.folder_outlined, size: 15),
                label: const Text('Select ffmpeg Binary'),
              ),
              if (settings.customFfmpegPath != null) ...<Widget>[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () async {
                    await ref.read(settingsProvider.notifier).updateSettings(
                          settings.copyWith(
                            clearCustomFfmpegPath: true,
                            clearCustomFfprobePath: true,
                          ),
                        );
                    ref.invalidate(ffmpegStatusProvider);
                  },
                  child: const Text('Reset to Auto'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _codecChip(String label, bool available) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.elevated,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: available ? AppTheme.textPrimary : AppTheme.border,
        ),
      ),
      child: Text(
        '$label ${available ? 'OK' : 'MISSING'}',
        style: AppTheme.monoStyle.copyWith(
          fontSize: 10,
          color: available ? AppTheme.textPrimary : AppTheme.textMuted,
        ),
      ),
    );
  }

  Widget _cardContainer({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(20),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: widget.embedded ? AppTheme.hubCardBg : AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.embedded ? AppTheme.hubHairline : AppTheme.border,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.0,
          color: AppTheme.textMuted,
        ),
      ),
    );
  }

  Future<void> _pickCustomFfmpeg(CutkelSettings settings) async {
    final path = await ref
        .read(mediaPickerProvider)
        .pickExecutable(title: 'Select FFmpeg executable');
    if (path == null || !mounted) return;
    await ref.read(settingsProvider.notifier).updateSettings(
          settings.copyWith(customFfmpegPath: path),
        );
    ref.invalidate(ffmpegStatusProvider);
  }
}
