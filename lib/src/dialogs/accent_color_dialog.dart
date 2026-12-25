import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/theme/palette.dart';

/// Lets the user pick the color of what is selected or active, or go back to the one of the app.
///
/// Changes apply immediately so the user can preview them.
class AccentColorDialog extends StatelessWidget {
  const AccentColorDialog({super.key});

  static const accentColors = <Color>[
    Colors.red,
    Colors.deepOrange,
    Colors.orange,
    Colors.amber,
    Colors.pink,
    Colors.lightGreen,
    Colors.lime,
    Colors.yellow,
    Colors.purple,
    Colors.green,
    Colors.teal,
    Colors.cyan,
    Colors.deepPurple,
    Colors.indigo,
    Colors.blue,
    Colors.lightBlue,
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings.accentColor,
      builder: (context, _) {
        final selected = settings.accentColor.value?.toARGB32();
        final outline = Theme.of(context).colorScheme.onSurface;
        return AppDialog(
          title: Text(AppLocalizations.of(context)!.accentColor),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  border: Border.all(color: selected == null ? outline : Colors.transparent, width: 2),
                  borderRadius: Corner.medium,
                ),
                child: TextButton(
                  onPressed: () => settings.accentColor.value = null,
                  child: Text(AppLocalizations.of(context)!.defaultColor),
                ),
              ),
              // Not a grid, which can't tell the dialog how large it wants to be.
              SizedBox(
                width: 256,
                child: Column(
                  children: [
                    for (var i = 0; i < accentColors.length; i += 4)
                      Row(
                        children: [
                          for (final color in accentColors.sublist(i, i + 4))
                            Expanded(
                              child: AspectRatio(
                                aspectRatio: 1,
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () => settings.accentColor.value = color,
                                    child: Ink(
                                      decoration: ShapeDecoration(
                                        color: color,
                                        shape: CircleBorder(
                                          side: BorderSide(
                                            color: selected == color.toARGB32() ? outline : Colors.transparent,
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(AppLocalizations.of(context)!.done),
            ),
          ],
        );
      },
    );
  }
}
