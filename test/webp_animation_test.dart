import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:stickers/src/video/gif_transcoder.dart';

import 'native.dart';

/// Checks how the frames of a sticker are drawn over each other when it's encoded again.
void main() {
  /// The colors in the middle of each quarter of the frames of [webp].
  List<List<List<int>>> quarters(Uint8List webp) {
    return [
      for (final frame in img.decodeWebP(webp)!.frames)
        [
          for (final (x, y) in [(128, 128), (384, 128), (128, 384), (384, 384)])
            switch (frame.getPixel(x, y)) {
              final pixel when pixel.a == 0 => [0, 0, 0, 0],
              final pixel => [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt(), pixel.a.toInt()],
            },
        ],
    ];
  }

  Future<void> expectFrames(List<_Frame> frames, List<List<List<int>>> expected) async {
    final actual = quarters(await GifTranscoder.fitSticker(_animation(frames)));
    expect(actual, hasLength(expected.length));
    for (var i = 0; i < expected.length; i++) {
      for (var j = 0; j < 4; j++) {
        for (var c = 0; c < 4; c++) {
          expect(actual[i][j][c], closeTo(expected[i][j][c], 6), reason: "frame $i, quarter $j, channel $c");
        }
      }
    }
  }

  const red = [255, 0, 0, 255], green = [0, 255, 0, 255], blue = [0, 0, 255, 255], none = [0, 0, 0, 0];

  group("Animated WebPs", () {
    test("keep what is around smaller frames", () async {
      await expectFrames(const [
        _Frame(0, 0, 64, red),
        _Frame(32, 0, 32, green),
        _Frame(0, 32, 32, blue, blend: false),
      ], [
        [red, red, red, red],
        [red, green, red, red],
        [red, green, blue, red],
      ]);
    });

    test("are cleared where the last frame says so", () async {
      await expectFrames(const [
        _Frame(0, 0, 64, red),
        _Frame(32, 0, 32, green, dispose: true),
        _Frame(0, 32, 32, blue, dispose: true),
        _Frame(0, 0, 32, green),
      ], [
        [red, red, red, red],
        [red, green, red, red],
        [red, none, blue, red],
        [green, none, none, red],
      ]);
    });

    test("start over after a whole frame that is cleared", () async {
      await expectFrames(const [
        _Frame(0, 0, 64, red, dispose: true),
        _Frame(32, 32, 32, green),
      ], [
        [red, red, red, red],
        [none, none, none, green],
      ]);
    });

    test("blend transparent frames, unless they replace what is below", () async {
      const half = [0, 0, 255, 128];
      await expectFrames(const [
        _Frame(0, 0, 64, red),
        _Frame(0, 0, 32, half),
        _Frame(32, 0, 32, none),
        _Frame(32, 32, 32, none, blend: false),
      ], [
        [red, red, red, red],
        [[127, 0, 128, 255], red, red, red],
        [[127, 0, 128, 255], red, red, none],
      ]);
    });

    test("have as many frames as before, in the same order", () async {
      // More than are decoded at once. Each one fills a quarter.
      const colors = [red, green, blue];
      final expected = <List<List<int>>>[];
      var last = [none, none, none, none];
      final frames = <_Frame>[];
      for (var i = 0; i < 50; i++) {
        final color = colors[i % 3];
        frames.add(_Frame(i % 2 * 32, i ~/ 2 % 2 * 32, 32, color));
        last = [...last]..[i % 4] = color;
        expected.add(last);
      }
      await expectFrames(frames, expected);
    });

    test("end before the first damaged frame", () async {
      const frames = [_Frame(0, 0, 64, red), _Frame(0, 0, 32, green), _Frame(32, 0, 32, blue, damaged: true)];
      await expectFrames(frames, [
        [red, red, red, red],
        [green, red, red, red],
      ]);
    });

    test("can't be read when incomplete", () async {
      final webp = _animation(const [_Frame(0, 0, 64, red), _Frame(0, 0, 32, green)]);
      await expectLater(GifTranscoder.fitSticker(webp.sublist(0, webp.length - 20)), throwsFormatException);
    });

    test("can't be read when the canvas is huge", () async {
      // The bytes of the first one don't fit in 32 bits.
      for (final size in [32768, 30000, 16383]) {
        final webp = _animation(const [_Frame(0, 0, 64, red), _Frame(0, 0, 32, green)], canvasSize: size);
        await expectLater(GifTranscoder.fitSticker(webp), throwsFormatException, reason: "$size");
      }
    });
  }, skip: skipWithoutNativeLibrary);
}

/// A square filled with [color], in an animation of 64x64 pixels unless it's given another size.
class _Frame {
  final int x, y, size;
  final List<int> color;
  final bool blend, dispose, damaged;

  const _Frame(this.x, this.y, this.size, this.color, {this.blend = true, this.dispose = false, this.damaged = false});
}

/// img.encodeWebP can't create frames that are smaller, blended or cleared.
Uint8List _animation(List<_Frame> frames, {int canvasSize = 64}) {
  List<int> number(int value, int bytes) => [for (var i = 0; i < bytes; i++) value >> (8 * i) & 255];
  List<int> chunk(String name, List<int> data) => [
    ...name.codeUnits, ...number(data.length, 4), ...data, if (data.length.isOdd) 0, //
  ];
  final chunks = [
    ...chunk("VP8X", [0x12, 0, 0, 0, ...number(canvasSize - 1, 3), ...number(canvasSize - 1, 3)]),
    ...chunk("ANIM", number(0, 6)),
    for (final frame in frames)
      ...chunk("ANMF", [
        ...number(frame.x ~/ 2, 3), ...number(frame.y ~/ 2, 3), //
        ...number(frame.size - 1, 3), ...number(frame.size - 1, 3), ...number(100, 3),
        (frame.blend ? 0 : 2) | (frame.dispose ? 1 : 0),
        ..._encode(frame),
      ]),
  ];
  return Uint8List.fromList([..."RIFF".codeUnits, ...number(chunks.length + 4, 4), ..."WEBP".codeUnits, ...chunks]);
}

/// The VP8L chunk of a still image.
Uint8List _encode(_Frame frame) {
  final [r, g, b, a] = frame.color;
  final webp = img.encodeWebP(
    img.Image(width: frame.size, height: frame.size, numChannels: 4)..clear(img.ColorRgba8(r, g, b, a)),
  );
  final start = String.fromCharCodes(webp).indexOf("VP8L");
  final data = Uint8List.fromList(webp.sublist(start));
  // Leaves the size, which is read before decoding.
  if (frame.damaged) data.fillRange(13, data.length, 0xff);
  return data;
}
