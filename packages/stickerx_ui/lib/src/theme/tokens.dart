import 'package:flutter/material.dart';

/// StickerX design tokens (see branding/BRAND.md).
@immutable
class SxColors extends ThemeExtension<SxColors> {
  const SxColors({
    required this.violet,
    required this.violetDeep,
    required this.coral,
    required this.sun,
    required this.mint,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.text,
    required this.textMuted,
    required this.danger,
    required this.warning,
    required this.checkerA,
    required this.checkerB,
  });

  final Color violet, violetDeep, coral, sun, mint;
  final Color bg, surface, surfaceAlt, border, text, textMuted;
  final Color danger, warning, checkerA, checkerB;

  static const light = SxColors(
    violet: Color(0xFF5B3DF5),
    violetDeep: Color(0xFF4127D9),
    coral: Color(0xFFFF5C7A),
    sun: Color(0xFFFFC53D),
    mint: Color(0xFF1FB98A),
    bg: Color(0xFFF6F5FA),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFEFEDF6),
    border: Color(0xFFE3E0EE),
    text: Color(0xFF15131D),
    textMuted: Color(0xFF625F75),
    danger: Color(0xFFD92D4B),
    warning: Color(0xFFB7791F),
    checkerA: Color(0xFFFFFFFF),
    checkerB: Color(0xFFE9E7F0),
  );

  static const dark = SxColors(
    violet: Color(0xFF7C66FF),
    violetDeep: Color(0xFF5B3DF5),
    coral: Color(0xFFFF6F8A),
    sun: Color(0xFFFFD166),
    mint: Color(0xFF2BD9A0),
    bg: Color(0xFF0E0D13),
    surface: Color(0xFF17161F),
    surfaceAlt: Color(0xFF201E2A),
    border: Color(0xFF2D2A3A),
    text: Color(0xFFF4F2FA),
    textMuted: Color(0xFFA29FB5),
    danger: Color(0xFFFF5C7A),
    warning: Color(0xFFFFC53D),
    checkerA: Color(0xFF2A2833),
    checkerB: Color(0xFF22202A),
  );

  @override
  SxColors copyWith() => this;

  @override
  SxColors lerp(SxColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return SxColors(
      violet: l(violet, other.violet),
      violetDeep: l(violetDeep, other.violetDeep),
      coral: l(coral, other.coral),
      sun: l(sun, other.sun),
      mint: l(mint, other.mint),
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surfaceAlt: l(surfaceAlt, other.surfaceAlt),
      border: l(border, other.border),
      text: l(text, other.text),
      textMuted: l(textMuted, other.textMuted),
      danger: l(danger, other.danger),
      warning: l(warning, other.warning),
      checkerA: l(checkerA, other.checkerA),
      checkerB: l(checkerB, other.checkerB),
    );
  }
}

abstract final class SxSpace {
  static const xxs = 2.0, xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 20.0;
  static const xxl = 24.0, x3 = 32.0, x4 = 48.0;
}

abstract final class SxRadius {
  static const input = 6.0, button = 10.0, card = 14.0, sheet = 20.0;
}

extension SxThemeX on BuildContext {
  SxColors get sx => Theme.of(this).extension<SxColors>()!;
}

/// Builds the StickerX Material theme. [compact] = desktop density.
ThemeData buildSxTheme(Brightness brightness, {required bool compact}) {
  final c = brightness == Brightness.dark ? SxColors.dark : SxColors.light;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.violet,
    onPrimary: Colors.white,
    primaryContainer: c.violet.withValues(alpha: 0.14),
    onPrimaryContainer: c.text,
    secondary: c.coral,
    onSecondary: Colors.white,
    tertiary: c.sun,
    onTertiary: const Color(0xFF15131D),
    error: c.danger,
    onError: Colors.white,
    surface: c.surface,
    onSurface: c.text,
    onSurfaceVariant: c.textMuted,
    surfaceContainerLowest: c.bg,
    surfaceContainerLow: c.bg,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.surfaceAlt,
    surfaceContainerHighest: c.surfaceAlt,
    outline: c.border,
    outlineVariant: c.border,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: c.bg,
    visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
    materialTapTargetSize:
        compact ? MaterialTapTargetSize.shrinkWrap : MaterialTapTargetSize.padded,
    extensions: [c],
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    splashFactory: compact ? NoSplash.splashFactory : InkSparkle.splashFactory,
  );
  final t = base.textTheme;
  final text = t.copyWith(
    displaySmall: t.displaySmall?.copyWith(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.5),
    titleLarge: t.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.2),
    titleMedium: t.titleMedium?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
    bodyMedium: t.bodyMedium?.copyWith(fontSize: 14),
    labelLarge: t.labelLarge?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
    labelMedium: t.labelMedium?.copyWith(fontSize: 12, fontWeight: FontWeight.w500),
    labelSmall: t.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.6),
  ).apply(bodyColor: c.text, displayColor: c.text);
  final btnHeight = compact ? 34.0 : 48.0;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(SxRadius.button));
  return base.copyWith(
    textTheme: text,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(0, btnHeight),
        shape: shape,
        textStyle: text.labelLarge,
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 20),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(0, btnHeight),
        shape: shape,
        side: BorderSide(color: c.border),
        foregroundColor: c.text,
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: Size(0, btnHeight), shape: shape, textStyle: text.labelLarge),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(compact ? 6 : 12)),
        minimumSize: Size.square(compact ? 30 : 44),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: compact,
      filled: true,
      fillColor: c.surfaceAlt,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SxRadius.input), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SxRadius.input),
          borderSide: BorderSide(color: c.violet, width: 1.5)),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: compact ? 3 : 4,
      activeTrackColor: c.violet,
      inactiveTrackColor: c.border,
      thumbColor: c.violet,
      overlayShape: compact ? SliderComponentShape.noOverlay : null,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: compact ? 6 : 10),
    ),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SxRadius.card), side: BorderSide(color: c.border)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(SxRadius.sheet)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(SxRadius.sheet))),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      decoration: BoxDecoration(color: c.text, borderRadius: BorderRadius.circular(6)),
      textStyle: TextStyle(color: c.bg, fontSize: 12),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.text,
      contentTextStyle: TextStyle(color: c.bg),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(SxRadius.button)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.surfaceAlt,
      selectedColor: c.violet.withValues(alpha: 0.18),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(SxRadius.button)),
    ),
  );
}
