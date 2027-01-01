import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/delete_confirm_dialog.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("undo_delete_packs_test").absolute;
    dataDir = tempDir = mediaCacheDir = root.path.replaceAll("\\", "/");
    packsDir = "$dataDir/packs";
    previewsDir = "$dataDir/previews";
    Directory(packsDir).createSync();
    packs = [];
  });

  tearDown(() => root.deleteSync(recursive: true));

  StickerPack pack(String id) {
    final file = File("$packsDir/$id/0.webp")..createSync(recursive: true);
    return StickerPack(id, "a", id, [Sticker(file.path.replaceAll("\\", "/"), ["x"], null)], "1", false);
  }

  String titles() => packs.map((pack) => pack.title).join(" ");
  String saved() =>
      (jsonDecode(File("$packsDir/packs.json").readAsStringSync()) as List).map((pack) => pack["title"]).join(" ");
  int directories() => Directory(packsDir).listSync().whereType<Directory>().length;

  test("deleted packs are brought back to the same places", () async {
    packs = [for (final id in ["a", "b", "c", "d"]) pack(id)];
    final trashed = await trashPacks([packs[2], packs[0]]);
    expect([titles(), saved()], ["b d", "b d"]);
    expect(Directory("$packsDir/a").existsSync(), isFalse);

    for (final entry in trashed) {
      await entry.restore();
    }
    expect([titles(), saved()], ["a b c d", "a b c d"]);
    expect(packs.every((pack) => File(pack.stickers.single.source).existsSync()), isTrue);
    expect(directories(), 4);
  });

  test("the files of packs that aren't brought back are deleted", () async {
    packs = [pack("a"), pack("b")];
    await deletePack(packs.first);
    expect([titles(), saved()], ["b", "b"]);
    expect(directories(), 1);
  });

  test("deleting many packs goes through the previews once", () async {
    packs = [for (final id in ["a", "b", "c", "d"]) pack(id)];
    for (final pack in packs) {
      File("$previewsDir/${pack.id}/0.webp").createSync(recursive: true);
    }
    final trashed = await trashPacks(packs.take(3).toList());
    final overrides = _CountPreviewListings();
    await IOOverrides.runWithIOOverrides(() => TrashedPack.deleteAll(trashed), overrides);
    expect(overrides.count, 1);
    expect(directories(), 1);
    expect(Directory(previewsDir).listSync().map((entry) => entry.path), ["$previewsDir/d"]);
  });

  test("a pack imported meanwhile doesn't take the place of a deleted one", () async {
    messenger.setMockMethodCallHandler(const MethodChannel('de.loicezt.stickers/methods'), (_) async => false);
    packs = [pack("a")];
    final exported = jsonEncode(packs.single.toJson()..["stickers"] = [
      {"source": "0.webp", "emojis": ["x"]},
    ]);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter_archive'), (call) async {
      final target = call.arguments["destinationDir"];
      File("$target/pack.json").writeAsStringSync(exported);
      File("$target/0.webp").writeAsStringSync("new");
      return null;
    });
    final [trashed] = await trashPacks(packs.toList());
    await importPack(File("$tempDir/a.zip"));
    await trashed.restore();
    expect(packs, hasLength(2));
    expect(packs[0].id, isNot(packs[1].id));
    expect(packs.every((pack) => File(pack.stickers.single.source).existsSync()), isTrue);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const StickerPacksPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Files need real time.
  Future<void> work(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  // Saves wait for the previous one, which can't finish in the zone of a test that is over. So widget tests end with one
  // outside of it.
  Future<void> endSaves(WidgetTester tester) => tester.runAsync(() => savePacks(packs));

  Future<void> deletePacks(WidgetTester tester, List<String> names) async {
    await tester.longPress(find.text(names.first));
    await tester.pumpAndSettle();
    for (final name in names.skip(1)) {
      await tester.tap(find.text(name));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text("Delete"));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(DeleteConfirmDialog), matching: find.text("Delete")));
    await work(tester);
  }

  testWidgets("deleting selected packs can be undone, until the time runs out", (tester) async {
    packs = [pack("a"), pack("b"), pack("c")];
    await open(tester);

    Future<void> delete() async {
      await deletePacks(tester, ["a", "c"]);
      expect(find.text("2 packs deleted"), findsOneWidget);
      expect(titles(), "b");
      expect(find.text("a"), findsNothing);
      expect(directories(), 3);
    }

    await delete();
    await tester.tap(find.text("Undo"));
    await work(tester);
    expect([titles(), saved()], ["a b c", "a b c"]);
    expect(find.text("a"), findsOneWidget);
    expect(directories(), 3);

    await delete();
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect([titles(), saved()], ["b", "b"]);
    expect(directories(), 1);
    await endSaves(tester);
  });

  testWidgets("leaving the app deletes the packs for good, also from WhatsApp", (tester) async {
    const channel = MethodChannel("whatsapp_stickers_plus");
    final removed = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == "removeStickerPack") removed.add(call.arguments["identifier"]);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    packs = [pack("a"), pack("b")];
    await open(tester);
    await deletePacks(tester, ["a"]);
    expect(find.text("1 pack deleted"), findsOneWidget);
    expect(removed, isEmpty);

    // Nothing is drawn anymore, so no animation ends.
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.idle();
    }
    expect(removed, ["a"]);
    expect(directories(), 1);

    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(find.text("Undo"), findsNothing);
    await work(tester);
    expect([titles(), saved()], ["b", "b"]);
    await endSaves(tester);
  });

  testWidgets("packs come back with an error if deleting them can't be saved", (tester) async {
    packs = [pack("a"), pack("b")];
    await open(tester);
    // Can't be written to.
    final blocked = Directory("$packsDir/packs.json.tmp")..createSync();
    await deletePacks(tester, ["a"]);
    await tester.pumpAndSettle();
    expect(titles(), "a b");
    expect(find.text("a"), findsOneWidget);
    expect(find.byType(ErrorDialog), findsOneWidget);
    expect(find.text("Undo"), findsNothing);
    expect(File(packs.first.stickers.single.source).existsSync(), isTrue);
    blocked.deleteSync();
    await endSaves(tester);
  });

  testWidgets("undoing brings back the other packs if one fails", (tester) async {
    packs = [pack("a"), pack("b"), pack("c")];
    await open(tester);
    await deletePacks(tester, ["a", "c"]);
    // Something else took the place of its files.
    File("$packsDir/a/other").createSync(recursive: true);
    await tester.tap(find.text("Undo"));
    await work(tester);
    await tester.pumpAndSettle();
    expect(titles(), "b c");
    expect(find.text("c"), findsOneWidget);
    expect(find.byType(ErrorDialog), findsOneWidget);
    await endSaves(tester);
  });
}

/// Counts how often the directory of the previews is opened.
base class _CountPreviewListings extends IOOverrides {
  var count = 0;

  @override
  Directory createDirectory(String path) {
    if (path == previewsDir) count++;
    return super.createDirectory(path);
  }
}
