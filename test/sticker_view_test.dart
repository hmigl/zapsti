import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/sound/sticker_playback.dart';
import 'package:stickers/src/video/gif_transcoder.dart';
import 'package:stickers/src/widgets/sticker_view.dart';

import 'native.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync("sticker_view_test"));
  tearDown(() => dir.deleteSync(recursive: true));

  Duration ms(int value) => Duration(milliseconds: value);

  /// Real time for files and decoding, during which the time of the sticker stands still.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future.delayed(ms(10)));
      await tester.pump();
    }
  }

  /// A sticker of [count] frames of [duration] ms. The frame i has a red value of 40 * i.
  Future<String> create(WidgetTester tester, {int count = 6, int duration = 100}) async {
    final gif = img.Image(width: 8, height: 8, frameDuration: duration);
    for (var i = 1; i < count; i++) {
      gif.addFrame(img.Image(width: 8, height: 8, frameDuration: duration)..clear(img.ColorRgb8(i * 40, 0, 0)));
    }
    final source = File("${dir.path}/a.gif")..writeAsBytesSync(img.encodeGif(gif));
    final path = "${dir.path}/a.webp";
    await tester.runAsync(() async {
      File(path).writeAsBytesSync(await GifTranscoder.createSticker(source.path, end: ms(count * duration)));
    });
    return path;
  }

  Future<_Playback> open(WidgetTester tester, String path, {bool isVisible = true, _Playback? playback}) async {
    playback ??= _Playback();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: isVisible,
          child: Center(child: StickerView(path: path, playback: playback)),
        ),
      ),
    );
    await settle(tester);
    return playback;
  }

  Future<int> shown(WidgetTester tester) async {
    final ui.Image image = tester.widget<RawImage>(find.byType(RawImage)).image!;
    final pixels = await tester.runAsync(() => image.toByteData());
    return (pixels!.getUint8((image.width * image.height ~/ 2 + image.width ~/ 2) * 4) / 40).round();
  }

  /// Lets [time] pass, and returns the frame that is shown then.
  Future<int> after(WidgetTester tester, _Playback playback, int time) async {
    playback.advance(ms(time));
    await tester.pump(ms(time));
    await settle(tester);
    return shown(tester);
  }

  /// How often the app is drawn within a second on a screen of 100 Hz.
  Future<int> draws(WidgetTester tester, _Playback playback) async {
    var count = 0;
    for (var i = 0; i < 100; i++) {
      playback.advance(ms(10));
      await tester.binding.delayed(ms(10));
      if (!tester.binding.hasScheduledFrame) continue;
      count++;
      await tester.pump();
      // Decodes the next frame.
      await tester.runAsync(() => Future.delayed(ms(3)));
      await tester.idle();
    }
    return count;
  }

  group("animated stickers", () {
    testWidgets("show each frame in time, and repeat", (tester) async {
      final playback = await open(tester, await create(tester));
      expect(await shown(tester), 0);
      expect([for (var i = 0; i < 8; i++) await after(tester, playback, 100)], [1, 2, 3, 4, 5, 0, 1, 2]);
      // Late, by more than a repetition.
      expect(await after(tester, playback, 1500), 5);
      expect(await after(tester, playback, 50), 5);
    });

    testWidgets("only draw the app for new frames", (tester) async {
      final playback = await open(tester, await create(tester));
      // One to wake up for each of the 10 frames, and one if it wasn't shown within it.
      expect(await draws(tester, playback), inInclusiveRange(9, 21));
    });

    testWidgets("don't skip frames that follow quickly", (tester) async {
      final playback = await open(tester, await create(tester, duration: 40));
      expect(await draws(tester, playback), greaterThan(90));
      expect(await shown(tester), playback.animationTime.inMilliseconds ~/ 40 % 6);
      playback.pauseAt(ms(90));
      await settle(tester);
      expect(await shown(tester), 2);
      expect(await draws(tester, playback), 0);
    });

    testWidgets("don't draw the app while paused, and are moved by seeking", (tester) async {
      final playback = await open(tester, await create(tester));
      await after(tester, playback, 200);
      playback.pauseAt(ms(200));
      await settle(tester);
      expect(await draws(tester, playback), 0);
      expect(await shown(tester), 2);

      for (final (time, frame) in [(450, 4), (0, 0), (120, 1), (599, 5)]) {
        playback.pauseAt(ms(time));
        await settle(tester);
        expect(await shown(tester), frame);
      }
      expect(await draws(tester, playback), 0);

      playback.pauseAt(ms(150));
      await settle(tester);
      playback.resume();
      await settle(tester);
      expect(await shown(tester), 1);
      expect(await after(tester, playback, 40), 1);
      expect(await after(tester, playback, 20), 2);
    });

    testWidgets("notice a seek while a frame is being decoded", (tester) async {
      final playback = await open(tester, await create(tester));
      playback.pauseAt(ms(500));
      await tester.pump();
      playback.pauseAt(ms(100));
      await settle(tester);
      expect(await shown(tester), 1);
    });

    testWidgets("only go back if a sound does by a lot", (tester) async {
      final playback = await open(tester, await create(tester));
      await after(tester, playback, 310);
      playback.moveTo(ms(260));
      await settle(tester);
      expect(await shown(tester), 3);
      expect(await after(tester, playback, 100), 3);
      expect(await after(tester, playback, 50), 4);
      playback.moveTo(ms(110));
      await settle(tester);
      expect(await shown(tester), 1);
    });

    testWidgets("don't draw the app while covered", (tester) async {
      final path = await create(tester);
      final playback = await open(tester, path);
      await open(tester, path, isVisible: false, playback: playback);
      expect(await draws(tester, playback), 0);
      expect(await shown(tester), 0);
      playback.moveTo(ms(400));
      await open(tester, path, playback: playback);
      expect(await shown(tester), 4);
      expect(await after(tester, playback, 100), 5);
    });

    testWidgets("don't draw the app while it's hidden", (tester) async {
      final playback = await open(tester, await create(tester));
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(await draws(tester, playback), 0);
      playback.moveTo(ms(400));
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await settle(tester);
      expect(await shown(tester), 4);
      expect(await after(tester, playback, 100), 5);
    });

    testWidgets("wait if they are covered between two frames", (tester) async {
      final path = await create(tester);
      final playback = await open(tester, path);
      await after(tester, playback, 130);
      await open(tester, path, isVisible: false, playback: playback);
      expect(await draws(tester, playback), 0);
      await open(tester, path, playback: playback);
      expect(await shown(tester), playback.animationTime.inMilliseconds ~/ 100 % 6);
    });

    testWidgets("can be closed while playing", (tester) async {
      final playback = await open(tester, await create(tester));
      await after(tester, playback, 130);
      await tester.pumpWidget(const SizedBox());
      playback.moveTo(ms(300));
      await tester.pump(ms(1000));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets("are shown as an image if they are damaged", (tester) async {
      final path = await create(tester);
      // The header of a frame stays, but its image doesn't.
      final bytes = File(path).readAsBytesSync();
      final start = String.fromCharCodes(bytes).indexOf("ANMF") + 32;
      File(path).writeAsBytesSync(bytes..fillRange(start, bytes.length, 0xff));
      final playback = await open(tester, path);
      expect(find.byType(Image), findsOneWidget);
      playback.moveTo(ms(300));
      await tester.pump(ms(1000));
      expect(tester.binding.hasScheduledFrame, isFalse);
      tester.takeException();
    });
  }, skip: skipWithoutNativeLibrary);

  testWidgets("stickers with a single frame are shown as an image", (tester) async {
    final path = "${dir.path}/still.webp";
    File("fuzz/media/still.webp").copySync(path);
    final playback = await open(tester, path);
    expect(find.byType(Image), findsOneWidget);
    playback.moveTo(ms(300));
    await tester.pump(ms(1000));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets("the animation starts with the recording, after being paused for the countdown", (tester) async {
    final playback = StickerPlayback()..animationDuration = ms(600);
    playback.seek(Duration.zero);
    expect(playback.isPaused, isTrue);
    final wasPaused = <bool>[];
    playback.addListener(() => wasPaused.add(playback.isPaused));
    await playback.startRecording();
    expect(wasPaused, [false]);
    playback.stop();
    playback.dispose();
  });
}

/// The time of the real one can't be controlled.
class _Playback extends StickerPlayback {
  Duration _time = Duration.zero;
  bool _isPaused = false;

  @override
  Duration get animationTime => _time;

  @override
  bool get isPaused => _isPaused;

  void advance(Duration time) {
    if (!_isPaused) _time += time;
  }

  void moveTo(Duration time) {
    _time = time;
    notifyListeners();
  }

  void pauseAt(Duration time) {
    _isPaused = true;
    moveTo(time);
  }

  void resume() {
    _isPaused = false;
    notifyListeners();
  }
}
