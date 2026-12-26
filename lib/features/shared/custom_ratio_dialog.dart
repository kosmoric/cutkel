import 'package:material_ui/material_ui.dart';

import 'glass_widgets.dart';

/// Monochrome dialog allowing users to enter any custom canvas aspect ratio
/// (`Width : Height`) without leaking or prematurely disposing controllers.
Future<({int width, int height})?> showCustomAspectRatioDialog({
  required BuildContext context,
  int initialWidth = 4,
  int initialHeight = 5,
}) {
  return showKosmoricDialog<({int width, int height})?>(
    context: context,
    builder: (_) => _CustomAspectRatioDialog(
      initialWidth: initialWidth,
      initialHeight: initialHeight,
    ),
  );
}

class _CustomAspectRatioDialog extends StatefulWidget {
  const _CustomAspectRatioDialog({
    required this.initialWidth,
    required this.initialHeight,
  });

  final int initialWidth;
  final int initialHeight;

  @override
  State<_CustomAspectRatioDialog> createState() =>
      _CustomAspectRatioDialogState();
}

class _CustomAspectRatioDialogState extends State<_CustomAspectRatioDialog> {
  late final TextEditingController _wCtrl =
      TextEditingController(text: '${widget.initialWidth}');
  late final TextEditingController _hCtrl =
      TextEditingController(text: '${widget.initialHeight}');

  @override
  void dispose() {
    _wCtrl.dispose();
    _hCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = int.tryParse(_wCtrl.text.trim()) ?? 0;
    final h = int.tryParse(_hCtrl.text.trim()) ?? 0;
    final valid = w >= 1 && h >= 1;

    return KosmoricGlassDialog(
      maxWidth: 340,
      title: const Text('Custom Aspect Ratio'),
      content: Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: _wCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Width'),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: Text(':'),
          ),
          Expanded(
            child: TextField(
              controller: _hCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Height'),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        TactileScale(
          enabled: valid,
          child: FilledButton(
            onPressed: valid
                ? () => Navigator.of(context).pop((
                      width: w.clamp(1, 10000),
                      height: h.clamp(1, 10000),
                    ))
                : null,
            child: const Text('Apply'),
          ),
        ),
      ],
    );
  }
}
