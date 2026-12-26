import 'package:flutter/material.dart';
import 'package:stickers/src/theme/palette.dart';

/// Whether the system font is large enough to need a simpler layout.
bool hasLargeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) > 22;

/// The actions fixed at the bottom of a screen, side by side while their labels fit.
class BottomActions extends StatelessWidget {
  const BottomActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final stacked =
        hasLargeText(context) &&
        MediaQuery.sizeOf(context).width < 600 &&
        children.where((child) => child is! SquareAction).length > 1;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: Space.lg),
      // So it stays in place while a dialog above it has the keyboard open.
      maintainBottomViewPadding: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, 0),
        child: stacked
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: children,
              )
            : Row(
                spacing: Space.sm,
                children: [for (final child in children) child is SquareAction ? child : Expanded(child: child)],
              ),
      ),
    );
  }
}

class SquareAction extends StatelessWidget {
  const SquareAction({super.key, required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      icon: Icon(icon),
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(52),
        disabledBackgroundColor: Theme.of(context).colorScheme.surfaceContainer,
        shape: const RoundedRectangleBorder(borderRadius: Corner.medium),
      ),
    );
  }
}
