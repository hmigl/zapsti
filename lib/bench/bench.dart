// Measures the code of main and of the perf/ branches in turns, on generated media only. Not part of the app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' hide log;
import 'dart:math' as math show log;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:image_editor/image_editor.dart' hide ImageSource;
import 'package:matrix_gesture_detector/matrix_gesture_detector.dart';
import 'package:stickers/generated/intl/app_localizations.dart';
import 'package:stickers/src/data/batch_import.dart';
import 'package:stickers/src/data/load_store.dart';
import 'package:stickers/src/data/sticker.dart';
import 'package:stickers/src/data/sticker_pack.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/crop_page.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/pages/video_crop_page.dart';
import 'package:stickers/src/widgets/crop_view.dart';
import 'package:stickers/src/widgets/draw_layer.dart';

const _channel = MethodChannel('bench');
const _limit = Duration(seconds: 330);

final _page = ValueNotifier<Widget>(const Scaffold());
final _clock = Stopwatch()..start();
final _timings = <FrameTiming>[];

void log(String line) {
  debugPrint("10WH $line");
  _channel.invokeMethod('log', line).ignore();
}

Future<void> wait(int milliseconds) => Future.delayed(Duration(milliseconds: milliseconds));

double _ms(Duration d) => d.inMicroseconds / 1000;

String stats(List<double> values) {
  if (values.isEmpty) return "none";
  final v = [...values]..sort();
  String at(double q) => v[min(v.length - 1, (v.length * q).floor())].toStringAsFixed(2);
  return "med=${at(.5)} p90=${at(.9)} min=${at(0)} max=${at(1)}";
}

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: ValueListenableBuilder(valueListenable: _page, builder: (_, page, _) => page),
  );
}

/// [parts] can be limited to try it on a desktop.
Future<void> runBench({Set<String> parts = const {"idle"}, bool quick = false}) async {
  WidgetsBinding.instance.addTimingsCallback(_timings.addAll);
  runApp(const _Host());
  await wait(1500);
  final view = ui.PlatformDispatcher.instance.views.first;
  log(
    "START ${view.physicalSize} dpr=${view.devicePixelRatio} impeller=${ui.ImageFilter.isShaderFilterSupported} "
    "release=$kReleaseMode",
  );
  var isInterrupted = false;
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      if (state != AppLifecycleState.resumed) isInterrupted = true;
      log("LIFECYCLE $state");
    },
  );
  try {
    if (parts.contains("draw")) await _draw(quick);
    if (parts.contains("photo")) await _photos(quick);
    if (parts.contains("idle")) await _idle(["sticker80", "sticker45", "sticker30"], quick);
    if (parts.contains("idle-gif")) await _idle(["gif-paused", "gif-playing"], quick);
    if (parts.contains("crop")) await _crops(quick);
    if (parts.where((part) => part.contains(":")).firstOrNull case final mode?) await _cropPeak(mode);
  } catch (e, stack) {
    log("ERROR $e ${stack.toString().split('\n').take(6).join(' | ')}");
  }
  lifecycle.dispose();
  _page.value = const Scaffold();
  log("END ${_clock.elapsed.inSeconds}s interrupted=$isInterrupted truncated=${_clock.elapsed > _limit}");
  await wait(500);
}

// ---- Frames ----

int get _frame => ui.PlatformDispatcher.instance.frameData.frameNumber;

Future<void> _nextFrame() => SchedulerBinding.instance.endOfFrame;

/// The timings of the frames from [first] to [last]. They're only reported once a second, along with a later frame.
Future<List<FrameTiming>> _timingsOf(int first, int last) async {
  for (var i = 0; i < 4; i++) {
    await wait(400);
    SchedulerBinding.instance.scheduleForcedFrame();
    await _nextFrame();
    if (_timings.any((timing) => timing.frameNumber > last)) break;
  }
  final result = _timings.where((timing) => timing.frameNumber >= first && timing.frameNumber <= last).toList();
  _timings.clear();
  return result;
}

// ---- Drawing ----

