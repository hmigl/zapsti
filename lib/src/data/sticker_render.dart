import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:stickers/src/video/common.dart';
import 'package:stickers/src/widgets/cutout.dart';
import 'package:whatsapp_stickers_plus/whatsapp_stickers.dart';

/// Side length of a sticker in pixels.
const int stickerSize = 512;

const _methodChannel = MethodChannel('de.loicezt.stickers/methods');

/// Renders the editor layers in [layers] at sticker resolution, over [background] if given.
///
/// Only the parts of the background inside of [cutout] are drawn, unless it's empty.
///
/// The layers are captured from the editor canvas itself, so the sticker matches what the user sees.
Future<ui.Image> renderSticker(
  RenderRepaintBoundary layers, {
  File? background,
  List<CutoutOutline> cutout = const [],
}) async {
  final canvasSize = layers.size.width;
  final scale = stickerSize / canvasSize;
  final overlay = await layers.toImage(pixelRatio: scale);
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (background != null) {
      final image = await _decode(background);
      try {
        // The editor shows the background at its own size, shrunk to fit the canvas, in the top left corner.
        final fit = min(1.0, canvasSize / max(image.width, image.height)) * scale;
        const bounds = Rect.fromLTWH(0, 0, stickerSize * 1.0, stickerSize * 1.0);
        if (cutout.isNotEmpty) canvas.saveLayer(bounds, Paint());
        paintImage(
          canvas: canvas,
          rect: Rect.fromLTWH(0, 0, image.width * fit, image.height * fit),
          image: image,
          filterQuality: FilterQuality.medium,
        );
        if (cutout.isNotEmpty) {
          paintCutoutMask(canvas, bounds, cutout);
          canvas.restore();
        }
      } finally {
        image.dispose();
      }
    }
    // Rounding can make the overlay a pixel larger than the sticker, which gets cut off here.
    canvas.drawImage(overlay, Offset.zero, Paint());
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(stickerSize, stickerSize);
    } finally {
      picture.dispose();
    }
  } finally {
    overlay.dispose();
  }
}

/// Encodes [image] as a still WebP using the bundled libwebp.
Future<Uint8List> encodeWebp(ui.Image image, WebPConfig config) async {
  final rgba = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  final data = await _methodChannel.invokeMethod<Uint8List>('encodeWebp', {
    'rgba': rgba!.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
    'width': image.width,
    'height': image.height,
    'config': config.toMap(),
  });
  return data!;
}

/// Encodes [image] as a static sticker, with the best quality that fits WhatsApp's size limit.
Future<Uint8List> encodeStaticSticker(ui.Image image) =>
    encodeToFit((quality) => encodeWebp(image, WebPConfig(quality: quality.toDouble())));

/// Finds the best quality, from 1 to 100, with which what [encode] returns fits WhatsApp's size limit for static
/// stickers.
///
/// Settles for one that uses at least 90% of the limit, as looking further takes time without a visible difference. If
/// not even the lowest quality fits, its result is returned anyway, and explained when the pack is sent to WhatsApp.
Future<Uint8List> encodeToFit(Future<Uint8List> Function(int quality) encode) async {
  const limit = WhatsappStickerLimits.maxStaticStickerKb * 1024;
  var data = await encode(100);
  if (data.lengthInBytes <= limit) return data;
  Uint8List? best;
  var fits = 0;
  var tooHigh = 100;
  // Most photos that don't fit at 100 do at 90 or a bit more.
  for (var quality = 90; tooHigh - fits > 1; quality = (fits + tooHigh) ~/ 2) {
    data = await encode(quality);
    if (data.lengthInBytes > limit) {
      tooHigh = quality;
      continue;
    }
    best = data;
    fits = quality;
    if (data.lengthInBytes >= limit * .9) break;
  }
  return best ?? data;
}

Future<ui.Image> _decode(File file) async {
  final codec = await ui.instantiateImageCodec(await file.readAsBytes());
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}
