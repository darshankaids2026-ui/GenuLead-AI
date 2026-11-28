import 'package:material_ui/material_ui.dart';

/// Muted black + beige palette. Status accents are used sparingly.
class OcColors {
  OcColors._();
  static const background = Color(0xFFF6F1E8);
  static const card = Color(0xFFEDE4D3);
  static const cardDeep = Color(0xFFE4D8C3);
  static const ink = Color(0xFF1D1C1A);
  static const inkSoft = Color(0xFF6F675C);
  static const line = Color(0xFFD6C9B2);
  static const beigeIcon = Color(0xFFE9DFCC);
  static const surface = Color(0xFFFBF8F2);

  static const good = Color(0xFFA8B5A0); // sage
  static const watch = Color(0xFFC9A48A); // clay
  static const attention = Color(0xFFC98B86); // muted rose

  /// Heel / ball / toe series colours (ink tints, readable side by side).
  static const heel = ink;
  static const ball = Color(0xFF8C7E69);
  static const toe = Color(0xFFB9A98E);
}

class OcRadius {
  OcRadius._();
  static const card = 24.0;
  static const pill = 32.0;
}

const serif = 'Newsreader';
const sans = 'Manrope';

TextTheme _textTheme() {
  const ink = OcColors.ink;
  return const TextTheme(
    displayLarge: TextStyle(fontFamily: serif, fontSize: 40, height: 1.08, fontWeight: FontWeight.w500, color: ink, letterSpacing: -0.6),
    displayMedium: TextStyle(fontFamily: serif, fontSize: 34, height: 1.1, fontWeight: FontWeight.w500, color: ink, letterSpacing: -0.4),
    headlineMedium: TextStyle(fontFamily: serif, fontSize: 28, height: 1.15, fontWeight: FontWeight.w500, color: ink),
    headlineSmall: TextStyle(fontFamily: serif, fontSize: 24, height: 1.2, fontWeight: FontWeight.w500, color: ink),
    titleLarge: TextStyle(fontFamily: serif, fontSize: 21, height: 1.2, fontWeight: FontWeight.w500, color: ink),
    titleMedium: TextStyle(fontFamily: sans, fontSize: 16, fontWeight: FontWeight.w600, color: ink),
    titleSmall: TextStyle(fontFamily: sans, fontSize: 14, fontWeight: FontWeight.w600, color: ink),
    bodyLarge: TextStyle(fontFamily: sans, fontSize: 16, height: 1.45, color: ink),
    bodyMedium: TextStyle(fontFamily: sans, fontSize: 14, height: 1.45, color: ink),
    bodySmall: TextStyle(fontFamily: sans, fontSize: 12, height: 1.4, color: OcColors.inkSoft),
    labelLarge: TextStyle(fontFamily: sans, fontSize: 15, fontWeight: FontWeight.w600, color: ink),
    labelMedium: TextStyle(fontFamily: sans, fontSize: 13, fontWeight: FontWeight.w500, color: OcColors.inkSoft),
    labelSmall: TextStyle(fontFamily: sans, fontSize: 11, fontWeight: FontWeight.w500, color: OcColors.inkSoft, letterSpacing: 0.2),
  );
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: OcColors.ink,
    brightness: Brightness.light,
  ).copyWith(
    primary: OcColors.ink,
    onPrimary: OcColors.background,
    secondary: OcColors.inkSoft,
    surface: OcColors.background,
    onSurface: OcColors.ink,
    surfaceContainerHighest: OcColors.cardDeep,
    error: const Color(0xFF9E4F49),
    outline: OcColors.line,
  );
  final text = _textTheme();
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: OcColors.background,
    fontFamily: sans,
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: OcColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      foregroundColor: OcColors.ink,
      titleTextStyle: text.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: OcColors.ink,
        foregroundColor: OcColors.background,
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OcRadius.pill)),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: OcColors.ink,
        side: const BorderSide(color: OcColors.ink, width: 1.2),
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OcRadius.pill)),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: OcColors.ink, textStyle: text.labelLarge),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: OcColors.card,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: OcColors.ink, width: 1.2),
      ),
      labelStyle: text.labelMedium,
      floatingLabelStyle: text.labelMedium?.copyWith(color: OcColors.ink),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? OcColors.background : OcColors.inkSoft,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? OcColors.ink : OcColors.cardDeep,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: OcColors.ink,
      contentTextStyle: text.bodyMedium?.copyWith(color: OcColors.background),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: const DividerThemeData(color: OcColors.line, thickness: 1, space: 1),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: OcColors.ink),
  );
}
