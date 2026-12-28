import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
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

  /// What the model answers with.
  Future<Uint8List> Function(Uint8List rgba)? findSubject;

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
    findSubject = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("de.loicezt.stickers/methods"),
      (call) async {
        if (call.method == "findSubject") return findSubject!(call.arguments as Uint8List);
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
    bool returnResult = false,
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
              returnResult: returnResult,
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
  // The last one, as the whole photo can be shown behind it.
  Finder cutout() => find.descendant(of: inPage, matching: find.byType(Cutout)).last;
  PhotoCut cut(WidgetTester tester) => tester.widget<Cutout>(cutout()).cut;
  List<CutoutOutline> outlines(WidgetTester tester) => cut(tester).outlines;
  Offset onScreen(WidgetTester tester, Offset point) =>
      tester.renderObject<RenderBox>(cutout()).localToGlobal(point * tester.widget<Cutout>(cutout()).scale);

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
    expect(tester.widget<Cutout>(find.byType(Cutout)).cut.isEmpty, isTrue);
  });

  /// A subject on the left half of the photo.
  Uint8List leftHalf() => Uint8List.fromList([
    for (var i = 0; i < SubjectMask.side * SubjectMask.side; i++)
      i % SubjectMask.side < SubjectMask.side / 2 ? 255 : 0,
  ]);

  Future<void> removeBackground(WidgetTester tester) async {
    await tester.tap(find.text("Remove background"));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    for (var i = 0; i < 200 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Draws what to keep, saves it, and changes it later from the whole photo.
  Future<void> cutByHand(WidgetTester tester) async {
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
  }

  /// Removes the background, adjusts it, saves it, and changes it later.
  Future<void> cutAutomatically(WidgetTester tester) async {
    Uint8List? sent;
    findSubject = (rgba) async {
      sent = rgba;
      return leftHalf();
    };
    final pack = StickerPack("a", "a", "a", [], "1", false);
    final source = await photo(tester);
    await open(tester, pack, mediaPath: source.path);
    await openCutout(tester);
    await draw(tester, circle(const Offset(380, 100), 60));
    await removeBackground(tester);
    // The whole photo, in color, whatever was cut before.
    expect(sent, hasLength(SubjectMask.side * SubjectMask.side * 4));
    expect(sent!.sublist(0, 4), [for (final c in [Colors.blue.r, Colors.blue.g, Colors.blue.b, 1.0]) (c * 255).round()]);
    expect(cut(tester).subject, isNotNull);
    expect(outlines(tester), isEmpty);

    // Undone and redone like what is drawn.
    await tapAndSettle(tester, find.byIcon(Icons.undo));
    expect(cut(tester).subject, isNull);
    expect(outlines(tester), hasLength(1));
    await tapAndSettle(tester, find.byIcon(Icons.redo));
    expect(cut(tester).subject, isNotNull);

    // A part is brought back, and others are removed, also from what was brought back.
    expect(find.textContaining("bring back"), findsOneWidget);
    await draw(tester, circle(const Offset(400, 256), 60));
    await tapAndSettle(tester, find.text("Remove"));
    expect(find.textContaining("want to remove"), findsOneWidget);
    await draw(tester, circle(const Offset(100, 256), 60));
    await draw(tester, circle(const Offset(400, 256), 20));
    await tapAndSettle(tester, find.text("Done"));
    await save(tester, "Add to pack");
    void expectSaved() {
      expect([alphaAt(100, 50), alphaAt(400, 50)], [255, 0]);
      expect([alphaAt(100, 256), alphaAt(400, 256), alphaAt(400, 216)], [0, 0, 255]);
    }

    expectSaved();

    final file = File(pack.stickers.single.editorData!);
    final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(File("$packsDir/${data["background"]}").readAsBytesSync(), source.readAsBytesSync());
    expect(file.lengthSync(), lessThan(20000));

    // Saving it unchanged doesn't encode it again.
    encoded = null;
    await open(tester, pack);
    await save(tester, "Save");
    expect(encoded, isNull);

    // Changed later, without looking for the subject again.
    findSubject = null;
    await open(tester, pack);
    await openCutout(tester);
    expect(outlines(tester).map((outline) => outline.removes), [false, true, true]);
    await draw(tester, circle(const Offset(400, 450), 30));
    await tapAndSettle(tester, find.text("Done"));
    await save(tester, "Save");
    expectSaved();
    expect(alphaAt(400, 450), 255);

    // One step at a time, down to the whole photo.
    await open(tester, pack);
    await openCutout(tester);
    for (var i = 0; i < 5; i++) {
      expect(cut(tester).isEmpty, isFalse);
      await tapAndSettle(tester, find.byIcon(Icons.undo));
    }
    expect(cut(tester).isEmpty, isTrue);
    expect(isEnabled(tester, Icons.undo), isFalse);
  }

  // In a single test, as storing the packs waits for the previous time, which never ends once its test did.
  testWidgets("cuts are saved with the sticker, and can be changed later", (tester) async {
    await cutByHand(tester);
    await cutAutomatically(tester);
  });

  testWidgets("removes parts of a whole photo, and brings them back", (tester) async {
    final pack = StickerPack("a", "a", "a", [], "1", false);
    // Not stored in the pack, as saves wait for those of tests that ended.
    await open(tester, pack, returnResult: true, mediaPath: (await photo(tester)).path);
    await openCutout(tester);
    await tapAndSettle(tester, find.text("Remove"));
    await draw(tester, circle(const Offset(256, 256), 100));
    await tapAndSettle(tester, find.text("Keep"));
    await draw(tester, circle(const Offset(256, 256), 40));
    await tapAndSettle(tester, find.text("Done"));
    await save(tester, "Save");
    expect([alphaAt(20, 20), alphaAt(256, 186), alphaAt(256, 256)], [255, 0, 255]);
  });

  testWidgets("the subject covers only the photo when it doesn't fill the sticker", (tester) async {
    findSubject = (_) async => leftHalf();
    final pack = StickerPack("a", "a", "a", [], "1", false);
    // Half of the canvas, which is 328 wide.
    // Not stored in the pack, as saves wait for those of tests that ended.
    await open(tester, pack, returnResult: true, mediaPath: (await photo(tester, side: 164)).path);
    await openCutout(tester);
    await removeBackground(tester);
    await tapAndSettle(tester, find.text("Done"));
    await save(tester, "Save");
    expect([alphaAt(100, 128), alphaAt(150, 128), alphaAt(100, 300)], [255, 0, 0]);
  });

  test("masks that aren't a valid size are rejected without decompressing all of it", () {
    String compressed(int length) => base64Encode(zlib.encode(Uint8List(length)));
    expect(SubjectMask.fromJson(SubjectMask(leftHalf()).toJson()).alphas, leftHalf());
    expect(() => SubjectMask.fromJson(compressed(100)), throwsFormatException);
    expect(
      () => SubjectMask.fromJson(compressed(200000000)),
      throwsA(isA<FormatException>().having((e) => e.message, "message", contains("too large"))),
    );
  });

  testWidgets("an uncertain subject isn't see-through, and transparent photos aren't black", (tester) async {
    Uint8List? sent;
    findSubject = (rgba) async {
      sent = rgba;
      return Uint8List.fromList([for (final alpha in leftHalf()) alpha == 0 ? 25 : 150]);
    };
    final file = File("$packsDir/transparent.png");
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 256, 512), Paint());
      final image = await recorder.endRecording().toImage(512, 512);
      file.writeAsBytesSync(Uint8List.sublistView((await image.toByteData(format: ui.ImageByteFormat.png))!));
    });
    await open(tester, StickerPack("a", "a", "a", [], "1", false), mediaPath: file.path);
    await openCutout(tester);
    await removeBackground(tester);
    expect(sent!.sublist(0, 4), [0, 0, 0, 255]);
    expect(sent!.sublist(319 * 4, 320 * 4), [128, 128, 128, 255]);
    expect(cut(tester).subject!.alphas, leftHalf());
  });

  for (final screen in const [Size(640, 320), Size(360, 640), Size(320, 640)]) {
    testWidgets("Done is in view on a screen of $screen", (tester) async {
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      await open(tester, StickerPack("a", "a", "a", [], "1", false),
          mediaPath: (await photo(tester)).path, screen: screen);
      await openCutout(tester);
      expect(tester.getRect(find.widgetWithText(FilledButton, "Done")).bottom, lessThanOrEqualTo(screen.height - 48));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets("explains why the background wasn't removed", (tester) async {
    await open(tester, StickerPack("a", "a", "a", [], "1", false), mediaPath: (await photo(tester)).path);
    await openCutout(tester);
    findSubject = (_) async => Uint8List(SubjectMask.side * SubjectMask.side)..fillRange(0, 90, 255);
    await removeBackground(tester);
    expect(find.text("No subject found"), findsOneWidget);
    await tapAndSettle(tester, find.text("Ok :("));

    findSubject = (_) => throw PlatformException(code: "FIND_SUBJECT_FAILED", message: "no memory");
    await removeBackground(tester);
    expect(find.text("Couldn't remove the background"), findsOneWidget);
    expect(find.textContaining("no memory"), findsOneWidget);
    await tapAndSettle(tester, find.text("Ok :("));

    // The photo stays as it was.
    expect(cut(tester).isEmpty, isTrue);
    expect(isEnabled(tester, Icons.undo), isFalse);
  });

  testWidgets("nothing can be changed while the background is removed, except leaving", (tester) async {
    final answer = Completer<Uint8List>();
    findSubject = (_) => answer.future;
    await open(tester, StickerPack("a", "a", "a", [], "1", false), mediaPath: (await photo(tester)).path);
    await openCutout(tester);
    await draw(tester, circle(const Offset(150, 256), 80));
    await tester.tap(find.text("Remove background"));
    await tester.pump();
    final gesture = await tester.startGesture(onScreen(tester, const Offset(300, 200)));
    await gesture.moveBy(const Offset(60, 0));
    await gesture.moveBy(const Offset(0, 60));
    await gesture.up();
    await tester.pump();
    expect(outlines(tester), hasLength(1));
    expect(isEnabled(tester, Icons.undo), isFalse);
    expect(isEnabled(tester, Icons.delete_outline), isFalse);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, "Done")).onPressed, isNull);

    await tester.tap(find.byType(BackButton));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text("Leave"));
    await tester.pumpAndSettle();
    expect(inPage, findsNothing);
    answer.complete(leftHalf());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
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
