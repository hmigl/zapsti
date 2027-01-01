import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' hide log;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_editor/image_editor.dart';
import 'package:matrix_gesture_detector/matrix_gesture_detector.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/editor_data.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_render.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/confirm_leave_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/eyedropper_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/cutout_page.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';
import 'package:stickers/src/widgets/color_swatches.dart';
import 'package:stickers/src/video/common.dart';
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:stickers/src/video/overlay_encode.dart';
import 'package:stickers/src/widgets/cutout.dart';
import 'package:stickers/src/widgets/draw_layer.dart';
import 'package:stickers/src/widgets/emoji_field.dart';
import 'package:stickers/src/widgets/empty_state.dart';
import 'package:stickers/src/widgets/fitted_label.dart';
import 'package:stickers/src/widgets/sound_panel.dart';
import 'package:stickers/src/widgets/sticker_view.dart';
import 'package:stickers/src/widgets/text_layer.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;
import 'package:video_player/video_player.dart';

import '../util.dart';

class EditPage extends StatefulWidget {
  /// Path of the temporary image to edit
  final String? mediaPath;
  final StickerPack pack;
  final int index;
  final String? editorData;
  final bool returnResult;

  /// The sound of a new sticker. Existing ones keep theirs.
  final String? sound;

  const EditPage(
    this.pack,
    this.index,
    this.mediaType, {
    super.key,
    this.mediaPath,
    this.editorData,
    this.returnResult = false,
    this.sound,
  });

  static const routeName = "/edit";

  final StickerMediaType mediaType;

  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  late final File _source;
  Size imageSize = const Size(0, 0);
  bool _drawing = false;
  Color _brushColor = Colors.white;
  double _brushSize = 15;
  Offset _brushPos = Offset(0, 0);
  Color? _pickedColor;
  final List<UndoEntry> _undo = [];

  /// Draw layers removed by the last clear, with their index, so the clear can be undone.
  List<(int, DrawLayer)>? _clearedLayers;

  /// Whether an animated sticker is being encoded, which takes longer.
  bool _encoding = false;
  final _encodingProgress = ValueNotifier<double>(0);
  bool _isWebpVideo = false;

  final _playback = StickerPlayback();

  /// Keeps the state of the panel, like a recording, when the screen is rotated.
  final _soundPanelKey = GlobalKey<SoundPanelState>();
  final _soundStep = ValueNotifier(SoundStep.idle);
  late String? _sound = _editsExistingSticker ? widget.pack.stickers[widget.index].sound : widget.sound;

  late final _emojis = TextEditingController(
    text: _editsExistingSticker ? widget.pack.stickers[widget.index].emojis.join() : "❤",
  );

  /// The sticker is 512x512 as opposed to the canvas, which is why we need a scale factor
  double scaleFactor = 0;

  /// The layers and cutout when the editor was opened, as they are saved.
  String? _initialEdits;
  final List<EditorLayer> _layers = [];

  /// What is cut from the photo.
  PhotoCut _cutout = PhotoCut.none;

  Iterable<EditorText> get _texts => _layers.whereType<TextLayer>().map((layer) => layer.text);

  TextLayer? _currentTextLayer;

