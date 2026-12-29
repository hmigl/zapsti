import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/link_download.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/progress_dialog.dart';
import 'package:stickers/src/widgets/fitted_label.dart';

/// Asks for the link of a video. Returns null if the user gave up.
Future<String?> askLink(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const LinkDialog());

/// Downloads the video at [link] and returns its path, the caller must delete it.
///
/// Returns null if it was cancelled, or if it failed, which is explained to the user.
Future<String?> downloadLinkWithProgress(NavigatorState navigator, String link) async {
  try {
    return await runWithProgress(
      navigator,
      title: AppLocalizations.of(navigator.context)!.downloadingVideo,
      task: (onProgress) => LinkDownload.start(link, onProgress: onProgress),
      onCancel: LinkDownload.cancel,
      // A download is never instant, and the page below must not be used or left meanwhile.
      immediate: true,
    );
  } on PlatformException catch (e) {
    if (e.code == LinkDownload.cancelled) return null;
    debugPrint("Couldn't download $link: $e");
    if (!navigator.mounted) return null;
    showDialog(
      context: navigator.context,
      builder: (context) {
        final l10n = AppLocalizations.of(context)!;
        return ErrorDialog(
          title: l10n.couldntDownloadVideo,
          message: switch (e.code) {
            "NO_NETWORK" => l10n.linkNoNetwork,
            "LOGIN" => l10n.linkNeedsLogin,
            "NO_VIDEO" => l10n.linkHasNoVideo,
            "TOO_LONG" => l10n.linkTooLong,
            _ => l10n.linkFailed,
          },
        );
      },
    );
    return null;
  }
}

class LinkDialog extends StatefulWidget {
  const LinkDialog({super.key});

  @override
  State<LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<LinkDialog> {
  final _controller = TextEditingController();
  final _fieldKey = GlobalKey<FormFieldState<String>>();

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _prefill() async {
    final String? link;
    try {
      link = _validLink((await Clipboard.getData(Clipboard.kTextPlain))?.text);
    } catch (e) {
      debugPrint("Couldn't read the clipboard: $e");
      return;
    }
    // The user can have typed meanwhile.
    if (link != null && mounted && _controller.text.isEmpty) _controller.text = link;
  }

  /// The link in [text], which can have a title around it like the ones that are shared.
  static String? _validLink(String? text) {
    final link = findLink(text);
    return link != null && (Uri.tryParse(link)?.host.contains(".") ?? false) ? link : null;
  }

  void _submit() {
    if (_fieldKey.currentState!.validate()) Navigator.of(context).pop(_validLink(_controller.text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppDialog(
      title: Text(l10n.pasteLink),
      content: TextFormField(
        key: _fieldKey,
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autovalidateMode: AutovalidateMode.onUserInteractionIfError,
        validator: (text) => _validLink(text) == null ? l10n.invalidLink : null,
        // Keeps the dialog open if the link is invalid.
        onEditingComplete: _submit,
        decoration: const InputDecoration(hintText: "https://…", errorMaxLines: 3),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        ElevatedButton(onPressed: _submit, child: FittedLabel(l10n.download)),
      ],
    );
  }
}
