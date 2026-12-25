import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stickers/bench/bench.dart';
import 'package:stickers/src/fonts_api/fonts_registry.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/settings/settings.dart';

void main() {
  test("bench runs", () async {
    WidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load();
    final root = Directory.systemTemp.createTempSync("bench_app");
    packsDir = dataDir = previewsDir = mediaCacheDir = cacheDir = root.path;
    packs = [];
    await FontsRegistry.init();
    await runBench(parts: {"idle", "idle-gif"}, quick: true);
    final photo = File("${Platform.environment['HOME']}/.cache/10wh/bench/editor/p12.jpg");
    if (photo.existsSync()) {
      final rotated = await decodeImageFromList(withOrientation(photo.readAsBytesSync(), 6));
      expect([rotated.width, rotated.height], [3000, 4000]);
    }
    root.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
