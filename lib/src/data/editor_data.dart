import 'package:flutter/cupertino.dart';
import 'package:stickers/src/data/storage.dart';
import 'package:stickers/src/globals.dart';
import 'package:stickers/src/pages/edit_page.dart';
import 'package:stickers/src/widgets/cutout.dart';

class EditorData {
  /// Absolute path of the background image or video.
  String background;
  List<EditorLayer> layers;

  /// The areas of the background to keep, which is itself saved whole. Empty when nothing is cut.
  List<CutoutOutline> cutout;

  EditorData({required this.background, required this.layers, this.cutout = const []});

  /// The background is stored relative to [packsDir].
  Map<String, dynamic> toJson() {
    return {
      'background': relativePath(background, packsDir),
      'layers': layers.map((layer) => layer.toJson()).toList(),
      if (cutout.isNotEmpty) 'cutout': cutout.map((outline) => outline.toJson()).toList(),
    };
  }

  factory EditorData.fromJson(Map<String, dynamic> map, GlobalKey rbKey) {
    return EditorData(
      background: resolvePath(map['background'] as String, packsDir),
      layers: (map['layers'] as List? ?? []).map((layer) => EditorLayer.fromJson(layer, rbKey)).toList(),
      cutout: (map['cutout'] as List? ?? []).map((outline) => CutoutOutline.fromJson(outline)).toList(),
    );
  }
}
