import 'dart:io';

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
