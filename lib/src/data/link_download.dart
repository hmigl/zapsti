import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/util.dart';

/// Finds the first link in a text shared by another app, which can have a title around it.
String? findLink(String? text) {
  final link = RegExp(r'https?://[^\s<>"]+', caseSensitive: false).firstMatch(text ?? "")?.group(0);
  return link?.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), "");
}

/// Downloads the videos of links with yt-dlp, which runs on the device.
class LinkDownload {
  /// [PlatformException.code] of a download that was cancelled, or replaced by another one.
  static const cancelled = "CANCELLED";

  static const _channel = MethodChannel("de.loicezt.stickers/links");
  static Completer<String>? _current;

  /// Returns the path of the video at [link], in a directory of its own inside of [tempDir].
  ///
  /// Only one runs at a time: starting another one cancels it. Throws a [PlatformException] if it fails.
  static Future<String> start(String link, {void Function(double progress)? onProgress}) async {
    _fail(_current);
    final current = _current = Completer<String>();
    final directory = "$tempDir/link_${uid()}";
    _channel.setMethodCallHandler((call) async {
      if (call.method == "progress" && _current == current) onProgress?.call((call.arguments as num).toDouble());
    });
    _channel.invokeMethod<String>("download", {"url": link, "directory": directory}).then(
      (path) {
        if (!current.isCompleted) {
          current.complete(path!);
        } else {
          Directory(directory).delete(recursive: true).ignore();
        }
      },
      onError: (Object e, StackTrace st) {
        if (!current.isCompleted) current.completeError(e, st);
      },
    );
    try {
      return await current.future;
    } finally {
      if (_current == current) _current = null;
    }
  }

  /// Doesn't wait for yt-dlp to stop.
  static void cancel() {
    if (_current == null) return;
    _channel.invokeMethod<void>("cancel").ignore();
    _fail(_current);
  }

  static void _fail(Completer<String>? download) {
    if (download != null && !download.isCompleted) download.completeError(PlatformException(code: cancelled));
  }
}
