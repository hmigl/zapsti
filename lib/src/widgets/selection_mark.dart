import 'package:flutter/material.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';

/// Outlines a selected picture. Goes over it, and fills the space it is given.
class SelectionRing extends StatelessWidget {
  const SelectionRing({super.key, this.gap = 2});

  /// Separates the ring from a picture of the same color.
  final double gap;

  @override
  Widget build(BuildContext context) {
    BoxDecoration ring(Color color, double width) => BoxDecoration(
      borderRadius: Corner.medium,
      border: Border.all(color: color, width: width),
    );
    return IgnorePointer(
      child: DecoratedBox(
        decoration: ring(Theme.of(context).colorScheme.surface, 3 + gap),
        child: DecoratedBox(decoration: ring(AppColors.of(context).active, 3), child: const SizedBox.expand()),
      ),
    );
  }
}

/// The circle in the corner of a picture that can be selected.
class SelectionMark extends StatelessWidget {
  const SelectionMark({super.key, required this.isSelected, this.size = 24});

  final bool isSelected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        // White and black on purpose: the mark sits on a picture of any color.
        color: isSelected ? colors.active : Colors.black38,
        border: isSelected ? null : Border.all(color: Colors.white, width: 2),
      ),
      child: isSelected ? Icon(Icons.check_rounded, size: size - 6, color: colors.onActive) : null,
    );
  }
}
