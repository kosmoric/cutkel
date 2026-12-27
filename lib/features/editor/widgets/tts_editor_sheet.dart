import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/timecode_formatter.dart';
import '../../../services/tts/offline_tts_service.dart';
import '../../shared/glass_widgets.dart';
import '../../tools/text_to_speech_screen.dart';

/// Opens a monochrome smoked-glass bottom sheet (mobile) or dialog (desktop)
/// inside the Video Editor to generate 100% offline male speech and save it
/// directly into `<projectDir>/media/` aligned to [timelineStartMs].
Future<({String path, int startMs, String voiceName})?> showEditorTtsSheet({
  required BuildContext context,
  required String projectDir,
  required int timelineStartMs,
  String? initialText,
  String? heading,
}) async {
  final isMobile = MediaQuery.sizeOf(context).width < 720;
  final title = heading ??
      (initialText != null && initialText.trim().isNotEmpty
          ? 'Read Aloud (Male Voice)'
          : 'Text to Speech (Male Voice)');

  Future<({String path, int startMs, String voiceName})> persistToProject(
    TtsSynthesisResult res,
  ) async {
    final mediaDir = Directory(p.join(projectDir, 'media'));
    await mediaDir.create(recursive: true);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final destPath = p.join(mediaDir.path, 'tts_${res.voice.id}_$ts.wav');
    await File(res.wavPath).copy(destPath);
    return (
      path: destPath,
      startMs: timelineStartMs < 0 ? 0 : timelineStartMs,
      voiceName: res.voice.name,
    );
  }

  if (isMobile) {
    return showModalBottomSheet<({String path, int startMs, String voiceName})?>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => FractionallySizedBox(
        heightFactor: 0.88,
        child: KosmoricGlass(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          sigma: 16,
          tint: AppTheme.glassSurfaceDialog,
          child: SafeArea(
            top: false,
            child: Column(
              children: <Widget>[
                const SizedBox(height: 8),
                Container(
                  width: 34,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: AppTheme.glassBorderTop,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(
                        Icons.record_voice_over_outlined,
                        size: 18,
                        color: AppTheme.textPrimary,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Text(
                              'Places on Audio track at ${TimecodeFormatter.formatTimecode(timelineStartMs)}',
                              style: AppTheme.monoStyle.copyWith(
                                fontSize: 10.5,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(sheetCtx).pop(null),
                        icon: const Icon(
                          Icons.close,
                          size: 19,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppTheme.glassBorderBottom),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      14,
                      16,
                      18 + MediaQuery.viewInsetsOf(sheetCtx).bottom,
                    ),
                    child: TtsSynthesisWorkbench(
                      initialText: initialText,
                      compact: true,
                      onAddToTimeline: (res) async {
                        final persisted = await persistToProject(res);
                        if (sheetCtx.mounted) {
                          Navigator.of(sheetCtx).pop(persisted);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  return showKosmoricDialog<({String path, int startMs, String voiceName})?>(
    context: context,
    builder: (dialogCtx) => KosmoricGlassDialog(
      maxWidth: 560,
      title: Row(
        children: <Widget>[
          const Icon(
            Icons.record_voice_over_outlined,
            size: 19,
            color: AppTheme.textPrimary,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title),
                const SizedBox(height: 2),
                Text(
                  'Places on Audio track at ${TimecodeFormatter.formatTimecode(timelineStartMs)}',
                  style: AppTheme.monoStyle.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w400,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            visualDensity: VisualDensity.compact,
            onPressed: () => Navigator.of(dialogCtx).pop(null),
            icon: const Icon(
              Icons.close,
              size: 18,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 540),
        child: SingleChildScrollView(
          child: TtsSynthesisWorkbench(
            initialText: initialText,
            compact: true,
            onAddToTimeline: (res) async {
              final persisted = await persistToProject(res);
              if (dialogCtx.mounted) {
                Navigator.of(dialogCtx).pop(persisted);
              }
            },
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(null),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
