import 'dart:io';
import 'dart:ui' show AppLifecycleState, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/video/gif_player.dart';
import 'package:stickers/src/video/gif_transcoder.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync("gif_player_test"));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets("GIFs play in the chosen range", (tester) async {
    // The frame i has a red value of 40 * i, and lasts 100 ms.
    final gif = img.Image(width: 4, height: 4, frameDuration: 100);
    for (int i = 1; i < 6; i++) {
      gif.addFrame(img.Image(width: 4, height: 4, frameDuration: 100)..clear(img.ColorRgb8(i * 40, 0, 0)));
    }
    final path = "${dir.path}/a.gif";
    File(path).writeAsBytesSync(img.encodeGif(gif));

    final info = GifInfo(
      size: const Size(4, 4),
      frameDurations: List.filled(6, const Duration(milliseconds: 100)),
    );
    final player = (await tester.runAsync(() async {
      final player = GifPlayer(path, info);
      await Future.delayed(const Duration(milliseconds: 200));
      return player;
    }))!;
    Future<int> shown() async {
      final pixels = await tester.runAsync(() => player.image!.toByteData());
      return (pixels!.getUint8(0) / 40).round();
    }

    Future<int> after(int ms) async {
      await tester.pump(Duration(milliseconds: ms));
      // Decoding needs real time, and more than one frame can be decoded.
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      return shown();
    }

    await tester.pump(); // Starts the clock
    expect([await shown(), for (int i = 0; i < 6; i++) await after(100)], [0, 1, 2, 3, 4, 5, 0]);

    player.setRange(const Duration(milliseconds: 200), const Duration(milliseconds: 400));
    expect([for (int i = 0; i < 4; i++) await after(100)], [2, 3, 2, 3]);

    player.isPlaying = false;
    expect([await after(100), await after(100)], [3, 3]);
    player.seek(const Duration(milliseconds: 150)); // Backwards
    expect(await after(0), 1);

    player.setRange(Duration.zero, const Duration(milliseconds: 600));
    player.speed = 2;
    player.isPlaying = true;
    await tester.pump(); // Starts the clock again
    expect(await after(100), 3);

    player.dispose();
  });

  /// A player of a GIF with [count] frames of [duration] ms, which has shown the first one.
  Future<GifPlayer> open(WidgetTester tester, {int count = 6, int expected = 6, int duration = 100}) async {
    final gif = img.Image(width: 4, height: 4, frameDuration: duration);
    for (int i = 1; i < count; i++) {
      gif.addFrame(img.Image(width: 4, height: 4, frameDuration: duration)..clear(img.ColorRgb8(i * 40, 0, 0)));
    }
    final path = "${dir.path}/a.gif";
    File(path).writeAsBytesSync(img.encodeGif(gif));
    final info = GifInfo(
      size: const Size(4, 4),
      frameDurations: List.filled(expected, Duration(milliseconds: duration)),
    );
    final player = (await tester.runAsync(() async {
      final player = GifPlayer(path, info, stopwatch: tester.binding.clock.stopwatch());
      await Future.delayed(const Duration(milliseconds: 100));
      return player;
    }))!;
    addTearDown(player.dispose);
    await tester.pump(); // Starts the clock
    return player;
  }

  /// How often the app is drawn in [ms] on a screen of 100 Hz.
  Future<int> draws(WidgetTester tester, int ms) async {
    var count = 0;
    for (var i = 0; i < ms ~/ 10; i++) {
      await tester.binding.delayed(const Duration(milliseconds: 10));
      if (!tester.binding.hasScheduledFrame) continue;
      count++;
      await tester.pump();
      // Decodes the next frame.
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 3)));
      await tester.idle();
    }
    return count;
  }

  testWidgets("GIFs only draw the app for new frames, and not at all while paused", (tester) async {
    final player = await open(tester);
    // One to ask for each of the 10 frames, and one to show it if it wasn't decoded before.
    expect(await draws(tester, 1000), inInclusiveRange(9, 21));

    player.isPlaying = false;
    expect(await draws(tester, 1000), 0);
    player.seek(const Duration(milliseconds: 250));
    expect(await draws(tester, 1000), 0);
    player.setRange(Duration.zero, const Duration(milliseconds: 300));
    player.speed = 2;
    expect(await draws(tester, 1000), 0);
  });

  testWidgets("GIFs keep their pace", (tester) async {
    final player = await open(tester);
    await draws(tester, 600); // Decodes all frames
    await draws(tester, 60000 - 600);
    // 60 s are 100 repetitions, so it's back at the start.
    final off = (player.position.inMilliseconds + 300) % 600 - 300;
    expect(off.abs(), lessThan(200));
  });

  testWidgets("GIFs don't jump when they are resumed or their speed changes", (tester) async {
    final player = await open(tester);
    await draws(tester, 150);
    player.isPlaying = false;
    final position = player.position;
    await draws(tester, 5000);
    expect(player.position, position);
    player.isPlaying = true;
    await draws(tester, 30);
    expect(player.position - position, lessThan(const Duration(milliseconds: 50)));

    player.seek(Duration.zero);
    await draws(tester, 90);
    player.speed = 5;
    await draws(tester, 10);
    expect(player.position, lessThan(const Duration(milliseconds: 100)));
    await draws(tester, 60);
    expect(player.position.inMilliseconds, inInclusiveRange(200, 400));
  });

  testWidgets("GIFs are resumed where they were paused within a long frame", (tester) async {
    final player = await open(tester, count: 2, expected: 2, duration: 2000);
    await draws(tester, 1500);
    player.isPlaying = false;
    expect(player.position.inMilliseconds, inInclusiveRange(1450, 1500));
    await draws(tester, 5000);
    player.isPlaying = true;
    await draws(tester, 400);
    expect(player.position, lessThan(const Duration(seconds: 2)));
    await draws(tester, 200);
    expect(player.position, greaterThanOrEqualTo(const Duration(seconds: 2)));

    // Twice as fast, and paused again right away.
    player.seek(Duration.zero);
    player.speed = 2;
    await draws(tester, 500);
    player.isPlaying = false;
    player.isPlaying = false;
    expect(player.position.inMilliseconds, inInclusiveRange(900, 1000));
  });

  testWidgets("GIFs continue while their speed and range are being changed", (tester) async {
    final player = await open(tester);
    for (var i = 0; i < 30; i++) {
      player.speed = 1 + i / 1000;
      player.setRange(Duration.zero, Duration(milliseconds: 600 - i));
      await draws(tester, 10);
    }
    expect(player.position.inMilliseconds, inInclusiveRange(250, 320));

    // Goes to the start of a range without the current position.
    player.setRange(const Duration(milliseconds: 400), const Duration(milliseconds: 600));
    await draws(tester, 20);
    expect(player.position.inMilliseconds, inInclusiveRange(400, 420));
  });

  testWidgets("GIFs wait while the app is hidden", (tester) async {
    await open(tester);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(await draws(tester, 1000), 0);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(await draws(tester, 1000), greaterThan(8));
  });

  testWidgets("damaged GIFs with less frames than expected are repeated", (tester) async {
    final player = await open(tester, count: 3);
    final positions = <int>{};
    for (var i = 0; i < 12; i++) {
      await draws(tester, 100);
      positions.add(player.position.inMilliseconds ~/ 100);
    }
    expect(positions, containsAll([0, 1, 2, 3, 4, 5]));
  });

  testWidgets("GIFs with a single frame are shown", (tester) async {
    final path = "${dir.path}/a.gif";
    File(path).writeAsBytesSync(img.encodeGif(img.Image(width: 4, height: 4)..clear(img.ColorRgb8(200, 0, 0))));
    final info = GifInfo(size: const Size(4, 4), frameDurations: const [Duration(milliseconds: 100)]);
    final pixels = await tester.runAsync(() async {
      final player = GifPlayer(path, info);
      await Future.delayed(const Duration(milliseconds: 200));
      final pixels = await player.image?.toByteData();
      player.dispose();
      return pixels;
    });
    expect(pixels?.getUint8(0), 200);
  });
}
