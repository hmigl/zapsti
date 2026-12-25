import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_handler/share_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/app.dart';
import 'package:stickers/src/data/link_download.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/select_pack_page.dart';
import 'package:stickers/src/settings/settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel("de.loicezt.stickers/links");
  late Directory root;
  late _ShareHandler handler;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("link_download_test").absolute;
    final path = root.path.replaceAll("\\", "/");
    dataDir = path;
    packsDir = "$path/packs";
    cacheDir = "$path/cache";
    previewsDir = "$cacheDir/previews";
    mediaCacheDir = "$cacheDir/media";
    tempDir = "$path/temp";
    packs = [];
    ShareHandlerPlatform.instance = handler = _ShareHandler();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    root.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  test("links are found in what apps share", () {
    expect(findLink("https://youtube.com/shorts/a-B_1?si=x"), "https://youtube.com/shorts/a-B_1?si=x");
    expect(findLink("Veja isso: https://x.com/a/status/1."), "https://x.com/a/status/1");
    expect(findLink("Título\nhttps://www.instagram.com/reel/abc/?igsh=1\n"), "https://www.instagram.com/reel/abc/?igsh=1");
    expect(findLink("sem link"), isNull);
    expect(findLink(null), isNull);
  });

  testWidgets("a pack is chosen once the video is downloaded, also when the app is opened with the link", (tester) async {
    final links = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      links.add(args["url"]);
      return "${args["directory"]}/video.mp4";
    });
    handler.initial = SharedMedia(content: "https://x.com/a/status/1");
    await tester.pumpWidget(const StickersApp());
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(SelectPackPage), findsOneWidget);

    handler.shared.add(SharedMedia(content: "https://x.com/a/status/2"));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(SelectPackPage), findsOneWidget);
    expect(links, ["https://x.com/a/status/1", "https://x.com/a/status/2"]);
  });

  testWidgets("failures are explained", (tester) async {
    messenger.setMockMethodCallHandler(channel, (_) async => throw PlatformException(code: "LOGIN"));
    await tester.pumpWidget(const StickersApp());
    await settle(tester);
    handler.shared.add(SharedMedia(content: "https://www.instagram.com/reel/a"));
    await settle(tester);
    expect(find.byType(ErrorDialog), findsOneWidget);
    expect(find.byType(SelectPackPage), findsNothing);
  });

  testWidgets("a download can be cancelled", (tester) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      return call.method == "download" ? Completer<Object?>().future : null;
    });
    await tester.pumpWidget(const StickersApp());
    await settle(tester);
    handler.shared.add(SharedMedia(content: "https://x.com/a/status/1"));
    await settle(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byType(TextButton).last);
    await settle(tester);
    expect(calls, ["download", "cancel"]);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(ErrorDialog), findsNothing);
  });

  testWidgets("sharing something else cancels the download", (tester) async {
    final calls = <String>[];
    final download = Completer<Object?>();
    late String directory;
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      if (call.method != "download") return null;
      directory = (call.arguments as Map)["directory"];
      return download.future;
    });
    await tester.pumpWidget(const StickersApp());
    await settle(tester);
    handler.shared.add(SharedMedia(content: "https://x.com/a/status/1"));
    await settle(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    handler.shared.add(SharedMedia(content: "sem link"));
    await settle(tester);
    expect(calls, ["download", "cancel"]);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // Even if it was too late to stop it.
    download.complete("$directory/video.mp4");
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(SelectPackPage), findsNothing);
    expect(find.byType(ErrorDialog), findsNothing);
  });
}

class _ShareHandler extends ShareHandlerPlatform {
  SharedMedia? initial;
  final shared = StreamController<SharedMedia>.broadcast();

  @override
  Future<SharedMedia?> getInitialSharedMedia() async => initial;

  @override
  Stream<SharedMedia> get sharedMediaStream => shared.stream;
}
