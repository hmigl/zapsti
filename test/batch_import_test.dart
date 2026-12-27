import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// ignore: depend_on_referenced_packages
import 'package:image_editor_common/image_editor_common.dart';
import 'package:share_handler/share_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/src/app.dart';
import 'package:stickers/src/data/batch_import.dart';
import 'package:stickers/src/dialogs/error_dialog.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;

  /// The areas of images that were cropped, like the native side receives them.
  late List<Rect> crops;

  /// The names of the packs that were sent to WhatsApp.
  late List<String> sent;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("batch_import_test").absolute;
    final path = root.path.replaceAll("\\", "/");
    dataDir = path;
    packsDir = "$path/packs";
    cacheDir = "$path/cache";
    previewsDir = "$cacheDir/previews";
    mediaCacheDir = "$cacheDir/media";
    tempDir = "$path/temp";
    for (final dir in [packsDir, previewsDir, mediaCacheDir, tempDir]) {
      Directory(dir).createSync(recursive: true);
    }
    packs = [];
    crops = [];
    sent = [];
    ImageEditorCommon.registerWith();
    messenger.setMockMethodCallHandler(const MethodChannel('de.loicezt.stickers/methods'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('com.fluttercandies/image_editor'), (call) async {
      if (call.method == 'fileToMemory') {
        final options = call.arguments['options'] as List;
        // The tray icon is only scaled.
        for (final option in options.where((option) => option['type'] == 'clip')) {
          final clip = option['value'] as Map;
          crops.add(
            Rect.fromLTWH(
              (clip['x'] as num).toDouble(),
              (clip['y'] as num).toDouble(),
              (clip['width'] as num).toDouble(),
              (clip['height'] as num).toDouble(),
            ),
          );
        }
      }
      return _sticker;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('whatsapp_stickers_plus'), (call) async {
      if (call.method == 'sendToWhatsApp') sent.add(call.arguments['name'] as String);
      return null;
    });
  });

  tearDown(() => root.deleteSync(recursive: true));

  File photo({int orientation = 1, int width = 80, int height = 60}) {
    final image = img.Image(width: width, height: height)..exif.imageIfd.orientation = orientation;
    return File("$tempDir/photo$orientation.jpg")..writeAsBytesSync(img.encodeJpg(image));
  }

  test("the whole photo is used, whatever its orientation", () async {
    for (var orientation = 1; orientation <= 8; orientation++) {
      final file = photo(orientation: orientation);
      await prepareUncroppedSticker(file.path);
      final image = await decodeImageFromList(file.readAsBytesSync());
      expect(crops.last, Offset.zero & Size(image.width.toDouble(), image.height.toDouble()));
      expect(crops.last.size, orientation < 5 ? const Size(80, 60) : const Size(60, 80));
      image.dispose();
    }
  });

  testWidgets("photos shared in quick mode are not decoded to find out their size", (tester) async {
    Future<void> waitFor(bool Function() isDone) async {
      for (var i = 0; i < 500 && !isDone(); i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(isDone(), isTrue);
    }

    final handler = _ShareHandler();
    ShareHandlerPlatform.instance = handler;
    settings.quickMode.value = true;
    await tester.pumpWidget(const StickersApp());
    await waitFor(() => handler.shared.hasListener && find.byType(StickerPacksPage).evaluate().isNotEmpty);

    // Only has the header, so decoding it fails.
    final file = photo(width: 4000, height: 3000);
    final bytes = file.readAsBytesSync();
    file.writeAsBytesSync(bytes.sublist(0, 700));
    await tester.runAsync(() => expectLater(decodeImageFromList(file.readAsBytesSync()), throwsA(anything)));

    handler.shared.add(
      SharedMedia(
        attachments: [SharedAttachment(path: file.path.replaceAll("\\", "/"), type: SharedAttachmentType.image)],
      ),
    );
    // The last step. It checks the pack first, and shows an error if WhatsApp wouldn't accept it.
    await waitFor(() => sent.isNotEmpty || find.byType(ErrorDialog).evaluate().isNotEmpty);
    expect(find.byType(ErrorDialog), findsNothing);
    expect(crops, [const Rect.fromLTWH(0, 0, 4000, 3000)]);
    expect(packs.single.stickers, hasLength(1));
    expect(sent, [packs.single.title]);
    expect(file.existsSync(), isFalse);
  });
}

/// An empty sticker, which WhatsApp would accept.
final _sticker = base64Decode('UklGRiwAAABXRUJQVlA4TB8AAAAv/8F/EAcQEREQCCT7e89QRP8z/vOf//znP//5z/8BAA==');

class _ShareHandler extends ShareHandlerPlatform {
  final shared = StreamController<SharedMedia>.broadcast();

  @override
  Future<SharedMedia?> getInitialSharedMedia() async => null;

  @override
  Stream<SharedMedia> get sharedMediaStream => shared.stream;
}
