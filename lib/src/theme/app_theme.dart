import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'palette.dart';

/// The colors that Material has no role for.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({required this.active, required this.onActive});

  final Color active;
  final Color onActive;

  static AppColors of(BuildContext context) => Theme.of(context).extension<AppColors>()!;

  /// [picked] is the color the user chose in the settings. It is adjusted to stay readable, so it can differ a little
  /// from what they tapped.
  factory AppColors.resolve(Brightness brightness, {Color? picked}) {
    if (picked == null) {
      final palette = _paletteFor(brightness);
      return AppColors(active: palette.active, onActive: palette.onActive);
    }
    final scheme = ColorScheme.fromSeed(
      seedColor: picked,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
    );
    return AppColors(active: scheme.primary, onActive: scheme.onPrimary);
  }

  @override
  AppColors copyWith({Color? active, Color? onActive}) =>
      AppColors(active: active ?? this.active, onActive: onActive ?? this.onActive);

  @override
  AppColors lerp(AppColors? other, double t) => other == null
      ? this
      : AppColors(active: Color.lerp(active, other.active, t)!, onActive: Color.lerp(onActive, other.onActive, t)!);
}

/// Duration of a small reaction, or zero when the system asks for less motion.
Duration motion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150);

Palette _paletteFor(Brightness brightness) => brightness == Brightness.light ? Palette.light : Palette.dark;

