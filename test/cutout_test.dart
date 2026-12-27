import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/cutout_page.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/widgets/cutout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory fonts;

  /// The pixels of the last sticker that was encoded.
  Uint8List? encoded;

  setUpAll(() async {
    fonts = Directory.systemTemp.createTempSync("cutout_test_fonts");
    dataDir = fonts.path.replaceAll("\\", "/");
    await FontsRegistry.init();
  });
  tearDownAll(() => fonts.deleteSync(recursive: true));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("cutout_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
    packs = [];
    encoded = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("de.loicezt.stickers/methods"),
      (call) async {
        if (call.method != "encodeWebp") return null;
        encoded = Uint8List.fromList((call.arguments as Map)["rgba"] as Uint8List);
        return Uint8List(1);
      },
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  int alphaAt(int x, int y) => encoded![(y * 512 + x) * 4 + 3];

  Iterable<Offset> circle(Offset center, double radius) sync* {
    for (var i = 0; i <= 36; i++) {
      yield center + Offset.fromDirection(i * pi / 18, radius);
    }
  }

  test("outlines of taps, lines and what is outside of the photo enclose nothing", () {
    expect(CutoutOutline(const []).enclosesArea(8), isFalse);
    expect(CutoutOutline(const [Offset(9, 9)]).enclosesArea(8), isFalse);
    expect(CutoutOutline([for (var i = 0.0; i < 200; i += 5) Offset(i, i + i % 2)]).enclosesArea(8), isFalse);
    expect(CutoutOutline(circle(const Offset(-200, 50), 60)).enclosesArea(8), isFalse);
    expect(CutoutOutline(circle(const Offset(200, 50), 60)).enclosesArea(8), isTrue);
  });

  Future<File> photo(WidgetTester tester, {int side = 512}) async {
    final file = File("$packsDir/photo.png");
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final image = await recorder.endRecording().toImage(side, side);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      file.writeAsBytesSync(Uint8List.sublistView(data!));
    });
    return file;
  }

  Future<void> open(
    WidgetTester tester,
    StickerPack pack, {
    String? mediaPath,
    int index = 0,
    StickerMediaType type = StickerMediaType.picture,
    Size screen = const Size(360, 720),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = screen;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: "/edit"),
            builder: (_) => EditPage(
              pack,
              index,
              type,
              mediaPath: mediaPath,
              editorData: mediaPath == null ? pack.stickers[index].editorData : null,
            ),
          ),
        )
        .ignore();
    await tester.pumpAndSettle();
  }

  Future<void> openCutout(WidgetTester tester) async {
    await tester.tap(find.text("Cut out"));
    await tester.pumpAndSettle();
    expect(find.byType(CutoutPage), findsOneWidget);
  }

  final inPage = find.byType(CutoutPage);
  Finder cutout() => find.descendant(of: inPage, matching: find.byType(Cutout));
  List<CutoutOutline> outlines(WidgetTester tester) => tester.widget<Cutout>(cutout()).outlines;
  Offset onScreen(WidgetTester tester, Offset point) => tester.renderObject<RenderBox>(cutout()).localToGlobal(point);

  Future<void> draw(WidgetTester tester, Iterable<Offset> points) async {
    final positions = [for (final point in points) onScreen(tester, point)];
    final gesture = await tester.startGesture(positions.first);
    for (final position in positions.skip(1)) {
      await gesture.moveTo(position);
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  bool isEnabled(WidgetTester tester, IconData icon) =>
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon)).onPressed != null;

  Future<void> save(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    for (var i = 0; i < 200 && find.byType(EditPage).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(EditPage), findsNothing);
  }

  testWidgets("cuts the sticker, and can be changed later from the whole photo", (tester) async {
    final pack = StickerPack("a", "a", "a", [], "1", false);
    final source = await photo(tester);
    await open(tester, pack, mediaPath: source.path);
    await openCutout(tester);
    // Not joined at the end.
    await draw(tester, circle(const Offset(150, 256), 80).take(33));
    expect(outlines(tester), hasLength(1));
    await tester.tap(find.text("Done"));
    await tester.pumpAndSettle();
    await save(tester, "Add to pack");

    expect(alphaAt(150, 256), 255);
    expect(alphaAt(150, 256 - 72), 255);
    expect(alphaAt(150, 256 - 88), 0);
    expect(alphaAt(400, 256), 0);
    // The edge is smooth.
    expect([for (var x = 60; x < 80; x++) alphaAt(x, 256)].where((a) => a > 20 && a < 235).length, greaterThan(1));

    final data = jsonDecode(File(pack.stickers.single.editorData!).readAsStringSync()) as Map<String, dynamic>;
    expect(data["cutout"], hasLength(1));
    expect(File("$packsDir/${data["background"]}").readAsBytesSync(), source.readAsBytesSync());

    // Saving it unchanged doesn't encode it again.
    encoded = null;
    await open(tester, pack);
    await save(tester, "Save");
    expect(encoded, isNull);

    // Another area is added to the first one.
    await open(tester, pack);
    await openCutout(tester);
    expect(outlines(tester), hasLength(1));
    await draw(tester, circle(const Offset(380, 256), 60));
    await tester.tap(find.text("Done"));
    await tester.pumpAndSettle();
    await save(tester, "Save");
    expect([alphaAt(150, 256), alphaAt(380, 256), alphaAt(270, 256)], [255, 255, 0]);

    // And everything can be brought back.
    await open(tester, pack);
    await openCutout(tester);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Done"));
    await tester.pumpAndSettle();
    await save(tester, "Save");
    expect([alphaAt(150, 256), alphaAt(270, 256), alphaAt(5, 5)], [255, 255, 255]);
    expect(jsonDecode(File(pack.stickers.single.editorData!).readAsStringSync()), isNot(contains("cutout")));
  });

  for (final (name, screen, side) in [("on a tablet", const Size(1280, 900), 512), ("a small photo", const Size(360, 720), 100)]) {
    testWidgets("the photo is where the outlines expect it: $name", (tester) async {
      final pack = StickerPack("a", "a", "a", [], "1", false);
      await open(tester, pack, mediaPath: (await photo(tester, side: side)).path, screen: screen);
      Rect placed(Finder cutout) {
        final box = tester.renderObject<RenderBox>(cutout);
        final image = tester.renderObject<RenderBox>(find.descendant(of: cutout, matching: find.byType(RawImage)));
        final scale = tester.widget<Cutout>(cutout).scale;
        final rect = MatrixUtils.transformRect(image.getTransformTo(box), Offset.zero & image.size);
        return Rect.fromLTRB(rect.left / scale, rect.top / scale, rect.right / scale, rect.bottom / scale);
      }

      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      final inEditor = placed(find.byType(Cutout));
      if (side == 512) expect(inEditor.width, closeTo(512, .5));
      expect(inEditor.width, greaterThan(50));
      await openCutout(tester);
      final here = placed(cutout());
      expect(here.width, closeTo(inEditor.width, .5));
      expect((here.topLeft - inEditor.topLeft).distance, lessThan(.5));
    });
  }

  testWidgets("undoes, redoes and starts over", (tester) async {
    await open(tester, StickerPack("a", "a", "a", [], "1", false), mediaPath: (await photo(tester)).path);
    await openCutout(tester);
    expect([Icons.undo, Icons.redo, Icons.delete_outline].map((i) => isEnabled(tester, i)), everyElement(isFalse));
    await draw(tester, circle(const Offset(150, 256), 80));
    await draw(tester, circle(const Offset(380, 256), 60));
    // Nothing is cut by a tap or a line.
    await draw(tester, [const Offset(256, 256)]);
    await draw(tester, [for (var i = 0.0; i < 300; i += 10) Offset(i, i)]);
    final both = outlines(tester);
    expect(both, hasLength(2));

    Future<void> tap(IconData icon) async {
      await tester.tap(find.byIcon(icon));
      await tester.pumpAndSettle();
    }

    await tap(Icons.undo);
    expect(outlines(tester), [both.first]);
    await tap(Icons.redo);
    expect(outlines(tester), both);
    await tap(Icons.delete_outline);
    expect(outlines(tester), isEmpty);
    await tap(Icons.undo);
    expect(outlines(tester), both);
  });

  testWidgets("two fingers zoom instead of drawing", (tester) async {
    await open(tester, StickerPack("a", "a", "a", [], "1", false), mediaPath: (await photo(tester)).path);
    await openCutout(tester);
    double width() => onScreen(tester, const Offset(512, 0)).dx - onScreen(tester, Offset.zero).dx;
    final before = width();
    final center = onScreen(tester, const Offset(256, 256));
    final first = await tester.startGesture(center - const Offset(20, 0), pointer: 1);
    await first.moveBy(const Offset(0, 6));
    await first.moveBy(const Offset(0, -6));
    final second = await tester.startGesture(center + const Offset(20, 0), pointer: 2);
    await second.moveBy(const Offset(40, 0));
    await first.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(width(), closeTo(before * 3, 1));
    expect((onScreen(tester, const Offset(256, 256)) - center).distance, lessThan(1));
    await first.up();
    // The other finger draws nothing.
    await second.moveBy(const Offset(0, 60));
    await second.moveBy(const Offset(-60, 0));
    await second.up();
    await tester.pumpAndSettle();
    expect(outlines(tester), isEmpty);

    // Still where the finger is.
    await draw(tester, circle(const Offset(256, 256), 30));
    final bounds = outlines(tester).single.path.getBounds();
    expect((bounds.center - const Offset(256, 256)).distance, lessThan(2));
    expect(bounds.width, closeTo(60, 4));
  });

  testWidgets("asks before discarding a changed cut", (tester) async {
    await open(tester, StickerPack("a", "a", "a", [], "1", false), mediaPath: (await photo(tester)).path);
    await openCutout(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(inPage, findsNothing);

    await openCutout(tester);
    await draw(tester, circle(const Offset(150, 256), 80));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text("Discard the changes to the cut?"), findsOneWidget);
    await tester.tap(find.text("Leave"));
    await tester.pumpAndSettle();
    expect(inPage, findsNothing);
    expect(tester.widget<Cutout>(find.byType(Cutout)).outlines, isEmpty);
  });

  testWidgets("isn't offered for animated stickers", (tester) async {
    final webp = File("$packsDir/a.webp")..writeAsBytesSync([0]);
    final pack = StickerPack("a", "a", "a", [
      Sticker(webp.path, ["x"], null),
    ], "1", true);
    await open(tester, pack, type: StickerMediaType.video);
    expect(find.text("Draw"), findsOneWidget);
    expect(find.text("Cut out"), findsNothing);
  });
}
