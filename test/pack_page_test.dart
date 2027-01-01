import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_handler/share_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/app.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/edit_pack_dialog.dart';
import 'package:stickers/src/dialogs/sticker_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';

void main() {
  late Directory root;
  late StickerPack pack;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("pack_page_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<void> open(
    WidgetTester tester,
    int count, {
    bool animated = false,
    bool disableAnimations = false,
    bool screenReader = false,
  }) async {
    pack = StickerPack("Pack", "Author", "pack", [
      for (var i = 0; i < count; i++)
        Sticker((File("$packsDir/$i.webp")..createSync()).path.replaceAll("\\", "/"), ["x"], null),
    ], "1", animated);
    packs = [pack];
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
            accessibleNavigation: screenReader,
          ),
          child: child!,
        ),
        home: StickerPackPage(pack, () {}),
      ),
    );
    await tester.pumpAndSettle();
  }

  String name(String path) => path.split("/").last.replaceAll(".webp", "");
  String order() => pack.stickers.map((sticker) => name(sticker.source)).join(" ");
  String files() => (root.listSync().map((f) => name(f.path)).where((n) => int.tryParse(n) != null).toList()..sort()).join(" ");
  Finder sticker(int i) => find.byWidgetPredicate((w) => w is StickerThumbnail && name(w.file.path) == "$i");
  final add = find.byIcon(Icons.add_rounded);

  Future<void> menu(WidgetTester tester, String item) async {
    await tester.tap(find.byTooltip("More actions"));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
  }

  /// Lets the files be written and deleted. Must end each test that saves, as saves wait for
  /// the previous one, which can't finish in the zone of a test that is over.
  Future<void> work(WidgetTester tester) async {
    Future<void> step() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }

    var saved = false;
    await tester.runAsync(() async => savePacks(packs).then((_) => saved = true).ignore());
    for (var i = 0; i < 200 && !saved; i++) {
      await step();
    }
    expect(saved, isTrue);
    for (var i = 0; i < 10; i++) {
      await step();
    }
  }

  Future<void> delete(WidgetTester tester, List<int> stickers) async {
    await tester.longPress(sticker(stickers.first));
    await tester.pumpAndSettle();
    for (final i in stickers.skip(1)) {
      await tester.tap(sticker(i));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text("Delete"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets("the title counts the stickers, and a full pack takes no more", (tester) async {
    await open(tester, 11);
    expect(find.text("11 of 30 stickers"), findsOneWidget);
    expect(tester.getCenter(add).dx, lessThan(tester.getCenter(sticker(0)).dx));

    await tester.pumpWidget(const SizedBox());
    await open(tester, 30);
    expect(find.text("30 of 30 stickers · pack full"), findsOneWidget);
    expect(add, findsNothing);
  });

  testWidgets("an empty pack says what it can start with", (tester) async {
    await open(tester, 0);
    expect(find.text("No stickers"), findsOneWidget);
    expect(find.text("Start with a photo."), findsOneWidget);
    expect(find.text("Add sticker"), findsOneWidget);
    expect(find.text("Add to WhatsApp"), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await open(tester, 0, animated: true);
    expect(find.text("Start with a video or a GIF."), findsOneWidget);
  });

  testWidgets("the menu edits, reorders and deletes the pack", (tester) async {
    await open(tester, 1);
    await menu(tester, "Edit name and icon");
    expect(find.byType(EditPackDialog), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();

    // Nothing to reorder.
    await menu(tester, "Reorder stickers");
    expect(find.text("Done"), findsNothing);
    await tester.tapAt(const Offset(5, 700));
    await tester.pumpAndSettle();

    await menu(tester, "Delete pack");
    expect(find.byType(DeleteConfirmDialog), findsOneWidget);
    expect(packs, [pack]);
  });

  testWidgets("holding a sticker and dragging selects the ones on the way", (tester) async {
    await open(tester, 6);
    final gesture = await tester.startGesture(tester.getCenter(sticker(1)));
    await tester.pump(const Duration(seconds: 1));
    // Nothing moves below the finger.
    await gesture.moveBy(const Offset(3, 3));
    await tester.pump();
    expect(find.text("1 selected"), findsOneWidget);
    await gesture.moveTo(tester.getCenter(sticker(3)));
    await tester.pump();
    expect(find.text("3 selected"), findsOneWidget);
    expect(add, findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(add, findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(3));

    await tester.tap(find.text("Select all"));
    await tester.pumpAndSettle();
    expect(find.text("6 selected"), findsOneWidget);
    await tester.tap(find.text("Deselect all"));
    await tester.pumpAndSettle();
    expect(find.text("6 of 30 stickers"), findsOneWidget);
  });

  testWidgets("deleted stickers can be brought back to the same places", (tester) async {
    await open(tester, 6);
    pack.trayIcon = pack.stickers[3].source;
    await delete(tester, [3, 0, 5]);
    expect(order(), "1 2 4");
    expect(pack.trayIcon, isNull);
    expect(find.text("3 stickers deleted"), findsOneWidget);
    await work(tester);
    expect(files(), "0 1 2 3 4 5");

    await tester.tap(find.text("Undo"));
    await tester.pumpAndSettle();
    await work(tester);
    expect(order(), "0 1 2 3 4 5");
    expect(pack.trayIcon, pack.stickers[3].source);
    expect(files(), "0 1 2 3 4 5");
    expect(find.text("6 of 30 stickers"), findsOneWidget);
    expect(find.text("Undo"), findsNothing);
  });

  testWidgets("the time to undo runs out, then the files are deleted", (tester) async {
    await open(tester, 3);
    await delete(tester, [1]);
    double left() => tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).value!;
    final before = left();
    await tester.pump(const Duration(seconds: 3));
    expect(left(), closeTo(before - 0.5, 0.05));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect(order(), "0 2");
    expect(files(), "0 2");
  });

  testWidgets("deleting again gives up on what was deleted before", (tester) async {
    await open(tester, 4);
    await delete(tester, [0]);
    await delete(tester, [2]);
    await work(tester);
    expect(files(), "1 2 3");
    // The new one comes in once the previous one is gone.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text("Undo"));
    await tester.pumpAndSettle();
    expect(order(), "1 2 3");
    await work(tester);
  });

  testWidgets("without animations the time left does not move", (tester) async {
    await open(tester, 2, disableAnimations: true);
    await delete(tester, [0]);
    expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text("Undo"), findsNothing);
    await work(tester);
  });

  testWidgets("with a screen reader there is no hurry to undo", (tester) async {
    await open(tester, 2, screenReader: true);
    await delete(tester, [0]);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text("Undo"), findsOneWidget);
    expect(find.byIcon(Icons.undo_rounded), findsNothing);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect(files(), "1");
  });

  testWidgets("the arrows move the sticker that was tapped", (tester) async {
    await open(tester, 4);
    await menu(tester, "Reorder stickers");
    IconButton arrow(IconData icon) => tester.widget(find.widgetWithIcon(IconButton, icon));
    const back = Icons.chevron_left_rounded, forward = Icons.chevron_right_rounded;
    expect([arrow(back).onPressed, arrow(forward).onPressed], [null, null]);

    await tester.tap(sticker(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(back));
    await tester.pumpAndSettle();
    expect(order(), "1 0 2 3");
    expect(arrow(back).onPressed, isNull);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byIcon(forward));
      await tester.pumpAndSettle();
    }
    expect(order(), "0 2 3 1");
    expect(arrow(forward).onPressed, isNull);
    expect(pack.imageDataVersion, "5");

    await tester.tap(find.text("Done"));
    await tester.pumpAndSettle();
    expect(find.text("4 of 30 stickers"), findsOneWidget);
    await work(tester);
  });

  testWidgets("the arrows keep the sticker visible", (tester) async {
    await open(tester, 30);
    await menu(tester, "Reorder stickers");
    await tester.tap(sticker(2));
    await tester.pumpAndSettle();
    for (var i = 0; i < 27; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right_rounded));
      await tester.pumpAndSettle();
    }
    expect(pack.stickers.last.source, endsWith("/2.webp"));
    expect(sticker(2).hitTestable(), findsOneWidget);
    expect(find.text("Reorder").hitTestable(), findsOneWidget);
    await work(tester);
  });

  testWidgets("dragging a sticker makes room for it on the way, and saves once", (tester) async {
    await open(tester, 6);
    await menu(tester, "Reorder stickers");
    final first = tester.getCenter(sticker(0)), fifth = tester.getCenter(sticker(4)), second = tester.getCenter(sticker(1));
    final gesture = await tester.startGesture(first);
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(second);
    await tester.pump();
    expect(order(), "1 0 2 3 4 5");
    await gesture.moveTo(fifth);
    await tester.pump();
    expect(order(), "1 2 3 4 0 5");
    expect(pack.imageDataVersion, "1");
    await gesture.up();
    await tester.pumpAndSettle();
    expect(order(), "1 2 3 4 0 5");
    expect(pack.imageDataVersion, "2");
    await work(tester);
  });

  testWidgets("dragging to the edge scrolls a long pack", (tester) async {
    await open(tester, 30);
    await menu(tester, "Reorder stickers");
    final gesture = await tester.startGesture(tester.getCenter(sticker(0)));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 60; i++) {
      await gesture.moveTo(Offset(180 + i % 2, 700));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(pack.stickers.indexWhere((s) => s.source.endsWith("/0.webp")), greaterThan(24));
    expect(pack.imageDataVersion, "2");
    await work(tester);
  });

  testWidgets("going back leaves the selection or the reordering, not the pack", (tester) async {
    await open(tester, 3);
    await tester.longPress(sticker(0));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text("3 of 30 stickers"), findsOneWidget);

    await menu(tester, "Reorder stickers");
    // While dragging too.
    final gesture = await tester.startGesture(tester.getCenter(sticker(0)));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(tester.getCenter(sticker(1)));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text("3 of 30 stickers"), findsOneWidget);
    expect(order(), "1 0 2");
    expect(pack.imageDataVersion, "2");
    await work(tester);
  });

  testWidgets("deleting a sticker that is open can be undone too", (tester) async {
    await open(tester, 3);
    // The dialog loads it.
    File(pack.stickers[1].source).writeAsBytesSync(
      base64Decode("UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAwA0JaQAA3AA/vuUAAA="),
    );
    await tester.tap(sticker(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip("Delete sticker"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(StickerDialog), findsNothing);
    expect(order(), "0 2");
    await work(tester);
    expect(files(), "0 1 2");

    await tester.tap(find.text("Undo"));
    await tester.pumpAndSettle();
    expect(order(), "0 1 2");
    await work(tester);
  });

  testWidgets("opening a sticker gives up on undoing, as the editor would save over another one", (tester) async {
    await open(tester, 3);
    // The dialog loads it.
    File(pack.stickers[1].source).writeAsBytesSync(
      base64Decode("UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAwA0JaQAA3AA/vuUAAA="),
    );
    await delete(tester, [0]);
    await tester.tap(sticker(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(StickerDialog), findsOneWidget);
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect(files(), "1 2");
  });

  testWidgets("a deleted pack can be brought back after leaving its page", (tester) async {
    await open(tester, 3);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    navigator.push(MaterialPageRoute<void>(builder: (_) => StickerPackPage(pack, () {})));
    await tester.pumpAndSettle();
    // Its own message must not be taken for the one about the pack.
    await delete(tester, [0]);
    await menu(tester, "Delete pack");
    await tester.tap(find.descendant(of: find.byType(DeleteConfirmDialog), matching: find.text("Delete")));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(packs, isEmpty);
    expect(find.byType(StickerPackPage), findsNothing);
    expect(find.text("1 pack deleted"), findsOneWidget);
    await work(tester);

    await tester.tap(find.text("Undo"));
    await work(tester);
    await tester.pumpAndSettle();
    await work(tester);
    expect(packs, [pack]);
    expect(order(), "1 2");
  });

  testWidgets("leaving the pack gives up on undoing", (tester) async {
    await open(tester, 3);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pushReplacement(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    navigator.push(MaterialPageRoute<void>(builder: (_) => StickerPackPage(pack, () {})));
    await tester.pumpAndSettle();
    await delete(tester, [0]);
    expect(find.text("Undo"), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(StickerPackPage), findsNothing);
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect(files(), "1 2");
  });

  testWidgets("sharing something to the app gives up on undoing, as the pack could exceed its limit", (tester) async {
    final handler = _ShareHandler();
    ShareHandlerPlatform.instance = handler;
    await open(tester, 3);
    await tester.pumpWidget(const StickersApp());
    await tester.pumpAndSettle();
    navigatorKey.currentState!.pushNamed(StickerPackPage.routeName, arguments: pack);
    await tester.pumpAndSettle();
    await delete(tester, [0]);
    expect(find.text("Undo"), findsWidgets);
    handler.shared.add(SharedMedia());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect(files(), "1 2");
  });

  testWidgets("holding another sticker does not move them below the finger", (tester) async {
    await open(tester, 9);
    await tester.longPress(sticker(1));
    await tester.pumpAndSettle();
    final place = tester.getCenter(sticker(5));
    final gesture = await tester.startGesture(place);
    await tester.pump(const Duration(seconds: 1));
    await gesture.moveBy(const Offset(3, 3));
    await tester.pump();
    expect(tester.getCenter(sticker(5)), place);
    expect(find.text("2 selected"), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets("a sticker held still at the edge follows the scrolling", (tester) async {
    await open(tester, 30);
    await menu(tester, "Reorder stickers");
    final gesture = await tester.startGesture(tester.getCenter(sticker(0)));
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.moveTo(const Offset(180, 700));
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(pack.stickers.indexWhere((s) => s.source.endsWith("/0.webp")), greaterThan(24));
    expect(pack.imageDataVersion, "2");
    await work(tester);
  });
}

class _ShareHandler extends ShareHandlerPlatform {
  final shared = StreamController<SharedMedia>.broadcast();

  @override
  Future<SharedMedia?> getInitialSharedMedia() async => null;

  @override
  Stream<SharedMedia> get sharedMediaStream => shared.stream;
}