/// [activeColor] is the user's choice: it only replaces [AppColors.active], never the main button.
ThemeData buildTheme(Brightness brightness, {Color? activeColor}) {
  final palette = _paletteFor(brightness);
  final opposite = brightness == Brightness.light ? Brightness.dark : Brightness.light;
  final colors = AppColors.resolve(brightness, picked: activeColor);
  Color tint(double amount, Color over) => Color.alphaBlend(palette.text.withValues(alpha: amount), over);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: palette.accent,
    onPrimary: palette.onAccent,
    primaryContainer: palette.surface,
    onPrimaryContainer: palette.text,
    secondary: palette.text,
    onSecondary: palette.background,
    secondaryContainer: palette.surface,
    onSecondaryContainer: palette.text,
    tertiary: palette.text,
    onTertiary: palette.background,
    tertiaryContainer: palette.surface,
    onTertiaryContainer: palette.text,
    error: palette.danger,
    onError: palette.onDanger,
    errorContainer: palette.surface,
    onErrorContainer: palette.danger,
    surface: palette.background,
    onSurface: palette.text,
    onSurfaceVariant: palette.textSoft,
    surfaceDim: palette.background,
    surfaceBright: palette.surface,
    surfaceContainerLowest: palette.background,
    surfaceContainerLow: palette.surface,
    surfaceContainer: palette.surface,
    surfaceContainerHigh: palette.surface,
    surfaceContainerHighest: tint(0.08, palette.surface),
    outline: palette.textSoft,
    outlineVariant: tint(0.12, palette.background),
    inverseSurface: palette.text,
    onInverseSurface: palette.background,
    inversePrimary: AppColors.resolve(opposite, picked: activeColor).active,
    surfaceTint: Colors.transparent,
  );

  final text = _textTheme(palette);
  const shape = RoundedRectangleBorder(borderRadius: Corner.medium);
  // In the dark theme, dialogs and sheets have almost the same tone as the dimmed screen behind them.
  final raisedSide = BorderSide(color: scheme.outlineVariant);
  const buttonSize = Size(64, 52);
  const buttonPadding = EdgeInsets.all(Space.md);

  WidgetStateProperty<Color?> whenSelected(Color selected, [Color? otherwise]) => WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.selected) && !states.contains(WidgetState.disabled) ? selected : otherwise,
  );

  return ThemeData(
    colorScheme: scheme,
    fontFamily: Palette.fontFamily,
    textTheme: text,
    scaffoldBackgroundColor: palette.background,
    extensions: [colors],
    appBarTheme: AppBarTheme(
      toolbarHeight: 64,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: palette.background,
      foregroundColor: palette.text,
      titleTextStyle: text.titleLarge,
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarBrightness: brightness,
        statusBarIconBrightness: opposite,
        systemNavigationBarColor: palette.background,
        systemNavigationBarIconBrightness: opposite,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: buttonSize, padding: buttonPadding, shape: shape),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: shape,
        elevation: 0,
        backgroundColor: palette.surface,
        foregroundColor: palette.text,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: buttonSize, padding: buttonPadding, shape: shape),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), shape: shape),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(Space.sm)),
        shape: const WidgetStatePropertyAll(shape),
        backgroundColor: whenSelected(colors.active),
        foregroundColor: whenSelected(colors.onActive),
        iconColor: whenSelected(colors.onActive),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: palette.accent,
      foregroundColor: palette.onAccent,
      elevation: 0,
      shape: shape,
    ),
    cardTheme: CardThemeData(color: palette.surface, elevation: 0, shape: shape),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.surface,
      shape: shape,
      labelTextStyle: WidgetStatePropertyAll(text.bodyLarge),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.background,
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyLarge,
      shape: RoundedRectangleBorder(borderRadius: Corner.medium, side: raisedSide),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.background,
      modalBackgroundColor: palette.background,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: Corner.sheet, side: raisedSide),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: shape,
      contentTextStyle: text.bodyLarge?.copyWith(color: palette.background),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.surface,
      floatingLabelStyle: WidgetStateTextStyle.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.error)
              ? palette.danger
              : states.contains(WidgetState.focused)
              ? colors.active
              : palette.textSoft,
        ),
      ),
      border: const OutlineInputBorder(borderRadius: Corner.medium, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: Corner.medium,
        borderSide: BorderSide(color: colors.active, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: Corner.medium,
        borderSide: BorderSide(color: palette.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: Corner.medium,
        borderSide: BorderSide(color: palette.danger, width: 2),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.active,
      selectionColor: colors.active.withValues(alpha: 0.3),
      selectionHandleColor: colors.active,
    ),
    switchTheme: SwitchThemeData(
      trackColor: whenSelected(colors.active),
      thumbColor: whenSelected(colors.onActive),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: whenSelected(colors.active),
      checkColor: whenSelected(colors.onActive),
    ),
    radioTheme: RadioThemeData(fillColor: whenSelected(colors.active)),
    // ignore: deprecated_member_use
    sliderTheme: SliderThemeData(year2023: false, inactiveTrackColor: tint(0.2, palette.background)),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.active,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: colors.active,
      unselectedLabelColor: palette.textSoft,
      indicatorColor: colors.active,
      dividerColor: scheme.outlineVariant,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1, thickness: 1),
  );
}

/// Four sizes only. Material asks for fifteen names, so several of them share a style.
TextTheme _textTheme(Palette palette) {
  TextStyle style(double size, FontWeight weight, double height, {double spacing = 0, Color? color}) => TextStyle(
    fontFamily: Palette.fontFamily,
    fontSize: size,
    fontWeight: weight,
    height: height,
    letterSpacing: spacing * size,
    color: color ?? palette.text,
  );

  final title = style(22, FontWeight.w600, 1.2, spacing: -0.02);
  final heading = style(20, FontWeight.w600, 1.2, spacing: -0.02);
  final label = style(16, FontWeight.w500, 1.3);
  final body = style(16, FontWeight.w400, 1.45);
  final caption = style(13, FontWeight.w400, 1.4, color: palette.textSoft);
  return TextTheme(
    displayLarge: title,
    displayMedium: title,
    displaySmall: title,
    headlineLarge: title,
    headlineMedium: title,
    headlineSmall: heading,
    titleLarge: heading,
    titleMedium: label,
    titleSmall: label,
    bodyLarge: body,
    bodyMedium: body,
    bodySmall: caption,
    labelLarge: label.copyWith(fontWeight: FontWeight.w600),
    labelMedium: caption,
    labelSmall: caption,
  );
}
