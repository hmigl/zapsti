import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:stickers/src/widgets/cutout.dart';

const _methodChannel = MethodChannel('de.loicezt.stickers/methods');

/// Finds the main subject of [photo] without it leaving the phone, or returns null when there is none.
Future<SubjectMask?> findSubject(File photo) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(await photo.readAsBytes());
  // Decoded here to be rotated like the photo is shown. The model needs it stretched into a square.
  final codec = await ui.instantiateImageCodecFromBuffer(
    buffer,
    targetWidth: SubjectMask.side,
    targetHeight: SubjectMask.side,
  );
  final ByteData? pixels;
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      pixels = await image.toByteData();
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
  final mask = await _methodChannel.invokeMethod<Uint8List>('findSubject', Uint8List.sublistView(pixels!));
  final subject = SubjectMask(mask!);
  return subject.isEmpty ? null : subject;
}
