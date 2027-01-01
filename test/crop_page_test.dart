import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// ignore: depend_on_referenced_packages
import 'package:image_editor_common/image_editor_common.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/settings/settings.dart';
import 'package:stickers/src/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;

  /// The areas of images that were cropped, like the native side receives them.
  late List<Rect> crops;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    root = Directory.systemTemp.createTempSync("crop_page_test").absolute;
    mediaCacheDir = root.path;
    crops = [];
    ImageEditorCommon.registerWith();
    messenger.setMockMethodCallHandler(const MethodChannel('com.fluttercandies/image_editor'), (call) async {
      if (call.method == 'fileToMemory') {
        for (final option in call.arguments['options'] as List) {
          if (option['type'] != 'clip') continue;
          final clip = option['value'] as Map;
          double read(String key) => (clip[key] as num).toDouble();
          crops.add(Rect.fromLTWH(read('x'), read('y'), read('width'), read('height')));
        }
      }
      return _sticker;
    });
  });

  tearDown(() => root.deleteSync(recursive: true));

  /// Opens a photo and crops it without changing anything. Returns the size of the image shown.
  Future<Size> crop(WidgetTester tester, {required int width, required int height, int orientation = 1}) async {
    final image = img.Image(width: width, height: height)..exif.imageIfd.orientation = orientation;
    final file = File("${root.path}/photo.jpg")..writeAsBytesSync(img.encodeJpg(image));

    Future<void> waitFor(bool Function() isDone) async {
      for (var i = 0; i < 500 && !isDone(); i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(isDone(), isTrue);
    }

    var isEditing = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CropPage(pack: StickerPack("Test", "Me", "test", [], "0", false), index: 0, imagePath: file.path),
        routes: {
          "/edit": (_) {
            isEditing = true;
            return const SizedBox();
          },
        },
      ),
    );
    final shown = find.byWidgetPredicate((widget) => widget is RawImage && widget.image != null);
    await waitFor(() => shown.evaluate().isNotEmpty);
    final preview = tester.widget<RawImage>(shown).image!;
    final size = Size(preview.width.toDouble(), preview.height.toDouble());
    await tester.tap(find.byType(FilledButton));
    await waitFor(() => isEditing);
    return size;
  }

  testWidgets("a large photo is shown smaller, but cropped at its full size", (tester) async {
    expect(await crop(tester, width: 4096, height: 3072), const Size(2048, 1536));
    expect(crops, [const Rect.fromLTWH(0, 0, 4096, 3072)]);
  });

  testWidgets("a large photo that is stored sideways is cropped like it's shown", (tester) async {
    expect(await crop(tester, width: 4096, height: 3072, orientation: 6), const Size(1536, 2048));
    expect(crops, [const Rect.fromLTWH(0, 0, 3072, 4096)]);
  });

  testWidgets("a long screenshot stays wide enough to read", (tester) async {
    final shown = await crop(tester, width: 1080, height: 12000);
    expect(shown, const Size(532, 5912));
    expect(crops, [const Rect.fromLTWH(0, 0, 1080, 12000)]);
  });

  testWidgets("a small photo is shown as it is", (tester) async {
    expect(await crop(tester, width: 80, height: 60), const Size(80, 60));
    expect(crops, [const Rect.fromLTWH(0, 0, 80, 60)]);
  });
}

final _sticker = base64Decode('UklGRiwAAABXRUJQVlA4TB8AAAAv/8F/EAcQEREQCCT7e89QRP8z/vOf//znP//5z/8BAA==');
