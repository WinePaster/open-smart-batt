/// OpenSmartBatt — industrial theme (light / dark).
///
/// Colors/typography lifted from the project's own UI mockup (mockup/index.html
/// CSS `:root`): carbon background, thin frames, amber accent, cyan secondary,
/// tabular-numeric monospace for readouts. Portrait-locked app.
///
/// THREE kinds of colour, and the difference between them is who decides:
///
/// * **neutrals** — [AppPalette], decided by light/dark, read via
///   `context.colors`;
/// * **status** — [AppSemantics], decided by us and never changed, read
///   directly because they are `const`;
/// * **accent** — [AccentTheme] (`accent_theme.dart`), decided by the USER
///   since design 0064, read via `context.accent`.
///
/// A colour of the last two kinds that draws TEXT is read from
/// `context.textColors` instead ([AppTextColors], `text_colors.dart`): the same
/// hue, dark enough to read on the light theme (design 0117).
///
/// All of the context-driven ones are [ThemeExtension]s on the same
/// [ThemeData], so every widget — Material and custom-painted alike — follows
/// the effective brightness AND the chosen accent from one lookup.
///
/// ⚠️ The accent used to live here as `AppColors.amber`, `const` so that
/// accent-only widgets could stay `const`. That was the point of it, and
/// design 0064 is what it cost: those `const` constructors had to come apart
/// one by one before the colour could vary at runtime.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/app_settings.dart' show AppTextSize;

import 'accent_theme.dart';
import 'card_style.dart';
import 'text_colors.dart';

export 'accent_theme.dart';
export 'card_style.dart';
export 'text_colors.dart';

/// The pre-design-0064 brand palette: the DEFAULT accent set, spelled out.
///
/// 🔴 Not for use in widgets. Live accent colours come from `context.accent`
/// ([AccentTheme]); these constants remain only as the source of
/// [AccentTheme.amber]'s values and as the anchor for the test that proves an
/// upgrading user's app did not repaint itself (G3). A widget that reads
/// `AppColors.amber` is a widget that ignores the user's choice —
/// `accent_classification_test.dart` fails the build for it.
class AppColors {
  AppColors._();

  static const Color amber = Color(0xFFF6A821); // --amber (accent / gauge)
  static const Color amberDark = Color(0xFFC8861A); // --amber-d
  static const Color cyan = Color(0xFF46D4C8); // --cyan (secondary)

  /// Foreground used on top of amber fills (mockup `#1a1205`).
  static const Color onAmber = Color(0xFF1A1205);

  // 📌 `onCyan` (#051A18) lived here for exactly one commit. Design 0064 Q10
  // introduced it to repair `ColorScheme.onSecondary`, which had been carrying
  // [onAmber] while `secondary` was [cyan]. Q1 then made `secondary` part of
  // the accent set, so its foreground had to become part of the set too — and
  // criterion V3 (`accent_theme.dart`) is what makes ONE `onAccent` legitimate
  // on both of a set's colours, checked per set rather than assumed. The
  // constant went away; the requirement it stood for is now enforced per
  // theme, and `theme_color_scheme_test.dart` drives a NON-amber set so the
  // old flaw cannot come back unnoticed.

}

/// Colours that state a STATUS. The user never picks these.
///
/// Every value here is byte-for-byte what [AppColors] carried before design
/// 0064 split them out, and that is the whole point: the split is not about
/// pixels, it is about *who is allowed to change them*. Once the accent belongs
/// to the user, a status colour that followed the accent would let two states
/// render identically — pick green and `CONNECTING` becomes `CONNECTED`; pick
/// red and "warning" becomes "locked".
///
/// 🔴 [warn] duplicating [AppColors.amber], and [event] duplicating
/// [AppColors.cyan], is deliberate and must survive tidy-ups. One constant
/// doing two jobs is exactly how the next person re-merges them: they see the
/// accent being themed, take the status sites along with it, and in the default
/// amber theme NOT ONE PIXEL CHANGES — every widget test, every golden, every
/// eyeball passes. The separate name is the only thing that makes that mistake
/// visible in a diff, and `accent_classification_test.dart` is the only thing
/// that makes it visible in CI.
class AppSemantics {
  AppSemantics._();

