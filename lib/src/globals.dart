import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/pages/sticker_packs_page.dart';
import 'package:stickers/src/settings/settings.dart';

/// The page of this app, which WhatsApp links to from the packs.
const String playStoreUrl = "https://play.google.com/store/apps/details?id=de.loicezt.stickers";

late String dataDir;
late String tempDir;
late String packsDir;
late String cacheDir;
late String fontsCacheDir;
late String exportCacheDir;
late String mediaCacheDir;
late String previewsDir;
late String googleFontsDir;
late String customFontsDir;

/// Index passed to the crop and edit pages to make a pack's tray icon instead of a sticker.
///
/// No sticker has it, not even in packs over the limit.
const int trayIndex = -1;

late List<StickerPack> packs;
final navigatorKey = GlobalKey<NavigatorState>();
late Settings settings;

StickerPacksPageState? homeState;
PackageInfo? info;

/// The colors offered to draw and write with, in the order of the rainbow.
final List<Color> colors = [
  Colors.pink,
  Colors.red,
  Colors.deepOrange,
  Colors.amber,
  Colors.yellow,
  Colors.lime,
  Colors.lightGreen,
  Colors.green,
  Colors.teal,
  Colors.cyan,
  Colors.blue,
  Colors.indigo,
  Colors.deepPurple,
  Colors.purple,
  Colors.brown,
  Colors.blueGrey,
  Colors.white,
  Colors.black,
];