List<Stroke> scribbles(int count, int points) {
  final random = Random(1);
  return List.generate(count, (_) {
    final stroke = Stroke(Color(0xFF000000 | random.nextInt(0xFFFFFF)), 15);
    var p = Offset(random.nextDouble() * 512, random.nextDouble() * 512);
    var angle = random.nextDouble() * 2 * pi;
    for (var i = 0; i < points; i++) {
      stroke.points.add(p);
      angle += (random.nextDouble() - .5) * .8;
      p += Offset(cos(angle), sin(angle)) * 4;
      if (p.dx < 0 || p.dy < 0 || p.dx > 512 || p.dy > 512) angle += pi / 2;
      p = Offset(p.dx.clamp(0, 512), p.dy.clamp(0, 512));
    }
    return stroke;
  });
}

Element? _find(bool Function(Widget) test) {
  Element? found;
  void visit(Element element) {
    if (found != null) return;
    if (test(element.widget)) {
      found = element;
    } else {
      element.visitChildren(visit);
    }
  }

  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  return found;
}

Rect _rectOf(Element element) {
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

int _pointer = 100;

void _send(PointerEvent event) => GestureBinding.instance.handlePointerEvent(event);

Future<void> _tap(Offset position) async {
  final pointer = ++_pointer;
  _send(PointerDownEvent(pointer: pointer, position: position));
  await wait(50);
  _send(PointerUpEvent(pointer: pointer, position: position));
}

Future<void> _draw(bool quick) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
  final image = await recorder.endRecording().toImage(512, 512);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  File("$packsDir/bench.png").writeAsBytesSync(Uint8List.sublistView(png!));

  await _comparePixels();
  for (final old in [true, false]) {
    await _drawOnce(old, 10, quick, isWarmUp: true);
  }
  for (final strokes in quick ? [0, 10] : [0, 10, 30, 50, 100]) {
    for (var round = 0; round < 2; round++) {
      for (final old in [true, false]) {
        if (_clock.elapsed > _limit) return;
        await _drawOnce(old, strokes, quick);
      }
    }
  }
  _page.value = const Scaffold();
  benchOld = false;
  await wait(500);
}

Future<void> _drawOnce(bool old, int strokes, bool quick, {bool isWarmUp = false}) async {
  benchOld = old;
  final data = File("$packsDir/bench.json");
  final layer = DrawLayer()..painter.strokes = scribbles(strokes, 100);
  data.writeAsStringSync(jsonEncode({"background": "bench.png", "layers": strokes == 0 ? [] : [layer.toJson()]}));
  final pack = StickerPack("Bench", "Bench", "bench", [
    Sticker("$packsDir/bench.png", ["x"], data.path),
  ], "1", false);
  _page.value = EditPage(
    pack,
    0,
    StickerMediaType.picture,
    key: UniqueKey(),
    editorData: data.path,
    // Without the controls of stickers in packs, which ask for the version of WhatsApp.
    returnResult: true,
  );
  await wait(400);
  await _tap(_rectOf(_find((widget) => widget is Icon && widget.icon == Icons.draw)!).center);
  await wait(700);

  final center = _rectOf(_find((widget) => widget is MatrixGestureDetector)!).center;
  final pointer = ++_pointer;
  var position = center;
  _send(PointerDownEvent(pointer: pointer, position: position));
  void moveTo(Offset target) {
    _send(PointerMoveEvent(pointer: pointer, position: target, delta: target - position));
    position = target;
  }

  for (var i = 1; i <= 10; i++) {
    moveTo(center + Offset(i * 6, 0));
    await _nextFrame();
  }
  await _nextFrame();
  _timings.clear();
  final first = _frame + 1;
  final clock = Stopwatch()..start();
  var frames = 0;
  while (frames < (quick ? 30 : 150) && clock.elapsedMilliseconds < 4000) {
    final angle = ++frames * .06;
    moveTo(center + Offset(cos(angle), sin(angle)) * 60);
    await _nextFrame();
  }
  final elapsed = clock.elapsedMicroseconds / 1000;
  final last = _frame;
  final points = (_drawLayers().last.painter.strokes.last).points.length;
  _send(PointerUpEvent(pointer: pointer, position: position));
  final timings = await _timingsOf(first, last);
  final late = timings.where((t) => max(_ms(t.buildDuration), _ms(t.rasterDuration)) > 1000 / 60).length;
  log(
    "DRAW${isWarmUp ? "-warmup" : ""} ${old ? "old" : "new"} strokes=$strokes frames=${timings.length}/$frames "
    "livePoints=$points interval=${(elapsed / frames).toStringAsFixed(1)} "
    "late=${timings.isEmpty ? "?" : (100 * late / timings.length).round()}% "
    "build ${stats([for (final t in timings) _ms(t.buildDuration)])} "
    "raster ${stats([for (final t in timings) _ms(t.rasterDuration)])}",
  );
}

