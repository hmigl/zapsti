import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/widgets/color_swatches.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/edit_text_dialog.dart';
import 'package:stickers/src/dialogs/eyedropper_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/cutout_page.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/text_layer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  late Directory fonts;
  tearDownAll(() => fonts.deleteSync(recursive: true));

  setUpAll(() async {
    // The font of tests is much wider than any other.
    final font = File("assets/fonts/Geist.ttf").readAsBytesSync();
    await (FontLoader(Palette.fontFamily)..addFont(Future.value(ByteData.sublistView(font)))).load();
    fonts = Directory.systemTemp.createTempSync("editor_layout_test_fonts");
    dataDir = fonts.path.replaceAll("\\", "/");
    await FontsRegistry.init();
  });

  setUp(() async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel("de.loicezt.stickers/sound"),
      (call) async => call.method == "requestMicrophone" ? true : null,
    );
    messenger.setMockStreamHandler(
      const EventChannel("de.loicezt.stickers/record"),
      MockStreamHandler.inline(onListen: (_, sink) => sink.success(.5)),
    );
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("editor_layout_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
    packs = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<StickerPack> open(WidgetTester tester, Locale locale, {int stickers = 1, int index = 0}) async {
    final background = File("$packsDir/background.png");
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final image = await recorder.endRecording().toImage(8, 8);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      background.writeAsBytesSync(Uint8List.sublistView(data!));
    });
    final pack = StickerPack("A very long name of a pack that doesn't fit", "a", "a", [
      for (var i = 0; i < stickers; i++) Sticker(background.path, ["x", "y", "z"], null),
    ], "1", false);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: buildTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: EditPage(pack, index, StickerMediaType.picture, mediaPath: background.path),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    return pack;
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets("the editor and its tools fit with text at $scale", (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in const [Size(320, 640), Size(360, 800), Size(640, 320)]) {
        for (final locale in AppLocalizations.supportedLocales) {
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding.zero;
          await open(tester, locale);
          Future<void> check(String state) async {
            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeException(), isNull, reason: "$size, $locale, $state");
          }

          await check("editor");
          await tester.ensureVisible(find.byIcon(Icons.volume_up_outlined));
          await tester.pump();
          await tester.tap(find.byIcon(Icons.volume_up_outlined));
          await tester.pump();
          await check("sound sheet");
          await tester.tap(find.byIcon(Icons.mic_none));
          await tester.pump();
          await check("countdown");
          await tester.tap(find.byIcon(Icons.close));
          await check("cancelled");
          await tester.ensureVisible(find.byIcon(Icons.content_cut));
          await tester.pump();
          await tester.tap(find.byIcon(Icons.content_cut));
          await check("cutting out");
          await check("cut out");
          expect(find.byType(CutoutPage), findsOneWidget);
          await tester.ensureVisible(find.byType(FilledButton).last);
          await tester.pump();
          await tester.tap(find.byType(FilledButton).last);
          await check("done cutting out");
          await check("editor after cutting out");
          await tester.ensureVisible(find.byIcon(Icons.edit_outlined));
          await tester.pump();
          await tester.tap(find.byIcon(Icons.edit_outlined));
          await check("drawing");
          await tester.tap(find.byType(FilledButton).last);
          await check("done drawing");
          await tester.ensureVisible(find.byIcon(Icons.title));
          await tester.pump();
          await tester.tap(find.byIcon(Icons.title));
          await check("text");
          await check("text dialog");
          expect(find.byType(TextEditingDialog), findsOneWidget);
          // New texts use the first font.
          final dialog = tester.widget<TextEditingDialog>(find.byType(TextEditingDialog));
          expect(dialog.parent.text.fontName, FontsRegistry.at(0).family);
          for (final keyboard in [0.0, size.height > size.width ? 280.0 : 160.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
            for (final tool in [
              Icons.text_format,
              Icons.format_size,
              Icons.water_drop_outlined,
              Icons.adjust,
              Icons.indeterminate_check_box_outlined,
            ]) {
              await tester.ensureVisible(find.byIcon(tool));
              await tester.pump();
              await tester.tap(find.byIcon(tool));
              await check("$tool, keyboard of $keyboard");
            }
          }
        }
      }
    });
  }

  testWidgets("a copy can't be saved in a full pack", (tester) async {
    await open(tester, const Locale("en"), stickers: 29);
    expect(find.text("Save copy"), findsOneWidget);
    expect(find.text("Save"), findsOneWidget);

    await open(tester, const Locale("en"), stickers: 30);
    expect(find.text("Save copy"), findsNothing);
    expect(find.text("Save"), findsOneWidget);
  });

  testWidgets("the icon of a pack over the limit isn't mistaken for its 31st sticker", (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("de.loicezt.stickers/methods"),
      (call) async => call.method == "encodeWebp" ? Uint8List(1) : null,
    );
    await open(tester, const Locale("en"), stickers: 31, index: 30);
    expect(find.text("Edit sticker"), findsOneWidget);

    final pack = await open(tester, const Locale("en"), stickers: 31, index: trayIndex);
    expect(find.text("Edit sticker"), findsNothing);
    await tester.tap(find.text("Save"));
    for (var i = 0; i < 100 && pack.imageDataVersion == "1"; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(pack.trayIcon, "${pack.directory}/tray.webp");
    expect(File(pack.trayIcon!).existsSync(), isTrue);
    expect(pack.stickers, hasLength(31));
  });

  testWidgets("the text screen reaches the edges and remembers what was chosen", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 30);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    await tester.tap(find.byIcon(Icons.title));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.getRect(find.byType(TextEditingDialog)), const Rect.fromLTWH(0, 0, 360, 800));
    expect(tester.getRect(find.byType(FilledButton).last).top, greaterThanOrEqualTo(40));
    expect(tester.getRect(find.byIcon(Icons.indeterminate_check_box_outlined)).bottom, lessThanOrEqualTo(770));

    Future<void> openTool(IconData icon) async {
      await tester.tap(find.byIcon(icon));
      await tester.pump(const Duration(seconds: 1));
    }

    ScrollPosition fonts() => tester
        .state<ScrollableState>(
          find.descendant(of: find.byKey(const PageStorageKey("fonts")), matching: find.byType(Scrollable)),
        )
        .position;
    fonts().jumpTo(fonts().maxScrollExtent);
    await tester.pump();
    final left = fonts().pixels;
    expect(left, greaterThan(0));

    // As loaded from a saved sticker.
    tester.widget<TextEditingDialog>(find.byType(TextEditingDialog)).parent.text.textColor =
        Color(Colors.red.toARGB32());
    await openTool(Icons.water_drop_outlined);
    expect(find.byWidgetPredicate((w) => w is ColorDot && w.isSelected), findsOneWidget);

    await openTool(Icons.text_format);
    expect(fonts().pixels, left);
  });

  Future<void> openText(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.title));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets("held sideways, the canvas stays above the system bar", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 360);
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));

    final canvas = find.ancestor(of: find.byType(CustomPaint), matching: find.byType(RepaintBoundary)).first;
    expect(tester.getRect(find.byType(EditPage)).height, 360);
    expect(tester.getRect(canvas).bottom, lessThanOrEqualTo(360 - 48));
  });

  testWidgets("the chosen font and color can be seen", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, const Locale("en"));
    await openText(tester);

    void expectInView(Finder chosen) {
      expect(chosen, findsOneWidget);
      expect(tester.getRect(chosen).left, greaterThanOrEqualTo(0));
      expect(tester.getRect(chosen).right, lessThanOrEqualTo(360));
    }

    final dot = find.byWidgetPredicate((w) => w is ColorDot && w.isSelected);
    await tester.tap(find.byIcon(Icons.water_drop_outlined));
    await tester.pump(const Duration(seconds: 1));
    expectInView(dot);

    // The last color of the row.
    final text = tester.widget<TextEditingDialog>(find.byType(TextEditingDialog)).parent.text;
    text.textColor = Color(Colors.blueGrey.toARGB32());
    await tester.tap(find.byIcon(Icons.format_size));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byIcon(Icons.water_drop_outlined));
    await tester.pump(const Duration(seconds: 1));
    expectInView(dot);

    // Reopens it with the last font.
    await tester.enterText(find.byType(EditableText).last, "hi");
    text.fontName = FontsRegistry.at(FontsRegistry.fontCount - 1).family;
    // Done looks for the route of the page, which it isn't under here.
    Navigator.of(tester.element(find.byType(TextEditingDialog))).pop();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TextEditingDialog), findsNothing);
    await tester.tap(find.text("hi").last);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expectInView(find.byWidgetPredicate((w) => w is FontPreview && w.active));
  });

  testWidgets("text being typed keeps its size on the sticker", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    final canvas = find.ancestor(of: find.byType(CustomPaint), matching: find.byType(RepaintBoundary)).first;
    final canvasSide = tester.getSize(canvas).width;
    await openText(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump(const Duration(seconds: 1));

    final square = find.ancestor(of: find.byType(EditableText), matching: find.byType(FittedBox));
    // Plus the room for the cursor, which leaves the canvas width to the text.
    expect(tester.getSize(find.byType(EditableText)).width, canvasSide + 3);
    final box = tester.renderObject<RenderBox>(find.byType(EditableText));
    final shown = box.localToGlobal(Offset(canvasSide, 0)).dx - box.localToGlobal(Offset.zero).dx;
    // Scaled down as much as the sticker is.
    expect(shown, closeTo(tester.getSize(square).shortestSide, 1));
    expect(shown, lessThan(canvasSide));
  });

  testWidgets("the keyboard doesn't turn the text screen sideways", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    await openText(tester);

    final preview = find.ancestor(of: find.byType(EditableText), matching: find.byType(ClipRRect)).first;
    // All leave less height than width above them. The last one leaves almost none.
    for (final (keyboard, minPreview) in [(300.0, 110.0), (360.0, 40.0), (500.0, 0.0)]) {
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pump(const Duration(seconds: 1));
      if (minPreview > 0) {
        // The tallest tool.
        await tester.tap(find.byIcon(Icons.adjust));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(tester.takeException(), isNull, reason: "keyboard of $keyboard");
      if (minPreview == 0) continue;

      expect(tester.getSize(preview).height, greaterThanOrEqualTo(minPreview));
      // A whole row of the options can be seen.
      final options = find.ancestor(of: find.byType(ColorDot).first, matching: find.byType(SingleChildScrollView)).at(1);
      expect(tester.getSize(options).height, greaterThanOrEqualTo(56));
      // Below the preview, and above the keyboard.
      final tab = tester.getRect(find.byIcon(Icons.adjust));
      expect(tab.top, greaterThan(tester.getRect(preview).bottom));
      expect(tab.bottom, lessThanOrEqualTo(640 - keyboard));
    }
  });

  /// Adds a text that says [text] with the text tool.
  Future<void> addText(WidgetTester tester, String text) async {
    await openText(tester);
    await tester.enterText(find.byType(EditableText).last, text);
    // Done looks for the route of the page, which it isn't under here.
    Navigator.of(tester.element(find.byType(TextEditingDialog))).pop();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets("a text can be dragged after one below it was deleted", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    await addText(tester, "first");
    await addText(tester, "second");

    Future<double> drag(String text, double distance) async {
      final before = tester.getCenter(find.text(text).last).dy;
      await tester.timedDragFrom(
        tester.getCenter(find.text(text).last),
        Offset(0, distance),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(seconds: 1));
      return tester.getCenter(find.text(text).last).dy - before;
    }

    // Out of the way of the second one, as both start in the center.
    expect(await drag("first", -120), lessThan(-50));
    await tester.tap(find.text("first").last);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("first"), findsNothing);

    expect(await drag("second", 120), greaterThan(50));
    expect(tester.takeException(), isNull);
  });

  testWidgets("clearing the drawing below a text doesn't open the text", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    final canvas = find.ancestor(of: find.byType(CustomPaint), matching: find.byType(RepaintBoundary)).first;
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.timedDrag(canvas, const Offset(50, 50), const Duration(milliseconds: 300));
    await tester.pump();
    await tester.tap(find.byType(FilledButton).last);
    await tester.pump();
    await addText(tester, "hi");

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TextEditingDialog), findsNothing);
    expect(find.text("hi"), findsWidgets);
  });

  testWidgets("turning the phone keeps the chosen color in view and the title in line", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    await openText(tester);
    tester.widget<TextEditingDialog>(find.byType(TextEditingDialog)).parent.text.textColor =
        Color(Colors.blueGrey.toARGB32());
    await tester.tap(find.byIcon(Icons.water_drop_outlined));
    await tester.pump(const Duration(seconds: 1));

    // With a cutout on the left.
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(left: 60);
    tester.view.physicalSize = const Size(800, 360);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    final dot = tester.getRect(find.byWidgetPredicate((w) => w is ColorDot && w.isSelected));
    expect(dot.left, greaterThanOrEqualTo(400));
    expect(dot.right, lessThanOrEqualTo(800));
    final title = find.descendant(of: find.byType(TextEditingDialog), matching: find.text("Text"));
    expect(tester.getRect(title).left, closeTo(400 + 16, 1));
  });

  testWidgets("the eyedropper sees the text being edited", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    await openText(tester);
    // A color that nothing else on the sticker has.
    const color = Color(0xFF12EF34);
    tester.widget<TextEditingDialog>(find.byType(TextEditingDialog)).parent.text.textColor = color;
    await tester.enterText(find.byType(EditableText).last, "MMMM");
    await tester.tap(find.byIcon(Icons.water_drop_outlined));
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byType(EyedropperButton));
    var pixels = Uint8List(0);
    for (var i = 0; i < 20 && pixels.isEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
      final shown = find.descendant(of: find.byType(EyedropperDialog), matching: find.byType(RawImage));
      if (shown.evaluate().isEmpty) continue;
      final image = tester.widget<RawImage>(shown).image!;
      await tester.runAsync(() async {
        pixels = Uint8List.sublistView((await image.toByteData(format: ui.ImageByteFormat.rawRgba))!);
      });
    }
    expect([for (var i = 0; i < pixels.length; i += 4) pixels.sublist(i, i + 3).join(",")], contains("18,239,52"));
    // Hidden again, so that the text screen doesn't show it twice.
    expect(find.descendant(of: find.byType(TextLayer), matching: find.text("MMMM")), findsNothing);
  });

  testWidgets("screen readers get the names of colors and what emojis are for", (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    expect(find.bySemanticsLabel("Search emojis: x"), findsOneWidget);

    await openText(tester);
    await tester.tap(find.byIcon(Icons.water_drop_outlined));
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel("White"), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("screen readers get what is chosen on the text screen, and stay on it", (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await open(tester, const Locale("en"));
    await openText(tester);

    SemanticsNode node(String label) => tester.getSemantics(find.bySemanticsLabel(label));
    bool isSelected(String label) => node(label).flagsCollection.isSelected == ui.Tristate.isTrue;

    /// Taps [label], which must become the chosen one without being replaced by another node.
    Future<void> choose(String label) async {
      expect(isSelected(label), isFalse, reason: label);
      final id = node(label).id;
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pump(const Duration(seconds: 1));
      expect(isSelected(label), isTrue, reason: label);
      expect(node(label).id, id, reason: label);
    }

    // It fades in, and is hidden from screen readers at first.
    await tester.pump(const Duration(seconds: 1));
    final fonts = [for (var i = 0; i < 2; i++) FontsRegistry.at(i).display ?? FontsRegistry.at(i).family];
    expect(isSelected(fonts[0]), isTrue);
    await choose(fonts[1]);
    await choose(fonts[0]);

    for (final icon in [Icons.adjust, Icons.indeterminate_check_box_outlined]) {
      await tester.tap(find.byIcon(icon));
      await tester.pump(const Duration(seconds: 1));
      expect(isSelected("None"), isTrue);
      await choose("White");
      expect(isSelected("None"), isFalse);
      await choose("Black");
      await choose("None");
      expect(isSelected("Black"), isFalse);
    }
    semantics.dispose();
  });

  // Last, as the registry is shared and stays empty.
  testWidgets("texts can be written after every font was deleted", (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      while (FontsRegistry.fontCount > 0) {
        await FontsRegistry.delete(FontsRegistry.at(0).family);
      }
    });
    await open(tester, const Locale("en"));
    await openText(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(TextEditingDialog), findsOneWidget);
    expect(find.text("More fonts"), findsOneWidget);
  });
}
