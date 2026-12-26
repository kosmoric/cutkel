import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../shared/glass_widgets.dart';

/// Monochrome Kosmoric keyboard shortcuts cheat-sheet dialog.
Future<void> showShortcutsDialog(BuildContext context) {
  return showKosmoricDialog<void>(
    context: context,
    builder: (ctx) => KosmoricGlassDialog(
      maxWidth: 440,
      title: const Row(
        children: <Widget>[
          Icon(Icons.keyboard_outlined, size: 19, color: AppTheme.textPrimary),
          SizedBox(width: 9),
          Text('Keyboard Shortcuts'),
        ],
      ),
      content: const SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _ShortcutItem('Space', 'Play / Pause'),
            _ShortcutItem('S  or  Ctrl + B', 'Split clip at playhead'),
            _ShortcutItem('Ctrl + D', 'Duplicate selected clip'),
            _ShortcutItem('Delete  /  Backspace', 'Remove selected clip'),
            _ShortcutItem('Ctrl + Z', 'Undo'),
            _ShortcutItem('Ctrl + Y  /  Ctrl + Shift + Z', 'Redo'),
            _ShortcutItem('←  /  →', 'Frame-by-frame scrub (~1 frame)'),
            _ShortcutItem('Shift + ← / →', 'Jump 0.5 seconds'),
            _ShortcutItem('+  /  −', 'Timeline zoom in / out'),
            _ShortcutItem('K', 'Add / update keyframe at playhead'),
            _ShortcutItem('M', 'Mute / unmute selected clip'),
            _ShortcutItem('?', 'Show this cheat sheet'),
          ],
        ),
      ),
      actions: <Widget>[
        TactileScale(
          child: FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ),
      ],
    ),
  );
}

class _ShortcutItem extends StatelessWidget {
  const _ShortcutItem(this.keys, this.description);

  final String keys;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.elevated,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: AppTheme.border),
            ),
            child: Text(
              keys,
              style: AppTheme.monoStyle.copyWith(
                fontSize: 10.5,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          const Spacer(),
          Text(
            description,
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
