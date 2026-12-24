import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Displays Cutkel's official interlocking-clips monochrome brand mark.
class CutkelLogo extends StatelessWidget {
  const CutkelLogo({
    super.key,
    this.size = 28,
    this.showWordmark = true,
  });

  final double size;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.22),
        border: Border.all(color: AppTheme.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/icons/cutkel_logo.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      ),
    );
    if (!showWordmark) return mark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        mark,
        const SizedBox(width: 10),
        Text(
          'Cutkel',
          style: TextStyle(
            fontSize: size * 0.60,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.5,
            color: AppTheme.textPrimary,
          ),
        ),
      ],
    );
  }
}
