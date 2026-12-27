import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// An area of a photo to keep, drawn by hand, in the coordinates of the 512x512 sticker.
///
/// The last point is joined to the first one.
@immutable
class CutoutOutline {
  CutoutOutline(Iterable<Offset> points) : points = List.unmodifiable(points);

  final List<Offset> points;

  /// A smooth line along the [points], without the corners that come from the finger only being tracked now and then.
  late final Path path = _smoothPath();

  Path _smoothPath() {
    final path = Path();
    if (points.length < 3) return path;
    final start = (points.last + points.first) / 2;
    path.moveTo(start.dx, start.dy);
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final end = (point + points[(i + 1) % points.length]) / 2;
      path.quadraticBezierTo(point.dx, point.dy, end.dx, end.dy);
    }
    return path..close();
  }

  /// Whether this encloses part of the sticker, and is thicker than [minThickness], unlike a tap or a straight line.
  bool enclosesArea(double minThickness) {
    if (points.length < 3) return false;
    if (!path.getBounds().overlaps(const Rect.fromLTWH(0, 0, 512, 512))) return false;
    final start = points.first;
    final farthest = points.reduce((a, b) => (a - start).distanceSquared > (b - start).distanceSquared ? a : b);
    final axis = farthest - start;
    if (axis.distance < minThickness) return false;
    var left = 0.0, right = 0.0;
    for (final point in points) {
      final offset = point - start;
      final side = (axis.dx * offset.dy - axis.dy * offset.dx) / axis.distance;
      left = min(left, side);
      right = max(right, side);
    }
    return right - left >= minThickness;
  }

  /// As x and y of each point in turn. A tenth of a pixel is more than enough.
  List<double> toJson() => [
    for (final point in points) ...[(point.dx * 10).round() / 10, (point.dy * 10).round() / 10],
  ];

  static CutoutOutline fromJson(List<dynamic> json) => CutoutOutline([
    for (var i = 0; i + 1 < json.length; i += 2) Offset((json[i] as num).toDouble(), (json[i + 1] as num).toDouble()),
  ]);
}

/// Blurs the cut a bit, so that it blends in with what is behind the sticker.
const _edgeSoftness = 1.0;

/// Makes what was drawn in [bounds] since the last [Canvas.saveLayer] transparent outside of [outlines].
///
/// The canvas must use the coordinates of the sticker.
void paintCutoutMask(Canvas canvas, Rect bounds, List<CutoutOutline> outlines) {
  canvas.saveLayer(bounds, Paint()..blendMode = BlendMode.dstIn);
  final paint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, _edgeSoftness);
  for (final outline in outlines) {
    canvas.drawPath(outline.path, paint);
  }
  canvas.restore();
}

/// Shows only the parts of [child] inside of [outlines], or all of it when there are none.
class Cutout extends SingleChildRenderObjectWidget {
  const Cutout({super.key, required this.outlines, required this.scale, required Widget super.child});

  /// Must not be modified, but replaced.
  final List<CutoutOutline> outlines;

  /// Size of a pixel of the sticker.
  final double scale;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCutout(outlines, scale);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _RenderCutout).update(outlines, scale);
}

class _RenderCutout extends RenderProxyBox {
  _RenderCutout(this._outlines, this._scale);

  List<CutoutOutline> _outlines;
  double _scale;

  void update(List<CutoutOutline> outlines, double scale) {
    if (identical(outlines, _outlines) && scale == _scale) return;
    _outlines = outlines;
    _scale = scale;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_outlines.isEmpty || size.isEmpty || _scale <= 0) return super.paint(context, offset);
    final canvas = context.canvas;
    canvas.saveLayer(offset & size, Paint());
    super.paint(context, offset);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(_scale);
    paintCutoutMask(canvas, Offset.zero & size / _scale, _outlines);
    canvas.restore();
    canvas.restore();
  }
}