  /// Healthy / connected / charging (mockup `--good`).
  static const Color good = Color(0xFF5AD27E);

  /// Fault / offline / destructive (mockup `--danger`).
  static const Color danger = Color(0xFFFF5765);

  /// Caution: connecting, stale, held, discharging, advisory notes.
  /// Same value as [AppColors.amber]; see the class doc.
  static const Color warn = Color(0xFFF6A821);

  /// A logged event, as opposed to normal or warning (history rows) — and the
  /// "fair" rung of GPS signal quality. Same value as [AppColors.cyan].
  static const Color event = Color(0xFF46D4C8);
}

/// Neutral palette that flips between light and dark. Attached to [ThemeData]
/// via [ThemeData.extensions]; read through [BuildContextPalette.colors].
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.panel,
    required this.panel2,
    required this.line,
    required this.line2,
    required this.text,
    required this.muted,
  });

  /// Scaffold / canvas background (mockup `--bg`).
  final Color bg;

  /// Card / panel surface (mockup `--panel`).
  final Color panel;

  /// Inset / secondary surface (mockup `--panel2`).
  final Color panel2;

  /// Hairline / divider (mockup `--line`).
  final Color line;

  /// Slightly stronger hairline (mockup `--line2`).
  final Color line2;

  /// Primary foreground text (mockup `--txt`).
  final Color text;

  /// Muted / secondary text (mockup `--muted`).
  final Color muted;

  /// Dark neutrals — the original industrial values.
  static const AppPalette dark = AppPalette(
    bg: Color(0xFF0B0D11),
    panel: Color(0xFF14171D),
    panel2: Color(0xFF1B1F27),
    line: Color(0xFF2A3039),
    line2: Color(0xFF363D48),
    text: Color(0xFFE8EDF4),
    muted: Color(0xFF838D9C),
  );

  /// Light neutrals — high-contrast counterpart (DEFAULT theme).
  static const AppPalette light = AppPalette(
    bg: Color(0xFFF4F6FA),
    panel: Color(0xFFFFFFFF),
    panel2: Color(0xFFEDF0F5),
    line: Color(0xFFD4DAE3),
    line2: Color(0xFFC1C9D5),
    text: Color(0xFF11151B),
    muted: Color(0xFF656E7B),
  );

  @override
  AppPalette copyWith({
    Color? bg,
    Color? panel,
    Color? panel2,
    Color? line,
    Color? line2,
    Color? text,
    Color? muted,
  }) =>
      AppPalette(
        bg: bg ?? this.bg,
        panel: panel ?? this.panel,
        panel2: panel2 ?? this.panel2,
        line: line ?? this.line,
        line2: line2 ?? this.line2,
        text: text ?? this.text,
        muted: muted ?? this.muted,
      );

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    return AppPalette(
      bg: Color.lerp(bg, other.bg, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panel2: Color.lerp(panel2, other.panel2, t)!,
      line: Color.lerp(line, other.line, t)!,
      line2: Color.lerp(line2, other.line2, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
    );
  }
}

/// `context.colors` → the active [AppPalette]. Falls back to dark if (somehow)
/// no extension is attached.
extension BuildContextPalette on BuildContext {
  AppPalette get colors =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.dark;
}

/// Reusable text styles. Monospace family list mirrors the mockup `--mono`.
///
/// These carry NEUTRAL colors, so they are methods taking a [BuildContext]:
/// the color follows the active [AppPalette].
///
/// 🔑 That existing signature is what let design 0054's `dense` shell shrink
/// values with NO change at any call site: the two VALUE styles multiply their
/// size by `context.cardValueSize`, which reads the nearest [CardStyleScope] and
/// answers 1.0 when there is none. The heading and label styles deliberately do
/// not — see [CardShellTokens.valueScale].
class AppTextStyles {
  AppTextStyles._();

