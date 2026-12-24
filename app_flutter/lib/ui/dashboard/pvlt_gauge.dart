/// OpenSmartBatt — instrument gauge (mockup `buildGauge()` + `.ring`).
///
/// A 270° tick-ring dial with an amber value arc and pointer, faithfully
/// reproducing the mockup's hand-built SVG gauge in a [CustomPainter]. The
/// centre stack overlays a live value, an injectable caption and a sub-line.
///
/// The dial has TWO modes, via named constructors, because two product classes
/// need the same instrument over different domains:
///   * [PvltGauge.voltage] — a voltage domain `[min,max]` (pack: 8–16 V), which
///     preserves the original PVLT behaviour exactly; and
///   * [PvltGauge.percent] — a 0–100 % domain (power-bank SOC).
/// The dial itself is domain-agnostic: callers map their value to a 0..1
/// [fraction] and supply the centre-stack strings + unit.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Animated amber-tick gauge (generalised over voltage / percent domains).
///
/// The gauge's localized centre-stack strings ([caption], [subText]) are
/// A null [subText] omits that line entirely — used when the connected class
/// has no such metric at all (e.g. a capacitor has no SOH), where a permanent
/// placeholder would read as a failed fetch rather than "not applicable".
/// resolved by the host and passed in, since the dial itself is drawn by a
/// context-free [CustomPainter].
class PvltGauge extends StatelessWidget {
  const PvltGauge({
    super.key,
    required this.value,
    required this.fraction,
    required this.caption,
    required this.subText,
    this.subIcon,
    this.subColor,
    this.subTextColor,
    this.unit = 'V',
    this.fractionDigits = 2,
    this.size = 206,
  });

  /// Voltage-domain gauge (pack): fills [volts] across [min]..[max] volts. This
  /// is the ORIGINAL PVLT behaviour (default 8–16 V, 2 decimals, unit "V").
  factory PvltGauge.voltage({
    Key? key,
    required double? volts,
    double min = 8.0,
    double max = 16.0,
    required String caption,
    required String? subText,
    double size = 206,
  }) =>
      PvltGauge(
        key: key,
        value: volts,
        fraction: voltageFraction(volts, min: min, max: max),
        caption: caption,
        subText: subText,
        unit: 'V',
        fractionDigits: 2,
        size: size,
      );

  /// Percent-mode gauge (power-bank SOC): fills [percent] across 0..100 %.
  factory PvltGauge.percent({
    Key? key,
    required num? percent,
    required String caption,
    required String? subText,
    IconData? subIcon,
    Color? subColor,
    Color? subTextColor,
    double size = 206,
  }) =>
      PvltGauge(
        key: key,
        value: percent?.toDouble(),
        fraction: percentFraction(percent),
        caption: caption,
        subText: subText,
        subIcon: subIcon,
        subColor: subColor,
        subTextColor: subTextColor,
        unit: '%',
        fractionDigits: 0,
        size: size,
      );

  /// The value shown in the centre, or null when unknown (reads `--`).
  final double? value;

  /// Gauge fill fraction 0..1 (caller maps its domain onto this).
  final double fraction;

  /// Centre caption line (e.g. "PVLT · Primary Voltage" or "SOC · Charge").
  final String caption;

  /// Sub-line under the caption (e.g. SOH / health, or a power bank's direction).
  final String? subText;

  /// Optional glyph drawn before [subText].
  ///
  /// Exists because the power-bank dial's caption PROMISES a charging state
  /// ("電量 · 充電狀態") and, until design 0035 §7, drew none — the direction
  /// lived only in two 14 px icons elsewhere on the page, so the caption named
  /// something the dial did not show. A word alone would fix the honesty but
  /// not the glanceability, which is the whole point of a dial.
  final IconData? subIcon;

  /// Colours for [subIcon] and [subText]. Null keeps the theme's secondary
  /// colour, which is what every non-directional sub-line (SOH, health) wants.
  final Color? subColor;
  final Color? subTextColor;

  /// Unit suffix rendered beside the value ("V" or "%").
  final String unit;

  /// Decimal places for the centre value (2 for volts, 0 for percent).
  final int fractionDigits;

  /// Dial diameter (mockup 206px).
  final double size;

  /// Pure fraction for a voltage domain — clamped 0..1. Unit-testable.
  static double voltageFraction(double? volts,
      {double min = 8.0, double max = 16.0}) {
    if (volts == null || max <= min) return 0;
    return ((volts - min) / (max - min)).clamp(0.0, 1.0);
  }

