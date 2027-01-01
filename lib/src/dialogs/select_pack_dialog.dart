import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/app_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';

/// The packs that take the same kind of stickers as [source], also those that are full.
Iterable<StickerPack> packsToMoveTo(StickerPack source) =>
    packs.where((pack) => pack != source && pack.animated == source.animated);

/// Lets the user choose the pack that [count] stickers of [source] are moved to, and returns it.
///
/// Packs without enough room for them are shown disabled.
class SelectPackDialog extends StatelessWidget {
  const SelectPackDialog({super.key, required this.source, required this.count});

  static const _maxStickers = 30;

  final StickerPack source;
  final int count;

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    return AppDialog(
      title: Text(localizations.moveToPack),
      contentPadding: const EdgeInsets.symmetric(vertical: 16),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final pack in packsToMoveTo(source))
              ListTile(
                enabled: pack.stickers.length + count <= _maxStickers,
                leading: PackCover(coverOf(pack)),
                title: Text(pack.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(localizations.stickersOfLimit(pack.stickers.length, _maxStickers)),
                onTap: () => Navigator.of(context).pop(pack),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(localizations.cancel),
        ),
      ],
    );
  }
}
