import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image_editor_common/image_editor_common.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker_render.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const limit = 100 * 1024;

  /// The qualities that were tried.
  late List<int> tried;
  setUp(() => tried = []);

  /// Stands for an image that takes [sizeAt] bytes with a quality. The first byte of the result is the quality.
  Future<Uint8List> Function(int quality) encoder(int Function(int quality) sizeAt) => (quality) async {
    tried.add(quality);
    return Uint8List(sizeAt(quality))..[0] = quality;
  };

  test("an image that fits with the best quality is encoded once", () async {
    expect((await encodeToFit(encoder((_) => limit)))[0], 100);
    expect(tried, [100]);
  });

  test("other images get the best quality that fits, or one that nearly fills the limit", () async {
    for (var best = 1; best < 100; best++) {
      for (final growth in [200, 2000]) {
        tried = [];
        // Exactly the limit with the best one.
        int size(int quality) => (limit + (quality - best) * growth).clamp(1, 10 * limit);
        final data = await encodeToFit(encoder(size));
        final reason = "$best, $growth, tried $tried";
        expect(data.lengthInBytes, lessThanOrEqualTo(limit), reason: reason);
        expect(data[0] == best || data.lengthInBytes >= limit * .9, isTrue, reason: reason);
        expect(tried.length, lessThanOrEqualTo(9), reason: reason);
        expect(tried.toSet(), hasLength(tried.length), reason: reason);
      }
    }
  });

  test("an image that never fits gets the lowest quality", () async {
    expect((await encodeToFit(encoder((quality) => limit + quality)))[0], 1);
  });

  test("stickers from the editor and cropped photos both start with the best quality", () async {
    messenger.setMockMethodCallHandler(const MethodChannel('de.loicezt.stickers/methods'), (call) async {
      tried.add((call.arguments['config']['quality'] as double).round());
      return Uint8List(1);
    });
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xFF00FF00), ui.BlendMode.src);
    final image = await recorder.endRecording().toImage(8, 8);
    await encodeStaticSticker(image);
    image.dispose();
    expect(tried, [100]);

    tried = [];
    ImageEditorCommon.registerWith();
    messenger.setMockMethodCallHandler(const MethodChannel('com.fluttercandies/image_editor'), (call) async {
      if (call.method != 'mergeToMemory') return Uint8List(1);
      final quality = call.arguments['option']['fmt']['quality'] as int;
      tried.add(quality);
      return Uint8List(quality > 93 ? limit + 1 : limit);
    });
    final data = await cropStickerFile(const Rect.fromLTWH(0, 0, 80, 60), File("photo.jpg").path, 0);
    expect(data, hasLength(limit));
    expect(tried, [100, 90]);
  });
}