  static const List<String> monoFallback = [
    'SF Mono',
    'Roboto Mono',
    'JetBrains Mono',
    'monospace',
  ];

  /// Large gauge readout (mockup `.ring .num`).
  static TextStyle gaugeValue(BuildContext context) => TextStyle(
        fontSize: context.cardValueSize(50),
        height: 1.0,
        fontWeight: FontWeight.w700,
        letterSpacing: -1,
        color: context.colors.text,
      );

  /// Readout-grid value (mockup `.stat .v`), tabular numerals.
  static TextStyle statValue(BuildContext context) => TextStyle(
        fontFamilyFallback: monoFallback,
        fontFeatures: const [FontFeature.tabularFigures()],
        fontSize: context.cardValueSize(23),
        fontWeight: FontWeight.w600,
        letterSpacing: -0.5,
        color: context.colors.text,
      );

  /// Section header (mockup `.card h3`): uppercase, muted, wide tracking.
  static TextStyle cardHeading(BuildContext context) => TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 2,
        color: context.colors.muted,
      );

  /// Small muted label (mockup `.stat .k`).
  static TextStyle label(BuildContext context) => TextStyle(
        fontSize: 10,
        letterSpacing: 1,
        color: context.colors.muted,
      );

  /// Monospace data line (mockup `.mono`).
  static TextStyle mono(BuildContext context) => TextStyle(
        fontFamilyFallback: monoFallback,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: context.colors.text,
      );
}

/// Builds the app-wide [ThemeData] for light and dark.
class AppTheme {
  AppTheme._();

  /// Standard card padding (mockup `.card { padding: 15px }`).
  static const EdgeInsets cardPadding = EdgeInsets.all(15);

  /// The app's own text-size bump for [AppTextSize.large], applied on top of
  /// the OS setting in `app.dart`. It has been 1.15 since the first build;
  /// naming it means the gauge sizing below can tell "the user enlarged their
  /// system font" apart from "the app renders 15 % larger", which a bare
  /// literal could not.
  ///
  /// 🔴 Since the two-level text size (2026-11-13) this is the LARGE factor,
  /// not "the" factor. Code that needs to undo the app-side bump must ask
  /// [AppTextScaleScope.factorOf] for the one actually in force — dividing by
  /// this constant under Small would read the missing 15 % as the user having
  /// SHRUNK their system font.
  static const double baseTextScale = 1.15;

  /// The app-side factor for a text-size choice: [baseTextScale] for Large
  /// (today's rendering), 1.0 for Small (the OS size alone).
  static double appTextScaleFor(AppTextSize size) => switch (size) {
        AppTextSize.large => baseTextScale,
        AppTextSize.small => 1.0,
      };

  /// The text scaler the whole app runs under, given the OS one.
  ///
  /// * Large: the OS scale times [baseTextScale], collapsed to a linear scaler
  ///   — byte-for-byte what `main.dart` did before the setting existed.
  /// * Small: the OS scaler itself, untouched. "The same size as the OS
  ///   setting" taken literally — including a non-linear OS scaler (Android
  ///   14+), which a `linear(scale(1))` rebuild would flatten.
  static TextScaler applyAppTextScale(TextScaler os, AppTextSize size) =>
      switch (size) {
        AppTextSize.large =>
          TextScaler.linear(os.scale(1) * appTextScaleFor(size)),
        AppTextSize.small => os,
      };

  /// How much the USER has enlarged text, relative to the app-side factor in
  /// force ([AppTextScaleScope.factorOf]). 1.0 means they left their system
  /// font alone — under EITHER text size.
  static double userTextScale(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) /
      AppTextScaleScope.factorOf(context);

