import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';

class DeleteConfirmDialog extends StatefulWidget {
  /// Asks to confirm deleting the sticker pack named [target].
  const DeleteConfirmDialog(String this.target, {super.key}) : title = null;

  const DeleteConfirmDialog.titled(String this.title, {super.key}) : target = null;

  final String? target;
  final String? title;

  @override
  State<DeleteConfirmDialog> createState() => _DeleteConfirmDialogState();
}

class _DeleteConfirmDialogState extends State<DeleteConfirmDialog> {
  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: Text(widget.title ?? AppLocalizations.of(context)!.deletePack(widget.target!)),
      actions: [
        TextButton(
            onPressed: () {
              Navigator.of(context).pop(false);
            },
            child: Text(AppLocalizations.of(context)!.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () {
            Navigator.of(context).pop(true);
          },
          child: Text(AppLocalizations.of(context)!.delete),
        ),
      ],
    );
  }
}
