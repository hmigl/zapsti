import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/dialogs/eyedropper_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/fonts_search_page.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/color_swatches.dart';
import 'package:stickers/src/widgets/fitted_label.dart';
import 'package:stickers/src/widgets/text_layer.dart';

import '../pages/fonts_manager_page.dart';

class TextEditingDialog extends StatefulWidget {
  final Function disableEditing;
  final TextEditingController controller;
  final FocusNode focusNode;
  final TextLayer parent;

  final GestureTapCallback? onDelete;

  final GlobalKey rbKey;

  /// The sticker with the edited text, for the eyedropper.
  final Future<ui.Image> Function() captureWithText;

  const TextEditingDialog({
    super.key,
    required this.disableEditing,
    required this.controller,
    required this.focusNode,
    required this.parent,
    this.onDelete,
    required this.rbKey,
    required this.captureWithText,
  });

  @override
  State<TextEditingDialog> createState() => _TextEditingDialogState();
}

class _TextEditingDialogState extends State<TextEditingDialog> {
  /// The width [EditableText] doesn't use for text: its cursor and the gap before it.
  static const _cursorSpace = 3.0;

  /// The height the preview keeps when the screen is upright, at the cost of the options of the tools.
  static const _minPreview = 120.0;

  late int _font = FontsRegistry.indexOf(widget.parent.text.fontName);
  int _currentTool = 0;

  /// The sticker without the text that is being edited.
  ui.Image? _sticker;

  /// The size of the canvas of the editor, which the texts are measured against.
  double? _canvasSide;
  Size? _screen;

  /// The keys of the fonts and colors. Each keeps its own when another one is chosen, so that screen readers stay where
  /// they are and the ripple of a tap isn't cut off.
  final _choiceKeys = <Object, GlobalKey>{};

  GlobalKey _choiceKey(Object choice) => _choiceKeys.putIfAbsent(choice, GlobalKey.new);

  /// The chosen font or color in the row that is shown.
  Object? get _chosen {
    final text = widget.parent.text;
    return switch (_currentTool) {
      0 when _font >= 0 => FontsRegistry.at(_font),
      2 => text.textColor.toARGB32(),
      3 => text.outlineColor.toARGB32(),
      4 => text.background.toARGB32(),
      _ => null,
    };
  }