  /// Dial diameter for [PvltGauge] given the card's inner width.
  ///
  /// The centre readout sits in a `FittedBox(scaleDown)` bounded by 0.66 × this
  /// diameter, so the dial — NOT the text scale — is what caps the headline
  /// number. Measured 2026-08-03: with a fixed cap the readout box was
  /// 135.96 × 24.72 px at every text scale from 1.0 to 2.0, i.e. the one number
  /// a user most wants larger was the one number that never responded.
  ///
  /// So the cap grows with the user's own text scale, bounded by the width
  /// actually available. It never SHRINKS below [gaugeMaxDiameter]: a user who
  /// picks a smaller system font is asking for more content per screen, not for
  /// a smaller instrument, and shrinking the dial would move the default layout
  /// for a case nobody reported.
  /// ⚠️ The growth multiplies BOTH the natural size and the cap. Raising only
  /// the cap looks equivalent and is not: on a 390 pt screen the natural size
  /// is 244.2 px, so a raised cap alone moved the dial by 4.2 px and the
  /// readout by half a point — a change the user could not see.
  static double gaugeDiameter(BuildContext context, double available) {
    final growth = math.max(1.0, userTextScale(context));
    final cap = math.min(available, gaugeMaxDiameter * growth);
    return (available * 0.74 * growth)
        .clamp(gaugeMinDiameter, math.max(cap, gaugeMinDiameter));
  }

  /// Dial diameter bounds (mockup dial = 206 px at a 320 px card).
  static const double gaugeMinDiameter = 180;
  static const double gaugeMaxDiameter = 240;

  /// Corner radius scale — THREE tiers, and only three.
  ///
  /// The app had drifted to twelve distinct radii (1, 3, 4, 5, 7, 8, 9, 10, 11,
  /// 14, 16, 24). Neighbouring blocks a pixel apart do not read as "designed",
  /// they read as square-ish corners next to round ones. Pick the tier by the
  /// element's role, never by eye:
  ///
  /// * [radiusLg] — cards and panels (the mockup's 12px)
  /// * [radiusMd] — blocks inside a card: buttons, inputs, tiles, list rows
  /// * [radiusSm] — small chips, badges, tags
  ///
  /// DELIBERATE EXCEPTIONS, which are shapes rather than blocks and must NOT be
  /// folded into the scale:
  /// * hairline indicator bars (signal bars, DVOL bars) use 1–3 px purely to
  ///   soften a 3 px-wide sliver;
  /// * the 96×96 Bluetooth badge on the disconnected screen uses 24 px, a
  ///   squircle whose radius is proportional to its own size.
  static const double radiusLg = 12;
  static const double radiusMd = 8;
  static const double radiusSm = 4;

  /// Back-compat alias for [radiusLg]; prefer the named tier at new call sites.
  static const double radius = radiusLg;

  /// Industrial dark theme (the original mockup look).
  static ThemeData dark({AccentTheme accent = AccentTheme.amber}) =>
      _build(Brightness.dark, AppPalette.dark, accent);

  /// Industrial light theme (high-contrast counterpart, DEFAULT).
  static ThemeData light({AccentTheme accent = AccentTheme.amber}) =>
      _build(Brightness.light, AppPalette.light, accent);

