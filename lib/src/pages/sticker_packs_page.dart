
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/create_pack_dialog.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/export_pack_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/util.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';
import 'package:stickers/src/widgets/drag_select.dart';
import 'package:stickers/src/widgets/empty_state.dart';
import 'package:stickers/src/widgets/fitted_label.dart';
import 'package:stickers/src/widgets/select_all_button.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';

class StickerPacksPage extends StatefulWidget {
  const StickerPacksPage({super.key});

  static const routeName = "/";

  @override
  State<StickerPacksPage> createState() => StickerPacksPageState();
}

class StickerPacksPageState extends State<StickerPacksPage> {
  final Set<StickerPack> _selectedPacks = <StickerPack>{};
  final GlobalKey<NestedScrollViewState> _nestedKey = GlobalKey<NestedScrollViewState>();

  bool _isReorderMode = false;

  bool get _isSelectionMode => _selectedPacks.isNotEmpty;

  @override
  initState() {
    super.initState();
    homeState = this;
  }

  void update() {
    if (!mounted) return;
    setState(() {});
  }

  void _togglePackSelection(StickerPack pack) {
    setState(() {
      final wasEmpty = _selectedPacks.isEmpty;
      if (_selectedPacks.contains(pack)) {
        _selectedPacks.remove(pack);
      } else {
        _selectedPacks.add(pack);
      }
      if (wasEmpty && _selectedPacks.isNotEmpty) {
        revealAppBar(_nestedKey);
      }
    });
  }

  void _setPackSelection(Set<int> indices) {
    setState(() {
      final wasEmpty = _selectedPacks.isEmpty;
      _selectedPacks
        ..clear()
        // Some packs may have been deleted since the list was built.
        ..addAll(indices.where((i) => i < packs.length).map((i) => packs[i]));
      if (wasEmpty && _selectedPacks.isNotEmpty) {
        revealAppBar(_nestedKey);
      }
    });
  }

  void _startReordering() {
    setState(() => _isReorderMode = true);
    revealAppBar(_nestedKey);
  }

  void _stopReordering() => setState(() => _isReorderMode = false);

  void _movePack(int from, int to) {
    if (to == from) return;
    setState(() => packs.insert(to, packs.removeAt(from)));
    savePacks(packs);
  }

  Future<void> _exportSelectedPacks() async {
    if (_selectedPacks.isEmpty) return;
    final includeEditData = await showDialog<bool>(
      context: context,
      builder: (context) => ExportPackDialog(packCount: _selectedPacks.length),
    );
    if (includeEditData == null || !mounted) return;
    await exportPacksWithProgress(context, _selectedPacks.toList(), includeEditData: includeEditData);
  }

  Future<void> _deleteSelectedPacks() async {
    if (_selectedPacks.isEmpty) return;
    final count = _selectedPacks.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => count == 1
          ? DeleteConfirmDialog(_selectedPacks.first.title)
          : DeleteConfirmDialog.titled(AppLocalizations.of(context)!.deleteSelectedPacks(count)),
    );

