import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/checker_painter.dart';
import 'package:stickers/src/data/background_remover.dart';
import 'package:stickers/src/dialogs/confirm_leave_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/pages/default_page.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/back_gesture_exclusion.dart';
import 'package:stickers/src/widgets/bottom_actions.dart';
import 'package:stickers/src/widgets/cutout.dart';

/// Lets the user cut a photo by removing its background, and by drawing around the areas to keep or remove.
///
/// Pops with the cut, or null if it should stay as it was.
class CutoutPage extends StatefulWidget {
  const CutoutPage({super.key, required this.image, required this.cut, this.canvasSide = 512});

  final File image;
  final PhotoCut cut;

  /// Size of the canvas of the editor, in which small photos don't fill the sticker.
  final double canvasSide;

  @override
  State<CutoutPage> createState() => _CutoutPageState();
}

class _CutoutPageState extends State<CutoutPage> {
  static const _side = 512.0;
  static const _margin = Space.lg;
  static const _maxZoom = 8.0;

  /// Distance between the points of an outline on the screen. Closer ones only add the shaking of the finger.
  static const _pointDistance = 4.0;

  /// How thick an outline must be on the screen.
  static const _minThickness = 8.0;

  /// The cut after each change, starting with how it could have been made.
  late final List<PhotoCut> _history = [
    if (widget.cut.subject != null) PhotoCut.none,
    for (var i = 0; i < widget.cut.outlines.length; i++)
      PhotoCut(subject: widget.cut.subject, outlines: widget.cut.outlines.sublist(0, i)),
    widget.cut,
  ];
  late int _current = _history.length - 1;

  PhotoCut get _cut => _history[_current];

  /// Whether what is drawn around gets removed.
  bool _removes = false;

  bool _isFindingSubject = false;

  bool _showsRemoved = false;

  /// The outline being drawn, in the coordinates of the sticker.
  final _drawn = ValueNotifier<List<Offset>>(const []);

  Size _viewport = Size.zero;

  /// How much larger the photo is than when all of it is visible.
  double _zoom = 1;

  /// The point of the sticker at the center of the view.
  Offset _center = const Offset(_side / 2, _side / 2);

  /// Touches in the order they started.
  final _pointers = <int, Offset>{};

  /// Whether the touches move the photo, until all of them end.
  bool _isMoving = false;

  double get _scale => max(1, _viewport.shortestSide - 2 * _margin) / _side * _zoom;

  Offset get _origin => _viewport.center(Offset.zero) - _center * _scale;

  Offset _toSticker(Offset position) => (position - _origin) / _scale;

  bool get _hasChanges => !_cut.isSameAs(widget.cut);

  @override
  void dispose() {
    _drawn.dispose();
    super.dispose();
  }

  void _add(PhotoCut cut) {
    setState(() {
      _history.removeRange(_current + 1, _history.length);
      _history.add(cut);
      _current++;
    });
  }

