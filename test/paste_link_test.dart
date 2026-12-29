import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/dialogs/link_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/sticker_pack_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel("de.loicezt.stickers/links");
  late Directory root;
  late StickerPack pack;
  late List<MethodCall> calls;
  late List<RouteSettings> opened;

  /// What the downloader answers, given the directory for the video.
  late FutureOr<Object?> Function(String directory) download;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("paste_link_test");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path;
    tempDir = "${root.path}/temp";
    calls = [];
    opened = [];
    download = (directory) => (File("$directory/video.mp4")..createSync(recursive: true)).path;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == "download" ? await download((call.arguments as Map)["directory"]) : null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    root.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Opens the dialog from an animated pack, with [clipboard] copied.
  Future<void> open(WidgetTester tester, {String? clipboard}) async {
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == "Clipboard.getData" && clipboard != null ? {"text": clipboard} : null,
    );
    pack = StickerPack("Pack", "Author", "pack", [], "1", true);
    packs = [StickerPack("Other", "Author", "other", [], "1", true), pack];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: StickerPackPage(pack, () {}),
        onGenerateRoute: (route) {
          opened.add(route);
          return MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text("Trim")));
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("Add sticker"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Paste link"));
    await tester.pumpAndSettle();
    expect(find.byType(LinkDialog), findsOneWidget);
  }

  String field(WidgetTester tester) => tester.widget<EditableText>(find.byType(EditableText)).controller.text;

  testWidgets("the copied link is downloaded and trimmed for the pack it was started from", (tester) async {
    await open(tester, clipboard: "Look: https://x.com/a/status/1.");
    expect(field(tester), "https://x.com/a/status/1");
    await tester.tap(find.text("Download"));
    await settle(tester);

    expect((calls.single.arguments as Map)["url"], "https://x.com/a/status/1");
    expect(opened.single.name, "/crop_video");
    final args = opened.single.arguments as EditArguments;
    expect(args.pack, same(pack));
    expect(args.index, 0);
    expect(File(args.mediaPath!).existsSync(), isTrue);

    // The video isn't needed after the trim screen, and another sticker can be added.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    expect(File(args.mediaPath!).existsSync(), isFalse);
    await tester.tap(find.text("Add sticker"));
    await tester.pumpAndSettle();
    expect(find.text("Paste link"), findsOneWidget);
  });

  testWidgets("text that isn't a link can't be submitted", (tester) async {
    await open(tester, clipboard: "not a link");
    expect(field(tester), isEmpty);
    for (final text in ["", "hello", "https://", "https://...", "ftp://x.com/a"]) {
      await tester.enterText(find.byType(EditableText), text);
      await tester.tap(find.text("Download"));
      await tester.pumpAndSettle();
      expect(find.byType(LinkDialog), findsOneWidget, reason: text);
      expect(find.text("Enter a link that starts with https://"), findsOneWidget, reason: text);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(find.byType(LinkDialog), findsOneWidget, reason: text);
    }
    expect(calls, isEmpty);

    await tester.enterText(find.byType(EditableText), "https://youtu.be/a");
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await settle(tester);
    expect((calls.single.arguments as Map)["url"], "https://youtu.be/a");
    expect(opened, hasLength(1));
  });

  testWidgets("the download can be cancelled", (tester) async {
    download = (_) => Completer<Object?>().future;
    await open(tester, clipboard: "https://x.com/a/status/1");
    await tester.tap(find.text("Download"));
    await settle(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await settle(tester);
    expect(calls.map((call) => call.method), ["download", "cancel"]);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(ErrorDialog), findsNothing);
    expect(opened, isEmpty);
  });

  testWidgets("the pack can't be left or used once the download starts", (tester) async {
    download = (_) => Completer<Object?>().future;
    await open(tester, clipboard: "https://x.com/a/status/1");
    await tester.tap(find.text("Download"));
    // A single frame, as the user can be fast.
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.tap(find.text("Add sticker"), warnIfMissed: false);
    await settle(tester);
    expect(find.byType(StickerPackPage), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text("Paste link"), findsNothing);
    await tester.tap(find.text("Cancel"));
    await settle(tester);
  });

  testWidgets("failures are explained", (tester) async {
    download = (_) => throw PlatformException(code: "NO_VIDEO");
    await open(tester, clipboard: "https://example.com/a");
    await tester.tap(find.text("Download"));
    await settle(tester);
    expect(find.text("There is no video in this link."), findsOneWidget);
    expect(opened, isEmpty);
  });
}
