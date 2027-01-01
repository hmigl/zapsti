import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_editor/image_editor.dart' show EditorText;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/data/sticker_render.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/widgets/draw_layer.dart';
import 'package:stickers/src/widgets/text_layer.dart';

/// Counts what strokes are drawn with.
class _CountingCanvas implements Canvas {
  final paths = <Path>[];
  int lines = 0;

  @override
  void drawPath(Path path, Paint paint) => paths.add(path);

  @override
  void drawLine(Offset p1, Offset p2, Paint paint) => lines++;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Draws strokes with a line per point, which is how they looked in earlier versions.
void _drawLines(Canvas canvas, List<Stroke> strokes, double scale) {
  final paint = Paint()..strokeCap = StrokeCap.round;
  for (final stroke in strokes) {
    paint.color = stroke.color;
    paint.strokeWidth = stroke.width * scale;
    var last = stroke.points.first;
    for (final point in stroke.points) {
      canvas.drawLine(last * scale, point * scale, paint);
      last = point;
    }
  }
}

class _LinesPainter extends DrawingPainter {
  @override
  void paint(Canvas canvas, Size size) => _drawLines(canvas, strokes, scaleFactor);
}

class _LinesDrawLayer extends DrawLayer {
  @override
  // ignore: overridden_fields
  final DrawingPainter painter = _LinesPainter();
}

Future<ByteData> _render(void Function(Canvas) draw, {Color background = Colors.white}) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder)..drawColor(background, BlendMode.src));
  final picture = recorder.endRecording();
  final image = await picture.toImage(512, 512);
  final data = await image.toByteData();
  image.dispose();
  picture.dispose();
  return data!;
}

Stroke _stroke(Color color, double width, List<Offset> points) => Stroke(color, width)..points = points;