  @override
  void initState() {
    super.initState();
    // New texts have no font yet, and one that was removed can't be used anymore.
    if (_font < 0 && FontsRegistry.fontCount > 0) {
      _font = 0;
      widget.parent.text.fontName = FontsRegistry.at(0).family;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // At first, and when the canvas is resized, e.g. on rotation.
    final screen = MediaQuery.sizeOf(context);
    if (screen == _screen) return;
    _screen = screen;
    _showChosen();
    // Once that text is hidden.
    WidgetsBinding.instance.addPostFrameCallback((_) => _captureSticker());
  }

  /// Scrolls the row of the current tool, if needed, so that what is chosen can be seen.
  void _showChosen() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final chosen = _choiceKeys[_chosen]?.currentContext;
        if (chosen == null) return;
        // Only the row, not what is around it.
        final position = Scrollable.of(chosen).position;
        for (final policy in [ScrollPositionAlignmentPolicy.keepVisibleAtEnd, ScrollPositionAlignmentPolicy.keepVisibleAtStart]) {
          position.ensureVisible(chosen.findRenderObject()!, alignmentPolicy: policy);
        }
      });

  Future<void> _captureSticker() async {
    final boundary = widget.rbKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (!mounted || boundary == null) return;
    setState(() => _canvasSide = boundary.size.width);
    try {
      final image = await boundary.toImage(pixelRatio: MediaQuery.devicePixelRatioOf(context));
      if (!mounted) return image.dispose();
      _sticker?.dispose();
      setState(() => _sticker = image);
    } catch (e) {
      debugPrint("Couldn't capture the sticker: $e");
    }
  }

  @override
  void dispose() {
    _sticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: LayoutBuilder(builder: (context, constraints) {
        // From the screen, not the space left above the keyboard, which can be wider than tall on a phone held upright.
        final isHorizontal = MediaQuery.orientationOf(context) == Orientation.landscape;
        final fontSize = widget.parent.text.fontSize * (FontsRegistry.sizeMultiplier(widget.parent.text.fontName) ?? 1);
        // Same padding as the text layer
        final backgroundPadding = fontSize * 0.25;
        final textField = Padding(
          // None at the sides, so that lines break where they do on the sticker.
          padding: const EdgeInsets.symmetric(vertical: Space.lg),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (widget.parent.text.background.a != 0 && widget.controller.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: _cursorSpace),
                  child: Center(
                    // Invisible copy of the text, to size the background like in the layer
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: -backgroundPadding,
                          right: -backgroundPadding,
                          top: -backgroundPadding,
                          bottom: -backgroundPadding,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: widget.parent.text.background,
                              borderRadius: BorderRadius.circular(backgroundPadding),
                            ),
                          ),
                        ),
                        Text(
                          widget.controller.text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            inherit: false,
                            fontSize: fontSize,
                            color: Colors.transparent,
                            fontFamily: widget.parent.text.fontName,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: _cursorSpace),
                // Its outline. As wide as the field, so that lines break at the same places.
                child: SizedBox(
                  width: double.infinity,
                  child: Text(
                        widget.controller.text,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          inherit: false,
                          fontSize: widget.parent.text.fontSize *
                              (FontsRegistry.sizeMultiplier(widget.parent.text.fontName) ?? 1),
                          foreground: Paint()
                            ..strokeJoin = StrokeJoin.round
                            ..strokeCap = StrokeCap.round
                            ..color = widget.parent.text.outlineColor
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = widget.parent.text.outlineWidth,
                          fontFamily: widget.parent.text.fontName,
                        ),
                      ),
                ),
              ),
              EditableText(
                autofocus: true,
                onChanged: (_) {
                  setState(() {});
                },
                onEditingComplete: () {
                  widget.disableEditing();
                },
                maxLines: null,
                cursorOpacityAnimates: true,
                scrollPhysics: const NeverScrollableScrollPhysics(),
                controller: widget.controller,
                textAlign: TextAlign.center,
                focusNode: widget.focusNode,
                style: TextStyle(
                  inherit: false,
                  fontSize: widget.parent.text.fontSize *
                      (FontsRegistry.sizeMultiplier(widget.parent.text.fontName) ?? 1),
                  color: widget.parent.text.textColor,
                  fontFamily: widget.parent.text.fontName,
                ),
                cursorColor: widget.parent.text.textColor,
                backgroundCursorColor: widget.parent.text.textColor,
              ),
            ],
          ),
        );
        // Over the sticker, darkened so that the text being typed stands out.
        final preview = Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.lg),
          child: ClipRRect(
            borderRadius: Corner.medium,
            child: ColoredBox(
              color: Colors.black,
              // Laid out like on the canvas and scaled as a whole, so that the text keeps its size on the sticker.
              child: FittedBox(
                child: SizedBox(
                  // As much wider than the sticker as the field keeps for the cursor, so that lines break alike.
                  width: (_canvasSide ?? constraints.maxWidth) + _cursorSpace,
                  height: _canvasSide ?? constraints.maxWidth,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: _cursorSpace),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_sticker != null) RawImage(image: _sticker, fit: BoxFit.contain),
                            const ColoredBox(color: Colors.black54),
                          ],
                        ),
                      ),
                      Center(child: SingleChildScrollView(reverse: true, child: textField)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final header = SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.sm),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Row(
                spacing: Space.xs,
                children: [
                  Expanded(
                    child: FittedLabel(
                      l10n.textTitle,
                      style: theme.textTheme.titleLarge,
                      alignment: AlignmentDirectional.centerStart,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.deleteText,
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onDelete?.call();
                    },
                    icon: const Icon(Icons.delete_outline),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                    onPressed: () => widget.disableEditing(),
                    child: Text(l10n.done),
                  ),
                ],
              ),
            ),
          ),
        );
        final tabs = [
          (Icons.text_format, l10n.font),
          (Icons.format_size, l10n.fontSize),
          (Icons.water_drop_outlined, l10n.color),
          (Icons.adjust, l10n.outline),
          (Icons.indeterminate_check_box_outlined, l10n.background),
        ];
        final toolbar = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 512),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Scroll instead of covering the preview or overflowing, while the tools stay in reach.
              Flexible(
                child: SingleChildScrollView(
                  child: AnimatedSize(
                    duration: motion(context),
                    alignment: Alignment.topCenter,
                    child: switch (_currentTool) {
                      0 => _buildFonts(context),
                      1 => _buildSize(),
                      2 => _buildColors(colors, widget.parent.text.textColor, _setTextColor),
                      3 => _buildOutline(context),
                      _ => _buildBackground(),
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xs),
                child: Row(
                  children: [
                    for (final (i, (icon, label)) in tabs.indexed)
                      Expanded(child: _ToolTab(icon, label, isActive: i == _currentTool, onTap: () => _setTool(i))),
                  ],
                ),
              ),
            ],
          ),
        );

        return isHorizontal
            ? Row(
                children: [
                  Expanded(
                    child: SafeArea(right: false, minimum: const EdgeInsets.symmetric(vertical: Space.sm), child: preview),
                  ),
                  Expanded(
                    // The left side of the screen is the preview's.
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      child: SafeArea(child: SingleChildScrollView(child: Column(children: [header, toolbar]))),
                    ),
                  ),
                ],
              )
            : SafeArea(
                top: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, body) {
                          final scaled = MediaQuery.textScalerOf(context).scale(16);
                          // The icons and names of the tools, and a row of their options, come before the preview.
                          final tools = 64 + scaled;
                          final maxHeight = math.max(
                            math.min(body.maxHeight, tools + 60),
                            body.maxHeight - _minPreview,
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: preview),
                              ConstrainedBox(
                                constraints: BoxConstraints(maxHeight: maxHeight),
                                // All of it scrolls when not even the tools fit.
                                child: body.maxHeight < tools
                                    ? SingleChildScrollView(child: Center(child: toolbar))
                                    : Center(heightFactor: 1, child: toolbar),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
      }),
    );
  }

  Widget _buildFonts(BuildContext context) {
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(20) + 36,
      // All of them are built, so that the chosen one can be scrolled to.
      child: SingleChildScrollView(
        // So that the row is where it was left when coming back to it.
        key: const PageStorageKey("fonts"),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, Space.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < FontsRegistry.fontCount; i++)
              Padding(
                key: _choiceKey(FontsRegistry.at(i)),
                padding: const EdgeInsetsDirectional.only(end: Space.sm),
                child: FontPreview(FontsRegistry.at(i), active: _font == i, onTap: () => _setFont(i)),
              ),
            TextButton(onPressed: _findFonts, child: Text(AppLocalizations.of(context)!.moreFonts)),
          ],
        ),
      ),
    );
  }

  void _setFont(int font) {
    HapticFeedback.lightImpact();
    setState(() {
      _font = font;
      widget.parent.text.fontName = FontsRegistry.at(font).family;
    });
  }

  Future<void> _findFonts() async {
    final answer = settings.googleFonts.value ||
        await showDialog(
              context: context,
              builder: (_) => GoogleFontsConfirmationDialog(),
            ) ==
            true;
    if (!answer || !mounted) return;
    final count = FontsRegistry.fontCount;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FontsSearchPage()));
    // A font that was added is used right away.
    if (mounted && FontsRegistry.fontCount > count) {
      _setFont(FontsRegistry.fontCount - 1);
      _showChosen();
    }
  }

  Widget _buildSize() {
    final color = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xs),
      child: Row(
        children: [
          const Text("A", style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600), textScaler: TextScaler.noScaling),
          Expanded(
            child: Slider(
              activeColor: color,
              min: 10,
              max: 120,
              value: widget.parent.text.fontSize.clamp(10.0, 120.0),
              onChanged: (newSize) {
                if (newSize == 10 || newSize == 120) {
                  HapticFeedback.lightImpact();
                }
                setState(() {
                  widget.parent.text.fontSize = newSize;
                });
              },
            ),
          ),
          const Text("A", style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600), textScaler: TextScaler.noScaling),
        ],
      ),
    );
  }

  /// A row of colors, which starts with the ways to have none and to take one from the sticker.
  Widget _buildColors(List<Color> swatches, Color selected, void Function(Color) onPicked, {Widget? off}) {
    return SingleChildScrollView(
      key: ValueKey(_currentTool),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.sm),
      child: Row(
        children: [
          if (off != null) Padding(padding: const EdgeInsetsDirectional.only(end: Space.sm), child: off),
          EyedropperButton(onPressed: () => _pickColor(onPicked)),
          const SizedBox(width: Space.xs),
          // The most common ones first.
          for (final c in [Colors.white, Colors.black, ...swatches.where((c) => c != Colors.white && c != Colors.black)])
            KeyedSubtree(
              // Saved colors aren't the same objects as the swatches.
              key: _choiceKey(c.toARGB32()),
              child: ColorDot(c, isSelected: c.toARGB32() == selected.toARGB32(), onTap: () => onPicked(c)),
            ),
        ],
      ),
    );
  }

  Widget _buildOutline(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final text = widget.parent.text;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildColors(
          colors,
          text.outlineColor,
          _setOutlineColor,
          off: _OffButton(
            isActive: text.outlineColor == Colors.transparent,
            // Intentionally bypassing _setOutlineColor
            onPressed: () => setState(() => text.outlineColor = Colors.transparent),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.lg),
          child: Row(
            children: [
              Text(l10n.strokeWidth, style: Theme.of(context).textTheme.bodySmall),
              Expanded(
                child: Slider(
                  activeColor: Theme.of(context).colorScheme.onSurface,
                  min: 0,
                  max: 50,
                  value: text.outlineWidth.clamp(0.0, 50.0),
                  onChanged: (newWidth) {
                    if (newWidth == 0 || newWidth == 10) {
                      HapticFeedback.lightImpact();
                    }
                    setState(() => text.outlineWidth = newWidth);
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBackground() {
    final text = widget.parent.text;
    return _buildColors(
      colors,
      text.background,
      _setBackgroundColor,
      off: _OffButton(
        isActive: text.background.a == 0,
        onPressed: () => setState(() => text.background = Colors.transparent),
      ),
    );
  }

  void _setTool(int tool) {
    HapticFeedback.lightImpact();
    setState(() => _currentTool = tool);
    // The row of fonts is left where it was.
    if (tool != 0) _showChosen();
  }

  Future<void> _pickColor(void Function(Color) onPicked) async {
    final image = widget.captureWithText();
    final color = await showDialog<Color>(context: context, builder: (context) => EyedropperDialog(image));
    if (color != null && mounted) onPicked(color);
  }

  void _setTextColor(Color color) => setState(() => widget.parent.text.textColor = color);

  void _setOutlineColor(Color color) => setState(() => widget.parent.text.outlineColor = color);

  void _setBackgroundColor(Color color) => setState(() => widget.parent.text.background = color);
}

/// Turns the outline or the background off. Selected while there is none.
class _OffButton extends StatelessWidget {
  const _OffButton({required this.isActive, required this.onPressed});

  final bool isActive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        minimumSize: const Size(56, ColorDot.size),
        padding: const EdgeInsets.symmetric(horizontal: Space.md),
        backgroundColor: isActive ? colors.active : null,
        foregroundColor: isActive ? colors.onActive : null,
      ),
      onPressed: isActive ? () {} : onPressed,
      // Inside, as the button has its own node for screen readers.
      child: Semantics(selected: isActive, child: Text(AppLocalizations.of(context)!.without)),
    );
  }
}

/// One of the tools of a text, with its name under its icon.
class _ToolTab extends StatelessWidget {
  const _ToolTab(this.icon, this.label, {required this.isActive, required this.onTap});

  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isActive ? AppColors.of(context).active : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: isActive,
      child: InkWell(
        borderRadius: Corner.medium,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: Space.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: Space.xs),
              FittedLabel(
                label,
                style: theme.textTheme.bodySmall?.copyWith(color: color, fontWeight: isActive ? FontWeight.w600 : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
