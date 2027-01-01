import 'dart:convert';
import 'dart:io';
import 'dart:ui' show GestureSettings, PointerChange, PointerData, PointerDataPacket;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/create_pack_dialog.dart';
import 'package:stickers/src/dialogs/export_pack_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/widgets/empty_state.dart';
import 'package:stickers/src/widgets/sticker_pack_preview_card.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';

void main() {
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("packs_page_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
  });

  tearDown(() => root.deleteSync(recursive: true));

  StickerPack pack(String title, int count, {String? trayIcon}) => StickerPack(
    title,
    "Author",
    title,
    [
      for (var i = 0; i < count; i++) Sticker("$packsDir/$title/$i.webp", ["x"], null),
    ],
    "1",
    false,
    trayIcon: trayIcon,
  );

  Future<void> open(WidgetTester tester, {Size size = const Size(360, 800), Locale locale = const Locale("en")}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const StickerPacksPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The names of the files shown in the row of a pack, starting with its icon.
  List<String> shown(WidgetTester tester, String title) => [
    for (final thumbnail in tester.widgetList<StickerThumbnail>(
      find.descendant(
        of: find.ancestor(of: find.text(title), matching: find.byType(StickerPackPreviewCard)),
        matching: find.byType(StickerThumbnail),
      ),
    ))
      thumbnail.file.path.split("/").last,
  ];

  testWidgets("a row shows the icon of the pack, its number of stickers and three others", (tester) async {
    final tray = File("$packsDir/tray.png")..createSync();
    packs = [
      pack("Many", 12),
      pack("One", 1),
      pack("None", 0),
      pack("Icon", 5, trayIcon: tray.path.replaceAll("\\", "/")),
      pack("Missing icon", 2, trayIcon: "$packsDir/missing.png"),
    ];
    await open(tester);
    expect(shown(tester, "Many"), ["0.webp", "1.webp", "2.webp", "3.webp"]);
    expect(shown(tester, "One"), ["0.webp"]);
    expect(shown(tester, "None"), isEmpty);
    expect(shown(tester, "Icon"), ["tray.png", "0.webp", "1.webp", "2.webp"]);
    expect(shown(tester, "Missing icon"), ["0.webp", "1.webp"]);
    for (final count in ["12 stickers", "1 sticker", "No stickers"]) {
      expect(find.text(count), findsOneWidget);
    }
    expect(find.byType(BoredFace), findsOneWidget);
  });

  testWidgets("a narrow screen leaves the room to the name of the pack", (tester) async {
    packs = [pack("Many", 12)];
    await open(tester, size: const Size(320, 640));
    expect(shown(tester, "Many"), ["0.webp"]);
  });

  testWidgets("selecting packs replaces the actions, and leaving it brings them back", (tester) async {
    packs = [pack("First", 1), pack("Second", 1), pack("Third", 1)];
    await open(tester, locale: const Locale("pt"));
    final position = tester.getTopLeft(find.text("Second"));

    await tester.longPress(find.text("First"));
    await tester.pumpAndSettle();
    expect(find.text("1 selecionado"), findsOneWidget);
    expect(find.text("Criar pacote"), findsNothing);
    expect(tester.getTopLeft(find.text("Second")), position);

    await tester.tap(find.text("Selecionar tudo"));
    await tester.pumpAndSettle();
    expect(find.text("3 selecionados"), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(3));

    await tester.tap(find.text("Exportar"));
    await tester.pumpAndSettle();
    expect(tester.widget<ExportPackDialog>(find.byType(ExportPackDialog)).packCount, 3);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text("Desmarcar tudo"));
    await tester.pumpAndSettle();
    expect(find.text("Seus pacotes"), findsOneWidget);
    expect(find.text("Criar pacote"), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
  });

  testWidgets("holding a pack and dragging selects the ones on the way", (tester) async {
    packs = [pack("First", 1), pack("Second", 1), pack("Third", 1)];
    await open(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.text("First")));
    await tester.pump(const Duration(seconds: 1));
    await gesture.moveTo(tester.getCenter(find.text("Second")));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text("2 selected"), findsOneWidget);
  });

  testWidgets("packs can be dragged to another place, which is saved", (tester) async {
    packs = [pack("First", 1), pack("Second", 1), pack("Third", 1)];
    await open(tester);
    await tester.tap(find.byTooltip("Reorder packs"));
    await tester.pumpAndSettle();
    expect(find.text("Create Pack"), findsNothing);
    String order() => packs.map((pack) => pack.title).join(" ");
    final height = tester.getCenter(find.text("Second")).dy - tester.getCenter(find.text("First")).dy;

    Future<void> drag(Finder from, double rows, {Duration hold = Duration.zero}) async {
      final gesture = await tester.startGesture(tester.getCenter(from));
      await tester.pump(hold);
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(Offset(0, height * rows / 4));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await drag(find.byIcon(Icons.drag_handle_rounded).first, 1);
    expect(order(), "Second First Third");
    await drag(find.text("Third"), -2, hold: const Duration(seconds: 1));
    expect(order(), "Third Second First");

    // Files are only written outside of the fake time.
    String saved() {
      final file = File("$packsDir/packs.json");
      if (!file.existsSync()) return "";
      return (jsonDecode(file.readAsStringSync()) as List).map((pack) => pack["title"]).join(" ");
    }

    for (var i = 0; i < 100 && saved() != order(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(saved(), order());

    // Tapping a pack doesn't open it meanwhile.
    await tester.tap(find.text("First"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Done"));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
    expect(find.text("Create Pack"), findsOneWidget);
    expect(tester.getCenter(find.text("Third")).dy, lessThan(tester.getCenter(find.text("Second")).dy));
  });

  // The list waits for the finger to move by 21 pixels here. It used to scroll instead when it moved by just that much.
  testWidgets("dragging the handle of a pack never scrolls the list instead", (tester) async {
    packs = [pack("First", 1), pack("Second", 1)];
    await open(tester);
    const ratio = 2.625;
    tester.view
      ..devicePixelRatio = ratio
      ..physicalSize = const Size(1080, 2400)
      ..gestureSettings = const GestureSettings(physicalTouchSlop: 21);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("Reorder packs"));
    await tester.pumpAndSettle();
    final height = (tester.getCenter(find.text("Second")) - tester.getCenter(find.text("First"))).distance * ratio;

    // The same way as touches come from Android, in whole pixels, since rounding is what decides.
    Future<void> drag(double step) async {
      final start = tester.getCenter(find.byIcon(Icons.drag_handle_rounded).first) * ratio;
      var y = start.dy.roundToDouble();
      Future<void> send(PointerChange change, [double delta = 0]) async {
        y += delta;
        tester.platformDispatcher.onPointerDataPacket!(
          PointerDataPacket(
            data: [
              PointerData(
                viewId: tester.view.viewId,
                change: change,
                buttons: change == PointerChange.down || change == PointerChange.move ? 1 : 0,
                physicalX: start.dx.roundToDouble(),
                physicalY: y,
                physicalDeltaY: delta,
              ),
            ],
          ),
        );
        await tester.pump(const Duration(milliseconds: 8));
      }

      await send(PointerChange.add);
      await send(PointerChange.down);
      for (var moved = 0.0; moved < height; moved += step) {
        await send(PointerChange.move, step);
      }
      await send(PointerChange.up);
      await send(PointerChange.remove);
      await tester.pumpAndSettle();
    }

    await drag(7);
    expect(packs.first.title, "Second");
    await drag(3);
    expect(packs.first.title, "First");
  });

  testWidgets("going back leaves the reordering, which needs more than one pack", (tester) async {
    packs = [pack("First", 1)];
    await open(tester);
    expect(find.byTooltip("Reorder packs"), findsNothing);
    packs.add(pack("Second", 1));
    homeState!.update();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip("Reorder packs"));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.drag_handle_rounded), findsNothing);
    expect(find.text("Your packs"), findsOneWidget);
  });

  testWidgets("without packs, a pack can be created or imported", (tester) async {
    packs = [];
    await open(tester);
    expect(find.text("No packs yet"), findsOneWidget);
    expect(find.byTooltip("Import"), findsOneWidget);
    await tester.tap(find.text("Create Pack"));
    await tester.pumpAndSettle();
    expect(find.byType(CreatePackDialog), findsOneWidget);
  });
}