  /// Pure fraction for a 0..100 percent value — clamped 0..1. Unit-testable.
  static double percentFraction(num? percent) {
    if (percent == null) return 0;
    return (percent / 100.0).clamp(0.0, 1.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final f = fraction.clamp(0.0, 1.0);
    final colors = context.colors;
    final accent = context.accent;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Animated arc + pointer sweep when the value changes.
          TweenAnimationBuilder<double>(
            tween: Tween(begin: f, end: f),
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOut,
            builder: (context, value, _) => CustomPaint(
              size: Size.square(size),
              painter: _GaugePainter(value, colors, accent),
            ),
          ),
          GaugeReadoutStack(
            value: value,
            unit: unit,
            fractionDigits: fractionDigits,
            caption: caption,
            subText: subText,
            subIcon: subIcon,
            subColor: subColor,
            subTextColor: subTextColor,
            maxWidth: size * 0.66,
          ),
        ],
      ),
    );
  }
}

/// The gauge's `numeric` view (design 0054): the same readout stack, WITHOUT
/// the dial, left-aligned.
///
/// 🔴 [caption] is not optional and must not be dropped by any future tidy-up.
/// A gauge card carries NO heading — `dashboardCardFor` passes only `child:` —
/// so with the ring gone the caption is the entire identity of the card
/// (design 0054 F1). A bare `13.87 V` in a list of cards names nothing.
///
/// [subText] survives for the same reason it exists on the dial: on a power bank
/// it is the charge DIRECTION, which the caption promises, and on a pack it is
/// the SOH grade. Neither is available anywhere else on the home grid.
///
/// What it costs and what it buys (F4): the tick ring goes, and about 190 px of
/// card height becomes about 78 — the "see it all without scrolling" need design
/// 0041 §3.1 described.
class PvltNumeric extends StatelessWidget {
  const PvltNumeric({
    super.key,
    required this.value,
    required this.caption,
    required this.subText,
    this.subIcon,
    this.subColor,
    this.subTextColor,
    this.unit = 'V',
    this.fractionDigits = 2,
  });

  /// Voltage-domain numeric readout — the counterpart of [PvltGauge.voltage].
  factory PvltNumeric.voltage({
    Key? key,
    required double? volts,
    required String caption,
    required String? subText,
  }) =>
      PvltNumeric(
        key: key,
        value: volts,
        caption: caption,
        subText: subText,
        unit: 'V',
        fractionDigits: 2,
      );

  /// Percent-mode numeric readout — the counterpart of [PvltGauge.percent].
  factory PvltNumeric.percent({
    Key? key,
    required num? percent,
    required String caption,
    required String? subText,
    IconData? subIcon,
    Color? subColor,
    Color? subTextColor,
  }) =>
      PvltNumeric(
        key: key,
        value: percent?.toDouble(),
        caption: caption,
        subText: subText,
        subIcon: subIcon,
        subColor: subColor,
        subTextColor: subTextColor,
        unit: '%',
        fractionDigits: 0,
      );

  final double? value;
  final String caption;
  final String? subText;
  final IconData? subIcon;
  final Color? subColor;
  final Color? subTextColor;
  final String unit;
  final int fractionDigits;

  @override
  Widget build(BuildContext context) => GaugeReadoutStack(
        value: value,
        unit: unit,
        fractionDigits: fractionDigits,
        caption: caption,
        subText: subText,
        subIcon: subIcon,
        subColor: subColor,
        subTextColor: subTextColor,
        // No ring to stay inside, so no cap — and left-aligned, because a
        // centred short stack in a full-width card reads as a dial that failed
        // to draw.
        maxWidth: null,
        alignment: CrossAxisAlignment.start,
        textAlign: TextAlign.start,
      );
}

/// Value + caption + sub-line (mockup `.ring .val`).
///
/// Shared by the dial's centre and by [PvltNumeric], so the two views of a gauge
/// cannot drift apart in what they print — only in how they are framed.
class GaugeReadoutStack extends StatelessWidget {
  const GaugeReadoutStack({
    super.key,
    required this.value,
    required this.unit,
    required this.fractionDigits,
    required this.caption,
    required this.subText,
    required this.subIcon,
    required this.subColor,
    required this.subTextColor,
    required this.maxWidth,
    this.alignment = CrossAxisAlignment.center,
    this.textAlign = TextAlign.center,
  });

  final double? value;
  final String unit;
  final int fractionDigits;
  final String caption;
  final String? subText;
  final IconData? subIcon;
  final Color? subColor;
  final Color? subTextColor;

  /// Inner-ring width the centre stack must stay within (so the value never
  /// collides with the tick ring at large dial sizes / high text scale). Null
  /// outside a ring.
  final double? maxWidth;

