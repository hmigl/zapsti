import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/bench/bench.dart';

void main() {
  // Whether target sizes are of the photo as shown, or as stored, when EXIF rotates it.
  test("scaled decoding of a rotated photo", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final photo = File("${Platform.environment['HOME']}/.cache/10wh/bench/editor/p12.jpg").readAsBytesSync();
    final descriptor = await ImageDescriptor.encoded(
      await ImmutableBuffer.fromUint8List(Uint8List.fromList(withOrientation(photo, 6))),
    );
    printOnFailure("${descriptor.width}x${descriptor.height}");
    final codec = await descriptor.instantiateCodec(targetWidth: 384, targetHeight: 512);
    final image = (await codec.getNextFrame()).image;
    // ignore: avoid_print
    print("10WH descriptor ${descriptor.width}x${descriptor.height} decoded ${image.width}x${image.height}");
    expect([descriptor.width, descriptor.height, image.width, image.height], [3000, 4000, 384, 512]);
  });
}
