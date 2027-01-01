import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/select_pack_dialog.dart';
import 'package:stickers/src/dialogs/sticker_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("stickers_test").absolute;
    dataDir = root.path.replaceAll("\\", "/");
    packsDir = "$dataDir/packs";
    previewsDir = "$dataDir/previews";
    Directory(packsDir).createSync();
    packs = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  Widget app(Widget home) => MaterialApp(
    theme: buildTheme(Brightness.light),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  StickerPack pack(String id, int count, {bool animated = false}) {
    final stickers = [
      for (var i = 0; i < count; i++) Sticker("$packsDir/$id/$i.webp", ["😀"], null),
    ];
    for (final sticker in stickers) {
      File(sticker.source)
        ..createSync(recursive: true)
        ..writeAsStringSync(sticker.source);
    }
    return StickerPack(id, "a", id, stickers, "1", animated);
  }

  // Saves wait for the previous one, which can't finish in the zone of a test that is over. So widget tests end with one
  // outside of it.
  Future<void> endSaves(WidgetTester tester) => tester.runAsync(() => savePacks(packs));

  test("stickers are moved with their files, emojis and editor data", () async {
    final from = pack("from", 3);
    final to = pack("to", 1);
    packs = [from, to];
    final moved = from.stickers[1];
    final content = File(moved.source).readAsStringSync();
    moved.editorData = "$packsDir/from/1.json";
    File("$packsDir/from/1/background.png")
      ..createSync(recursive: true)
      ..writeAsStringSync("background");
    File(moved.editorData!).writeAsStringSync(jsonEncode({"background": "from/1/background.png", "layers": []}));

    await moveStickers([moved], from, to);

    expect(from.stickers, hasLength(2));
    expect(from.stickers, isNot(contains(moved)));
    expect(to.stickers, hasLength(2));
    final copy = to.stickers.last;
    expect(copy.source, startsWith("$packsDir/to/"));
    expect(File(copy.source).readAsStringSync(), content);
    expect(copy.emojis, ["😀"]);
    final background = jsonDecode(File(copy.editorData!).readAsStringSync())["background"] as String;
    expect(File("$packsDir/$background").readAsStringSync(), "background");
    expect(File(moved.source).existsSync(), isFalse);
    expect(File(moved.editorData!).existsSync(), isFalse);
    // WhatsApp only updates packs whose version changed.
    expect([from.imageDataVersion, to.imageDataVersion], ["2", "2"]);

    final saved = jsonDecode(File("$packsDir/packs.json").readAsStringSync()) as List;
    expect(saved.map((pack) => (pack["stickers"] as List).length), [2, 2]);
  });

  test("the sound moves too, and broken editor data doesn't keep a sticker in its pack", () async {
    final from = pack("from", 1);
    final to = pack("to", 0);
    packs = [from, to];
    final moved = from.stickers.single;
    moved.sound = "$packsDir/from/0.opus";
    final sound = File("test/sounds/chime.opus").readAsBytesSync();
    File(moved.sound!).writeAsBytesSync(sound);
    moved.editorData = "$packsDir/from/0.json";
    File(moved.editorData!).writeAsStringSync("damaged");

    await moveStickers([moved], from, to);

    final copy = to.stickers.single;
    expect(copy.sound, startsWith("$packsDir/to/"));
    expect(File(copy.sound!).readAsBytesSync(), sound);
    expect(copy.editorData, isNull);
    expect(Directory(from.directory).listSync(), isEmpty);
  });

  test("nothing changes if a sticker can't be moved", () async {
    final from = pack("from", 2);
    final to = pack("to", 1);
    packs = [from, to];
    File(from.stickers.last.source).deleteSync();
    await expectLater(moveStickers(from.stickers.toList(), from, to), throwsA(isA<FileSystemException>()));
    expect(from.stickers, hasLength(2));
    expect(to.stickers, hasLength(1));
    expect(File(from.stickers.first.source).existsSync(), isTrue);
    expect(Directory(to.directory).listSync(), hasLength(1));
  });

  test("packs keep to the rules of WhatsApp", () async {
    final from = pack("from", 2);
    final full = pack("full", 29);
    final animated = pack("animated", 1, animated: true);
    packs = [from, full, animated];
    await expectLater(moveStickers(from.stickers.toList(), from, full), throwsArgumentError);
    await expectLater(moveStickers([from.stickers.first], from, animated), throwsArgumentError);
    expect(from.stickers, hasLength(2));
  });

  test("a sticker added to the other pack meanwhile doesn't make it too full", () async {
    final from = pack("from", 2);
    final to = pack("to", 28);
    packs = [from, to];
    final added = Sticker("$packsDir/to/added.webp", ["😀"], null);
    final moving = moveStickers(from.stickers.toList(), from, to, onProgress: (_) {
      if (!to.stickers.contains(added)) to.stickers.add(added);
    });
    await expectLater(moving, throwsArgumentError);
    expect([from.stickers.length, to.stickers.length], [2, 29]);
    expect(from.stickers.every((sticker) => File(sticker.source).existsSync()), isTrue);
    expect(Directory(to.directory).listSync(), hasLength(28));
  });

  test("stickers stay when the other pack is deleted meanwhile", () async {
    final from = pack("from", 2);
    final to = pack("to", 1);
    packs = [from, to];
    await expectLater(
      moveStickers(from.stickers.toList(), from, to, onProgress: (_) => packs.remove(to)),
      throwsStateError,
    );
    expect(from.stickers, hasLength(2));
    expect(from.stickers.every((sticker) => File(sticker.source).existsSync()), isTrue);
  });

  test("nothing changes if the packs can't be saved", () async {
    final from = pack("from", 3);
    final to = pack("to", 1);
    packs = [from, to];
    from.trayIcon = from.stickers[1].source;
    final before = jsonEncode(packs.map((pack) => pack.toJson()).toList());
    // Can't be written to.
    final blocked = Directory("$packsDir/packs.json.tmp")..createSync();
    final moved = [from.stickers[0], from.stickers[1]];
    await expectLater(moveStickers(moved, from, to), throwsA(isA<FileSystemException>()));
    expect(jsonEncode(packs.map((pack) => pack.toJson()).toList()), before);
    expect(from.stickers.every((sticker) => File(sticker.source).existsSync()), isTrue);
    expect(Directory(to.directory).listSync(), hasLength(1));

    blocked.deleteSync();
    await moveStickers(moved, from, to);
    expect([from.stickers.length, to.stickers.length], [1, 3]);
  });

  testWidgets("only packs that can hold the stickers can be chosen", (tester) async {
    final source = StickerPack("Source", "a", "source", [], "1", false);
    packs = [
      source,
      StickerPack("Free", "a", "free", [], "1", false),
      StickerPack("Animated", "a", "animated", [], "1", true),
      StickerPack("Full", "a", "full", [for (var i = 0; i < 29; i++) Sticker("$i", ["😀"], null)], "1", false),
    ];
    await tester.pumpWidget(app(Scaffold(body: SelectPackDialog(source: source, count: 2))));
    expect(find.text("Source"), findsNothing);
    expect(find.text("Animated"), findsNothing);
    bool isEnabled(String title) => tester.widget<ListTile>(find.widgetWithText(ListTile, title)).enabled;
    expect(isEnabled("Free"), isTrue);
    expect(isEnabled("Full"), isFalse);
  });

  testWidgets("selected stickers go to the chosen pack", (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final from = pack("from", 3);
    final to = pack("to", 1);
    packs = [from, to];
    await tester.pumpWidget(app(StickerPackPage(from, () {})));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(StickerThumbnail).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("Move to another pack"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("to"));
    await tester.pump();
    // Files need real time.
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text("1 sticker moved to to"), findsOneWidget);
    expect(find.text("2 of 30 stickers"), findsOneWidget);
    expect(from.stickers.map((sticker) => sticker.source), ["$packsDir/from/0.webp", "$packsDir/from/2.webp"]);
    expect(to.stickers, hasLength(2));
    await endSaves(tester);
  });

  testWidgets("the pack can't be changed or left while its stickers are being moved", (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final from = pack("from", 3);
    final to = pack("to", 1);
    packs = [from, to];
    await tester.pumpWidget(app(const Scaffold()));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => StickerPackPage(from, () {})));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(StickerThumbnail).at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("Move to another pack"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("to"));
    // The dialog to choose it is gone, but not enough time has passed for the one with the progress. Files need real
    // time, so they are still being copied.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SelectPackDialog), findsNothing);
    expect(find.text("Moving stickers"), findsNothing);
    await tester.tap(find.byType(StickerThumbnail).at(2), warnIfMissed: false);
    await tester.longPress(find.byType(StickerThumbnail).at(1), warnIfMissed: false);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(StickerDialog), findsNothing);
    expect(find.text("1 selected"), findsNothing);
    expect(find.byType(StickerPackPage), findsOneWidget);
    expect(find.text("Moving stickers"), findsOneWidget);
    expect(from.stickers, hasLength(3));

    for (var i = 0; i < 50; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text("Moving stickers"), findsNothing);
    expect(from.stickers, hasLength(2));
    await tester.tap(find.byType(StickerThumbnail).at(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(StickerDialog), findsOneWidget);
    await endSaves(tester);
  });

  testWidgets("without another pack of the same kind there is nowhere to move them", (tester) async {
    final from = pack("from", 1);
    packs = [from, pack("animated", 1, animated: true)];
    await tester.pumpWidget(app(StickerPackPage(from, () {})));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(StickerThumbnail));
    await tester.pumpAndSettle();
    final button = find.ancestor(
      of: find.byIcon(Icons.drive_file_move_outline),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(button).onPressed, isNull);
  });
}
