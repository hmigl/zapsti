import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/edit_pack_dialog.dart';
import 'package:stickers/src/dialogs/keyboard_gif_sheet.dart';
import 'package:stickers/src/dialogs/link_dialog.dart';
import 'package:stickers/src/dialogs/progress_dialog.dart';
import 'package:stickers/src/dialogs/select_pack_dialog.dart';
import 'package:stickers/src/dialogs/sticker_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/export_pack_dialog.dart';
import 'package:stickers/src/dialogs/export_sticker_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/pages/multi_crop_page.dart';
import 'package:stickers/src/util.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';
import 'package:stickers/src/widgets/drag_select.dart';
import 'package:stickers/src/widgets/empty_state.dart';
import 'package:stickers/src/widgets/fitted_label.dart';
import 'package:stickers/src/widgets/select_all_button.dart';
import 'package:stickers/src/widgets/selection_mark.dart';
import 'package:stickers/src/widgets/sticker_sound.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';
import 'package:stickers/src/widgets/undo_snack_bar.dart';

class StickerPackPage extends StatefulWidget {
  final StickerPack pack;
  final Function deleteCallback;

  const StickerPackPage(this.pack, this.deleteCallback, {super.key});

  static const routeName = "/pack";

  @override
  State<StickerPackPage> createState() => StickerPackPageState();
}

class StickerPackPageState extends State<StickerPackPage> {
  static const int _maxStickers = 30;

  bool _importing = false;

  /// Whether stickers are being moved to another pack. The page does nothing else meanwhile, as their indices change.
  bool _isMoving = false;

  final Set<int> _selectedIndices = <int>{};
  final GlobalKey<NestedScrollViewState> _nestedKey = GlobalKey<NestedScrollViewState>();

  /// Whether the finger that started the selection is still down.
  bool _isDragSelecting = false;

  /// The message that lets the user undo the last deletion, while it is shown.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _undoMessage;

  bool _isReorderMode = false;

  /// The sticker that the arrows move.
  Sticker? _picked;

  /// The sticker being dragged to another place, and where it was.
  Sticker? _dragged;
  int _draggedFrom = 0;
  Offset _dragPosition = Offset.zero;
  double _dragSize = 0;
  EdgeDraggingAutoScroller? _autoScroller;

  List<Sticker> get _stickers => widget.pack.stickers;

  bool get _isSelectionMode => _selectedIndices.isNotEmpty;

  void _toggleStickerSelection(int index) {
    setState(() {
      if (!_selectedIndices.remove(index)) _selectedIndices.add(index);
    });
  }

  void _onStickerTap(int index) {
    if (_isSelectionMode) {
      _toggleStickerSelection(index);
      return;
    }
    // The editor finds the sticker by its index, which undoing would change.
    _dismissUndo();
    final sticker = _stickers[index];
    showDialog<bool>(
      context: context,
      builder: ((context) => StickerDialog(widget.pack, index)),
    ).then((isDeleted) {
      if (!mounted) return;
      if (isDeleted == true) {
        _deleteStickers([sticker]);
      } else {
        setState(() {});
      }
    });
  }

  void _onStickerLongPress(BuildContext itemContext, int index) {
    // The add tile is already gone if others were selected before, and must not come back below the finger.
    _isDragSelecting = !_isSelectionMode;
    DragSelectRegion.start(itemContext, index);
  }

  void _setSelection(Set<int> selection) {
    setState(() {
      final wasEmpty = _selectedIndices.isEmpty;
      _selectedIndices
        ..clear()
        // Some stickers may have been deleted since the list was built.
        ..addAll(selection.where((i) => i < _stickers.length));
      if (wasEmpty && _selectedIndices.isNotEmpty) {
        revealAppBar(_nestedKey);
      }
    });
  }

  void _startReordering() {
    setState(() => _isReorderMode = true);
    revealAppBar(_nestedKey);
  }

  void _stopReordering() {
    _drop();
    setState(() {
      _isReorderMode = false;
      _picked = null;
    });
  }

  void _moveTo(Sticker sticker, int index) {
    setState(() {
      _stickers.remove(sticker);
      _stickers.insert(index, sticker);
    });
  }

