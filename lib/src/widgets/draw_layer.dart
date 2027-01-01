import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:stickers/src/pages/edit_page.dart';

class DrawLayer extends StatelessWidget implements EditorLayer {
  final DrawingPainter painter = DrawingPainter();

  static DrawLayer fromJson(Map<String, dynamic> json) {
    final layer = DrawLayer();
    layer.painter.strokes = (json["strokes"] as List).map((stroke) => Stroke.fromJson(stroke)).toList();
    return layer;
  }

  DrawLayer({super.key});

  @override
  Widget build(BuildContext context) {
    painter.pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    return IgnorePointer(
      child: CustomPaint(
        painter: painter,
      ),
    );
  }

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "draw",
      "strokes": painter.strokes.map((e) => e.toJson()).toList(),
    };
  }
}

class Stroke {
  final Color color;
  final double width;
  List<Offset> points = [];

  final _path = Path();

  /// How many of the [points] are in [_path].
  int _pathPoints = 0;

  Stroke(this.color, this.width);

  /// The [points] as a single line, which is a lot cheaper to draw than one per point.
  ///
  /// Only those added since the last time are added to it, so the others must not change.
  Path get path {
    for (; _pathPoints < points.length; _pathPoints++) {
      final Offset(:dx, :dy) = points[_pathPoints];
      if (_pathPoints == 0) _path.moveTo(dx, dy);
      // Also to the first one, so that a single point is a dot.
      _path.lineTo(dx, dy);
    }
    return _path;
  }

  static Stroke fromJson(Map<String, dynamic> json) {
    Stroke s = Stroke(
      Color(json["color"] as int),
      (json["width"] as num).toDouble(),
    );
    s.points = (json["points"] as List)
        .map((p) => Offset((p["x"] as num).toDouble(), (p["y"] as num).toDouble()))
        .toList();
    return s;
  }

  Map<String, dynamic> toJson() {
    return {
      "color": color.toARGB32(),
      "width": width,
      "points": points
          .map((point) => {
                "x": point.dx,
                "y": point.dy,
              })
          .toList(),
    };
  }
}

class DrawingPainter extends CustomPainter {
  List<Stroke> strokes = [];
  double scaleFactor = 1;

  /// With fewer strokes than this, drawing all of them takes no longer than drawing an image of them.
  static const _minStrokesForImage = 10;

  /// Pixels of the screen per logical pixel.
  double pixelRatio = 1;

  /// Whether the last stroke is still being drawn.
  bool _drawing = false;

  /// All the strokes but the last one, while that one is being drawn.
  ui.Image? _finished;

  /// What [_finished] was made for.
  (int, Stroke, Size, double, double)? _finishedKey;

  final _RepaintNotifier _repaint;

  DrawingPainter() : this._(_RepaintNotifier());

  DrawingPainter._(this._repaint) : super(repaint: _repaint);

  /// Must be called after [strokes] change, as the layer widget isn't rebuilt.
  ///
  /// With [drawing], only points were added to the last stroke, and the others are drawn from an image if there are many.
  /// Call [endStroke] once it ends: the image has the resolution of the screen, which isn't the one of the sticker, and
  /// could be lost while the app is in the background.
  void repaint({bool drawing = false}) {
    _drawing = drawing;
    if (!drawing) {
      _finished?.dispose();
      _finished = null;
      _finishedKey = null;
    }
    _repaint.notify();
  }

  /// Draws the last stroke like the others again, if it was being drawn.
  void endStroke() {
    if (_drawing) repaint();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final useImage = _drawing && strokes.length >= _minStrokesForImage && !size.isEmpty;
    final image = useImage ? _finishedStrokes(size) : null;
    if (image == null) {
      _paintStrokes(canvas, strokes);
      return;
    }
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & Size(image.width / pixelRatio, image.height / pixelRatio),
      Paint()..filterQuality = FilterQuality.low,
    );
    _paintStrokes(canvas, [strokes.last]);
  }

  /// Null if the image can't be made, which isn't tried again until the next stroke.
  ui.Image? _finishedStrokes(Size size) {
    final key = (strokes.length - 1, strokes[strokes.length - 2], size, scaleFactor, pixelRatio);
    if (_finishedKey == key) return _finished;
    _finished?.dispose();
    _finished = null;
    _finishedKey = key;
    final recorder = ui.PictureRecorder();
    _paintStrokes(Canvas(recorder)..scale(pixelRatio), strokes.take(strokes.length - 1));
    final picture = recorder.endRecording();
    final pixels = size * pixelRatio;
    try {
      _finished = picture.toImageSync(pixels.width.ceil(), pixels.height.ceil());
    } catch (e) {
      debugPrint("Couldn't make an image of the strokes: $e");
    } finally {
      picture.dispose();
    }
    return _finished;
  }

  void _paintStrokes(Canvas canvas, Iterable<Stroke> strokes) {
    canvas.save();
    // Strokes are in the coordinates of the sticker.
    canvas.scale(scaleFactor);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      paint.color = stroke.color;
      paint.strokeWidth = stroke.width;
      if (stroke.color.a == 1) {
        canvas.drawPath(stroke.path, paint);
        continue;
      }
      // The parts of a translucent stroke add up where they overlap. The color picker returns such colors at the edges.
      Offset last = stroke.points.first;
      for (final point in stroke.points) {
        canvas.drawLine(last, point, paint);
        last = point;
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return true;
  }
}

class _RepaintNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}
