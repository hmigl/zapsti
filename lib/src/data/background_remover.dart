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
      pixels = await _toPixels(image);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
  final mask = await _methodChannel.invokeMethod<Uint8List>('findSubject', Uint8List.sublistView(pixels!));
  final subject = SubjectMask(mask!);
  return subject.isEmpty ? null : subject.normalized();
}

/// The RGBA pixels of [image], with gray where it's transparent, as a dark subject would be lost on black.
Future<ByteData?> _toPixels(ui.Image image) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFF808080), ui.BlendMode.src)
    ..drawImage(image, ui.Offset.zero, ui.Paint());
  final picture = recorder.endRecording();
  try {
    final opaque = await picture.toImage(image.width, image.height);
    try {
      return await opaque.toByteData();
    } finally {
      opaque.dispose();
    }
  } finally {
    picture.dispose();
  }
}
