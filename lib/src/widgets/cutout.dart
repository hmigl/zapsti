import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// An area of a photo to keep or remove, drawn by hand, in the coordinates of the 512x512 sticker.
///
/// The last point is joined to the first one.
@immutable
class CutoutOutline {
  CutoutOutline(Iterable<Offset> points, {this.removes = false}) : points = List.unmodifiable(points);

  final List<Offset> points;

  /// Whether the area is removed instead of kept.
  final bool removes;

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

  /// As x and y of each point in turn, after "remove" if it [removes]. A tenth of a pixel is more than enough.
  List<Object> toJson() => [
    if (removes) _remove,
    for (final point in points) ...[(point.dx * 10).round() / 10, (point.dy * 10).round() / 10],
  ];

  static const _remove = "remove";

  static CutoutOutline fromJson(List<dynamic> json) {
    final removes = json.firstOrNull == _remove;
    return CutoutOutline([
      for (var i = removes ? 1 : 0; i + 1 < json.length; i += 2)
        Offset((json[i] as num).toDouble(), (json[i + 1] as num).toDouble()),
    ], removes: removes);
  }
}

/// Where the main subject of a photo is, as found automatically. It covers the whole photo, stretched into a square.
class SubjectMask {
  /// Takes how much each pixel belongs to the subject, from 0 to 255.
  SubjectMask(this.alphas) {
    if (alphas.length != side * side) throw const FormatException("Unexpected size of the mask");
  }

  static const side = 320;

  final Uint8List alphas;

  /// Whether too little stands out to be a subject.
  bool get isEmpty => alphas.where((alpha) => alpha > 127).length < alphas.length / 1000;

  /// With the least and most certain pixels as 0 and 255, so that the subject isn't see-through nor the background left
  /// as a haze. Only makes sense with a subject.
  SubjectMask normalized() {
    final low = alphas.reduce(min), range = alphas.reduce(max) - low;
    if (range == 0) return this;
    return SubjectMask(Uint8List.fromList([for (final alpha in alphas) ((alpha - low) * 255 / range).round()]));
  }

  /// Null until it's [load]ed.
  ui.Image? get image => _image;
  ui.Image? _image;

  late final Future<void> _loading = _load();

  Future<void> load() => _loading;

  Future<void> _load() async {
    final pixels = Uint8List(alphas.length * 4);
    for (final (i, alpha) in alphas.indexed) {
      // White, premultiplied.
      pixels.fillRange(i * 4, i * 4 + 4, alpha);
    }
    final image = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, side, side, ui.PixelFormat.rgba8888, image.complete);
    _image = await image.future;
  }

  late final String _json = base64Encode(zlib.encode(alphas));

  /// Compressed, as most of it is either 0 or 255.
  String toJson() => _json;

  static SubjectMask fromJson(String json) {
    final alphas = BytesBuilder(copy: false);
    // In chunks, as imported data could decompress into more than fits in memory.
    zlib.decoder.startChunkedConversion(_LimitedSink(alphas, side * side))
      ..add(base64Decode(json))
      ..close();
    return SubjectMask(alphas.takeBytes());
  }
}

/// Adds to [builder], and throws once it has more than [limit] bytes.
class _LimitedSink implements Sink<List<int>> {
  const _LimitedSink(this.builder, this.limit);

  final BytesBuilder builder;
  final int limit;

  @override
  void add(List<int> data) {
    if (builder.length + data.length > limit) throw const FormatException("The mask is too large");
    builder.add(data);
  }

  @override
  void close() {}
}

/// What is kept of a photo.
@immutable
class PhotoCut {
  const PhotoCut({this.subject, this.outlines = const []});

  /// Keeps the whole photo.
  static const none = PhotoCut();

  /// What was found automatically, which the [outlines] change.
  final SubjectMask? subject;

  /// Each one applies on top of those before.
  final List<CutoutOutline> outlines;

  bool get isEmpty => subject == null && outlines.isEmpty;

  /// Whether an outline to keep brings a part back, rather than choosing what is left of the whole photo.
  bool get restores => subject != null || (outlines.firstOrNull?.removes ?? false);

  PhotoCut add(CutoutOutline outline) => PhotoCut(subject: subject, outlines: [...outlines, outline]);

  bool isSameAs(PhotoCut other) =>
      identical(subject, other.subject) &&
      outlines.length == other.outlines.length &&
      outlines.indexed.every((entry) => identical(entry.$2, other.outlines[entry.$1]));

  /// The entries for the editor data.
  Map<String, dynamic> toJson() => {
    if (subject case final subject?) 'subject': subject.toJson(),
    if (outlines.isNotEmpty) 'cutout': outlines.map((outline) => outline.toJson()).toList(),
  };

  static PhotoCut fromJson(Map<String, dynamic> json) => PhotoCut(
    subject: switch (json['subject']) {
      final String subject => SubjectMask.fromJson(subject),
      _ => null,
    },
    outlines: [for (final outline in json['cutout'] as List? ?? []) CutoutOutline.fromJson(outline)],
  );
}

/// Blurs the cut a bit, so that it blends in with what is behind the sticker.
const _edgeSoftness = 1.0;

/// Makes what was drawn in [photo] since the last [Canvas.saveLayer] transparent where [cut] removes it.
///
/// The canvas must use the coordinates of the sticker, and the subject be loaded.
void paintCutoutMask(Canvas canvas, Rect photo, PhotoCut cut) {
  canvas.saveLayer(photo, Paint()..blendMode = BlendMode.dstIn);
  if (cut.subject case final subject?) {
    if (subject.image case final image?) {
      canvas.drawImageRect(
        image,
        Offset.zero & const Size.square(SubjectMask.side * 1.0),
        photo,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
  } else if (cut.restores) {
    canvas.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  }
  for (final outline in cut.outlines) {
    canvas.drawPath(
      outline.path,
      Paint()
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, _edgeSoftness)
        ..blendMode = outline.removes ? BlendMode.dstOut : BlendMode.srcOver,
    );
  }
  canvas.restore();
}

/// Shows only what [cut] keeps of [child], which must be the photo itself.
class Cutout extends SingleChildRenderObjectWidget {
  const Cutout({super.key, required this.cut, required this.scale, required Widget super.child});

  final PhotoCut cut;

  /// Size of a pixel of the sticker.
  final double scale;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCutout(cut, scale);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _RenderCutout).update(cut, scale);
}

class _RenderCutout extends RenderProxyBox {
  _RenderCutout(this._cut, this._scale) {
    _loadSubject();
  }

  PhotoCut _cut;
  double _scale;

  void update(PhotoCut cut, double scale) {
    if (identical(cut, _cut) && scale == _scale) return;
    _cut = cut;
    _scale = scale;
    _loadSubject();
    markNeedsPaint();
  }

  /// Until then, the photo isn't shown.
  void _loadSubject() {
    final subject = _cut.subject;
    if (subject == null || subject.image != null) return;
    subject.load().then((_) {
      if (attached) markNeedsPaint();
    });
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_cut.isEmpty || size.isEmpty || _scale <= 0) return super.paint(context, offset);
    final canvas = context.canvas;
    canvas.saveLayer(offset & size, Paint());
    super.paint(context, offset);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(_scale);
    paintCutoutMask(canvas, Offset.zero & size / _scale, _cut);
    canvas.restore();
    canvas.restore();
  }
}