  /// Moves the picked sticker by [offset] places.
  void _movePicked(int offset) {
    final sticker = _picked!;
    _moveTo(sticker, _stickers.indexOf(sticker) + offset);
    widget.pack.onEdit();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tile = _tileKey(sticker).currentContext;
      if (tile == null || !tile.mounted) return;
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        Scrollable.ensureVisible(tile, alignmentPolicy: policy);
      }
    });
  }

  void _dismissUndo() {
    if (_undoMessage != null) ScaffoldMessenger.of(context).hideCurrentSnackBar();
  }

  void _drag(BuildContext itemContext, Sticker sticker) {
    setState(() {
      _dragged = sticker;
      _draggedFrom = _stickers.indexOf(sticker);
      _picked = null;
      _autoScroller = EdgeDraggingAutoScroller(
        Scrollable.of(itemContext),
        velocityScalar: 20,
        onScrollViewScrolled: _onDragScrolled,
      );
    });
  }

  void _scrollAtEdge() => _autoScroller?.startAutoScrollIfNecessary(
    Rect.fromCenter(center: _dragPosition, width: _dragSize, height: _dragSize),
  );

  /// Keeps scrolling and moving the sticker while the finger is still, as [DragTarget] only notices when it moves.
  void _onDragScrolled() {
    if (!mounted || _dragged == null) return;
    _scrollAtEdge();
    // The tiles are only in their new places after the layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final dragged = _dragged;
      if (!mounted || dragged == null) return;
      final index = _stickers.indexWhere((sticker) {
        final tile = _tileKey(sticker).currentContext?.findRenderObject();
        return tile is RenderBox && tile.hasSize && tile.size.contains(tile.globalToLocal(_dragPosition));
      });
      if (index >= 0 && _stickers[index] != dragged) _moveTo(dragged, index);
    });
  }

  void _drop() {
    final sticker = _dragged;
    if (sticker == null) return;
    _autoScroller?.stopAutoScroll();
    _autoScroller = null;
    setState(() => _dragged = null);
    if (_stickers.indexOf(sticker) != _draggedFrom) widget.pack.onEdit();
  }

  /// Deletes [selected] from the pack, and lets the user undo it for a while.
  Future<void> _deleteStickers(List<Sticker> selected) async {
    // The files would look unused until it is undone.
    await cleanUpFinished();
    if (!mounted) return;

    // From first to last, to put them back in the same places.
    final removed = [
      for (final (index, sticker) in _stickers.indexed)
        if (selected.contains(sticker)) (index, sticker),
    ];
    if (removed.isEmpty) return;
    final pack = widget.pack;
    pack.stickers.removeWhere(selected.contains);
    // Older versions used a sticker as tray icon.
    final trayIcon = removed.any((entry) => entry.$2.source == pack.trayIcon) ? pack.trayIcon : null;
    if (trayIcon != null) pack.trayIcon = null;
    setState(_selectedIndices.clear);
    final saved = pack.onEdit();

    var undone = false;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final snackBar = messenger.showSnackBar(
      undoSnackBar(
        context,
        message: AppLocalizations.of(context)!.stickersDeleted(removed.length),
        onUndo: () {
          undone = true;
          for (final (index, sticker) in removed) {
            pack.stickers.insert(min(index, pack.stickers.length), sticker);
          }
          pack.trayIcon ??= trayIcon;
          pack.onEdit();
          // The indices now belong to other stickers.
          _selectedIndices.clear();
          if (mounted) setState(() {});
          homeState?.update();
        },
      ),
    );
    _undoMessage = snackBar;
    await snackBar.closed;
    if (_undoMessage == snackBar) _undoMessage = null;
    if (undone) return;
    // Only deleted once packs.json no longer refers to them. If the app is closed before, it does it when it starts.
    await saved;
    await Future.wait(removed.map((entry) => deleteStickerFiles(entry.$2)));
  }

  Future<void> _moveSelectedStickers() async {
    final selected = [
      for (final (index, sticker) in _stickers.indexed)
        if (_selectedIndices.contains(index)) sticker,
    ];
    final target = await showDialog<StickerPack>(
      context: context,
      builder: (context) => SelectPackDialog(source: widget.pack, count: selected.length),
    );
    if (target == null || !mounted) return;
    setState(() {
      _selectedIndices.clear();
      _isMoving = true;
    });
    // Undoing would put stickers back while the others are being moved.
    _dismissUndo();
    final localizations = AppLocalizations.of(context)!;
    try {
      await runWithProgress(
        Navigator.of(context, rootNavigator: true),
        title: localizations.movingStickers,
        task: (onProgress) => moveStickers(selected, widget.pack, target, onProgress: onProgress),
      );
    } catch (e) {
      debugPrint("Couldn't move stickers: $e");
      if (!mounted) return;
      setState(() => _isMoving = false);
      await showDialog<void>(
        context: context,
        builder: (context) => ErrorDialog(title: localizations.error, message: "$e"),
      );
      return;
    }
    homeState?.update();
    if (!mounted) return;
    setState(() => _isMoving = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(localizations.stickersMoved(selected.length, target.title))));
  }

  Future<void> _editPack() async {
    await showDialog<void>(
      context: context,
      builder: (context) => EditPackDialog(widget.pack),
    );
    if (mounted) setState(() {});
  }

  Future<void> _deletePack() async {
    final value = await showDialog<bool>(
      context: context,
      builder: (context) => DeleteConfirmDialog(widget.pack.title),
    );
    if (!mounted || value != true) return;
    // Stickers deleted before can't be brought back anymore, and leaving must not take back the offer to undo this.
    _undoMessage = null;
    final deleting = deletePacksWithUndo(context, [widget.pack]);
    widget.deleteCallback();
    Navigator.of(context).pop();
    await deleting;
  }

  Future<void> _exportPack() async {
    final includeEditData = await showDialog<bool>(
      context: context,
      builder: (context) => const ExportPackDialog(),
    );
    if (includeEditData == null || !mounted) return;
    await exportPacksWithProgress(context, [widget.pack], includeEditData: includeEditData);
  }

  Future<void> _exportSelectedStickers() async {
    if (_selectedIndices.isEmpty) return;
    final format = await showDialog<StickerFormat>(
      context: context,
      builder: (context) => ExportStickerDialog(count: _selectedIndices.length),
    );
    if (format == null || !mounted) return;
    final selectedStickers = _selectedIndices.map((i) => _stickers[i]).toList();
    await exportStickersWithProgress(context, selectedStickers, format, packTitle: widget.pack.title);
  }

  @override
  Widget build(BuildContext context) => AbsorbPointer(absorbing: _isMoving, child: _buildPage(context));

  Widget _buildPage(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return PopScope(
      canPop: !_isSelectionMode && !_isReorderMode && !_isMoving,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          // Opening the pack again shows another page, which undoing would not update.
          _dismissUndo();
          return;
        }
        if (_isSelectionMode) {
          setState(() => _selectedIndices.clear());
        } else if (_isReorderMode) {
          _stopReordering();
        }
      },
      child: DefaultSliverActivity(
        resizeToAvoidBottomInset: false,
        nestedScrollViewKey: _nestedKey,
        pinned: _isSelectionMode || _isReorderMode,
        leading: _isSelectionMode
            ? IconButton(
                tooltip: localizations.cancel,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _selectedIndices.clear()),
              )
            : null,
        titleSpacing: 0,
        titleWidget: _isSelectionMode
            ? Text(localizations.selectedCount(_selectedIndices.length))
            : _isReorderMode
            ? _buildTitle(localizations.reorder, localizations.reorderHint)
            : _buildTitle(widget.pack.title, switch (_stickers.length) {
                0 => localizations.stickerCount(0),
                < _maxStickers => localizations.stickersOfLimit(_stickers.length, _maxStickers),
                final count => localizations.packFull(count, _maxStickers),
              }),
        actions: [
          if (!_isReorderMode)
            Padding(
              padding: const EdgeInsets.only(right: Space.xs),
              child: _isSelectionMode ? _buildSelectAll() : _buildMenu(context),
            ),
        ],
        bottomBar: BottomActions(children: _buildActions(context)),
        child: SafeArea(
          top: false,
          bottom: false,
          child: _stickers.isEmpty
              ? EmptyState(
                  title: localizations.emptyPack,
                  message: widget.pack.animated ? localizations.emptyAnimatedPackHint : localizations.emptyPackHint,
                )
              : _isReorderMode
              ? _buildReorderGrid(context)
              : _buildGrid(context),
        ),
      ),
    );
  }

  Widget _buildTitle(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildSelectAll() {
    final bool allSelected = _selectedIndices.length == _stickers.length;
    return SelectAllButton(
      allSelected: allSelected,
      onPressed: () => setState(() {
        allSelected ? _selectedIndices.clear() : _selectedIndices.addAll(List.generate(_stickers.length, (i) => i));
      }),
    );
  }

  Widget _buildMenu(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<VoidCallback>(
      icon: Icon(Icons.more_vert_rounded, color: scheme.onSurfaceVariant),
      tooltip: localizations.moreActions,
      position: PopupMenuPosition.under,
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        PopupMenuItem(value: _editPack, child: Text(localizations.editNameAndIcon)),
        PopupMenuItem(
          value: _startReordering,
          enabled: _stickers.length > 1,
          child: Text(localizations.reorderStickers),
        ),
        PopupMenuItem(
          value: _deletePack,
          child: Text(localizations.deleteThisPack, style: TextStyle(color: scheme.error)),
        ),
      ],
    );
  }

  List<Widget> _buildActions(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    if (_isSelectionMode) {
      return [
        SquareAction(
          icon: Icons.drive_file_move_outline,
          tooltip: localizations.moveToPack,
          onPressed: packsToMoveTo(widget.pack).isEmpty ? null : _moveSelectedStickers,
        ),
        FilledButton.tonal(
          onPressed: _exportSelectedStickers,
          child: FittedLabel(localizations.export),
        ),
        FilledButton.tonal(
          style: FilledButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => _deleteStickers([for (final index in _selectedIndices) _stickers[index]]),
          child: FittedLabel(localizations.delete),
        ),
      ];
    }
    if (_isReorderMode) {
      final int index = _picked == null ? -1 : _stickers.indexOf(_picked!);
      return [
        SquareAction(
          icon: Icons.chevron_left_rounded,
          tooltip: localizations.moveBack,
          onPressed: index > 0 ? () => _movePicked(-1) : null,
        ),
        SquareAction(
          icon: Icons.chevron_right_rounded,
          tooltip: localizations.moveForward,
          onPressed: index >= 0 && index < _stickers.length - 1 ? () => _movePicked(1) : null,
        ),
        FilledButton(onPressed: _stopReordering, child: FittedLabel(localizations.done)),
      ];
    }
    if (_stickers.isEmpty) {
      return [
        FilledButton.icon(
          onPressed: _importing ? null : _createSticker,
          icon: const Icon(Icons.add_rounded, size: 22),
          label: FittedLabel(localizations.addSticker),
        ),
      ];
    }
    return [
      SquareAction(icon: Icons.share_outlined, tooltip: localizations.exportPack, onPressed: _exportPack),
      FilledButton(
        onPressed: () => sendToWhatsapp(widget.pack),
        child: FittedLabel(localizations.addToWhatsapp),
      ),
    ];
  }

  static const _gridPadding = EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.lg);

  SliverGridDelegate _gridDelegate(BuildContext context) => SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: colCount(MediaQuery.sizeOf(context).width),
    crossAxisSpacing: Space.sm,
    mainAxisSpacing: Space.sm,
  );

  Widget _buildGrid(BuildContext context) {
    // Not removed while a finger selects, as the stickers would move below it.
    final bool showAdd = _stickers.length < _maxStickers && (!_isSelectionMode || _isDragSelecting);
    final int first = showAdd ? 1 : 0;
    return DragSelectRegion(
      selection: () => _selectedIndices,
      onSelectionChanged: _setSelection,
      onEnd: () => setState(() => _isDragSelecting = false),
      child: GridView.builder(
        padding: _gridPadding,
        gridDelegate: _gridDelegate(context),
        itemCount: _stickers.length + first,
        itemBuilder: (context, position) {
          final index = position - first;
          if (index < 0) return _AddTile(onTap: _importing || _isSelectionMode ? null : _createSticker);
          return DragSelectItem(
            index: index,
            child: _StickerTile(
              _stickers[index],
              number: index + 1,
              isSelectionMode: _isSelectionMode,
              isSelected: _selectedIndices.contains(index),
              onTap: () => _onStickerTap(index),
              onLongPress: () => _onStickerLongPress(context, index),
            ),
          );
        },
      ),
    );
  }

  GlobalObjectKey _tileKey(Sticker sticker) => GlobalObjectKey(sticker);

  Widget _buildReorderGrid(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = colCount(MediaQuery.sizeOf(context).width);
        final tileSize = (constraints.maxWidth - _gridPadding.horizontal - Space.sm * (columns - 1)) / columns;
        return GridView(
          padding: _gridPadding,
          gridDelegate: _gridDelegate(context),
          // Keeps all of them, as a drag ends without a drop if its tile is removed.
          scrollCacheExtent: ScrollCacheExtent.pixels(_maxStickers * tileSize),
          children: [
            for (final (index, sticker) in _stickers.indexed)
              Builder(key: _tileKey(sticker), builder: (context) => _buildReorderTile(context, sticker, index, tileSize)),
          ],
        );
      },
    );
  }

  Widget _buildReorderTile(BuildContext context, Sticker sticker, int index, double size) {
    return DragTarget<Sticker>(
      // Moves right away, to show where it would go.
      onWillAcceptWithDetails: (details) {
        if (details.data != sticker && details.data == _dragged) _moveTo(details.data, index);
        return true;
      },
      builder: (_, _, _) => LongPressDraggable<Sticker>(
        data: sticker,
        maxSimultaneousDrags: _dragged == null || _dragged == sticker ? 1 : 0,
        delay: const Duration(milliseconds: 250),
        onDragStarted: () => _drag(context, sticker),
        onDragUpdate: (details) {
          _dragPosition = details.globalPosition;
          _dragSize = size;
          _scrollAtEdge();
        },
        onDragEnd: (_) => _drop(),
        feedback: Container(
          width: size * 1.1,
          height: size * 1.1,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: Corner.medium,
            color: Theme.of(context).colorScheme.surfaceContainer,
            boxShadow: const [BoxShadow(offset: Offset(0, 10), blurRadius: 24, color: Colors.black38)],
          ),
          child: StickerThumbnail(file: File(sticker.source), targetSize: size),
        ),
        childWhenDragging: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: Corner.medium,
            color: Theme.of(context).colorScheme.surfaceContainer,
            border: Border.all(color: AppColors.of(context).active, width: 3),
          ),
        ),
        child: _StickerTile(
          sticker,
          number: index + 1,
          isSelected: _picked == sticker,
          showSound: false,
          onTap: () => setState(() => _picked = _picked == sticker ? null : sticker),
        ),
      ),
    );
  }

  Future<VideoInputMethod?> _askVideoInputMethod() {
    return showModalBottomSheet<VideoInputMethod>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Text(
                    AppLocalizations.of(context)!.addAnimatedSticker,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.video_library),
                  title: Text(AppLocalizations.of(context)!.videoGallery),
                  subtitle: Text(AppLocalizations.of(context)!.videoGallerySubtitle),
                  onTap: () => Navigator.of(context).pop(VideoInputMethod.gallery),
                ),
                ListTile(
                  leading: const Icon(Icons.folder_open),
                  title: Text(AppLocalizations.of(context)!.videoFile),
                  subtitle: Text(AppLocalizations.of(context)!.videoFileSubtitle),
                  onTap: () => Navigator.of(context).pop(VideoInputMethod.filePicker),
                ),
                ListTile(
                  leading: const Icon(Icons.keyboard),
                  title: Text(AppLocalizations.of(context)!.keyboardGif),
                  subtitle: Text(AppLocalizations.of(context)!.keyboardGifSubtitle),
                  onTap: () => Navigator.of(context).pop(VideoInputMethod.keyboard),
                ),
                ListTile(
                  leading: const Icon(Icons.link),
                  title: Text(AppLocalizations.of(context)!.pasteLink),
                  subtitle: Text(AppLocalizations.of(context)!.pasteLinkSubtitle),
                  onTap: () => Navigator.of(context).pop(VideoInputMethod.link),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _createSticker() async {
    if (_importing || _stickers.length >= _maxStickers) return;
    // Undoing afterwards could exceed the limit.
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    setState(() => _importing = true);
    // Copies made by the pickers, deleted once the stickers are made.
    final picked = <String>[];
    try {
      final ImagePicker picker = ImagePicker();
      if (widget.pack.animated) {
        final method = settings.videoInputMethod.value == VideoInputMethod.ask
            ? await _askVideoInputMethod()
            : settings.videoInputMethod.value;

        if (method == null || !mounted) return;
        final selectVideoTitle = AppLocalizations.of(context)!.selectVideo;

        final String selectedPath;
        final bool isValid;
        if (method == VideoInputMethod.gallery) {
          final XFile? video = await picker.pickVideo(source: ImageSource.gallery);
          if (video == null) return;
          selectedPath = video.path;
          isValid = isSupportedVideo(selectedPath) || GifTranscoder.isGifFile(selectedPath);
        } else if (method == VideoInputMethod.keyboard) {
          final gif = await pickKeyboardGif(context);
          if (gif == null) return;
          selectedPath = gif;
          isValid = GifTranscoder.isGifFile(selectedPath);
        } else if (method == VideoInputMethod.link) {
          final link = await askLink(context);
          if (link == null || !mounted) return;
          final video = await downloadLinkWithProgress(Navigator.of(context), link);
          if (video == null) return;
          selectedPath = video;
          // The downloader only returns videos.
          isValid = true;
        } else {
          final file = await FilePicker.pickFile(
            type: FileType.custom,
            allowedExtensions: ['gif', ...supportedVideoExtensions],
            dialogTitle: selectVideoTitle,
          );
          final path = file?.path;
          if (path == null) return;
          selectedPath = path;
          isValid = isSupportedVideo(selectedPath) || GifTranscoder.isGifFile(selectedPath);
        }
        picked.add(selectedPath);

        if (!mounted) return;
        if (!isValid) {
          showUnsupportedFormatDialog(context);
          return;
        }
        await Navigator.pushNamed(
          context,
          "/crop_video",
          arguments: EditArguments(
            pack: widget.pack,
            index: widget.pack.stickers.length,
            mediaPath: selectedPath,
          ),
        );
      } else {
        final remaining = _maxStickers - _stickers.length;
        // The multi-image picker requires a limit of at least two.
        final List<XFile> images;
        if (remaining == 1) {
          final image = await picker.pickImage(source: ImageSource.gallery);
          images = image == null ? [] : [image];
        } else {
          images = await picker.pickMultiImage(limit: remaining);
        }
        picked.addAll(images.map((image) => image.path));
        if (!mounted) return;
        if (images.isEmpty) return;

        final validImages = images.where((image) => isSupportedImage(image.path)).toList();
        if (validImages.isEmpty) {
          showUnsupportedFormatDialog(context);
          return;
        }

        if (validImages.length == 1) {
          await Navigator.pushNamed(
            context,
            "/crop",
            arguments: EditArguments(
              pack: widget.pack,
              index: widget.pack.stickers.length,
              mediaPath: validImages.first.path,
            ),
          );
        } else {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => MultiCropPage(
                pack: widget.pack,
                paths: validImages.take(remaining).map((image) => image.path).toList(),
                selectionWasLimited: validImages.length > remaining,
              ),
            ),
          );
        }
      }
    } on Exception catch (e) {
      if (mounted) {
        showDialog(
          context: context,
          builder: (context) {
            return ErrorDialog(
              title: AppLocalizations.of(context)!.couldntLoadMedia,
              message: e.toString(),
            );
          },
        );
      }
    } finally {
      await Future.wait(picked.map(deleteTemporaryFile));
      if (mounted) setState(() => _importing = false);
    }
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return Semantics(
      label: AppLocalizations.of(context)!.addSticker,
      button: true,
      enabled: onTap != null,
      child: InkWell(
        borderRadius: Corner.medium,
        onTap: onTap,
        child: DashedBorder(
          child: Icon(Icons.add_rounded, size: 32, color: onTap == null ? color.withValues(alpha: 0.38) : color),
        ),
      ),
    );
  }
}

class _StickerTile extends StatelessWidget {
  const _StickerTile(
    this.sticker, {
    required this.number,
    required this.isSelected,
    this.isSelectionMode = false,
    this.showSound = true,
    required this.onTap,
    this.onLongPress,
  });

  final Sticker sticker;

  /// Its place in the pack, from 1.
  final int number;
  final bool isSelected;
  final bool isSelectionMode;
  final bool showSound;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      selected: isSelectionMode || isSelected ? isSelected : null,
      label: AppLocalizations.of(context)!.stickerNumber(number),
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ClipRRect(
          borderRadius: Corner.medium,
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: Stack(
              fit: StackFit.expand,
              children: [
                StickerThumbnail(file: File(sticker.source)),
                if (isSelected) const SelectionRing(),
                if (isSelectionMode)
                  Positioned(top: Space.sm, right: Space.sm, child: SelectionMark(isSelected: isSelected))
                else if (showSound && sticker.sound != null)
                  Positioned(right: 0, bottom: 0, child: StickerSoundBadge(sticker.sound!)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
