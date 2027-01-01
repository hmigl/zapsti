import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_editor/image_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/accent_color_dialog.dart';
import 'package:stickers/src/dialogs/confirm_leave_dialog.dart';
import 'package:stickers/src/dialogs/create_pack_dialog.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/edit_pack_dialog.dart';
import 'package:stickers/src/dialogs/edit_quickmode_defaults_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/export_pack_dialog.dart';
import 'package:stickers/src/dialogs/export_sticker_dialog.dart';
import 'package:stickers/src/dialogs/link_dialog.dart';
import 'package:stickers/src/dialogs/select_pack_dialog.dart';
import 'package:stickers/src/dialogs/sticker_dialog.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/fonts_manager_page.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';
import 'package:stickers/src/widgets/text_layer.dart';

/// Nothing must overflow on a small screen, also with a keyboard, which most layouts found by fuzz/run.dart did.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUpAll(() async {
    // The font of tests is much wider than any other.
    final flutter = Platform.environment["FLUTTER_ROOT"]!;
    final font = File("$flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf").readAsBytesSync();
    final loader = FontLoader("Roboto")..addFont(Future.value(ByteData.sublistView(font)));
    await loader.load();
    final geist = File("assets/fonts/Geist.ttf").readAsBytesSync();
    await (FontLoader(Palette.fontFamily)..addFont(Future.value(ByteData.sublistView(geist)))).load();

    final fonts = Directory.systemTemp.createTempSync("small_screens_test_fonts");
    addTearDown(() => fonts.deleteSync(recursive: true));
    dataDir = fonts.path.replaceAll("\\", "/");
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.fluttercandies/image_editor"),
      (call) async => File(call.arguments["path"] as String).uri.pathSegments.last.replaceAll(".ttf", ""),
    );
    await FontsRegistry.init();
    await FontsRegistry.save();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("small_screens_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path.replaceAll("\\", "/");
    packs = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  final longText = List.filled(60, "a very long name").join(" ");
  StickerPack pack() => StickerPack(
    longText,
    longText,
    "pack",
    [
      Sticker("$packsDir/0.webp", ["x"], null),
    ],
    "1",
    false,
  );

  final widgets = <String, Widget Function()>{
    "AccentColorDialog": () => const AccentColorDialog(),
    "ConfirmLeaveDialog": () => const ConfirmLeaveDialog(),
    "CreatePackDialog": () => CreatePackDialog(packs),
    "DeleteConfirmDialog": () => DeleteConfirmDialog(longText),
    "EditPackDialog": () => EditPackDialog(pack()),
    "TrayIconMethodSelector": () => TrayIconMethodSelector(pack: pack()),
    "EditQuickmodeDefaultsDialog": () => EditQuickmodeDefaultsDialog(),
    "ErrorDialog": () => ErrorDialog(title: longText, message: longText),
    "ExportPackDialog": () => const ExportPackDialog(),
    "ExportStickerDialog": () => const ExportStickerDialog(),
    "LinkDialog": () => const LinkDialog(),
    "SelectPackDialog": () {
      packs = [for (var i = 0; i < 20; i++) pack()];
      return SelectPackDialog(source: packs.first, count: 1);
    },
    "StickerDialog": () => StickerDialog(pack(), 0),
    "EditFontDialog": () => EditFontDialog(FontsRegistryEntry(longText, FontType.custom)),
    "GoogleFontsConfirmationDialog": () => const GoogleFontsConfirmationDialog(),
    "StickerPacksPage": () => const StickerPacksPage(),
    "StickerPackPage": () => StickerPackPage(pack(), () {}),
    "TextLayer": () => Center(
      child: SizedBox.square(
        dimension: 250,
        child: TextLayer(
          EditorText(
            text: longText,
            transform: Matrix4.identity(),
            fontSize: 40,
            textColor: Colors.white,
            fontName: "Roboto",
            outlineColor: Colors.black,
            outlineWidth: 2,
            background: Colors.red,
          ),
          rbKey: GlobalKey(),
          openNextFrame: false,
        ),
      ),
    ),
  };

  for (final MapEntry(key: name, value: create) in widgets.entries) {
    testWidgets("$name fits", (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (size, keyboard) in const [(Size(320, 640), 280.0), (Size(640, 320), 200.0)]) {
        for (final inset in [0.0, keyboard]) {
          for (final locale in AppLocalizations.supportedLocales) {
            tester.view.physicalSize = size;
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.pumpWidget(
              MaterialApp(
                key: UniqueKey(),
                theme: buildTheme(Brightness.light),
                locale: locale,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Material(child: create()),
              ),
            );
            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeException(), isNull, reason: "$size, $locale, keyboard of $inset");
          }
        }
      }
    });
  }

  testWidgets("the packs fit with large text, also while selecting and reordering", (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final size in const [Size(320, 640), Size(640, 320)]) {
      for (final locale in AppLocalizations.supportedLocales) {
        tester.view.physicalSize = size;
        for (final list in [<StickerPack>[], [pack()]]) {
          packs = list;
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: buildTheme(Brightness.light),
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const StickerPacksPage(),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: "$size, $locale, ${list.length} packs");
        }
        await tester.longPress(find.text(longText));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(tester.takeException(), isNull, reason: "$size, $locale, selecting");

        await tester.binding.handlePopRoute();
        packs.add(pack());
        homeState!.update();
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.swap_vert_rounded));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.drag_handle_rounded), findsWidgets);
        expect(tester.takeException(), isNull, reason: "$size, $locale, reordering");
      }
    }
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets("a pack fits with text at $scale, also while selecting, reordering and undoing", (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final size in const [Size(320, 640), Size(640, 320)]) {
        for (final locale in AppLocalizations.supportedLocales) {
          tester.view.physicalSize = size;
          final full = pack();
          full.stickers = [
            for (var i = 0; i < 30; i++) Sticker("$packsDir/$i.webp", ["x"], null),
          ];
          Future<void> check(String state) async {
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: "$size, $locale, $state");
          }

          for (final shown in [pack()..stickers.clear(), full]) {
            await tester.pumpWidget(
              MaterialApp(
                key: UniqueKey(),
                theme: buildTheme(Brightness.light),
                locale: locale,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: StickerPackPage(shown, () {}),
              ),
            );
            await check("${shown.stickers.length} stickers");
          }
          await tester.tap(find.byIcon(Icons.more_vert_rounded));
          await check("menu");
          await tester.tap(find.byType(PopupMenuItem<VoidCallback>).at(1));
          await check("reordering");
          await tester.tap(find.byType(FilledButton));
          await check("reordered");
          await tester.longPress(find.byType(StickerThumbnail).first);
          await check("selecting");
          expect(find.byIcon(Icons.check_rounded), findsOneWidget);
          await tester.tap(find.byType(FilledButton).last);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.byType(SnackBar), findsOneWidget);
          expect(tester.takeException(), isNull, reason: "$size, $locale, undoing");
        }
      }
    });
  }

  testWidgets("a text layer stays at the same place when it fits", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox.square(
            dimension: 250,
            child: TextLayer(
              EditorText(
                text: "abc",
                transform: Matrix4.identity(),
                fontSize: 40,
                textColor: Colors.white,
                fontName: "FlutterTest",
                outlineColor: Colors.black,
                outlineWidth: 2,
                background: Colors.transparent,
              ),
              rbKey: GlobalKey(),
              openNextFrame: false,
            ),
          ),
        ),
      ),
    );
    expect(tester.getCenter(find.text("abc").first), tester.getCenter(find.byType(TextLayer)));
    expect(tester.getSize(find.text("abc").first), const Size(120, 40));
  });
}