    if (confirmed == true) {
      final deleted = _selectedPacks.toList();
      // Right away, as deleting the files takes a while, during which the list must not show them.
      packs.removeWhere(deleted.contains);
      _selectedPacks.clear();
      if (mounted) setState(() {});
      for (final pack in deleted) {
        await deletePack(pack);
      }
    }
  }

  Future<void> _importPacks() async {
    // Filtering by extension would hide .wastickers and .stickify files, as Android only knows how to filter by MIME
    // type and they have none.
    final files = await FilePicker.pickFiles(
      dialogTitle: AppLocalizations.of(context)!.selectPack,
    );
    if (!mounted) return;
    await importPacksWithProgress(
      Navigator.of(context, rootNavigator: true),
      [for (final file in files) ?file.path],
    );
  }

  Future<void> _createPack() async {
    await showDialog(context: context, builder: (_) => CreatePackDialog(packs));
    savePacks(packs);
    update();
  }

  Widget _buildSelectAll() {
    final bool allSelected = _selectedPacks.length == packs.length;
    return SelectAllButton(
      allSelected: allSelected,
      onPressed: () => setState(() => allSelected ? _selectedPacks.clear() : _selectedPacks.addAll(packs)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return PopScope(
      canPop: !_isSelectionMode && !_isReorderMode,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_isSelectionMode) {
          setState(() => _selectedPacks.clear());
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
                onPressed: () => setState(() => _selectedPacks.clear()),
              )
            : null,
        titleSpacing: _isSelectionMode ? 0 : null,
        titleWidget: _isSelectionMode
            ? Text(localizations.selectedPacksCount(_selectedPacks.length))
            : _isReorderMode
            ? _buildReorderTitle(context)
            : Text(localizations.pTitle, style: theme.textTheme.headlineMedium),
        actions: [
          if (_isSelectionMode)
            _buildSelectAll()
          else if (!_isReorderMode) ...[
            if (packs.length > 1)
              IconButton(
                tooltip: localizations.reorderPacks,
                color: theme.colorScheme.onSurfaceVariant,
                onPressed: _startReordering,
                icon: const Icon(Icons.swap_vert_rounded),
              ),
            IconButton(
              tooltip: localizations.settings,
              color: theme.colorScheme.onSurfaceVariant,
              onPressed: () => Navigator.of(context).pushNamed("/settings"),
              icon: const Icon(Icons.tune_rounded),
            ),
          ],
          const SizedBox(width: Space.xs),
        ],
        bottomBar: BottomActions(
          children: _isSelectionMode
              ? [
                  FilledButton.tonal(
                    onPressed: _exportSelectedPacks,
                    child: FittedLabel(localizations.export),
                  ),
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(foregroundColor: theme.colorScheme.error),
                    onPressed: _deleteSelectedPacks,
                    child: FittedLabel(localizations.delete),
                  ),
                ]
              : _isReorderMode
              ? [FilledButton(onPressed: _stopReordering, child: FittedLabel(localizations.done))]
              : [
                  SquareAction(
                    icon: Icons.vertical_align_bottom_rounded,
                    tooltip: localizations.import,
                    onPressed: _importPacks,
                  ),
                  FilledButton.icon(
                    onPressed: _createPack,
                    icon: const Icon(Icons.add_rounded, size: 22),
                    label: FittedLabel(localizations.createPack),
                  ),
                ],
        ),
        child: packs.isEmpty
            ? EmptyState(title: localizations.noPacks, message: localizations.noPacksHint)
            : _isReorderMode
            ? _buildReorderList(context)
            : DragSelectRegion(
                selection: () => {
                  for (int i = 0; i < packs.length; i++)
                    if (_selectedPacks.contains(packs[i])) i,
                },
                onSelectionChanged: _setPackSelection,
                child: ListView.builder(
                  itemBuilder: (context, index) {
                    // The packs can change before the callbacks are called.
                    final pack = packs[index];
                    return DragSelectItem(
                      index: index,
                      child: StickerPackPreviewCard(
                        pack,
                        () {
                          setState(() {});
                        },
                        isSelectionMode: _isSelectionMode,
                        isSelected: _selectedPacks.contains(pack),
                        onToggleSelect: () => _togglePackSelection(pack),
                        onLongPress: () => DragSelectRegion.start(context, index),
                      ),
                    );
                  },
                  itemCount: packs.length,
                ),
              ),
      ),
    );
  }

  Widget _buildReorderTitle(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(localizations.reorder, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(
          localizations.reorderPacksHint,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  /// Screen readers get actions to move each pack, which the list adds by itself.
  Widget _buildReorderList(BuildContext context) {
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      itemCount: packs.length,
      onReorderStart: (_) => HapticFeedback.lightImpact(),
      onReorderItem: _movePack,
      itemBuilder: (context, index) => ReorderableDelayedDragStartListener(
        key: ObjectKey(packs[index]),
        index: index,
        child: StickerPackPreviewCard(
          packs[index],
          () {},
          // Starts to drag right away, without holding it. Waiting for the finger to move as far as the list does
          // before scrolling would sometimes let the list take the gesture.
          dragHandle: MediaQuery(
            data: MediaQuery.of(context).copyWith(gestureSettings: const DeviceGestureSettings(touchSlop: 0)),
            child: ReorderableDragStartListener(
              index: index,
              child: Padding(
                padding: const EdgeInsets.all(Space.md),
                child: Icon(Icons.drag_handle_rounded, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
