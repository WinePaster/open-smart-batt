/// OpenSmartBatt — status and theme colours for drawing TEXT (design 0117).
///
/// The amber, green, red and cyan the app is built on are bright: as a fill, a
/// line or an icon they read well on both themes, but as small text on the
/// light theme they reach only 1.5–3.1:1. This extension carries, for the light
/// theme, a darker version of each in the same hue that reaches 4.5:1 on every
/// background the app puts it on. In the dark theme each one IS the original
/// colour, which already reaches 4.5:1 there.
///
/// 🔴 The rule, in one sentence: a colour that draws the STROKES OF TEXT —
/// including the label of a button and the icon that shares its foreground —
/// is read from `context.textColors`; every fill, line, border and other icon
/// keeps `AppSemantics` / `context.accent`.
///
/// The names stay apart although some values coincide ([warn] is the amber
/// set's [accent], [event] its [accentSecondary]), for the reason given at
/// `AppSemantics`: a status colour that follows the user's theme is invisible
/// in the default theme and wrong in the other five.
library;

import 'package:flutter/material.dart';

import 'accent_theme.dart';
import 'app_theme.dart' show AppSemantics;

/// The text versions of the status and accent colours, for one brightness and
/// one accent set.
@immutable
class AppTextColors extends ThemeExtension<AppTextColors> {
  const AppTextColors({
    required this.warn,
    required this.good,
    required this.danger,
    required this.event,
    required this.accent,
    required this.accentSecondary,
  });

  /// Light theme. The status values are constants here; the accent pair is the
  /// chosen set's own ([AccentTheme.accentTextLight]).
  ///
  /// ⚠️ [warn] and [danger] sit exactly at 4.50:1 on their darkest background
  /// (the 12 % tag in a history row, the 9 % chip on a device row). Raising the
  /// alpha of a same-coloured wash can take them below it:
  /// `test/text_colour_contrast_test.dart` lists every wash.
  factory AppTextColors.light(AccentTheme a) => AppTextColors(
        warn: const Color(0xFF8C6013),
        good: const Color(0xFF17733A),
        danger: const Color(0xFFC62439),
        event: const Color(0xFF26746D),
        accent: a.accentTextLight,
        accentSecondary: a.accentSecondaryTextLight,
      );

  /// Dark theme: the original colours, unchanged.
  factory AppTextColors.dark(AccentTheme a) => AppTextColors(
        warn: AppSemantics.warn,
        good: AppSemantics.good,
        danger: AppSemantics.danger,
        event: AppSemantics.event,
        accent: a.accent,
        accentSecondary: a.accentSecondary,
      );

  /// Text for [AppSemantics.warn].
  final Color warn;

  /// Text for [AppSemantics.good].
  final Color good;

  /// Text for [AppSemantics.danger].
  final Color danger;

  /// Text for [AppSemantics.event].
  final Color event;

  /// Text for [AccentTheme.accent].
  final Color accent;

  /// Text for [AccentTheme.accentSecondary].
  final Color accentSecondary;

  @override
  AppTextColors copyWith({
    Color? warn,
    Color? good,
    Color? danger,
    Color? event,
    Color? accent,
    Color? accentSecondary,
  }) =>
      AppTextColors(
        warn: warn ?? this.warn,
        good: good ?? this.good,
        danger: danger ?? this.danger,
        event: event ?? this.event,
        accent: accent ?? this.accent,
        accentSecondary: accentSecondary ?? this.accentSecondary,
      );

  @override
  AppTextColors lerp(covariant AppTextColors? other, double t) {
    if (other == null) return this;
    return AppTextColors(
      warn: Color.lerp(warn, other.warn, t)!,
      good: Color.lerp(good, other.good, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      event: Color.lerp(event, other.event, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
    );
  }
}

/// `context.textColors` → the active [AppTextColors].
///
/// Falls back to the original colours, like `context.colors` and
/// `context.accent` fall back to theirs: it fires in widget tests that pump a
/// bare `MaterialApp`.
extension BuildContextTextColors on BuildContext {
  AppTextColors get textColors =>
      Theme.of(this).extension<AppTextColors>() ??
      AppTextColors.dark(accent);
}
