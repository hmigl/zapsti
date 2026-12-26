import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';

/// Selects everything, or nothing once everything is selected. Goes in an app bar.
class SelectAllButton extends StatelessWidget {
  const SelectAllButton({super.key, required this.allSelected, required this.onPressed});

  final bool allSelected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final String label = allSelected ? localizations.deselectAll : localizations.selectAll;
    final Color active = AppColors.of(context).active;

    // The text would leave no room for the title.
    if (hasLargeText(context) || MediaQuery.sizeOf(context).width < 340) {
      return IconButton(
        tooltip: label,
        icon: Icon(allSelected ? Icons.deselect_rounded : Icons.select_all_rounded),
        color: active,
        onPressed: onPressed,
      );
    }
    return TextButton(
      style: TextButton.styleFrom(foregroundColor: active),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}
