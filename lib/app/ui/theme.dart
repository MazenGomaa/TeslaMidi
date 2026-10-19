/// Design tokens and theme (docs/design.md §3). Colour reports state only:
/// orange = can reach the coil, red = stop / dropped, yellow and cyan =
/// signal; everything else is grey.
library;

import 'package:flutter/material.dart';

abstract final class Tokens {
  /// The app's ground: dark instrument grey.
  static const panel = Color(0xFF23292E);

  /// Text and icons on the panel; secondary text.
  static const legend = Color(0xFFE4E7EA);
  static const legendDim = Color(0xFF9AA3AB);

  /// The scope-like display (note view) only.
  static const display = Color(0xFF0C1013);
  static const displayFrame = Color(0xFF3A4249);
  static const graticule = Color(0xFF252D33);

  /// Scope channel 1: sent notes and pulses.
  static const traceYellow = Color(0xFFF2D43D);

  /// Scope channel 2: play-head, second voice, readouts on the display.
  static const traceCyan = Color(0xFF45CFE0);

  /// Armed: output can reach the coil.
  static const hazard = Color(0xFFF76707);
  static const onHazard = Color(0xFF14181B);

  /// Stop button and "dropped by limit" only.
  static const stopRed = Color(0xFFD63333);

  static const divider = Color(0xFF3A4249);

  /// Slightly raised controls on the panel.
  static const control = Color(0xFF2E353B);

  /// Faded (not sent) notes on the display.
  static Color faded(Color c) => c.withValues(alpha: 0.35);

  /// Channel swatches: trace colours first, then quiet greys and tints so
  /// colour still reads as "signal".
  static const channelColors = [
    traceYellow,
    traceCyan,
    Color(0xFFB8C27A),
    Color(0xFF7FB0BA),
    Color(0xFFC9A86A),
    Color(0xFF8E9DBF),
    Color(0xFFB98FA8),
    Color(0xFF9DB89A),
  ];

  /// Channel 10 (drums) is grey: it carries no pitch.
  static Color channel(int ch) => ch == 9
      ? legendDim
      : channelColors[(ch < 9 ? ch : ch - 1) % channelColors.length];

  /// Colour of a file track (colour by track): the channel palette by
  /// track index.
  static Color track(int t) => channelColors[t % channelColors.length];

  static const radius = 8.0;
  static const displayRadius = 4.0;

  /// The dark display box (scopes, readouts, event log): one definition
  /// instead of a copy per page.
  static final BoxDecoration displayBox = BoxDecoration(
    color: display,
    borderRadius: BorderRadius.circular(displayRadius),
    border: Border.all(color: displayFrame),
  );
  static const bigRadius = 16.0;
}

/// Numbers that do not jump while changing.
const tabular = [FontFeature.tabularFigures()];

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    surface: Tokens.panel,
    onSurface: Tokens.legend,
    onSurfaceVariant: Tokens.legendDim,
    primary: Tokens.legend,
    onPrimary: Tokens.panel,
    secondary: Tokens.legendDim,
    onSecondary: Tokens.panel,
    error: Tokens.stopRed,
    onError: Colors.white,
    outline: Tokens.divider,
    outlineVariant: Tokens.divider,
    surfaceContainerLowest: Tokens.display,
    surfaceContainerLow: Tokens.panel,
    surfaceContainer: Tokens.control,
    surfaceContainerHigh: Tokens.control,
    surfaceContainerHighest: Color(0xFF353D44),
    tertiary: Tokens.hazard,
    onTertiary: Tokens.onHazard,
  );
  final base = ThemeData(
    useMaterial3: true,
    // Denser than Material's default (user 2026-10-15: like MIDI Clef, the
    // player and live screens fit without scrolling).
    visualDensity: VisualDensity.compact,
    colorScheme: scheme,
    scaffoldBackgroundColor: Tokens.panel,
    fontFamily: 'Barlow',
    dividerColor: Tokens.divider,
  );
  TextStyle legend(double size, {FontWeight w = FontWeight.w500}) => TextStyle(
    fontFamily: 'BarlowSemiCondensed',
    fontSize: size,
    fontWeight: w,
    color: Tokens.legend,
  );
  TextStyle body(double size, {FontWeight w = FontWeight.w400}) => TextStyle(
    fontFamily: 'Barlow',
    fontSize: size,
    fontWeight: w,
    color: Tokens.legend,
  );
  // Compact scale (design.md §3, densified 2026-10-15): 12 · 14 · 16 · 18 ·
  // 22 · 30.
  final text = base.textTheme.copyWith(
    displaySmall: body(30, w: FontWeight.w600).copyWith(fontFeatures: tabular),
    headlineSmall: body(22, w: FontWeight.w600),
    titleLarge: body(18, w: FontWeight.w600),
    titleMedium: body(15, w: FontWeight.w600),
    bodyLarge: body(15),
    bodyMedium: body(14),
    bodySmall: body(12).copyWith(color: Tokens.legendDim),
    labelLarge: legend(14),
    labelMedium: legend(12),
    labelSmall: legend(12),
  );
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Tokens.radius),
  );
  return base.copyWith(
    textTheme: text.apply(
      bodyColor: Tokens.legend,
      displayColor: Tokens.legend,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Tokens.panel,
      foregroundColor: Tokens.legend,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 48,
      titleTextStyle: TextStyle(
        fontFamily: 'Barlow',
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: Tokens.legend,
      ),
    ),
    cardTheme: CardThemeData(
      color: Tokens.control,
      elevation: 0,
      shape: shape,
      margin: EdgeInsets.zero,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Tokens.panel,
      indicatorColor: Tokens.control,
      height: 56,
      labelTextStyle: WidgetStatePropertyAll(legend(12)),
      iconTheme: const WidgetStatePropertyAll(
        IconThemeData(color: Tokens.legend),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Tokens.control,
        foregroundColor: Tokens.legend,
        minimumSize: const Size(40, 40),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Tokens.legend,
        side: const BorderSide(color: Tokens.divider),
        minimumSize: const Size(40, 40),
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Tokens.legend,
        minimumSize: const Size(40, 40),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: Tokens.legend,
        minimumSize: const Size(40, 40),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? Tokens.panel : Tokens.legendDim,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? Tokens.legend : Tokens.control,
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: Tokens.legend,
      inactiveTrackColor: Tokens.divider,
      thumbColor: Tokens.legend,
      overlayColor: Color(0x22E4E7EA),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: Tokens.legend,
        selectedForegroundColor: Tokens.panel,
        foregroundColor: Tokens.legend,
        side: const BorderSide(color: Tokens.divider),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      isDense: true,
    ),
    dividerTheme: const DividerThemeData(color: Tokens.divider, space: 1),
    listTileTheme: const ListTileThemeData(iconColor: Tokens.legend),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Tokens.control,
      contentTextStyle: TextStyle(
        fontFamily: 'Barlow',
        color: Tokens.legend,
        fontSize: 16,
      ),
    ),
  );
}
