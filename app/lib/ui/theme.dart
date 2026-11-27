import 'package:material_ui/material_ui.dart';

/// "Clinical Calm": near-black + warm charcoal + beige, soft traffic lights.
@immutable
class OcColors extends ThemeExtension<OcColors> {
  final Color bg, surface, surfaceHigh, line, ink, inkSoft, inkMuted;
  final Color good, watch, alert; // sage, ochre, terracotta
  final Color heatLow, heatHigh; // foot heatmap ramp

  const OcColors({
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.line,
    required this.ink,
    required this.inkSoft,
    required this.inkMuted,
    required this.good,
    required this.watch,
    required this.alert,
    required this.heatLow,
    required this.heatHigh,
  });

  static const dark = OcColors(
    bg: Color(0xFF0E0D0B),
    surface: Color(0xFF1A1815),
    surfaceHigh: Color(0xFF24211D),
    line: Color(0xFF3A342C),
    ink: Color(0xFFE8DCC4),
    inkSoft: Color(0xFFB8A88A),
    inkMuted: Color(0xFF7E7362),
    good: Color(0xFF8FAE8B),
    watch: Color(0xFFD4A256),
    alert: Color(0xFFC9694A),
    heatLow: Color(0xFF3A342C),
    heatHigh: Color(0xFFC9694A),
  );

  static const light = OcColors(
    bg: Color(0xFFF3EBDD),
    surface: Color(0xFFFBF6EC),
    surfaceHigh: Color(0xFFEDE3D1),
    line: Color(0xFFD9CCB4),
    ink: Color(0xFF16130F),
    inkSoft: Color(0xFF5E5444),
    inkMuted: Color(0xFF8C806C),
    good: Color(0xFF5E8A5A),
    watch: Color(0xFFB07F2C),
    alert: Color(0xFFB0502F),
    heatLow: Color(0xFFE3D6BE),
    heatHigh: Color(0xFFB0502F),
  );

  /// Heatmap colour for a load in % body weight (0 -> low, >= 60 -> high).
  Color heat(double pct) {
    final t = (pct / 60).clamp(0.0, 1.0);
    final mid = Color.lerp(heatLow, ink, 0.55)!;
    return t < 0.5
        ? Color.lerp(heatLow, mid, t * 2)!
        : Color.lerp(mid, heatHigh, (t - 0.5) * 2)!;
  }

  @override
  OcColors copyWith() => this;

  @override
  OcColors lerp(ThemeExtension<OcColors>? other, double t) =>
      other is OcColors && t > 0.5 ? other : this;
}

extension OcTheme on BuildContext {
  OcColors get oc => Theme.of(this).extension<OcColors>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

const _serif = 'Fraunces';
const _sans = 'Inter';
const tabular = [FontFeature.tabularFigures()];

TextStyle _s(String family, double size, double weight, Color c, {double? h, double ls = 0}) =>
    TextStyle(
      fontFamily: family,
      fontSize: size,
      fontWeight: FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
      fontVariations: [FontVariation.weight(weight)],
      color: c,
      height: h,
      letterSpacing: ls,
    );

ThemeData buildTheme(Brightness b) {
  final c = b == Brightness.dark ? OcColors.dark : OcColors.light;
  final scheme = ColorScheme(
    brightness: b,
    primary: c.ink,
    onPrimary: c.bg,
    secondary: c.inkSoft,
    onSecondary: c.bg,
    error: c.alert,
    onError: c.bg,
    surface: c.surface,
    onSurface: c.ink,
    surfaceContainerHighest: c.surfaceHigh,
    outline: c.line,
  );
  final text = TextTheme(
    displayLarge: _s(_serif, 56, 500, c.ink, h: 1.0, ls: -1),
    displayMedium: _s(_serif, 40, 500, c.ink, h: 1.05, ls: -0.5),
    displaySmall: _s(_serif, 32, 500, c.ink, h: 1.1),
    headlineMedium: _s(_serif, 26, 500, c.ink, h: 1.15),
    headlineSmall: _s(_serif, 22, 500, c.ink, h: 1.2),
    titleLarge: _s(_serif, 20, 500, c.ink),
    titleMedium: _s(_sans, 16, 600, c.ink),
    titleSmall: _s(_sans, 14, 600, c.ink),
    bodyLarge: _s(_sans, 16, 400, c.ink, h: 1.45),
    bodyMedium: _s(_sans, 14, 400, c.inkSoft, h: 1.45),
    bodySmall: _s(_sans, 12, 400, c.inkMuted, h: 1.4),
    labelLarge: _s(_sans, 14, 600, c.ink, ls: 0.2),
    labelMedium: _s(_sans, 12, 600, c.inkSoft, ls: 0.6),
    labelSmall: _s(_sans, 11, 500, c.inkMuted, ls: 0.8),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    fontFamily: _sans,
    textTheme: text,
    extensions: [c],
    dividerTheme: DividerThemeData(color: c.line, thickness: 0.6, space: 1),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: c.line, width: 0.6),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.headlineSmall,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.surface,
      indicatorColor: c.surfaceHigh,
      elevation: 0,
      height: 68,
      labelTextStyle: WidgetStatePropertyAll(text.labelSmall),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? c.ink : c.inkMuted,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.ink,
        foregroundColor: c.bg,
        minimumSize: const Size(64, 52),
        textStyle: text.labelLarge,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.ink,
        side: BorderSide(color: c.line),
        minimumSize: const Size(64, 52),
        textStyle: text.labelLarge,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surfaceHigh,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: c.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: c.line),
      ),
      labelStyle: text.bodyMedium,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.surfaceHigh,
      side: BorderSide(color: c.line),
      labelStyle: text.labelMedium,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