  final CrossAxisAlignment alignment;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: maxWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: alignment,
        children: [
          // Big value + amber unit (mockup `.num` / `.num .u`). FittedBox keeps
          // it inside the ring regardless of text scale / value width.
          FittedBox(
            fit: BoxFit.scaleDown,
            // Text.rich, NOT RichText — see readout_grid.dart. Note this alone
            // changes nothing HERE: the FittedBox below is already saturated
            // (measured 2026-08-03: the box is 135.96 × 24.72 at every scale
            // from 1.0 to 2.0), so the number cannot grow until the dial does.
            child: Text.rich(
              TextSpan(
                text: value == null
                    ? '--'
                    : value!.toStringAsFixed(fractionDigits),
                style: AppTextStyles.gaugeValue(context),
                children: [
                  TextSpan(
                    text: ' $unit',
                    // "Amber marks a UNIT" is a TYPOGRAPHIC role that holds
                    // across every card (see `clock_card.dart` and
                    // `home_tiles.dart`'s `_BigValue`), not an accent. Design
                    // 0064 Q2 keeps it fixed: theming it would flatten the
                    // value-vs-unit hierarchy, and the glyph is far too small
                    // for anyone to read a theme change out of it anyway.
                    style: TextStyle(
                      fontSize: 16,
                      color: context.textColors.warn,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            caption,
            textAlign: textAlign,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 3,
              color: context.colors.muted,
            ),
          ),
          if (subText != null) ...[
            const SizedBox(height: 10),
            // The glyph shares the sub-line's colour and rides inside the same
            // FittedBox-free row: at high text scale the row must ellipsize the
            // WORD, never drop the icon — the icon is the part that survives a
            // glance.
            Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: textAlign == TextAlign.center
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                if (subIcon != null) ...[
                  Icon(subIcon, size: 13, color: subColor ?? context.accent.accentSecondary),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    subText!,
                    textAlign: textAlign,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1,
                      color: subTextColor ??
                          context.textColors.accentSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Paints the tick ring, value arc, pointer and hub (mockup `buildGauge`).
class _GaugePainter extends CustomPainter {
  const _GaugePainter(this.fraction, this.colors, this.accent);

  /// 0..1 sweep fraction.
  final double fraction;

  /// Active neutral palette (so the dial repaints per theme).
  final AppPalette colors;

  /// Active accent set (design 0064). Passed IN rather than read from a
  /// context: a [CustomPainter] has none, and this is the app's signature
  /// screen — the arc, pointer and hub are the first thing a user looks at
  /// after changing the colour.
  final AccentTheme accent;

  // Geometry mirrors the mockup: 270° sweep starting at 135°.
  static const double _startDeg = 135;
  static const double _sweepDeg = 270;
  static const int _tickCount = 30;

  // Gauge greys derived from the neutral palette so the dial recolors with the
  // theme (track = hairline, major ticks = muted, minor ticks = stronger line).
  Color get _trackColor => colors.line;
  Color get _tickMajor => colors.muted;
  Color get _tickMinor => colors.line2;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final center = Offset(cx, cy);
    final r = size.width * 84 / 206; // mockup r=84 at 206px

    // Base track ring.
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = _trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Tick marks.
    for (var i = 0; i <= _tickCount; i++) {
      final a = (_startDeg + _sweepDeg * i / _tickCount) * math.pi / 180;
      final major = i % 5 == 0;
      final rl = major ? 12.0 : 7.0;
      final cos = math.cos(a);
      final sin = math.sin(a);
      final p1 = Offset(cx + cos * (r - 2), cy + sin * (r - 2));
      final p2 = Offset(cx + cos * (r - 2 - rl), cy + sin * (r - 2 - rl));
      canvas.drawLine(
        p1,
        p2,
        Paint()
          ..color = major ? _tickMajor : _tickMinor
          ..strokeWidth = major ? 1.6 : 1.0,
      );
    }

    // Amber value arc (radius r+9).
    final ar = r + 9;
    final a0 = _startDeg * math.pi / 180;
    final sweep = _sweepDeg * fraction * math.pi / 180;
    if (sweep > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: ar),
        a0,
        sweep,
        false,
        Paint()
          ..color = accent.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }

    // Pointer.
    final a1 = a0 + sweep;
    final pr = r - 16;
    final tip = Offset(cx + math.cos(a1) * pr, cy + math.sin(a1) * pr);
    canvas.drawLine(
      center,
      tip,
      Paint()
        ..color = accent.accent
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Hub.
    canvas.drawCircle(
      center,
      4,
      Paint()..color = colors.panel2,
    );
    canvas.drawCircle(
      center,
      4,
      Paint()
        ..color = accent.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.colors != colors ||
      // Without this the dial keeps the OLD accent until something else moves
      // the needle — i.e. the one screen the user is staring at is the one
      // that appears not to have changed.
      oldDelegate.accent != accent;
}