  Future<void> _removeBackground() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isFindingSubject = true);
    Widget? problem;
    try {
      final subject = await findSubject(widget.image);
      if (!mounted) return;
      if (subject == null) {
        problem = ErrorDialog(title: l10n.noSubjectFound, message: l10n.noSubjectFoundMsg);
      } else {
        _add(PhotoCut(subject: subject));
      }
    } catch (e) {
      debugPrint("Couldn't remove the background: $e");
      problem = ErrorDialog(title: l10n.couldntRemoveBackground, message: l10n.errorMessage + e.toString());
    } finally {
      if (mounted) setState(() => _isFindingSubject = false);
    }
    if (problem != null && mounted) await showDialog<void>(context: context, builder: (_) => problem!);
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length > 1) {
      // The first finger drew a bit before the pinch started.
      _isMoving = true;
      if (_drawn.value.isNotEmpty) setState(() => _drawn.value = const []);
    } else {
      setState(() => _drawn.value = [_toSticker(event.localPosition)]);
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    final before = _pointers.values.take(2).toList();
    _pointers[event.pointer] = event.localPosition;
    if (!_isMoving) {
      final point = _toSticker(event.localPosition);
      if ((point - _drawn.value.last).distance * _scale >= _pointDistance) _drawn.value = [..._drawn.value, point];
      return;
    }
    final after = _pointers.values.take(2).toList();
    // What is left of a pinch doesn't move the photo, as the fingers are rarely lifted together.
    if (after.length < 2) return;
    final distance = (before[0] - before[1]).distance, newDistance = (after[0] - after[1]).distance;
    if (distance < 1 || newDistance < 1) return;
    final focus = _toSticker((before[0] + before[1]) / 2);
    setState(() {
      _zoom = (_zoom * newDistance / distance).clamp(1, _maxZoom);
      // Keeps the same point between the fingers.
      _center = _limited(focus - ((after[0] + after[1]) / 2 - _viewport.center(Offset.zero)) / _scale);
    });
  }

  /// Keeps the photo in the view, and in the center while it fits.
  Offset _limited(Offset center) {
    double limit(double value, double viewport) {
      final reach = (viewport / 2 - _margin) / _scale;
      return reach * 2 >= _side ? _side / 2 : value.clamp(reach, _side - reach);
    }

    return Offset(limit(center.dx, _viewport.width), limit(center.dy, _viewport.height));
  }

  void _onPointerUp(PointerEvent event) {
    if (_pointers.remove(event.pointer) == null || _pointers.isNotEmpty) return;
    final outline = CutoutOutline(_drawn.value, removes: _removes);
    final isComplete = !_isMoving && event is PointerUpEvent && outline.enclosesArea(_minThickness / _scale);
    _isMoving = false;
    setState(() => _drawn.value = const []);
    if (isComplete) _add(_cut.add(outline));
  }

  Future<void> _onPop(bool didPop) async {
    if (didPop) return;
    final leaves = await showDialog<bool>(
      context: context,
      builder: (context) => ConfirmLeaveDialog(title: AppLocalizations.of(context)!.discardCutout),
    );
    if (leaves == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopScope<PhotoCut>(
      canPop: !_hasChanges,
      onPopInvokedWithResult: (didPop, _) => _onPop(didPop),
      child: DefaultActivity(
        appBar: AppBar(
          titleSpacing: 0,
          // The bar doesn't grow with the text.
          title: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.2, child: Text(l10n.cutoutTool)),
          actions: [
            IconButton(
              tooltip: l10n.undo,
              onPressed: _isFindingSubject || _current == 0 ? null : () => setState(() => _current--),
              icon: const Icon(Icons.undo),
            ),
            IconButton(
              tooltip: l10n.redo,
              onPressed: _isFindingSubject || _current == _history.length - 1
                  ? null
                  : () => setState(() => _current++),
              icon: const Icon(Icons.redo),
            ),
            IconButton(
              tooltip: l10n.startOver,
              onPressed: _isFindingSubject || _cut.isEmpty ? null : () => _add(PhotoCut.none),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isHorizontal = constraints.maxWidth > constraints.maxHeight;
              final controls = _buildControls(l10n);
              return Flex(
                direction: isHorizontal ? Axis.horizontal : Axis.vertical,
                children: [
                  Expanded(child: BackGestureExclusion(child: LayoutBuilder(builder: _buildCanvas))),
                  if (isHorizontal)
                    SizedBox(width: constraints.maxWidth * .4, child: Center(child: controls))
                  else
                    ConstrainedBox(constraints: BoxConstraints(maxHeight: constraints.maxHeight / 2), child: controls),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildControls(AppLocalizations l10n) {
    // The button stays in view when the rest doesn't fit.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.lg),
                  child: Text(
                    _removes
                        ? l10n.cutoutRemoveHint
                        : _cut.restores
                        ? l10n.cutoutRestoreHint
                        : l10n.cutoutHint,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.lg, 0),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: Space.sm,
                    runSpacing: Space.sm,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _isFindingSubject ? null : _removeBackground,
                        icon: const Icon(Icons.auto_fix_high),
                        label: Text(l10n.removeBackground, textAlign: TextAlign.center),
                      ),
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(value: false, label: Text(l10n.cutoutKeep)),
                          ButtonSegment(value: true, label: Text(l10n.cutoutRemove)),
                        ],
                        selected: {_removes},
                        onSelectionChanged: _isFindingSubject ? null : (value) => setState(() => _removes = value.single),
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  title: Text(l10n.showCutOff),
                  value: _showsRemoved,
                  onChanged: _cut.isEmpty ? null : (value) => setState(() => _showsRemoved = value),
                ),
              ],
            ),
          ),
        ),
        BottomActions(
          children: [
            FilledButton(
              // Popping with a result isn't stopped by the PopScope.
              onPressed: _isFindingSubject ? null : () => Navigator.of(context).pop(_cut),
              child: Text(l10n.done, textAlign: TextAlign.center),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCanvas(BuildContext context, BoxConstraints constraints) {
    final l10n = AppLocalizations.of(context)!;
    if (_viewport != constraints.biggest) {
      _viewport = constraints.biggest;
      _center = _limited(_center);
    }
    final photo = _origin & Size.square(_side * _scale);
    final visible = photo.intersect(Offset.zero & _viewport);
    // Placed like in the editor, which the cut is applied to.
    Widget placed(PhotoCut cut) => SizedBox.square(
      dimension: _side,
      child: FittedBox(
        child: SizedBox.square(
          dimension: widget.canvasSide,
          child: Align(
            alignment: Alignment.topLeft,
            child: Cutout(
              cut: cut,
              scale: widget.canvasSide / _side,
              child: Image.file(widget.image, filterQuality: FilterQuality.medium),
            ),
          ),
        ),
      ),
    );
    final isDrawing = _drawn.value.isNotEmpty;
    final canvas = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerUp,
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Only where it can be seen, as the checkerboard ends after the size of the screen.
            Positioned.fromRect(rect: visible, child: CustomPaint(painter: CheckerPainter(context))),
            RepaintBoundary(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: _side,
                maxWidth: _side,
                minHeight: _side,
                maxHeight: _side,
                child: Transform(
                  transform: Matrix4.translationValues(_origin.dx, _origin.dy, 0)
                    ..multiply(Matrix4.diagonal3Values(_scale, _scale, 1)),
                  child: Stack(
                    children: [
                      if (!_cut.isEmpty && (_showsRemoved || isDrawing))
                        Opacity(opacity: .35, child: placed(PhotoCut.none)),
                      placed(_cut),
                    ],
                  ),
                ),
              ),
            ),
            CustomPaint(painter: _OutlinePainter(_drawn, _origin, _scale, AppColors.of(context).active)),
          ],
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        AbsorbPointer(absorbing: _isFindingSubject, child: canvas),
        if (_isFindingSubject) ...[
          ColoredBox(color: Theme.of(context).colorScheme.surface.withAlpha(160)),
          Center(child: CircularProgressIndicator(semanticsLabel: l10n.removingBackground)),
        ],
      ],
    );
  }
}

/// Paints the outline being drawn, and how it will be closed.
class _OutlinePainter extends CustomPainter {
  const _OutlinePainter(this.points, this.origin, this.scale, this.color) : super(repaint: points);

  final ValueNotifier<List<Offset>> points;
  final Offset origin;
  final double scale;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final points = [for (final point in this.points.value) origin + point * scale];
    if (points.length < 2) return;
    final path = Path()..addPolygon(points, false);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawLine(points.last, points.first, paint..color = Colors.white.withAlpha(180)..strokeWidth = 3);
    canvas.drawLine(points.last, points.first, paint..color = color..strokeWidth = 1);
    // With a border, to be visible on any photo.
    canvas.drawPath(path, paint..color = Colors.white..strokeWidth = 5);
    canvas.drawPath(path, paint..color = color..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(_OutlinePainter oldDelegate) =>
      oldDelegate.origin != origin || oldDelegate.scale != scale || oldDelegate.color != color;
}