  @override
  void initState() {
    super.initState();
    _soundStep.addListener(_onSoundStepChanged);
    final data = widget.editorData == null ? null : _loadEditorData(widget.editorData!);
    if (data != null) {
      _source = File(data.background);
      _cutout = data.cutout;
      for (final layer in data.layers) {
        _layers.add(layer is TextLayer ? _createTextLayer(layer.text, openEditor: false) : layer);
      }
    } else {
      // Without usable editor data, the sticker itself is the background.
      _source = File(widget.mediaPath ?? widget.pack.stickers[widget.index].source);
    }
    _isWebpVideo = widget.mediaType == StickerMediaType.video &&
        _source.path.toLowerCase().endsWith('.webp');
    if (widget.mediaType == StickerMediaType.video && !_isWebpVideo) {
      final controller = VideoPlayerController.file(
        _source,
        viewType: VideoViewType.textureView,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _controller = controller;
      controller.setLooping(true);
      controller.setVolume(0);
      controller.initialize().then((_) {
        if (!mounted) return;
        _playback.video = controller;
        _loadSound();
        setState(() {});
      });
    } else {
      _loadSound();
    }
  }

  void _onSoundStepChanged() {
    if (mounted) setState(() {});
  }

  /// Plays the sound of a new sticker once, so that the user knows that there is one.
  void _loadSound() {
    if (_isInPack) _playback.setSound(_sound, play: !_editsExistingSticker);
  }

  /// Returns null when the saved data can't be used.
  EditorData? _loadEditorData(String path) {
    try {
      final data = EditorData.fromJson(jsonDecode(File(path).readAsStringSync()), _rbKey);
      if (!File(data.background).existsSync()) {
        throw FileSystemException("Background not found", data.background);
      }
      return data;
    } catch (e) {
      debugPrint("Couldn't load editor data $path: $e");
      return null;
    }
  }

  TextLayer _createTextLayer(EditorText text, {bool openEditor = true}) {
    return TextLayer(
      text,
      rbKey: _rbKey,
      openNextFrame: openEditor,
      onDelete: (layer) {
        _layers.remove(layer);
        if (_currentTextLayer == layer) _currentTextLayer = null;
        setState(() {});
      },
    );
  }

  /// Whether this edits a sticker already in the pack, which can be replaced.
  bool get _editsExistingSticker => _isInPack && widget.index < widget.pack.stickers.length;

  /// Whether the sticker can't be changed now, because it's being exported or its sound is being recorded or
  /// trimmed.
  bool get _isBusy => _exporting || _playback.isRecording.value || _playback.isTrimming.value;

  /// Tray icons have no sound or emojis, and neither do the stickers imported together.
  bool get _isInPack => !widget.returnResult && widget.index != trayIndex;

  Future<void> _setSound(String? path) async {
    setState(() => _sound = path);
    _playback.setSound(path, play: true);
  }

  @override
  void dispose() {
    _onStrokeEnd();
    _playback.dispose();
    _soundStep.dispose();
    _emojis.dispose();
    _encodingProgress.dispose();
    _controller?.dispose();
    super.dispose();
  }

  final GlobalKey _rbKey = GlobalKey();
  final GlobalKey _layersKey = GlobalKey();
  bool _exporting = false;
  VideoPlayerController? _controller;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          return;
        }
        if (_exporting) {
          return;
        }
        if (_soundPanelKey.currentState?.cancel() ?? false) return;
        if (_drawing) {
          setState(() => _drawing = false);
          return;
        }
        bool shouldPop = await showDialog<bool>(
              context: context,
              builder: (builderContext) => ConfirmLeaveDialog(),
            ) ??
            false;
        if (shouldPop && context.mounted) Navigator.of(context).pop();
      },
      child: Stack(
        children: [
          DefaultActivity(
            resizeToAvoidBottomInset: false,
            appBar: _buildAppBar(context),
            // The actions at the bottom keep clear of the system bars themselves.
            child: SafeArea(top: false, bottom: false, child: LayoutBuilder(builder: _buildBody)),
          ),
          if (_encoding) ..._buildEncodingOverlay(context),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final step = _soundStep.value;
    if (_drawing) {
      return AppBar(
        automaticallyImplyLeading: false,
        title: _title(context, l10n.draw),
        actions: [
          IconButton(
            tooltip: l10n.undo,
            onPressed: !_hasDrawings && _clearedLayers == null ? null : _undoDrawing,
            icon: const Icon(Icons.undo),
          ),
          IconButton(tooltip: l10n.redo, onPressed: _undo.isEmpty ? null : _redoDrawing, icon: const Icon(Icons.redo)),
          IconButton(
            tooltip: l10n.clearDrawings,
            onPressed: _hasDrawings ? _clearDrawings : null,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      );
    }
    if (step != SoundStep.idle) {
      final isTrimming = step == SoundStep.trimming || step == SoundStep.encodingPart;
      return AppBar(
        leading: IconButton(
          tooltip: l10n.cancel,
          onPressed: step == SoundStep.encoding || step == SoundStep.encodingPart
              ? null
              : () => _soundPanelKey.currentState?.cancel(),
          icon: const Icon(Icons.close),
        ),
        titleSpacing: 0,
        title: _title(
          context,
          isTrimming ? l10n.trimSound : l10n.recordSoundTitle,
          isTrimming
              ? l10n.upTo10Seconds
              : step == SoundStep.countdown
              ? l10n.getReady
              // The animation plays along, so that the sound can follow it.
              : _playback.animationDuration > Duration.zero
              ? l10n.recordAlong
              : l10n.choosePartLater,
        ),
      );
    }
    return AppBar(
      titleSpacing: 0,
      leading: const BackButton(),
      title: _title(
        context,
        widget.index == trayIndex
            ? l10n.trayIcon
            : widget.returnResult || _editsExistingSticker
            ? l10n.editSticker
            : l10n.newSticker,
        widget.pack.title,
      ),
    );
  }

  Widget _title(BuildContext context, String title, [String? subtitle]) {
    // The bar doesn't grow with the text.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (subtitle != null)
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, BoxConstraints constraints) {
    final isHorizontal = constraints.maxWidth > constraints.maxHeight;
    // Held sideways, the canvas goes down to the edge of the screen, which must be left to the system.
    final systemBar = isHorizontal ? MediaQuery.viewPaddingOf(context).bottom : 0.0;
    // The same for every tool, as the texts have to be resized with the canvas.
    // Not larger than the photo, which isn't enlarged.
    final side = min(
      512.0,
      isHorizontal
          ? min(constraints.maxHeight - systemBar - Space.lg, constraints.maxWidth / 2 - Space.lg)
          : min(constraints.maxWidth - 2 * Space.lg, max(160.0, constraints.maxHeight - _heightBelowCanvas)),
    );
    final canvas = SizedBox.square(dimension: side, child: _buildPreview());
    final controls = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 512),
        child: _buildControls(context),
      ),
    );
    if (isHorizontal) {
      return Row(
        children: [
          Padding(padding: EdgeInsets.only(left: Space.lg, bottom: systemBar), child: Center(child: canvas)),
          Expanded(child: controls),
        ],
      );
    }
    return Column(
      children: [
        Center(child: canvas),
        Expanded(child: controls),
      ],
    );
  }

  /// What the controls under the canvas need, the brush ones being the tallest.
  static const double _heightBelowCanvas = 300;

  Widget _buildPreview() {
    final imageDisplay = LayoutBuilder(builder: (context, constraints) {
      final newScaleFactor = constraints.biggest.width / 512;
      if (scaleFactor != newScaleFactor) {
        if (scaleFactor == 0) {
          scaleFactor = newScaleFactor;
          // We have to do this after loading from json
          // We cannot do this in initState because scaleFactor cannot be defined there.
          denormalizeTexts();
          _initialEdits = _encodedEdits;
        } else {
          // The canvas was resized, e.g. on rotation; texts are in canvas coordinates.
          _scaleTexts(newScaleFactor / scaleFactor);
          scaleFactor = newScaleFactor;
        }
        for (final layer in _layers) {
          if (layer is DrawLayer) {
            layer.painter.scaleFactor = scaleFactor;
          }
        }
      }
      return Container(
        decoration: BoxDecoration(borderRadius: Corner.medium),
        clipBehavior: Clip.antiAlias,
        child: RepaintBoundary(
          key: _rbKey,
          child: Container(
            color: Colors.black,
            child: AspectRatio(
              aspectRatio: 1,
              child: CustomPaint(
                painter: CheckerPainter(context, sizeCallback: (size) {
                  if (imageSize != size) {
                    imageSize = size;

                    if (size.aspectRatio != 1) {
                      // That should never happen
                      print("Aspect ratio of sticker should be 1");
                    }
                    WidgetsBinding.instance.addPostFrameCallback(
                      (timeStamp) => setState(() {}),
                    );
                  }
                }),
                child: Listener(
                  onPointerUp: (_) => _onStrokeEnd(),
                  onPointerCancel: (_) => _onStrokeEnd(),
                  child: MatrixGestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onGestureStart: onGestureStart,
                    onMatrixUpdate: (_, translationDeltaMatrix, scaleDeltaMatrix, rotationDeltaMatrix) =>
                        onMatrixUpdate(translationDeltaMatrix, scaleDeltaMatrix, rotationDeltaMatrix),
                    child: Stack(children: [
                      if (_isWebpVideo)
                        StickerView(path: _source.path, playback: _playback)
                      else if (widget.mediaType == StickerMediaType.picture)
                        Cutout(cut: _cutout, scale: scaleFactor, child: Image.file(_source))
                      else if (_controller != null && _controller!.value.isInitialized)
                        Center(
                          child: AspectRatio(
                            aspectRatio: _controller!.value.aspectRatio,
                            child: VideoPlayer(_controller!),
                          ),
                        )
                      else
                        const SizedBox.expand(),
                      // The layers are captured from here on export, without the background.
                      Positioned.fill(
                        child: RepaintBoundary(
                          key: _layersKey,
                          child: Stack(
                            // With keys, so that each text keeps its own state when a layer below it is removed.
                            children: _layers.map((e) => Positioned.fill(key: ObjectKey(e), child: e)).toList(),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    });

    // Outside of the canvas, which is what the color picker sees.
    return Stack(
      children: [
        imageDisplay,
        Positioned.fill(
          child: ClipRRect(borderRadius: Corner.medium, child: StickerCountdown(_playback)),
        ),
      ],
    );
  }

  Widget _buildControls(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (_drawing) {
      return Column(
        children: [
          Expanded(child: SingleChildScrollView(child: _buildBrush(context))),
          BottomActions(
            children: [
              FilledButton(
                onPressed: () => setState(() => _drawing = false),
                child: Text(l10n.finishDrawing, textAlign: TextAlign.center),
              ),
            ],
          ),
        ],
      );
    }

    final soundPanel = !_isInPack
        ? const SizedBox.shrink()
        : SoundPanel(
            key: _soundPanelKey,
            playback: _playback,
            sound: _sound,
            onChanged: _setSound,
            isEnabled: !_exporting,
            step: _soundStep,
          );
    // Adding a sound takes the place of everything else.
    if (_soundStep.value != SoundStep.idle) return soundPanel;

    final tools = Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Row(
        spacing: Space.sm,
        children: [
          _tool(Icons.title, l10n.textTool, _addText),
          _tool(Icons.edit_outlined, l10n.draw, () {
            // Its controls are hidden meanwhile.
            _playback.stop();
            setState(() => _drawing = true);
          }),
          if (widget.mediaType == StickerMediaType.picture) _tool(Icons.content_cut, l10n.cutoutTool, _cutOut),
          if (_isInPack) _tool(Icons.volume_up_outlined, l10n.soundTool, _showSoundSheet),
        ],
      ),
    );
    // With large text there isn't enough room to keep them in place.
    final scrollsTools = hasLargeText(context);
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [soundPanel, if (_isInPack) _buildEmojis(context), if (scrollsTools) tools],
            ),
          ),
        ),
        if (!scrollsTools) Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg), child: tools),
        BottomActions(
          children: [
            if (_editsExistingSticker) ...[
              // WhatsApp takes 30 at most, and the pack page also hides the tile to add one then.
              if (widget.pack.stickers.length < 30)
                FilledButton.tonal(
                  onPressed: _isBusy ? null : () => addSticker(context),
                  child: Text(l10n.saveCopy, textAlign: TextAlign.center),
                ),
              FilledButton(
                onPressed: _isBusy ? null : () => addSticker(context, replace: true),
                child: Text(l10n.save, textAlign: TextAlign.center),
              ),
            ] else
              FilledButton(
                onPressed: _isBusy ? null : () => addSticker(context),
                child: Text(
                  widget.returnResult || widget.index == trayIndex ? l10n.save : l10n.addToPack,
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tool(IconData icon, String label, VoidCallback onPressed) => Expanded(
    child: FilledButton.tonal(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 60),
        padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.sm),
      ),
      onPressed: _isBusy ? null : onPressed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon), const SizedBox(height: Space.xs), FittedLabel(label)],
      ),
    ),
  );

  Widget _buildEmojis(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    Widget chip(String label, Widget child, {bool isFilled = true}) => Semantics(
      button: true,
      label: label,
      // The emoji inside would be read a second time.
      excludeSemantics: true,
      onTap: _isBusy ? null : _editEmojis,
      child: Material(
        color: isFilled ? theme.colorScheme.surfaceContainer : Colors.transparent,
        borderRadius: Corner.medium,
        child: InkWell(
          borderRadius: Corner.medium,
          onTap: _isBusy ? null : _editEmojis,
          child: SizedBox.square(
            dimension: 48,
            child: isFilled ? Center(child: child) : DashedBorder(child: Center(child: child)),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: Space.md),
      child: Row(
        spacing: Space.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.searchEmojis, style: theme.textTheme.bodyLarge),
                Text(l10n.searchEmojisHint, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _emojis,
            builder: (context, value, _) {
              final emojis = value.text.characters.toList();
              return Row(
                spacing: Space.sm,
                children: [
                  for (final emoji in emojis)
                    chip("${l10n.searchEmojis}: $emoji", Text(emoji, style: const TextStyle(fontSize: 22), textScaler: TextScaler.noScaling)),
                  if (emojis.length < 3) chip(l10n.addEmoji, const Icon(Icons.add), isFilled: false),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _editEmojis() => showDialog(
    context: context,
    builder: (context) {
      final l10n = AppLocalizations.of(context)!;
      return AlertDialog(
        scrollable: true,
        title: Text(l10n.searchEmojis),
        content: Center(child: EmojiField(controller: _emojis, autofocus: true)),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.done))],
      );
    },
  );

  Future<void> _showSoundSheet() async {
    final l10n = AppLocalizations.of(context)!;
    final record = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final theme = Theme.of(context);
        Widget option(IconData icon, String label, bool value) => FilledButton.tonalIcon(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(60),
            alignment: AlignmentDirectional.centerStart,
          ),
          onPressed: () => Navigator.of(context).pop(value),
          icon: Icon(icon),
          label: Text(label),
        );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.xl, Space.lg, Space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                Text(_sound == null ? l10n.addSound : l10n.replaceSound, style: theme.textTheme.titleLarge),
                Text(_sound == null ? l10n.upTo10Seconds : l10n.replaceSoundHint, style: theme.textTheme.bodySmall),
                option(Icons.mic_none, l10n.recordNow, true),
                option(Icons.music_note, l10n.chooseSoundFile, false),
              ],
            ),
          ),
        );
      },
    );
    final panel = _soundPanelKey.currentState;
    if (record == null || panel == null) return;
    record ? await panel.record() : await panel.pickFile();
  }

  Widget _buildBrush(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final color = Theme.of(context).colorScheme.onSurface;
    Widget sample(double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _brushColor,
        border: Border.all(color: Colors.grey.withValues(alpha: .45)),
      ),
    );
    const perRow = 6;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 0),
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: Space.xs),
              sample(7),
              Expanded(
                child: Slider(
                  activeColor: color,
                  min: 7,
                  max: 150,
                  value: _brushSize,
                  semanticFormatterCallback: (value) => "${l10n.brushSize} ${value.round()}",
                  onChanged: (value) => setState(() => _brushSize = value),
                ),
              ),
              sample(22),
              const SizedBox(width: Space.md),
              EyedropperButton(onPressed: _pickBrushColor),
            ],
          ),
          for (var start = 0; start < colors.length; start += perRow)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final c in colors.skip(start).take(perRow))
                  ColorDot(c, isSelected: c == _brushColor, onTap: () => setState(() => _brushColor = c)),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> _buildEncodingOverlay(BuildContext context) {
    return [
      Positioned.fill(
        child: ModalBarrier(
          dismissible: false,
          color: Theme.of(context).colorScheme.surface.withAlpha(200),
        ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          // Outside the Scaffold, so it needs its own Material for text styling
          child: Material(
            type: MaterialType.transparency,
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    AppLocalizations.of(context)!.exporting,
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                  const SizedBox(
                    height: 12,
                  ),
                  SizedBox(
                    height: 64,
                    width: 64,
                    child: ValueListenableBuilder(
                      valueListenable: _encodingProgress,
                      builder: (context, progress, _) => CircularProgressIndicator(
                        year2023: false,
                        value: progress,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }

  Future<void> _cutOut() async {
    _playback.stop();
    final cut = await Navigator.of(context).push<PhotoCut>(
      MaterialPageRoute(builder: (_) => CutoutPage(image: _source, cut: _cutout, canvasSide: scaleFactor * 512)),
    );
    if (cut != null && mounted) setState(() => _cutout = cut);
  }

  void _addText() {
    _drawing = false;
    EditorText text = EditorText(
      outlineWidth: 10,
      outlineColor: Colors.transparent,
      text: "",
      transform: Matrix4.identity(),
      fontSize: 40,
      textColor: Colors.white,
    );
    _layers.add(_createTextLayer(text));

    setState(() {});
  }

  Future<void> addSticker(BuildContext context, {bool replace = false}) async {
    _playback.stop();
    setState(() {
      _exporting = true;
    });
    // It must have some, so it keeps the previous or default ones.
    final emojis = _emojis.text.isEmpty ? null : _emojis.text.characters.toList();
    try {
      if (replace && _encodedEdits == _initialEdits) {
        // Encoding the same image again would take time and make it worse.
        final sticker = widget.pack.stickers[widget.index];
        if (emojis != null) sticker.emojis = emojis;
        if (_sound != sticker.sound) {
          await setStickerSound(widget.pack, sticker, _sound);
        } else {
          await widget.pack.onEdit();
        }
        _leave();
        return;
      }
      // Make sure the canvas shows the current state before capturing it.
      await WidgetsBinding.instance.endOfFrame;
      final layers = _layersKey.currentContext!.findRenderObject() as RenderRepaintBoundary;

      final Uint8List data;
      if (widget.mediaType == StickerMediaType.picture) {
        final image = await renderSticker(layers, background: _source, cutout: _cutout);
        try {
          data = await encodeStaticSticker(image);
        } finally {
          image.dispose();
        }
      } else {
        data = await exportAnimatedSticker(layers);
      }
      final editorData = EditorData(
        background: _source.path,
        layers: _normalizedLayers,
        cutout: _cutout,
      );
      if (widget.returnResult) {
        _leave(data);
        return;
      }
      if (widget.index == trayIndex) {
        await widget.pack.setTrayData(data);
      } else {
        await addToPack(
          widget.pack,
          data,
          editorData: editorData,
          replace: replace ? widget.index : null,
          sound: _sound,
          emojis: emojis,
        );
      }
      _leave();
    } on Exception catch (e) {
      if (mounted) {
        showDialog(
            context: context,
            builder: (context) {
              final l10n = AppLocalizations.of(context)!;
              return e is _StickerTooLargeException
                  ? ErrorDialog(title: l10n.stickerTooLarge, message: l10n.stickerTooLargeMsg)
                  : ErrorDialog(title: l10n.couldntExportSticker, message: l10n.errorMessage + e.toString());
            });
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _encoding = false;
        });
      }
    }
    return;
  }

  /// Goes back with [result], or also leaves the page or dialog that opened the editor without one.
  void _leave([Uint8List? result]) {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    if (closeRoute(context, result) && result == null) navigator.pop();
  }

  /// The layers in the coordinates they are saved in.
  List<EditorLayer> get _normalizedLayers => [
    for (final layer in _layers)
      layer is TextLayer ? TextLayer(_normalized(layer.text), rbKey: _rbKey) : layer,
  ];

  String get _encodedEdits => jsonEncode([_normalizedLayers, _cutout]);

  void _scaleTexts(double ratio) {
    for (EditorText text in _texts) {
      final transform = text.transform.storage;
      transform[12] *= ratio;
      transform[13] *= ratio;
      text.fontSize *= ratio;
      text.outlineWidth *= ratio;
    }
  }

  /// A copy of [text] in the 512x512 sticker coordinates editor data is saved in. Reverses [denormalizeTexts].
  EditorText _normalized(EditorText text) {
    final transform = text.transform.clone();
    transform.storage[12] /= scaleFactor;
    transform.storage[13] /= scaleFactor;
    return EditorText(
      text: text.text,
      transform: transform,
      fontSize: text.fontSize / scaleFactor * (FontsRegistry.sizeMultiplier(text.fontName) ?? 1),
      textColor: text.textColor,
      fontName: text.fontName,
      outlineColor: text.outlineColor,
      outlineWidth: text.outlineWidth / scaleFactor,
      background: text.background,
    );
  }

  void denormalizeTexts() {
    for (EditorText text in _texts) {
      final transform = text.transform.storage;
      transform[12] = transform[12] * scaleFactor;
      transform[13] = transform[13] * scaleFactor;
      text.fontSize *= scaleFactor;
      text.outlineWidth *= scaleFactor;
      text.fontSize /= FontsRegistry.sizeMultiplier(text.fontName) ?? 1;
    }
  }

  Future<Uint8List> exportAnimatedSticker(RenderRepaintBoundary layers) async {
    if (_isWebpVideo && _layers.isEmpty) {
      final data = await _source.readAsBytes();
      // Encoded again if WhatsApp wouldn't accept it, like those created from GIFs as they aren't compressed as much.
      if ((await validateSticker(data, animated: true)).isEmpty) return data;
    }
    final overlay = await renderSticker(layers);
    if (mounted) {
      _encodingProgress.value = 0;
      setState(() => _encoding = true);
    }
    final Uint8List data;
    try {
      data = _isWebpVideo ? await _encodeWebpSticker(overlay) : await _encodeVideoSticker(overlay);
    } finally {
      overlay.dispose();
    }
    if (data.lengthInBytes > maxStickerBytes) throw const _StickerTooLargeException();
    return data;
  }

  void _onEncodingProgress(double progress) {
    if (mounted) _encodingProgress.value = progress;
  }

  /// Draws [overlay] over the sticker that is the background.
  Future<Uint8List> _encodeWebpSticker(ui.Image overlay) async {
    final pixels = await overlay.toByteData(format: ui.ImageByteFormat.rawRgba);
    return GifTranscoder.fitSticker(
      await _source.readAsBytes(),
      overlay: _layers.isEmpty ? null : pixels!.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
      onProgress: _onEncodingProgress,
    );
  }

  /// Draws [overlay] over the video that is the background.
  Future<Uint8List> _encodeVideoSticker(ui.Image overlay) async {
    final overlayFile = File("$mediaCacheDir/overlay_${uid()}.webp");
    final output = File("$mediaCacheDir/exported_${uid()}.webp");
    final service = OverlayAndEncodeService();
    try {
      await overlayFile.writeAsBytes(await encodeWebp(overlay, const WebPConfig(lossless: true)));
      await service.start(
        videoFile: _source.path,
        overlayFile: overlayFile.path,
        outputFile: output.path,
        maxBytes: maxStickerBytes,
      );
      await for (final update in service.progressStream) {
        if (update.status == Status.SUCCESS) break;
        if (update.status == Status.RUNNING) _onEncodingProgress(update.progress);
        if (update.status == Status.FAILED || update.status == Status.CANCELLED) {
          throw Exception("Couldn't encode the video");
        }
      }
      return await output.readAsBytes();
    } finally {
      service.dispose();
      for (final file in [overlayFile, output]) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
  }

  void onMatrixUpdate(Matrix4 translationDeltaMatrix, Matrix4 scaleDeltaMatrix, Matrix4 rotationDeltaMatrix) {
    if (_drawing) {
      _brushPos = Offset(_brushPos.dx + translationDeltaMatrix.row0.w, _brushPos.dy + translationDeltaMatrix.row1.w);
      final painter = (_layers.last as DrawLayer).painter;
      painter.strokes.last.points.add(_brushPos / scaleFactor);
      // Nothing else on the page depends on the points, and rebuilding it takes longer than drawing them.
      painter.repaint(drawing: true);
      return;
    }

    if (_currentTextLayer == null) return;
    // If we just use matrix here it breaks when switching between layers
    var newTransform = _currentTextLayer!.text.transform;
    newTransform = translationDeltaMatrix * newTransform;
    newTransform = scaleDeltaMatrix * newTransform;
    newTransform = rotationDeltaMatrix * newTransform;
    _currentTextLayer!.update(newTransform);
    return;
  }

  void _onStrokeEnd() {
    // Also if drawing was just turned off, with another finger.
    for (final layer in _layers.whereType<DrawLayer>()) {
      layer.painter.endStroke();
    }
  }

  void onGestureStart(Offset focalPoint) {
    if (_drawing) {
      _undo.clear();
      _brushPos = focalPoint;
      if (_layers.lastOrNull is! DrawLayer) {
        _layers.add(DrawLayer()..painter.scaleFactor = scaleFactor);
      }
      final painter = (_layers.last as DrawLayer).painter;

      painter.strokes.add(Stroke(_brushColor, _brushSize));
      painter.repaint();
      setState(() {});
      return;
    }
    double minDistance = double.infinity;
    for (final TextLayer layer in _layers.whereType<TextLayer>()) {
      Vector4 center = Vector4(scaleFactor * 256, scaleFactor * 256, 1, 1);
      center.applyMatrix4(layer.text.transform);
      Offset position = Offset(center.x, center.y);
      Offset delta = position - focalPoint;
      if (minDistance > delta.distanceSquared) {
        minDistance = delta.distanceSquared;
        _currentTextLayer = layer;
      }
    }
    return;
  }

  Future<void> _pickBrushColor() async {
    final image = (_rbKey.currentContext!.findRenderObject() as RenderRepaintBoundary)
        .toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context));
    _pickedColor = await showDialog(context: context, builder: (context) => EyedropperDialog(image));
    if (_pickedColor == null || !mounted) return;
    setState(() => _brushColor = _pickedColor!);
  }

  bool get _hasDrawings =>
      _layers.whereType<DrawLayer>().any((layer) => layer.painter.strokes.isNotEmpty);

  void _redoDrawing() {
    setState(() {
      switch (_undo.removeLast()) {
        case StrokeUndoEntry(:final stroke, :final painter):
          painter.strokes.add(stroke);
          painter.repaint();
        case ClearUndoEntry():
          _removeDrawings();
      }
    });
  }

  void _clearDrawings() {
    _removeDrawings();
    _undo.clear();
    setState(() {});
  }

  /// Removes the draw layers that have strokes, keeping them in [_clearedLayers].
  void _removeDrawings() {
    _onStrokeEnd();
    _clearedLayers = [
      for (final (i, layer) in _layers.indexed)
        if (layer is DrawLayer && layer.painter.strokes.isNotEmpty) (i, layer),
    ];
    _layers.removeWhere((layer) => layer is DrawLayer && layer.painter.strokes.isNotEmpty);
  }

  void _undoDrawing() {
    // Strokes drawn after a clear are undone first, then the clear itself.
    if (_hasDrawings) {
      final layer = _layers.whereType<DrawLayer>().lastWhere((layer) => layer.painter.strokes.isNotEmpty);
      _undo.add(StrokeUndoEntry(layer.painter.strokes.removeLast(), layer.painter));
      layer.painter.repaint();
    } else {
      for (final (i, layer) in _clearedLayers!) {
        _layers.insert(min(i, _layers.length), layer);
      }
      _clearedLayers = null;
      _undo.add(ClearUndoEntry());
    }
    setState(() {});
  }

  Map<String, dynamic> toJson() {
    return {
      "layers": _layers.map((layer) => layer.toJson()).toList(),
    };
  }

  void _dumpLayers() {
    print("Layers:");
    for (final layer in _layers) {
      log(layer.toJson().toString());
    }
  }
}

/// An undone drawing action that can be redone.
sealed class UndoEntry {}

class StrokeUndoEntry extends UndoEntry {
  final Stroke stroke;
  final DrawingPainter painter;

  StrokeUndoEntry(this.stroke, this.painter);
}

class ClearUndoEntry extends UndoEntry {}

abstract class EditorLayer extends Widget {
  const EditorLayer({super.key});

  Map<String, dynamic> toJson();

  static EditorLayer fromJson(Map<String, dynamic> json, GlobalKey rbKey) {
    switch (json["type"]) {
      case "draw":
        return DrawLayer.fromJson(json);
      case "text":
        return TextLayer.fromJson(json, rbKey);
      case "image":
        throw Exception("Not supported yet");
      default:
        throw Exception("Unsupported layer type");
    }
  }
}

class _StickerTooLargeException implements Exception {
  const _StickerTooLargeException();
}
