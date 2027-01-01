// The app, with a small server that says where things are on the screen. Started by emulator/run.py, which touches the
// screen like a person would. Only for the test branch.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:stickers/main.dart' as app;
import 'package:stickers/src/data/sticker_previews.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/widgets/sticker_thumbnail.dart';

final errors = <String>[];

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add("${details.library}: ${details.exceptionAsString()}\n${"${details.stack}".split("\n").take(6).join("\n")}");
    previous?.call(details);
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    errors.add("$error\n${"$stack".split("\n").take(8).join("\n")}");
    return false;
  };
  final print = debugPrint;
  debugPrintGestureArenaDiagnostics = true;
  debugPrintRecognizerCallbacksTrace = true;
  debugPrint = (message, {wrapWidth}) {
    if (message != null && (message.startsWith("Gesture arena") || message.contains(" calling "))) {
      gestures.add(message);
    } else {
      print(message, wrapWidth: wrapWidth);
    }
  };
  debugPrint("Started at $startedAt");
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8765);
  server.listen((request) async {
    Object? result;
    try {
      result = await handle(request.uri);
    } catch (e, st) {
      request.response.statusCode = 500;
      result = "$e\n$st";
    }
    request.response.write(jsonEncode(result));
    await request.response.close();
  });
  GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
    if (event is PointerMoveEvent) moves.add([event.timeStamp.inMilliseconds, event.position.dx.round(), event.position.dy.round()]);
    if (event is! PointerMoveEvent) {
      events.add([
        "${event.runtimeType}".replaceAll(RegExp("^_Transformed|Event"), ""),
        event.timeStamp.inMilliseconds,
        DateTime.now().millisecondsSinceEpoch % 1000000,
        event.position.dy.round(),
      ]);
    }
    if (event is PointerDownEvent) downs++;
    if (event is PointerUpEvent) ups++;
  });
  app.main();
}

/// Touches that reached the app, as the emulator can lose some.
int downs = 0, ups = 0;

/// Kind, time it happened, time it was handled, and height on the screen.
final events = <List<Object>>[];
final moves = <List<int>>[];

/// Who won each touch, and which gestures were called.
final gestures = <String>[];

/// Differs each time the app starts, also when Android only starts its activity again.
final startedAt = DateTime.now().millisecondsSinceEpoch;

Future<Object?> handle(Uri uri) async {
  final query = uri.queryParameters;
  switch (uri.path) {
    case "/find":
      return find(query["by"]!, query["value"]!);
    case "/texts":
      return [
        for (final entry in all())
          if (entry.widget is Text && isOnTop(entry)) (entry.widget as Text).data ?? (entry.widget as Text).textSpan?.toPlainText(),
      ];
    case "/events":
      final result = events.toList();
      events.clear();
      return result;
    case "/started":
      return startedAt;
    case "/gestures":
      final result = gestures.toList();
      gestures.clear();
      return result;
    case "/moves":
      final result = moves.toList();
      moves.clear();
      return result;
    case "/touches":
      return [downs, ups];
    case "/errors":
      return errors;
    case "/packs":
      return packs.map((pack) => pack.toJson()).toList();
    case "/previews":
      return {
        for (final pack in packs)
          if (pack.animated) pack.id: pack.stickers.where((s) => StickerPreviews.of(s.source) != null).length,
      };
    case "/lifecycle":
      return "${WidgetsBinding.instance.lifecycleState}";
    // Faster than through adb, for what has to happen within a fraction of a second. Each is x,y,wait,hold.
    case "/taps":
      for (final tap in query["taps"]!.split(";")) {
        final [x, y, wait, hold] = tap.split(",").map(double.parse).toList();
        await Future<void>.delayed(Duration(milliseconds: wait.round()));
        await touch(Offset(x, y) / ratio, Duration(milliseconds: hold.round()));
      }
      return [
        for (final entry in all())
          if (entry.widget is Text) (entry.widget as Text).data,
      ];
  }
  throw ArgumentError(uri.path);
}

var _pointer = 900;

Future<void> touch(Offset position, Duration hold) async {
  final pointer = _pointer++;
  final binding = GestureBinding.instance;
  final viewId = WidgetsBinding.instance.platformDispatcher.views.first.viewId;
  binding.handlePointerEvent(PointerDownEvent(pointer: pointer, position: position, viewId: viewId));
  await Future<void>.delayed(hold);
  binding.handlePointerEvent(PointerUpEvent(pointer: pointer, position: position, viewId: viewId));
}

double get ratio => WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;

List<Element> all() {
  final found = <Element>[];
  void visit(Element element) {
    found.add(element);
    element.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return found;
}

bool matches(Widget widget, String by, String value) => switch (by) {
  "text" => widget is Text && (widget.data ?? widget.textSpan?.toPlainText()) == value,
  "contains" => widget is Text && (widget.data ?? widget.textSpan?.toPlainText() ?? "").contains(value),
  "tooltip" => widget is Tooltip && widget.message == value,
  "icon" => widget is Icon && widget.icon?.codePoint.toRadixString(16) == value,
  "sticker" => widget is StickerThumbnail && widget.file.path.contains(value),
  "type" => "${widget.runtimeType}" == value,
  _ => throw ArgumentError(by),
};

Rect? rectOf(Element element) {
  final box = element.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
  return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
}

/// Whether a touch in the middle of it would reach it.
bool isOnTop(Element element) {
  final target = element.findRenderObject();
  final rect = rectOf(element);
  if (target == null || rect == null) return false;
  final result = HitTestResult();
  final viewId = WidgetsBinding.instance.platformDispatcher.views.first.viewId;
  WidgetsBinding.instance.hitTestInView(result, rect.center, viewId);
  for (final entry in result.path) {
    RenderObject? object = entry.target is RenderObject ? entry.target as RenderObject : null;
    while (object != null) {
      if (object == target) return true;
      object = object.parent;
    }
  }
  return false;
}

List<Map<String, Object>> find(String by, String value) => [
  for (final element in all())
    if (matches(element.widget, by, value))
      if (rectOf(element) case final rect?)
        // In physical pixels, like adb.
        {
          "x": rect.center.dx * ratio,
          "y": rect.center.dy * ratio,
          "h": rect.height * ratio,
          "top": isOnTop(element),
        },
];
