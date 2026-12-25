import 'package:flutter/material.dart';

/// A single line that shrinks when it's too wide, instead of breaking in the middle of a word.
///
/// For the labels of buttons that share a row, which don't fit with large fonts or in some languages.
class FittedLabel extends StatelessWidget {
  const FittedLabel(this.text, {super.key, this.style, this.alignment = Alignment.center});

  final String text;
  final TextStyle? style;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: alignment,
    child: Text(text, maxLines: 1, style: style),
  );
}
