import 'package:flutter/material.dart';

/// The look of one project: the only theme file to change when copying the kit.
class Palette {
  const Palette({
    required this.background,
    required this.surface,
    required this.text,
    required this.textSoft,
    required this.accent,
    required this.onAccent,
    required this.active,
    required this.onActive,
    required this.danger,
    required this.onDanger,
  });

  final Color background;
  final Color surface;
  final Color text;
  final Color textSoft;

  /// The main button, one per screen.
  final Color accent;
  final Color onAccent;

  /// Whatever is selected or active, and nothing else.
  final Color active;
  final Color onActive;

  final Color danger;
  final Color onDanger;

  static const fontFamily = 'Geist';

  static const light = Palette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF1F2F4),
    text: Color(0xFF15171A),
    textSoft: Color(0xFF5E646D),
    accent: Color(0xFF15171A),
    onAccent: Color(0xFFFFFFFF),
    active: Color(0xFF2F5BEA),
    onActive: Color(0xFFFFFFFF),
    danger: Color(0xFFB3261E),
    onDanger: Color(0xFFFFFFFF),
  );

  static const dark = Palette(
    background: Color(0xFF0D0E10),
    surface: Color(0xFF191B1F),
    text: Color(0xFFF0F1F3),
    textSoft: Color(0xFF9AA1AB),
    accent: Color(0xFFF0F1F3),
    onAccent: Color(0xFF0D0E10),
    active: Color(0xFF8FA8FF),
    onActive: Color(0xFF0B1233),
    danger: Color(0xFFFF9A91),
    onDanger: Color(0xFF3B0907),
  );
}

abstract final class Space {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

abstract final class Corner {
  static const small = BorderRadius.all(Radius.circular(6));
  static const medium = BorderRadius.all(Radius.circular(10));

  /// Sheets, which only show their top corners.
  static const sheet = BorderRadius.vertical(top: Radius.circular(20));
}
