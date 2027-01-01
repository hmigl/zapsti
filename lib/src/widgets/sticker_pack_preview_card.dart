import 'dart:io';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';
import 'package:stickers/src/widgets/empty_state.dart';
import 'package:stickers/src/widgets/selection_mark.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';

/// A pack in a list: its icon, name, number of stickers and some of them.
class StickerPackPreviewCard extends StatefulWidget {
  final StickerPack pack;
  final Function deleteCallback;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onLongPress;

  /// Takes the place of the stickers, while the packs are being reordered. The card does nothing else then.
  final Widget? dragHandle;

  const StickerPackPreviewCard(
    this.pack,
    this.deleteCallback, {
    super.key,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onToggleSelect,
    this.onLongPress,
    this.dragHandle,
  });

  @override
  State<StickerPackPreviewCard> createState() => _StickerPackPreviewCardState();
}

class _StickerPackPreviewCardState extends State<StickerPackPreviewCard> {
  final _containerKey = GlobalKey<OpenContainerState>();

  /// The opened page. [OpenContainer] calls its builders on every frame of the transition, so they must return the
  /// same widget each time to not rebuild everything in it.
  StickerPackPage? _page;

  /// What the card shows, rebuilt with the card.
  late Widget _content;

  void _open() {
    _page = StickerPackPage(widget.pack, widget.deleteCallback);
    _containerKey.currentState!.openContainer();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stickers = widget.pack.stickers;
    final trayIcon = widget.pack.trayIcon;
    final String? cover = trayIcon != null && File(trayIcon).existsSync() ? trayIcon : stickers.firstOrNull?.source;
    final showPreviews = !hasLargeText(context) && MediaQuery.sizeOf(context).width >= 340;

    _content = MergeSemantics(
      child: Semantics(
        button: widget.dragHandle == null,
        selected: widget.isSelectionMode ? widget.isSelected : null,
        child: Ink(
          color: widget.isSelected ? AppColors.of(context).active.withValues(alpha: 0.12) : null,
          child: InkWell(
            onTap: widget.dragHandle != null
                ? null
                : () {
                    if (widget.isSelectionMode) {
                      widget.onToggleSelect?.call();
                    } else {
                      _open();
                    }
                  },
            onLongPress: widget.onLongPress,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 68),
              child: Padding(
                padding: const EdgeInsets.all(Space.sm),
                child: Row(
                  children: [
                    _Cover(cover, isSelectionMode: widget.isSelectionMode, isSelected: widget.isSelected),
                    const SizedBox(width: Space.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.pack.title,
                            style: theme.textTheme.titleMedium,
                            maxLines: showPreviews ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            AppLocalizations.of(context)!.stickerCount(stickers.length),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (showPreviews && widget.dragHandle == null)
                      for (final sticker in stickers.where((sticker) => sticker.source != cover).take(3))
                        Padding(
                          padding: const EdgeInsets.only(left: Space.xs),
                          child: ClipRRect(
                            borderRadius: Corner.small,
                            child: SizedBox.square(
                              dimension: 36,
                              child: StickerThumbnail(file: File(sticker.source), targetSize: 36),
                            ),
                          ),
                        ),
                    ?widget.dragHandle,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
        child: OpenContainer(
          key: _containerKey,
          tappable: false,
          closedElevation: 0,
          closedColor: theme.colorScheme.surface,
          openColor: theme.colorScheme.surface,
          middleColor: theme.colorScheme.surface,
          closedShape: const RoundedRectangleBorder(
            borderRadius: Corner.medium,
          ),
          closedBuilder: (_, _) => _content,
          openBuilder: (_, _) => _page!,
          // The stickers may have changed.
          onClosed: (_) => setState(() {}),
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover(this.path, {required this.isSelectionMode, required this.isSelected});

  static const double _size = 48;

  final String? path;
  final bool isSelectionMode;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: _size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (path == null)
            const BoredFace(size: _size)
          else
            ClipRRect(
              borderRadius: Corner.medium,
              child: StickerThumbnail(file: File(path!), targetSize: _size),
            ),
          if (isSelected) const SelectionRing(gap: 1),
          if (isSelectionMode)
            Positioned(top: Space.xs, right: Space.xs, child: SelectionMark(isSelected: isSelected, size: 22)),
        ],
      ),
    );
  }
}
