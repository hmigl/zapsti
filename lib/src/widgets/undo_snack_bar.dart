import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';

/// How long something can be undone.
const undoDuration = Duration(seconds: 6);

/// Says that something was deleted and lets the user undo it, showing the time left.
///
/// With a screen reader it stays until closed, as finding the button can take longer.
SnackBar undoSnackBar(BuildContext context, {required String message, required VoidCallback onUndo}) {
  final stays = MediaQuery.accessibleNavigationOf(context);
  return SnackBar(
    duration: undoDuration,
    persist: stays,
    showCloseIcon: stays,
    margin: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xs),
    // Leaves the message in one line on most phones.
    padding: const EdgeInsets.only(left: Space.md, right: Space.xs),
    // Large text needs the whole width, so the button goes below.
    actionOverflowThreshold: hasLargeText(context) ? 0 : null,
    content: Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.md),
      child: Row(
        spacing: Space.sm,
        children: [
          if (!stays) _TimeLeft(DateTime.now().add(undoDuration)),
          Expanded(child: Text(message)),
        ],
      ),
    ),
    action: SnackBarAction(
      label: AppLocalizations.of(context)!.undo,
      textColor: Theme.of(context).colorScheme.onInverseSurface,
      onPressed: onUndo,
    ),
  );
}

/// An undo icon in a ring that empties until [end].
class _TimeLeft extends StatelessWidget {
  const _TimeLeft(this.end);

  final DateTime end;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onInverseSurface;
    final icon = Icon(Icons.undo_rounded, size: 16, color: color);
    if (MediaQuery.disableAnimationsOf(context)) return icon;

    // Not always all of it: another page opened meanwhile shows the same snack bar from its start.
    final left = end.difference(DateTime.now());
    final duration = left.isNegative ? Duration.zero : left;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 26,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: duration.inMilliseconds / undoDuration.inMilliseconds, end: 0),
          duration: duration,
          builder: (_, value, child) => Stack(
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(
                value: value,
                strokeWidth: 2,
                color: color,
                backgroundColor: color.withValues(alpha: 0.25),
              ),
              child!,
            ],
          ),
          child: icon,
        ),
      ),
    );
  }
}