List<Stroke> _scribbles(int count, int points) {
  final random = Random(1);
  return List.generate(count, (_) {
    var position = Offset(random.nextDouble(), random.nextDouble()) * 512;
    var angle = random.nextDouble() * 2 * pi;
    return _stroke(Color(0xFF000000 | random.nextInt(0xFFFFFF)), 7 + random.nextDouble() * 60, [
      for (var i = 0; i < points; i++) position += Offset.fromDirection(angle += random.nextDouble() - .5, 4),
    ]);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The part of the pixels that differ visibly.
  double difference(ByteData a, ByteData b) {
    expect(a.lengthInBytes, b.lengthInBytes);
    var count = 0;
    for (var i = 0; i < a.lengthInBytes; i += 4) {
      if ([0, 1, 2, 3].any((c) => (a.getUint8(i + c) - b.getUint8(i + c)).abs() > 64)) count++;
    }
    return count / (a.lengthInBytes / 4);
  }

  group("painter", () {
    test("draws strokes like before", () async {
      final strokes = [
        ..._scribbles(8, 60),
        // Turns around, which would have a sharp or flat corner with another join.
        _stroke(Colors.red, 60, const [Offset(80, 400), Offset(300, 420), Offset(90, 440)]),
        _stroke(Colors.black, 80, const [Offset(400, 100)]),
      ];
      for (final scale in [.5, .7, 1.3]) {
        final before = await _render((canvas) => _drawLines(canvas, strokes, scale));
        final painter = DrawingPainter()
          ..strokes = strokes
          ..scaleFactor = scale;
        final after = await _render((canvas) => painter.paint(canvas, Size.zero));
        // Only the smoothing of the edges.
        expect(difference(before, after), lessThan(.005), reason: "scale $scale");
      }
    });

    test("draws a single point as a dot, also when it continues later", () async {
      final stroke = _stroke(Colors.black, 40, [const Offset(100, 100)]);
      final painter = DrawingPainter()..strokes = [stroke];
      int pixel(ByteData data, int x, int y) => data.getUint32((y * 512 + x) * 4);

      var data = await _render((canvas) => painter.paint(canvas, Size.zero));
      expect(pixel(data, 100, 100), 0x000000FF);
      expect(pixel(data, 85, 100), 0x000000FF);
      expect(pixel(data, 86, 86), 0x000000FF);
      expect(pixel(data, 81, 81), 0xFFFFFFFF);

      stroke.points.add(const Offset(200, 100));
      data = await _render((canvas) => painter.paint(canvas, Size.zero));
      expect(pixel(data, 215, 100), 0x000000FF);
      expect(pixel(data, 86, 86), 0x000000FF);
    });

    test("keeps the look of translucent strokes", () async {
      final strokes = [
        for (final stroke in _scribbles(4, 40)) _stroke(stroke.color.withAlpha(100), stroke.width, stroke.points),
      ];
      final before = await _render((canvas) => _drawLines(canvas, strokes, 1));
      final after = await _render((canvas) => (DrawingPainter()..strokes = strokes).paint(canvas, Size.zero));
      expect(difference(before, after), 0);
    });

    test("doesn't go through the points of finished strokes again", () {
      final painter = DrawingPainter()..strokes = _scribbles(3, 50);
      final first = _CountingCanvas();
      painter.paint(first, Size.zero);
      painter.strokes.last.points.add(Offset.zero);
      final second = _CountingCanvas();
      painter.paint(second, Size.zero);
      expect([first.lines, second.lines], [0, 0]);
      expect(first.paths, hasLength(3));
      expect([for (var i = 0; i < 3; i++) identical(first.paths[i], second.paths[i])], everyElement(isTrue));
    });
  });

  test("draws all strokes if the image of the finished ones can't be made", () {
    final painter = DrawingPainter()
      ..strokes = _scribbles(12, 10)
      // An image without pixels is an error.
      ..pixelRatio = 0
      ..repaint(drawing: true);
    for (var i = 0; i < 2; i++) {
      final canvas = _CountingCanvas();
      painter.paint(canvas, const Size.square(300));
      expect(canvas.paths, hasLength(12));
    }
  });

  group("editor", () {
    late Directory root;

    setUpAll(() async {
      final fonts = Directory.systemTemp.createTempSync("draw_layer_test_fonts");
      addTearDown(() => fonts.deleteSync(recursive: true));
      dataDir = fonts.path.replaceAll("\\", "/");
      await FontsRegistry.init();
      await FontsRegistry.save();
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await Settings.load();
      root = Directory.systemTemp.createTempSync("draw_layer_test");
      packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
      packs = [];
    });

    tearDown(() => root.deleteSync(recursive: true));

    Future<void> open(WidgetTester tester, List<EditorLayer> layers) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final background = File("$packsDir/background.png");
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.white, BlendMode.src);
        final image = await recorder.endRecording().toImage(512, 512);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        background.writeAsBytesSync(Uint8List.sublistView(data!));
      });
      final editorData = File("$packsDir/data.json")
        ..writeAsStringSync(
          jsonEncode({"background": "background.png", "layers": [for (final layer in layers) layer.toJson()]}),
        );
      final pack = StickerPack("a", "a", "a", [
        Sticker(background.path, ["x"], editorData.path),
      ], "1", false);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: EditPage(pack, 0, StickerMediaType.picture, editorData: editorData.path),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> startDrawing(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
    }

    List<DrawLayer> layers(WidgetTester tester) => tester.widgetList<DrawLayer>(find.byType(DrawLayer)).toList();

    bool isEnabled(WidgetTester tester, IconData icon) =>
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon)).onPressed != null;

    Offset canvasCenter(WidgetTester tester) => tester.getCenter(find.byType(AspectRatio).first);

    testWidgets("doesn't rebuild the page while drawing", (tester) async {
      await open(tester, []);
      await startDrawing(tester);
      expect(isEnabled(tester, Icons.undo), isFalse);

      final gesture = await tester.startGesture(canvasCenter(tester));
      await gesture.moveBy(const Offset(40, 0));
      // The buttons are animated when they are enabled.
      await tester.pumpAndSettle();
      expect(isEnabled(tester, Icons.undo), isTrue);

      final rebuilt = <String>[];
      debugOnRebuildDirtyWidget = (element, _) => rebuilt.add("${element.widget.runtimeType}");
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      final painter = layers(tester).single.painter;
      final points = painter.strokes.single.points.length;
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 5));
        expect(tester.renderObject(find.descendant(of: find.byType(DrawLayer), matching: find.byType(CustomPaint))).debugNeedsPaint, isTrue);
        await tester.pump();
      }
      debugOnRebuildDirtyWidget = null;
      expect(rebuilt, isEmpty);
      expect(painter.strokes.single.points, hasLength(points + 10));
      await gesture.up();
      await tester.pump();
    });

    testWidgets("undoes, redoes and clears", (tester) async {
      await open(tester, []);
      await startDrawing(tester);
      final center = canvasCenter(tester);
      await tester.dragFrom(center, const Offset(60, 0));
      await tester.dragFrom(center, const Offset(0, 60));
      await tester.pump();
      final painter = layers(tester).single.painter;
      final strokes = [...painter.strokes];
      expect(strokes, hasLength(2));

      // The brush is white.
      Future<ByteData?> render() => tester.runAsync(
        () => _render((canvas) => painter.paint(canvas, Size.zero), background: Colors.black),
      );
      final both = await render();
      await tester.tap(find.byIcon(Icons.undo));
      await tester.pump();
      expect(painter.strokes, [strokes[0]]);
      expect(difference(both!, (await render())!), greaterThan(0));
      await tester.tap(find.byIcon(Icons.redo));
      await tester.pump();
      expect(painter.strokes, strokes);
      expect(difference(both, (await render())!), 0);

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      expect(layers(tester), isEmpty);
      await tester.tap(find.byIcon(Icons.undo));
      await tester.pump();
      expect(layers(tester).single.painter.strokes, strokes);
    });

    testWidgets("only draws the stroke being drawn again", (tester) async {
      await open(tester, [
        DrawLayer()
          ..painter.strokes = [
            ..._scribbles(6, 40),
            for (final stroke in _scribbles(6, 40)) _stroke(stroke.color.withAlpha(100), stroke.width, stroke.points),
          ],
      ]);
      await startDrawing(tester);
      final painter = layers(tester).single.painter;
      final size = tester.getSize(find.byType(DrawLayer));
      _CountingCanvas count() {
        final canvas = _CountingCanvas();
        painter.paint(canvas, size);
        return canvas;
      }

      final gesture = await tester.startGesture(canvasCenter(tester));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(painter.strokes, hasLength(13));
      expect(count().paths, [painter.strokes.last.path]);
      expect(count().lines, 0);
      Future<ByteData?> render() => tester.runAsync(() => _render((canvas) => painter.paint(canvas, size)));
      final drawing = await render();

      // Saved stickers are captured from it, so it must not keep the resolution of the screen.
      await gesture.up();
      await tester.pump();
      expect(count().paths, hasLength(7));
      expect(count().lines, 6 * 40);
      final ended = await render();
      expect(difference(ended!, (await tester.runAsync(() => _render((_) {})))!), greaterThan(.02));
      expect(difference(drawing!, ended), lessThan(.005));

      // Undoing while another finger draws must not show the stroke that was undone.
      final again = await tester.startGesture(canvasCenter(tester));
      await again.moveBy(const Offset(-40, 0));
      await again.moveBy(const Offset(0, 40));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.undo), pointer: 7);
      await tester.tap(find.byIcon(Icons.undo), pointer: 8);
      await again.moveBy(const Offset(0, 5));
      await tester.pump();
      final undone = await render();
      await again.up();
      await tester.pump();
      expect(painter.strokes, hasLength(12));
      expect(difference(undone!, (await render())!), lessThan(.005));
    });

    testWidgets("releases the image of the finished strokes when closed while drawing", (tester) async {
      await open(tester, [DrawLayer()..painter.strokes = _scribbles(12, 40)]);
      await startDrawing(tester);
      final painter = layers(tester).single.painter;
      final size = tester.getSize(find.byType(DrawLayer));
      final created = <ui.Image>[];
      final disposed = <ui.Image>[];
      ui.Image.onCreate = created.add;
      ui.Image.onDispose = disposed.add;
      addTearDown(() => ui.Image.onCreate = ui.Image.onDispose = null);
      final gesture = await tester.startGesture(canvasCenter(tester));
      await gesture.moveBy(const Offset(40, 0));
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(created, hasLength(1));
      expect(disposed, isEmpty);

      await tester.pumpWidget(const SizedBox());
      expect(disposed, created);
      final canvas = _CountingCanvas();
      painter.paint(canvas, size);
      expect(canvas.paths, hasLength(13));
      await gesture.up();
    });

    testWidgets("starts another stroke with a second finger", (tester) async {
      await open(tester, []);
      await startDrawing(tester);
      final center = canvasCenter(tester);
      final first = await tester.startGesture(center);
      await first.moveBy(const Offset(40, 0));
      await first.moveBy(const Offset(10, 0));
      await tester.pump();
      final one = [...layers(tester).single.painter.strokes.single.points];
      final second = await tester.startGesture(center + const Offset(0, 80));
      await second.moveBy(const Offset(40, 0));
      await second.moveBy(const Offset(10, 0));
      await tester.pump();
      final strokes = layers(tester).single.painter.strokes;
      expect(strokes.first.points, one);
      expect(strokes.length, greaterThan(1));
      expect(strokes.last.points, isNotEmpty);
      await first.up();
      await second.up();
      await tester.pump();
    });

    testWidgets("opens saved drawings between texts", (tester) async {
      TextLayer text(Color color) => TextLayer(
        EditorText(text: "W", transform: Matrix4.identity(), fontSize: 80, textColor: color),
        rbKey: GlobalKey(),
      );
      final strokes = _scribbles(6, 40);
      await open(tester, [text(Colors.red), DrawLayer()..painter.strokes = strokes, text(Colors.blue)]);

      final opened = layers(tester).single.painter;
      expect([for (final stroke in opened.strokes) stroke.points], [for (final stroke in strokes) stroke.points]);
      expect([for (final stroke in opened.strokes) stroke.color], [for (final stroke in strokes) stroke.color]);
      final order = tester.widgetList(find.byWidgetPredicate((widget) => widget is EditorLayer));
      expect([for (final layer in order) layer.runtimeType], [TextLayer, DrawLayer, TextLayer]);
      // Drawings added now go above the last text.
      await startDrawing(tester);
      await tester.dragFrom(canvasCenter(tester), const Offset(60, 0));
      await tester.pump();
      expect(layers(tester), hasLength(2));
      expect(opened.strokes, hasLength(6));
    });
  });

  testWidgets("exports drawings like before", (tester) async {
    final key = GlobalKey();
    Future<ByteData> export(DrawLayer layer) async {
      layer.painter
        ..strokes = _scribbles(10, 60)
        ..scaleFactor = 336 / 512;
      await tester.pumpWidget(
        Center(
          child: SizedBox.square(
            dimension: 336,
            child: RepaintBoundary(
              key: key,
              child: Stack(textDirection: TextDirection.ltr, children: [Positioned.fill(child: layer)]),
            ),
          ),
        ),
      );
      final data = await tester.runAsync(() async {
        final image = await renderSticker(key.currentContext!.findRenderObject() as RenderRepaintBoundary);
        final data = await image.toByteData();
        image.dispose();
        return data;
      });
      return data!;
    }

    final after = await export(DrawLayer(key: const ValueKey("after")));
    final before = await export(_LinesDrawLayer());
    expect(difference(before, ByteData(before.lengthInBytes)), greaterThan(.05));
    expect(difference(before, after), lessThan(.005));
  });
}
