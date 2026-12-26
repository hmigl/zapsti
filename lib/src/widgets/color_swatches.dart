import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';

/// A color to draw or write with.
class ColorDot extends StatelessWidget {
  const ColorDot(this.color, {super.key, required this.isSelected, required this.onTap});

  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  static const size = 44.0;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: "#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}",
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Center(
            child: Container(
              width: isSelected ? 40 : 30,
              height: isSelected ? 40 : 30,
              padding: EdgeInsets.all(isSelected ? 3 : 0),
              decoration: isSelected
                  ? BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.of(context).active, width: 3),
                    )
                  : null,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  // White and black would disappear into the background.
                  border: Border.all(color: Colors.grey.withValues(alpha: .45)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Picks a color from the sticker.
class EyedropperButton extends StatelessWidget {
  const EyedropperButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: AppLocalizations.of(context)!.eyedropper,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(ColorDot.size),
        shape: const RoundedRectangleBorder(borderRadius: Corner.medium),
      ),
      icon: const Icon(Icons.colorize),
    );
  }
}
