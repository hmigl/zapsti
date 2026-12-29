import 'dart:async';

import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';

/// Faster tasks don't show a dialog, which would only flash.
const _delay = Duration(milliseconds: 300);

/// Runs [task], behind a dialog with its progress if it takes long, or from the start if [immediate].
///
/// The task is given a function to report its progress, from 0 to 1, along with a text to show below it if needed. The
/// dialog is closed when this returns, or throws what [task] did. It has a button to cancel if [onCancel] is given,
/// which has to make [task] complete.
Future<T> runWithProgress<T>(
  NavigatorState navigator, {
  required String title,
  required Future<T> Function(void Function(double progress, [String? details]) onProgress) task,
  VoidCallback? onCancel,
  bool immediate = false,
}) async {
  final state = ValueNotifier<(double?, String?)>((null, null));
  DialogRoute<void>? route;
  void show() {
    if (!navigator.mounted) return;
    navigator.push(
      route = DialogRoute<void>(
        context: navigator.context,
        barrierDismissible: false,
        builder: (_) => _ProgressDialog(title: title, state: state, onCancel: onCancel),
      ),
    );
  }

  Timer? timer;
  immediate ? show() : timer = Timer(_delay, show);
  try {
    return await task((progress, [details]) {
      // Archives with a single file report 0 / 0.
      if (progress.isFinite) state.value = (progress.clamp(0.0, 1.0), details);
    });
  } finally {
    timer?.cancel();
    // The dialog is gone if the app was opened with another file meanwhile.
    if (route case final route? when route.isActive) {
      route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
    }
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, required this.state, this.onCancel});

  final String title;
  final ValueNotifier<(double?, String?)> state;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AppDialog(
        title: Text(title),
        actions: [
          if (onCancel != null) TextButton(onPressed: onCancel, child: Text(AppLocalizations.of(context)!.cancel)),
        ],
        content: ValueListenableBuilder(
          valueListenable: state,
          builder: (context, value, _) {
            final (progress, details) = value;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: progress),
                if (details != null) ...[
                  const SizedBox(height: 12),
                  Text(details, textAlign: TextAlign.center),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