  /// The accent set is a PARAMETER with a default rather than a required
  /// argument: every existing caller (including ~40 widget tests and the
  /// pre-services startup failure screen) means "the shipped look", and making
  /// them all spell that out would bury the handful of call sites that
  /// genuinely choose.
  static ThemeData _build(Brightness brightness, AppPalette p, AccentTheme a) {
    final t = brightness == Brightness.dark
        ? AppTextColors.dark(a)
        : AppTextColors.light(a);
    final scheme = ColorScheme(
      brightness: brightness,
      primary: a.accent,
      onPrimary: a.onAccent,
      secondary: a.accentSecondary,
      // design 0064 Q10 fixed this to a cyan-correct constant while
      // `secondary` was still a constant; Q1 then made `secondary` part of
      // the theme, so the foreground has to follow it. One `onAccent` serves
      // both colours — that is criterion V3 in `accent_theme.dart`, checked
      // per set, and the reason this is a triple and not a quadruple.
      onSecondary: a.onAccent,
      surface: p.panel,
      onSurface: p.text,
      error: AppSemantics.danger,
      onError: brightness == Brightness.dark ? p.text : Colors.white,
      // The label of a SnackBar's button. The bar is `onSurface`, i.e. near
      // black on the light theme, where the fallback (`onPrimary`) is near
      // black too: 1.01:1, an invisible button (design 0117 Q2).
      inversePrimary: brightness == Brightness.dark ? null : a.accent,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      extensions: [p, a, t],
      scaffoldBackgroundColor: p.bg,
      canvasColor: p.bg,
      dividerColor: p.line,
      cardColor: p.panel,
      cardTheme: CardThemeData(
        color: p.panel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: p.line),
        ),
        margin: const EdgeInsets.only(bottom: 14),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.text,
        elevation: 0,
        centerTitle: false,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: p.panel,
        selectedItemColor: a.accent,
        unselectedItemColor: p.muted,
        type: BottomNavigationBarType.fixed,
        showUnselectedLabels: true,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: a.accent,
          foregroundColor: a.onAccent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      // Material writes a text button, a selected list tile, today's date and
      // (below) a focused field's label in `primary`, the raw accent. They are
      // text, so they take the text version (design 0117 §4.3).
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: t.accent),
      ),
      listTileTheme: ListTileThemeData(selectedColor: t.accent),
      datePickerTheme: DatePickerThemeData(
        // Null for the other states leaves Material's default there: "today"
        // when it is also the selected day keeps `onPrimary` on the fill.
        todayForegroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ||
                  s.contains(WidgetState.disabled)
              ? null
              : t.accent,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.text,
          backgroundColor: p.panel2,
          side: BorderSide(color: p.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? a.onAccent
              : (brightness == Brightness.dark
                  ? const Color(0xFFDFE5EE)
                  : Colors.white),
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? a.accent : p.panel2,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
          side: BorderSide(color: p.line),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.bg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(color: p.line2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMd),
          borderSide: BorderSide(color: a.accent),
        ),
        floatingLabelStyle: WidgetStateTextStyle.resolveWith(
          (s) => s.contains(WidgetState.focused) &&
                  !s.contains(WidgetState.error)
              ? TextStyle(color: t.accent)
              : const TextStyle(),
        ),
      ),
      textTheme: TextTheme(
        bodyMedium: TextStyle(color: p.text),
        bodySmall: TextStyle(color: p.muted),
        titleMedium: TextStyle(color: p.text, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Publishes the app-side text factor that `app.dart` multiplied into the
/// ambient [MediaQuery] text scaler, so [AppTheme.userTextScale] can divide
/// out exactly that factor and nothing else.
///
/// Installed once, in `MaterialApp.builder`, beside the [MediaQuery] it
/// describes. The two must change together — which is why they are built from
/// the same [AppTextSize] in the same expression.
class AppTextScaleScope extends InheritedWidget {
  const AppTextScaleScope({
    super.key,
    required this.factor,
    required super.child,
  });

  /// The app-side multiplier on top of the OS scale (1.15 Large, 1.0 Small).
  final double factor;

  /// The factor in force, or [AppTheme.baseTextScale] where no scope is
  /// installed.
  ///
  /// 🔑 The fallback is the Large factor on purpose: before the setting existed
  /// every screen ran under 1.15 and divided by 1.15, and widget tests that
  /// pump a screen on its own (with `osScale * baseTextScale` as their
  /// scaler) still describe exactly that world. Falling back to 1.0 would
  /// silently re-interpret all of them as a user who enlarged their font.
  static double factorOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppTextScaleScope>()
          ?.factor ??
      AppTheme.baseTextScale;

  @override
  bool updateShouldNotify(AppTextScaleScope oldWidget) =>
      factor != oldWidget.factor;
}
