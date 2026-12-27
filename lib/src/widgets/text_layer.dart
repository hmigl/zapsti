import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_editor/image_editor.dart';
import 'package:stickers/src/dialogs/edit_text_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';

class TextLayer extends StatefulWidget implements EditorLayer {
  final EditorText text;
  TextLayerState? state;

  final Function(TextLayer)? onDelete;

  final GlobalKey rbKey;

  bool openNextFrame;

  TextLayer(
    this.text, {
    super.key,
    this.onDelete,
    required this.rbKey,
    this.openNextFrame = true,
  });

  @override
  State<TextLayer> createState() {
    state = TextLayerState();
    return state!;
  }

  void update(Matrix4 matrix) {
    state?.update(matrix);
  }

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "text",
      "text": text.text,
      "transform": text.transform.storage,
      "fontSize": text.fontSize,
      "textColor": text.textColor.toARGB32(),
      "fontName": text.fontName,
      "outlineColor": text.outlineColor.toARGB32(),
      "outlineWidth": text.outlineWidth,
      "background": text.background.toARGB32(),
    };
  }

  static TextLayer fromJson(Map<String, dynamic> json, GlobalKey rbKey) {
    final text = EditorText(
      text: json["text"] as String,
      transform: Matrix4.fromList((json["transform"] as List).map((e) => (e as num).toDouble()).toList()),
      fontSize: (json["fontSize"] as num).toDouble(),
      textColor: Color(json["textColor"] as int),
      fontName: json["fontName"] as String? ?? "",
      outlineColor: Color(json["outlineColor"] as int? ?? 0),
      outlineWidth: (json["outlineWidth"] as num? ?? 0).toDouble(),
      background: Color(json["background"] as int? ?? 0),
    );

    final layer = TextLayer(text, rbKey: rbKey);
    return layer;
  }
}

class TextLayerState extends State<TextLayer> with TickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _editorKey = GlobalKey();

  /// Hidden meanwhile, as the editing dialog shows it over the sticker.
  bool _isEditing = false;
  bool _isCaptured = false;

  @override
  void initState() {
    super.initState();
    if (widget.openNextFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) => enableEditing());
    }
  }

  /// The canvas with this text as it is being edited, which is only shown for that.
  Future<ui.Image> _captureWithText() async {
    final boundary = widget.rbKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    setState(() {
      _isCaptured = true;
      widget.text.text = _controller.text;
    });
    await WidgetsBinding.instance.endOfFrame;
    // Takes the canvas as it is now, so the text can be hidden before the image is ready.
    final image = boundary.toImage(pixelRatio: pixelRatio);
    if (mounted) setState(() => _isCaptured = false);
    return image;
  }

  void enableEditing() {
    _controller.text = widget.text.text;
    setState(() => _isEditing = true);
    showDialog(
      useRootNavigator: true,
      context: context,
      barrierDismissible: false,
      // The text screen covers the whole screen and keeps clear of the system bars itself.
      useSafeArea: false,
      builder: (context) => Scaffold(
        backgroundColor: Colors.transparent,
        body: TextEditingDialog(
          key: _editorKey,
          rbKey: widget.rbKey,
          captureWithText: _captureWithText,
          disableEditing: disableEditing,
          controller: _controller,
          focusNode: _focusNode,
          parent: widget,
          onDelete: () {
            widget.onDelete?.call(widget);
          },
        ),
      ),
    ).then(
      (value) {
        if (!mounted) return;
        setState(() {
          _isEditing = false;
          widget.text.text = _controller.text;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Must match the padding used by the native renderer.
    final padding = widget.text.fontSize * (FontsRegistry.sizeMultiplier(widget.text.fontName) ?? 1) * 0.25;
    if (_isEditing && !_isCaptured) return const SizedBox.shrink();
    return Transform(
      origin: const Offset(0, 0),
      transform: widget.text.transform,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Can be longer than the sticker, without being cut off or scrolled.
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              clipBehavior: Clip.none,
              child: GestureDetector(
                onTap: enableEditing,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (widget.text.background.a != 0)
                      Positioned(
                        left: -padding,
                        right: -padding,
                        top: -padding,
                        bottom: -padding,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: widget.text.background,
                            borderRadius: BorderRadius.circular(padding),
                          ),
                        ),
                      ),
                    Text(
                      widget.text.text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        inherit: false,
                        fontSize: widget.text.fontSize * (FontsRegistry.sizeMultiplier(widget.text.fontName) ?? 1),
                        foreground: Paint()
                          ..strokeJoin = StrokeJoin.round
                          ..strokeCap = StrokeCap.round
                          ..color = widget.text.outlineColor
                          ..style = PaintingStyle.stroke
                          ..strokeWidth = widget.text.outlineWidth,
                        fontFamily: widget.text.fontName,
                      ),
                    ),
                    Text(
                      widget.text.text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        inherit: false,
                        fontSize: widget.text.fontSize * (FontsRegistry.sizeMultiplier(widget.text.fontName) ?? 1),
                        color: widget.text.textColor,
                        fontFamily: widget.text.fontName,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void update(Matrix4 matrix) {
    widget.text.transform = matrix;
    setState(() {});
  }

  void disableEditing() {
    Navigator.of(context).popUntil((route) => route.settings.name == EditPage.routeName);
  }
}

class FontPreview extends StatelessWidget {
  final FontsRegistryEntry font;
  final bool active;
  final VoidCallback onTap;

  const FontPreview(this.font, {super.key, this.active = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: Corner.medium,
          side: active ? BorderSide(color: AppColors.of(context).active, width: 2) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.lg),
            child: Center(
              child: Text(
                font.display ?? font.family,
                softWrap: false,
                style: TextStyle(
                  color: theme.colorScheme.onSurface,
                  fontFamily: font.family,
                  fontSize: 15 * font.sizeMultiplier,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