List<DrawLayer> _drawLayers() {
  final layers = <DrawLayer>[];
  void visit(Element element) {
    if (element.widget case final DrawLayer layer) layers.add(layer);
    element.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  return layers;
}

/// How many pixels of the same drawing look different, with the renderer of this device.
Future<void> _comparePixels() async {
  final strokes = scribbles(50, 100);
  Future<ByteData> render(bool old) async {
    benchOld = old;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
    (DrawingPainter()
          ..strokes = strokes
          ..scaleFactor = 1.4)
        .paint(canvas, Size.zero);
    final image = await recorder.endRecording().toImage(717, 717);
    final data = await image.toByteData();
    image.dispose();
    return data!;
  }

  final before = await render(true), after = await render(false);
  var slightly = 0, clearly = 0, drawn = 0;
  for (var i = 0; i < before.lengthInBytes; i += 4) {
    var most = 0;
    for (var c = 0; c < 3; c++) {
      most = max(most, (before.getUint8(i + c) - after.getUint8(i + c)).abs());
    }
    if (most > 16) slightly++;
    if (most > 64) clearly++;
    if (before.getUint32(i) != 0xFFFFFFFF) drawn++;
  }
  log("PIXELS of ${before.lengthInBytes ~/ 4}, drawn=$drawn, differ by >16: $slightly, by >64: $clearly");
}

// ---- Photos ----

int _proc(String file, String name) {
  final line = File(file).readAsLinesSync().firstWhere((line) => line.startsWith("$name:"), orElse: () => "x 0");
  return int.parse(RegExp(r"\d+").firstMatch(line)![0]!) ~/ 1024;
}

/// A JPEG of 4000x3000 with fine detail everywhere, encoded by Android.
Future<Uint8List> _createPhoto() async {
  final random = Random(2);
  final tiles = <Uint8List>[];
  for (var t = 0; t < 3; t++) {
    final pixels = Uint8List(500 * 500 * 4);
    final phase = random.nextDouble() * 6;
    for (var y = 0, i = 0; y < 500; y++) {
      for (var x = 0; x < 500; x++, i += 4) {
        final base = 128 + 70 * sin(x / 37 + phase) * cos(y / 53) + 25 * sin((x * y) / 900);
        final noise = random.nextInt(24) - 12;
        pixels[i] = (base + noise).round().clamp(0, 255);
        pixels[i + 1] = (base * .8 + 30 + noise).round().clamp(0, 255);
        pixels[i + 2] = (220 - base * .6 + noise).round().clamp(0, 255);
        pixels[i + 3] = 255;
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels, 500, 500, ui.PixelFormat.rgba8888, completer.complete);
    final image = await completer.future;
    tiles.add(Uint8List.sublistView((await image.toByteData(format: ui.ImageByteFormat.png))!));
    image.dispose();
  }
  final option = ImageMergeOption(canvasSize: const Size(4000, 3000), format: const OutputFormat.jpeg(90));
  for (var i = 0; i < 48; i++) {
    option.addImage(
      MergeImageConfig(
        image: MemoryImageSource(tiles[(i + i ~/ 8) % 3]),
        position: ImagePosition(Offset(i % 8 * 500, i ~/ 8 * 500), const Size(500, 500)),
      ),
    );
  }
  return (await ImageMerger.mergeToMemory(option: option))!;
}

/// Adds the EXIF orientation of a photo taken in portrait.
Uint8List withOrientation(Uint8List jpeg, int orientation) => Uint8List.fromList([
  ...jpeg.sublist(0, 2),
  0xFF, 0xE1, 0, 34, // APP1
  ...ascii.encode("Exif"), 0, 0,
  ...ascii.encode("MM"), 0, 42, 0, 0, 0, 8, // TIFF header
  0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0, // The orientation as the only entry
  ...jpeg.sublist(2),
]);

/// What the quick mode did before: it decoded the photo for its size.
Future<Uint8List> _oldQuickAdd(String path, List<double> sizeTimes) async {
  final clock = Stopwatch()..start();
  final img = await decodeImageFromList(await File(path).readAsBytes());
  final cropRect = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
  img.dispose();
  sizeTimes.add(clock.elapsedMicroseconds / 1000);
  return cropStickerFile(cropRect, path, 0);
}

Future<void> _photos(bool quick) async {
  final available = _proc("/proc/meminfo", "MemAvailable");
  log("MEMORY available=$available MB");
  if (available < 450) return log("PHOTO skipped, not enough memory");
  final jpeg = await _createPhoto();
  final paths = {
    "landscape": "$mediaCacheDir/bench_1.jpg",
    "rotated": "$mediaCacheDir/bench_6.jpg",
  };
  File(paths["landscape"]!).writeAsBytesSync(jpeg);
  File(paths["rotated"]!).writeAsBytesSync(withOrientation(jpeg, 6));
  log("PHOTO 4000x3000 ${jpeg.length ~/ 1024} KB");
  await wait(1500);

  for (final MapEntry(key: name, value: path) in paths.entries) {
    final times = {true: <double>[], false: <double>[]};
    final memory = {true: <double>[], false: <double>[]};
    final sizeTimes = <double>[];
    final results = <bool, Uint8List>{};
    for (var round = -1; round < (quick ? 1 : 5); round++) {
      for (final old in [true, false]) {
        if (_clock.elapsed > _limit) break;
        if (_proc("/proc/meminfo", "MemAvailable") < 350) {
          log("PHOTO stopped, not enough memory");
          return;
        }
        final before = _proc("/proc/self/status", "VmRSS");
        var peak = before;
        final sampler = Timer.periodic(
          const Duration(milliseconds: 10),
          (_) => peak = max(peak, _proc("/proc/self/status", "VmRSS")),
        );
        final clock = Stopwatch()..start();
        final data = old ? await _oldQuickAdd(path, sizeTimes) : await prepareUncroppedSticker(path);
        final time = clock.elapsedMicroseconds / 1000;
        sampler.cancel();
        results[old] = data;
        if (round >= 0) {
          times[old]!.add(time);
          memory[old]!.add((peak - before).toDouble());
          log("PHOTO $name ${old ? "old" : "new"} round=$round ${time.toStringAsFixed(0)} ms rss $before->$peak MB");
        }
        await wait(700);
      }
    }
    if (sizeTimes.length > 1) sizeTimes.removeAt(0);
    for (final old in [true, false]) {
      log("PHOTO-SUMMARY $name ${old ? "old" : "new"} time ${stats(times[old]!)} added MB ${stats(memory[old]!)}");
    }
    log("PHOTO-SUMMARY $name old size step ${stats(sizeTimes)} same=${listEquals(results[true], results[false])}");
  }
  for (final path in paths.values) {
    File(path).deleteSync();
  }
}

// ---- Idle pages ----

var _shownImages = 0;
Element? _shownElement;
ui.Image? _lastShown;

/// Counts the images that are really shown, without asking for frames.
void _countShown(Duration _) {
  final element = _shownElement;
  if (element == null || !element.mounted) return;
  final image = (element.widget as RawImage).image;
  if (!identical(image, _lastShown)) _shownImages++;
  _lastShown = image;
}

/// Of all threads of this process, in milliseconds.
int _cpuTime() {
  final stat = File("/proc/self/stat").readAsStringSync();
  final fields = stat.substring(stat.lastIndexOf(")") + 2).split(" ");
  return (int.parse(fields[11]) + int.parse(fields[12])) * 10;
}

Future<void> _idle(List<String> scenes, bool quick) async {
  WidgetsBinding.instance.addPersistentFrameCallback(_countShown);
  for (final name in ["sticker80.webp", "sticker45.webp", "sticker30.webp", "idle.gif"]) {
    final data = await rootBundle.load("assets/bench/$name");
    File("$mediaCacheDir/$name").writeAsBytesSync(Uint8List.sublistView(data));
  }
  for (final scene in scenes) {
    for (var round = quick ? 0 : -1; round < (quick ? 1 : 2); round++) {
      for (final old in [true, false]) {
        if (_clock.elapsed > _limit) return;
        await _idleOnce(scene, old, round, quick);
      }
    }
  }
  _page.value = const Scaffold();
}

Future<void> _idleOnce(String scene, bool old, int round, bool quick) async {
  benchOld = old;
  final pack = StickerPack("Bench", "Bench", "bench", [], "1", true);
  final isSticker = scene.startsWith("sticker");
  _page.value = isSticker
      ? EditPage(
          pack,
          0,
          StickerMediaType.video,
          key: UniqueKey(),
          mediaPath: "$mediaCacheDir/$scene.webp",
          returnResult: true,
        )
      : VideoCropPage(
          pack: pack,
          index: 0,
          imagePath: "$mediaCacheDir/idle.gif",
          key: UniqueKey(),
          returnResult: true,
        );
  await wait(2500);
  if (scene == "gif-paused") {
    await _tap(_rectOf(_find((widget) => widget is CropView)!).center);
    await wait(2500);
  }
  // The largest one, as the page of GIFs also has thumbnails.
  _shownElement = _find(
    (widget) => widget is RawImage && (isSticker || widget.filterQuality == FilterQuality.medium),
  );
  await wait(300);
  _shownImages = 0;
  _timings.clear();
  final first = _frame + 1;
  final cpu = _cpuTime();
  final clock = Stopwatch()..start();
  await wait(round < 0 || quick ? 2000 : 10000);
  final seconds = clock.elapsedMilliseconds / 1000;
  final used = _cpuTime() - cpu;
  final last = _frame;
  final shown = _shownImages;
  final timings = await _timingsOf(first, last);
  log(
    "IDLE${round < 0 ? "-warmup" : ""} $scene ${old ? "old" : "new"} round=$round seconds=${seconds.toStringAsFixed(1)} "
    "frames=${last - first + 1} timed=${timings.length} images=$shown shown/s=${(shown / seconds).toStringAsFixed(1)} "
    "cpu=${(used / seconds / 10).toStringAsFixed(1)}% of a core "
    "late=${timings.where((t) => max(_ms(t.buildDuration), _ms(t.rasterDuration)) > 1000 / 60).length} "
    "raster ${stats([for (final t in timings) _ms(t.rasterDuration)])}",
  );
}

// ---- Large photos: cropStickerFile, or decoding the photo at a smaller size in Dart ----

/// Throwaway prototype. Only does what [cropStickerFile] does without a rotation or stretching.
Future<Uint8List> _dartCrop(Rect crop, String path, {bool lossless = false}) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  buffer.dispose();
  final full = Size(descriptor.width.toDouble(), descriptor.height.toDouble());
  final scale = min(1.0, 512 / crop.longestSide);
  final codec = await descriptor.instantiateCodec(
    targetWidth: (full.width * scale).round(),
    targetHeight: (full.height * scale).round(),
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  descriptor.dispose();
  final sx = image.width / full.width, sy = image.height / full.height;
  final size = crop.size * (512 / crop.longestSide);
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Rect.fromLTRB(crop.left * sx, crop.top * sy, crop.right * sx, crop.bottom * sy),
    Offset((512 - size.width) / 2, (512 - size.height) / 2) & size,
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final result = await picture.toImage(512, 512);
  final png = Uint8List.sublistView((await result.toByteData(format: ui.ImageByteFormat.png))!);
  picture.dispose();
  image.dispose();
  result.dispose();
  if (lossless) return png;
  final option = ImageMergeOption(canvasSize: const Size.square(512), format: const OutputFormat.webp_lossy(50))
    ..addImage(
      MergeImageConfig(
        image: MemoryImageSource(png),
        position: const ImagePosition(Offset.zero, Size.square(512)),
      ),
    );
  return (await ImageMerger.mergeToMemory(option: option))!;
}

Map<String, (String, Rect)> _cropCases() => {
  "landscape-whole": ("$dataDir/bench_1.jpg", const Rect.fromLTWH(0, 0, 4000, 3000)),
  "landscape-small": ("$dataDir/bench_1.jpg", const Rect.fromLTWH(1500, 1100, 800, 800)),
  "rotated-whole": ("$dataDir/bench_6.jpg", const Rect.fromLTWH(0, 0, 3000, 4000)),
  "rotated-small": ("$dataDir/bench_6.jpg", const Rect.fromLTWH(1100, 1500, 800, 800)),
};

Future<Uint8List> _crop(bool old, String path, Rect rect, {bool lossless = false}) =>
    old ? cropStickerFile(rect, path, 0, lossless: lossless) : _dartCrop(rect, path, lossless: lossless);

Future<void> _crops(bool quick) async {
  final jpeg = await _createPhoto();
  File("$dataDir/bench_1.jpg").writeAsBytesSync(jpeg);
  File("$dataDir/bench_6.jpg").writeAsBytesSync(withOrientation(jpeg, 6));
  await wait(1500);
  for (final MapEntry(key: name, value: (path, rect)) in _cropCases().entries) {
    final times = {true: <double>[], false: <double>[]};
    for (var round = -1; round < (quick ? 1 : 5); round++) {
      for (final old in [true, false]) {
        if (_clock.elapsed > _limit) return;
        final clock = Stopwatch()..start();
        await _crop(old, path, rect);
        if (round >= 0) times[old]!.add(clock.elapsedMicroseconds / 1000);
        await wait(400);
      }
    }
    for (final old in [true, false]) {
      log("CROP $name ${old ? "old" : "new"} time ${stats(times[old]!)}");
    }
  }
  for (final MapEntry(key: name, value: (path, rect)) in _cropCases().entries) {
    final reference = await _reference(path, rect);
    for (final lossless in [true, false]) {
      for (final old in [true, false]) {
        final data = await _crop(old, path, rect, lossless: lossless);
        log(
          "PSNR $name ${old ? "old" : "new"} ${lossless ? "before encoding" : "webp"} "
          "${(await _psnr(reference, data)).toStringAsFixed(2)} dB, ${data.length ~/ 1024} KB",
        );
      }
    }
  }
}

/// The average of the source pixels under every pixel of the sticker, from the photo at its full size. NaN outside it.
Future<Float32List> _reference(String path, Rect crop) async {
  final image = await decodeImageFromList(File(path).readAsBytesSync());
  final width = image.width;
  final data = Uint8List.sublistView((await image.toByteData())!);
  image.dispose();
  final step = crop.longestSide / 512;
  final w = crop.width / step, h = crop.height / step;
  final left = (512 - w) / 2, top = (512 - h) / 2;
  final result = Float32List(512 * 512 * 3)..fillRange(0, 512 * 512 * 3, double.nan);
  for (var y = top.ceil(); y + 1 <= top + h; y++) {
    for (var x = left.ceil(); x + 1 <= left + w; x++) {
      final x0 = crop.left + (x - left) * step, x1 = x0 + step, y0 = crop.top + (y - top) * step, y1 = y0 + step;
      var r = 0.0, g = 0.0, b = 0.0, sum = 0.0;
      for (var sy = y0.floor(); sy < y1; sy++) {
        final wy = min(y1, sy + 1) - max(y0, sy);
        for (var sx = x0.floor(); sx < x1; sx++) {
          final weight = wy * (min(x1, sx + 1) - max(x0, sx));
          final i = (sy * width + sx) * 4;
          r += data[i] * weight;
          g += data[i + 1] * weight;
          b += data[i + 2] * weight;
          sum += weight;
        }
      }
      final o = (y * 512 + x) * 3;
      result[o] = r / sum;
      result[o + 1] = g / sum;
      result[o + 2] = b / sum;
    }
    if (y % 32 == 0) await wait(0);
  }
  return result;
}

Future<double> _psnr(Float32List reference, Uint8List encoded) async {
  final image = await decodeImageFromList(encoded);
  final data = Uint8List.sublistView((await image.toByteData())!);
  image.dispose();
  var error = 0.0, count = 0;
  for (var i = 0; i < 512 * 512; i++) {
    for (var c = 0; c < 3; c++) {
      final expected = reference[i * 3 + c];
      if (expected.isNaN) continue;
      error += pow(expected - data[i * 4 + c], 2);
      count++;
    }
  }
  return 10 * log10(255 * 255 / (error / count));
}

double log10(double x) => math.log(x) / ln10;

/// The highest memory use of this process, which only does this one crop. [mode] is like `old:rotated-whole`.
Future<void> _cropPeak(String mode) async {
  final [variant, name] = mode.split(":");
  final (path, rect) = _cropCases()[name]!;
  await wait(1500);
  final rss = _proc("/proc/self/status", "VmRSS"), before = _proc("/proc/self/status", "VmHWM");
  final clock = Stopwatch()..start();
  await _crop(variant == "old", path, rect);
  final time = clock.elapsedMilliseconds;
  final peak = _proc("/proc/self/status", "VmHWM");
  log("PEAK $name $variant first=$time ms rss before=$rss hwm $before->$peak MB, added=${peak - rss} MB");
}

/// What the script that started this asked for.
Future<String> benchMode() async => await _channel.invokeMethod<String>('mode') ?? "idle";

Future<void> finishBench() => _channel.invokeMethod('finish');
