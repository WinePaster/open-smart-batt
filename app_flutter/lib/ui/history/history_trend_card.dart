// The trend card of the history surfaces: chart, legend and statistics strip.
// Moved out of history_screen.dart unchanged (design 0118 H2);
// history_screen.dart exports it.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../data/history_repo.dart';
import '../../models/models.dart';
import '../../theme/app_theme.dart';
import 'custom_range_sheet.dart';
import 'history_chart_core.dart';
import 'history_query.dart';

// ====================== trend chart + stats =============================

/// Legend + dual-axis chart (tap or scrub for a bucket's detail) + stats.
///
/// PUBLIC since design 0065 §3.2.1 ③ — the detail page's embedded section shows
/// the same chart for one unit. Every input is a plain value; it reads no
/// provider, which is what makes it reusable at all.
///
/// 🔑 The stats strip is INSIDE this card (the last child of its `build`), so a
/// caller wanting "chart + min/avg/max" needs nothing else.
class HistoryTrendCard extends StatefulWidget {
  const HistoryTrendCard({
    super.key,
    required this.buckets,
    required this.stats,
    required this.tempUnit,
    required this.multiDay,
    required this.bucketMs,
    required this.deviceClass,
    // 🔵 design 0089 (FB-103) — CONTROLLED. The series used to be this card's
    // private state, which meant the card knew what it was drawing and the
    // heading above it did not. The heading is now the switch, so the state has
    // to live where both can see it.
    required this.series,
    required this.onSeriesChanged,
    this.sel,
    this.onExpand,
  });

  final List<HistoryBucket> buckets;
  final HistoryStats stats;
  final TempUnit tempUnit;
  final bool multiDay;

  /// The family whose rows these buckets are, or **null for a scope holding
  /// more than one unit** — design 0085 S3 (FB-101).
  ///
  /// 🔴 **Required, and required as a NULLABLE**, so that every caller has to
  /// answer rather than inherit a default. The two answers behave in opposite
  /// ways and only one of them is safe to guess wrong in the harmless
  /// direction: a class makes the current series available and picks its
  /// direction wording per family, while null disables it outright
  /// ([historyChartCurrentGate]). A defaulted `unknown` would have silently
  /// enabled current on the "all devices" scope, which is the one case the
  /// ruling exists to prevent.
  ///
  /// ⚠️ [ProductClass.unknown] is NOT null's synonym here: it is one unit whose
  /// family nobody has recorded, and its stored amperes are still one
  /// convention. Current is drawn for it, with the zero line left unlabelled —
  /// the same thing the list row does (`historyCurrentBit`).
  final ProductClass? deviceClass;

  /// What the user selected, so the card can name a custom span
  /// (design 0083 §3.3.5).
  ///
  /// 🔑 In the CARD, like the expand button and for the same reason: both
  /// landing sites get it from one edit. Null (or a preset) draws nothing —
  /// the three existing ranges keep exactly the layout height they had.
  /// Which series the axis is drawing — design 0089 (FB-103).
  ///
  /// 🔴 **Controlled, not internal.** It was `_series` in this State until
  /// 2026-08-29. The heading above the card is the switch now, so the card and
  /// the title have to read the same value; a private copy is exactly how the
  /// axis and the title came to disagree in the first place.
  final HistoryChartSeries series;

  /// Called when the user switches. The owner is the surface that draws the
  /// heading — see `historyChartFraming`.
  final ValueChanged<HistoryChartSeries> onSeriesChanged;

  final HistoryRangeSel? sel;

  /// How wide one point is. Design 0061 T10: it ranges from 1 minute to 24
  /// hours depending on the span, and the screen used to say only how many
  /// SAMPLES were behind a point — never how much TIME.
  final int bucketMs;

  /// 🔵 **Q1 = E2 — the expand button, and where the destination lives.**
  ///
  /// The BUTTON is in this card (so both landing sites get it, identically,
  /// from one edit); the PAGE it opens is the caller's business. That split is
  /// why this is a callback and not a `deviceId`: the card stays a widget whose
  /// every input is a plain value and which reads no provider, which is the
  /// property that made it reusable at two sites in the first place.
  ///
  /// Null ⇒ no button. Tests that only care about the curve need not route.
  final VoidCallback? onExpand;

  @override
  State<HistoryTrendCard> createState() => _HistoryTrendCardState();
}

class _HistoryTrendCardState extends State<HistoryTrendCard> {
  static const double _chartH = 160;
  int? _selected;

  /// Which quantity the LEFT axis is drawing — design 0085 §3.1 案 B (FB-101).
  ///
  /// 🔑 **Per card instance, and deliberately not remembered anywhere else.**
  /// The two landing sites are two different questions ("this unit" vs "the
  /// scope I picked"), and a preference shared between them would be a state
  /// with two owners — the shape the corpus files as 「狀態散到兩處」. Voltage is
  /// the opening view because it is what every existing screenshot, every
  /// support answer and the stats strip below all describe.
  // design 0089: `_series` is gone — see [HistoryTrendCard.series].

  bool get _hasTemp =>
      widget.buckets.any((b) => b.avgTemp != null) ||
      widget.stats.avgTemp != null;

  @override
  void didUpdateWidget(HistoryTrendCard old) {
    super.didUpdateWidget(old);
    // 🔴 A class arriving late must not leave the axis on a series it is no
    // longer allowed to draw. `deviceClassFor` resolves through saved record →
    // cached facts → live link, so a unit CAN go from `unknown` (current
    // offered) to `supercapacitor` (current refused) while this card is on
    // screen. `build` recomputes the effective series from the gate anyway, so
    // the picture is never wrong for a frame — this line is about the state
    // agreeing with the picture, so that a later re-classification does not
    // silently pop current back on.
    // design 0089: the reset now goes UP. `historyChartFraming` already forces
    // the effective series back to voltage for a gate that closed, so the
    // picture and the title are never wrong for a frame; this tells the owner
    // of the state so a later re-classification cannot pop current back on.
    if (historyChartCurrentGate(widget.deviceClass) !=
            HistoryChartCurrentGate.available &&
        widget.series != HistoryChartSeries.voltage) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => widget.onSeriesChanged(HistoryChartSeries.voltage));
    }
    // Data reloaded (range change / refresh): drop a now-invalid selection.
    if (_selected != null && _selected! >= widget.buckets.length) {
      _selected = null;
    } else if (old.buckets.length != widget.buckets.length) {
      _selected = null;
    }
  }

  /// 🔵 design 0081 S2: the geometry needs the BUCKETS now, not just how many
  /// of them there are — the x axis is time, so where a point lands depends on
  /// when it was recorded.
  HistoryChartGeometry _geometry(double width) => HistoryChartGeometry(
    width: width,
    // 🔵 design 0096: the SAME formula the painter uses, from the same
    // gate-resolved series — or a tap lands on the wrong bucket.
    hasRight: HistoryChartGeometry.hasRightAxis(
      hasTemp: _hasTemp,
      series: historyChartCurrentGate(widget.deviceClass) ==
              HistoryChartCurrentGate.available
          ? widget.series
          : HistoryChartSeries.voltage,
    ),
    buckets: widget.buckets,
    bucketMs: widget.bucketMs,
  );

  /// The bucket the pointer went down on, and whether it was ALREADY the
  /// selected one — the two facts `onTapUp` needs to decide whether this tap
  /// was a "tap the same point again to dismiss" (design 0076 §3.2 ruling B).
  int? _downIndex;
  bool _downWasSelected = false;

  /// Set once the pointer starts scrubbing, so the release does not then read
  /// as a dismissing tap.
  bool _didScrub = false;

  /// Select [i], never clear. 🔴 The toggle lives in [_onTapUp] alone.
  ///
  /// Clearing here is what made the two obvious implementations of a scrub
  /// wrong (design 0076 §3.2): a finger dragged 5 → 6 → 5 would close the
  /// panel on the way back, and a drag that STARTS on the selected point would
  /// blink it shut before the first move event set it again.
  void _select(int i, {bool haptic = false}) {
    if (_selected == i) return; // no rebuild, and no buzz, for the same point
    if (haptic) unawaited(HapticFeedback.selectionClick());
    setState(() => _selected = i);
  }

  void _onTapDown(double dx, double width) {
    final i = _geometry(width).indexAt(dx);
    if (i == null) return;
    _downIndex = i;
    _downWasSelected = _selected == i;
    _didScrub = false;
    _select(i);
  }

  void _onTapUp() {
    // Tap-to-dismiss: only for a press that neither moved nor landed on a
    // fresh point. (A drag cancels the tap recognizer, so `_didScrub` is belt
    // and braces — it is the one that would bite silently if that ever
    // changed.)
    if (!_didScrub && _downWasSelected && _selected == _downIndex) {
      setState(() => _selected = null);
    }
    _downIndex = null;
    _downWasSelected = false;
  }

  void _scrubTo(double dx, double width) {
    final i = _geometry(width).indexAt(dx);
    if (i == null) return;
    _didScrub = true;
    // Haptic per crossing: while scrubbing the finger covers the plot, so the
    // fingertip is the only channel left that says "you are on a new point".
    _select(i, haptic: true);
  }

  /// Release keeps the selection — reading the numbers is why the finger
  /// stopped (design 0076 §3.6 / Q4).
  void _scrubEnd() {
    _downIndex = null;
    _downWasSelected = false;
    _didScrub = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final buckets = widget.buckets;
    final hasTemp = _hasTemp;
    // 🔵 design 0085 S3. The gate is resolved BEFORE the series, and the
    // series is derived from both — never read straight out of `_series`. That
    // ordering is what makes "the toggle is disabled" and "the axis is showing
    // voltage" the same fact rather than two that have to be kept in step.
    final gate = historyChartCurrentGate(widget.deviceClass);
    final canSwitch = gate == HistoryChartCurrentGate.available;
    final series = canSwitch ? widget.series : HistoryChartSeries.voltage;
    final isCurrent = series == HistoryChartSeries.current;
    // 🔵 design 0096: voltage left, current right, temperature not drawn.
    final isBoth = series == HistoryChartSeries.both;
    final gateNote = historyChartCurrentGateNote(l10n, gate);
    if (buckets.length < 2) {
      // 🔴 FB-85. The strip used to be skipped with the chart, and the two are
      // not the same question: a chart point is [historyChartBucketMs] wide,
      // but [HistoryStats] is one aggregate over the whole range and needs no
      // bucket at all. So a unit could hold a night's readings and show NO
      // NUMBER — the min/avg/max it already had, withheld because the curve
      // could not be drawn.
      //
      // 🔑 Not a rare edge. `historyChartBucketMs` is `(now − local midnight) /
      // 180`, clamped to a 1-minute floor, so for the whole first minute after
      // LOCAL MIDNIGHT "today" is shorter than one bucket and no amount of data
      // can make two points. A device recording all night hits this every night.
      // (It is also reachable at any hour by a unit whose rows all fall inside
      // one bucket — a link that came up seconds ago.)
      //
      // `stats.count` rather than `buckets.isEmpty` is the gate: it is the
      // question being asked — "is there anything to report" — and the callers
      // that draw their own empty state (`device_history_section`) check rows,
      // which can disagree with buckets by exactly the case above.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: widget.stats.count > 0 ? 64 : 120,
            child: Center(
              child: Text(
                l10n.historyChartInsufficientData,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: context.colors.muted),
              ),
            ),
          ),
          if (widget.stats.count > 0) ...[
            const SizedBox(height: 10),
            _StatsStrip(
              stats: widget.stats,
              tempUnit: widget.tempUnit,
              hasTemp: hasTemp,
              // The gate-resolved series, same as the full branch below. The
              // toggle is not built here (there is no chart to switch), but
              // `_series` survives the data shrinking under it, so the strip
              // must not be left describing the other axis.
              series: series,
            ),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Legend.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _LegendDot(
              color: context.accent.accent,
              // 🔴 The legend is where the switch becomes visible. Current
              // REPLACES voltage on the left axis and reuses its colour
              // (design 0085 案 B), so without this word the same amber line
              // would mean two different quantities with nothing on screen
              // saying which.
              label: isCurrent
                  ? l10n.historyLegendCurrent
                  : l10n.historyLegendVoltage,
            ),
            // 🔴 design 0096 §3.3: in the combined view the second colour is
            // CURRENT. Leaving the temperature entry here would label the cyan
            // line as the one quantity that is NOT on the chart.
            if (isBoth) ...[
              const SizedBox(width: 16),
              _LegendDot(
                color: context.accent.accentSecondary,
                label: l10n.historyLegendCurrent,
              ),
            ] else if (hasTemp) ...[
              const SizedBox(width: 16),
              _LegendDot(
                color: context.accent.accentSecondary,
                label: l10n.historyLegendTemperature,
              ),
            ],
            // FB-74. Unlabelled shading reads as a rendering flourish; this is
            // the one thing on the chart that says an instantaneous event is
            // visible at all, so it gets a legend entry rather than a footnote.
            const SizedBox(width: 16),
            _LegendBand(
              color: context.accent.accent,
              label: l10n.historyLegendRange,
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth;
            // Tap AND horizontal drag on the same detector: the two
            // recognizers coexist, and a horizontal move past the touch slop
            // cancels the tap and hands over to the drag.
            //
            // ⚠️ A diagonal start is LOST TO THE SCROLLING host — whichever
            // axis crosses the slop first wins the arena, and both landing
            // sites are inside a vertical scroll view (design 0076 §2). That
            // is the deliberate price of not stealing vertical drags from a
            // 160 px band of the page; the copy must never promise that any
            // gesture scrubs.
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _onTapDown(d.localPosition.dx, w),
              onTapUp: (_) => _onTapUp(),
              onTapCancel: _scrubEnd,
              // `DragStartBehavior.down` so the first scrubbed point is the
              // one under the finger when it went down, not the one it had
              // already slid to by the time the drag was recognised.
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (d) => _scrubTo(d.localPosition.dx, w),
              onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition.dx, w),
              onHorizontalDragEnd: (_) => _scrubEnd(),
              onHorizontalDragCancel: _scrubEnd,
              child: SizedBox(
                height: _chartH,
                child: CustomPaint(
                  size: Size(w, _chartH),
                  painter: HistoryTrendPainter(
                    buckets: buckets,
                    tempUnit: widget.tempUnit,
                    hasTemp: hasTemp,
                    multiDay: widget.multiDay,
                    bucketMs: widget.bucketMs,
                    selected: _selected,
                    series: series,
                    // Per family, and null for a unit with no family — see
                    // [historyChartCurrentDirectionLabel] for why the pack
                    // wording is not a fallback.
                    currentDirectionLabel: isCurrent || isBoth
                        ? historyChartCurrentDirectionLabel(
                            l10n,
                            widget.deviceClass,
                          )
                        : null,
                    vColor: context.accent.accent,
                    tColor: context.accent.accentSecondary,
                    vText: context.textColors.accent,
                    tText: context.textColors.accentSecondary,
                    grid: context.colors.line,
                    text: context.colors.muted,
                  ),
                ),
              ),
            );
          },
        ),
        if (_selected != null && _selected! < buckets.length)
          _detail(context, l10n, buckets[_selected!], hasTemp,
              isCurrent: isCurrent, isBoth: isBoth),
        // design 0061 T10. `historyDetailSamples` says how MANY readings a
        // point folded; nothing said how much TIME it covered, and the width
        // moves between 1 minute and 24 hours with the range. At second
        // resolution the guess a reader would make is further out than ever.
        const SizedBox(height: 8),
        // 🔵 **Q1 = E2**: the footnote row is the "one more row under the chart"
        // the owner asked for — and it already existed, INSIDE the shared
        // widget. The two alternatives the owner also proposed were measured
        // and rejected in design 0081 §4.1: the range row (D) overflows the
        // detail page's segmented control by 20 px, silently clipping 「全部」;
        // a row outside the card (E) exists on one landing site and not the
        // other.
        //
        // The note stays centred on the CARD, not on the space left of the
        // button: two `Spacer`s, so adding or removing the button never moves
        // the sentence.
        // 🔵 **Its own line, above the note** (design 0083 §3.3.5). The row
        // below is a fixed three-column layout that has already overflowed once
        // when its middle `Text` could not wrap — see the comment inside it.
        // Appending the dates there would be re-running that.
        if (widget.sel != null) HistoryCustomRangeLine(sel: widget.sel!),
        // 🔵 FB-108 — the two ends of this row are ONE number, measured once
        // per layout: the button's natural width, capped so the row can never
        // run out of space no matter how long the label gets. 40 % each side
        // still leaves a fifth of the card for the sentence between them, and
        // the cap only ever bites at an accessibility text scale — at which
        // point an ellipsised 「全螢幕」 is a better outcome than a row that
        // overflows (this exact row overflowed by 20 px once already, design
        // 0081 §3.3.5).
        LayoutBuilder(
          builder: (context, c) {
            final box = math.min(
              _expandButtonWidth(context, l10n),
              c.maxWidth * 0.4,
            );
            return Row(
              children: [
                // 🔴 A fixed 40 on the left, matching the button's box on the
                // right, so the note stays centred ON THE CARD whether or not the
                // button is there. The first attempt used `Spacer` + `Expanded`
                // and overflowed by 20 px the moment the English string ("Each
                // point on the chart averages 1 minute") could not wrap — a Row
                // does not give a `Text` the width to break in.
                //
                // 🔵 design 0085 S3 puts the voltage/current toggle INTO that
                // reserved box rather than adding a row for it. The card is 160 px
                // of chart inside a scroll view and the brief was explicitly "the
                // existing toolbar, no new chrome"; the box was already there,
                // already 40x40 (FB-70's floor), and already mirrored by the
                // expand button on the right, so the note stays centred either way.
                // 🔵 design 0089 Q3 (FB-103) — the 16 px `swap_vert` that used to
                // live here is GONE. It was the only way to reach current, it
                // carried no label, and its explanation was a tooltip nobody
                // long-presses on a phone. The card's HEADING is the switch now.
                // ⛔ Do not put a second one back: two controls doing one thing is
                // how the next reader stops knowing which is authoritative.
                //
                // 🔵 **FB-108 (2026-09-02) — the left box now MEASURES the button**
                // instead of hard-coding 40. The button grew a word, so its width
                // is whatever the label comes to in this locale at this text
                // scale: 40 was right for a bare glyph and is wrong for 「全螢幕」,
                // and wrong by a different amount again for "Full screen".
                //
                // ⛔ Not a `Visibility(maintainSize:)` copy of the button, which
                // was the first attempt: it reserves the right box, but it also
                // puts a second copy of the label and the glyph in the widget
                // tree, so `find.byIcon(Icons.fullscreen)` starts finding two of
                // a thing the user can only see one of.
                SizedBox(width: box),
                Expanded(
                  child: Text(
                    historyBucketWidthNote(l10n, widget.bucketMs),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10, color: context.colors.muted),
                  ),
                ),
                if (widget.onExpand == null)
                  SizedBox(width: box)
                else
                  SizedBox(
                    width: box,
                    child: _expandButton(
                      context,
                      l10n,
                      onPressed: widget.onExpand,
                    ),
                  ),
              ],
            );
          },
        ),
        // 🔴 **Q4 ③ / §1.5 — the refusal says WHY, in words, always visible.**
        //
        // ⛔ Not a snackbar on tap and not a tooltip: a disabled button that
        // explains itself only when poked reads as broken, which is the failure
        // design 0074 Q3 already recorded once. It sits under the toggle it
        // belongs to.
        //
        // 🔑 Two different sentences, and the difference matters: the
        // capacitor's says the DEVICE reports a placeholder zero, the "all
        // devices" one says the SCOPE mixes two opposite sign conventions.
        // Neither may be softened into "no current data", which would claim
        // nothing was recorded. See [historyChartCurrentGateNote].
        if (gateNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              gateNote,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, color: context.colors.muted),
            ),
          ),
        const SizedBox(height: 10),
        _StatsStrip(
          stats: widget.stats,
          tempUnit: widget.tempUnit,
          hasTemp: hasTemp,
          // 🔵 design 0085 S4. `series`, NOT `_series` — it is the
          // gate-resolved value computed at the top of `build`, so the strip,
          // the legend, the painter and the detail line are all reading one
          // fact.
          series: series,
        ),
      ],
    );
  }

  /// The way into the landscape chart — 🔵 **FB-108 (2026-09-02, 經銷商何先生)**.
  ///
  /// 🔴 It used to be a bare 16 px `open_in_full` in `muted`, explained only by
  /// a tooltip. Verbatim report: 「曲線圖的全螢幕icon的辨識度有點低 user不好理解
  /// 那是全螢幕」 — the FOURTH time this project has shipped an entry nobody
  /// could see (FB-70 → FB-103 → FB-107 → this). Three things were wrong at
  /// once, and each is fixed here:
  ///
  ///  1. **No word.** A tooltip needs a long-press on a glyph the user has not
  ///     noticed — design 0089 Q3 retired the neighbouring ⇅ for exactly that.
  ///  2. **The wrong glyph.** `open_in_full` is a diagonal "expand / open
  ///     elsewhere" arrow; full screen is the four-corner one, and this app's
  ///     OWN home-tab button already uses `Icons.fullscreen`
  ///     (`shell_chrome.dart`).
  ///     One concept must not have two symbols inside one app.
  ///  3. **The weakest thing on the card.** 16 px of `muted` beside a 10 px
  ///     `muted` footnote, while it is the ONLY route to the landscape page
  ///     (design 0081 Q1 = E2, and Q3's ruling left no second door).
  ///
  /// 🔑 Drawn in `colors.text`, deliberately not `muted` — the same correction
  /// the owner's 2026-08-15 field report (「但看不到」) forced on the home-tab
  /// button, which was made bigger and moved off `muted` for this same reason.
  ///
  /// ⚠️ Word FIRST, glyph second, as in `history_series_switch.dart`: the row
  /// reads left-to-right and ends here, so a glyph ahead of its own label puts
  /// the unlabelled thing back in the position that was reported about.
  ///
  /// 🔑 [_expandButtonWidth] mirrors this on the other side of the row, and the
  /// four constants below are the whole contract between them. Change one and
  /// the footnote drifts off centre — `fullscreen_entry_label_test.dart` pins
  /// it in both languages for exactly that reason.
  static const double _expandFont = 11.5;
  static const double _expandGlyph = 18;
  static const double _expandGap = 3;
  static const double _expandPadH = 7;

  TextStyle _expandLabelStyle(BuildContext context) =>
      DefaultTextStyle.of(context).style.copyWith(
        fontSize: _expandFont,
        fontWeight: FontWeight.w600,
        color: context.colors.text,
      );

  /// What the button will measure, without building a second one.
  ///
  /// 🔴 Laid out with the SAME style and the ambient [TextScaler], because the
  /// number this returns is the left half of the row's symmetry. A constant
  /// would be right in one locale and at one text scale and wrong everywhere
  /// else. Floored at 40 so a card with nothing to expand keeps the box the
  /// old fixed spacer reserved (FB-70's target size is also the row's rhythm).
  double _expandButtonWidth(BuildContext context, AppLocalizations l10n) {
    final tp = TextPainter(
      text: TextSpan(
        text: l10n.historyChartExpand,
        style: _expandLabelStyle(context),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    return math.max(40, tp.width + _expandGap + _expandGlyph + _expandPadH * 2);
  }

  Widget _expandButton(
    BuildContext context,
    AppLocalizations l10n, {
    required VoidCallback? onPressed,
  }) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        // 40 px floor on BOTH axes — FB-70 is the entry that cost this project
        // a user who could not hit a 14x14 control. The height comes from this
        // padding plus the 18 px glyph; the width from the label plus this
        // padding, and the label alone already clears 40.
        padding: const EdgeInsets.symmetric(
          horizontal: _expandPadH,
          vertical: 11,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                l10n.historyChartExpand,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _expandLabelStyle(context),
              ),
            ),
            const SizedBox(width: _expandGap),
            Icon(
              Icons.fullscreen,
              size: _expandGlyph,
              color: context.colors.text,
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(
    BuildContext context,
    AppLocalizations l10n,
    HistoryBucket b,
    bool hasTemp, {
    required bool isCurrent,
    bool isBoth = false,
  }) {
    final fmt = DateFormat(widget.multiDay ? 'MM/dd HH:mm' : 'HH:mm');
    String v(double? x) => x == null ? '--' : x.toStringAsFixed(2);
    // 🔵 One decimal and an `A`, the same precision `historyCurrentBit` prints
    // in the list — design 0065 §6 R5 is that two surfaces must not put
    // different numbers on the same minute. ⛔ And the SIGN is kept: `0x2E` is
    // signed and the sign is the direction (design 0030 §3.2 Q5 rejected
    // `abs()`); the axis's direction key says which half is which.
    String a(double? x) => x == null ? '--' : x.toStringAsFixed(1);
    // FB-74: the temperature half of this line used to be the mean alone, while
    // the voltage half already carried its (min–max). A bucket whose hottest
    // second is the reason the user tapped it would answer with an average.
    String t(double c) =>
        historyDisplayTemp(c, widget.tempUnit).toStringAsFixed(0);
    final u = historyTempUnitLabel(widget.tempUnit);
    final tLo = b.minTemp, tHi = b.maxTemp;
    final tempStr = b.avgTemp == null
        ? null
        : (tLo == null || tHi == null)
        ? '${t(b.avgTemp!)}$u'
        : '${t(b.avgTemp!)}$u (${t(tLo)}–${t(tHi)}$u)';
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: context.colors.panel2,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: context.colors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fmt.format(b.at),
                  style: AppTextStyles.mono(context).copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: context.colors.text,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  // 🔵 design 0096 Q3 (a): in the combined view temperature is
                  // off the PICTURE, not off the page — it stays in this line.
                  isBoth
                      ? '${l10n.historyLegendVoltage} ${v(b.avgPvlt)}V '
                            '(${v(b.minPvlt)}–${v(b.maxPvlt)})'
                            '  ·  ${l10n.historyLegendCurrent} ${a(b.avgAmpere)}A '
                            '(${a(b.minAmpere)}–${a(b.maxAmpere)})'
                            '${tempStr != null ? '  ·  ${l10n.historyLegendTemperature} $tempStr' : ''}'
                      : isCurrent
                      ? '${l10n.historyLegendCurrent} ${a(b.avgAmpere)}A '
                            '(${a(b.minAmpere)}–${a(b.maxAmpere)})'
                            '${tempStr != null ? '  ·  ${l10n.historyLegendTemperature} $tempStr' : ''}'
                      : '${l10n.historyLegendVoltage} ${v(b.avgPvlt)}V '
                            '(${v(b.minPvlt)}–${v(b.maxPvlt)})'
                            '${tempStr != null ? '  ·  ${l10n.historyLegendTemperature} $tempStr' : ''}',
                  style: TextStyle(fontSize: 11, color: context.colors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            l10n.historyDetailSamples(b.count),
            style: TextStyle(fontSize: 10, color: context.colors.muted),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: () => setState(() => _selected = null),
            child: Icon(Icons.close, size: 15, color: context.colors.muted),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: context.colors.muted),
        ),
      ],
    );
  }
}

/// Legend swatch for the min–max band — a translucent slab, drawn with the same
/// alpha the painter fills the band with so the key and the chart match.
class _LegendBand extends StatelessWidget {
  const _LegendBand({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 9,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: context.colors.muted),
        ),
      ],
    );
  }
}

/// The min / avg / max numbers under the chart.
///
/// 🔵 **design 0085 S4 — the first row FOLLOWS [series].** S3 shipped the
/// left axis switchable and left this strip pinned to voltage, so a reader who
/// switched to current got an amber current curve with `13.20V / 12.98V /
/// 13.31V` printed underneath it — three numbers about a quantity that was no
/// longer on the chart, under a label that still said Voltage. The temperature
/// row never moves: it is the RIGHT axis and the switch does not touch it
/// (design 0085 §3.1 案 B).
class _StatsStrip extends StatelessWidget {
  const _StatsStrip({
    required this.stats,
    required this.tempUnit,
    required this.hasTemp,
    required this.series,
  });
  final HistoryStats stats;
  final TempUnit tempUnit;
  final bool hasTemp;

  /// Which quantity the chart's left axis is drawing.
  ///
  /// 🔴 **The caller has ALREADY resolved this through
  /// [historyChartCurrentGate]** — see `HistoryTrendCard.build`, where the gate
  /// is applied before the series is derived. ⛔ Do not re-gate in here: a
  /// super-capacitor or the 「全部裝置」 scope can then be refused by one of the
  /// two checks and allowed by the other, which is precisely the "same fact
  /// kept in two places" the S3 ordering exists to prevent. Passing `current`
  /// for a unit that must not show current is a CALLER bug, and pinning it
  /// here would hide it.
  final HistoryChartSeries series;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isCurrent = series == HistoryChartSeries.current;
    String v(double? x) => x == null ? '--' : '${x.toStringAsFixed(2)}V';
    // 🔵 One decimal, and THE SIGN KEPT.
    //
    //  * One decimal because `historyCurrentBit` prints the list rows with one
    //    (design 0065 §6 R5: two surfaces must not put different numbers on the
    //    same reading), and because `0x2E` is 1 A per count anyway — a second
    //    decimal would be inventing precision the wire never had (§1.8).
    //  * ⛔ NO `abs()`. design 0030 §3.2 Q5 ruled the sign IS the direction, so
    //    a MIN of −4.0 A prints `-4.0A`. The list row spends a whole word
    //    (放電中) saying that; here the minus sign is all there is, and the
    //    axis's direction key above says which half is which.
    String a(double? x) => x == null ? '--' : '${x.toStringAsFixed(1)}A';
    String t(double? x) => x == null
        ? '--'
        : '${historyDisplayTemp(x, tempUnit).toStringAsFixed(0)}${historyTempUnitLabel(tempUnit)}';
    final isBoth = series == HistoryChartSeries.both;
    return Column(
      children: [
        _statRow(
          context,
          // Unchanged: current REPLACES voltage on the left axis and inherits
          // its colour (案 B), so the dot is the same amber either way — the
          // label is what tells them apart, here exactly as in the legend.
          context.accent.accent,
          isCurrent ? l10n.historyLegendCurrent : l10n.historyLegendVoltage,
          min: isCurrent ? a(stats.minAmpere) : v(stats.minPvlt),
          avg: isCurrent ? a(stats.avgAmpere) : v(stats.avgPvlt),
          max: isCurrent ? a(stats.maxAmpere) : v(stats.maxPvlt),
          l10n: l10n,
        ),
        // 🔵 design 0096 Q3 (a): the combined view adds the current row, in
        // the colour its line is drawn in.
        if (isBoth) ...[
          const SizedBox(height: 6),
          _statRow(
            context,
            context.accent.accentSecondary,
            l10n.historyLegendCurrent,
            min: a(stats.minAmpere),
            avg: a(stats.avgAmpere),
            max: a(stats.maxAmpere),
            l10n: l10n,
          ),
        ],
        if (hasTemp) ...[
          const SizedBox(height: 6),
          _statRow(
            context,
            // ⚠️ design 0096: in the combined view cyan is CURRENT, so the
            // temperature row — which is no longer on the chart — must not
            // wear it. Muted says "a number, not a line above".
            isBoth ? context.colors.muted : context.accent.accentSecondary,
            l10n.historyLegendTemperature,
            min: t(stats.minTemp),
            avg: t(stats.avgTemp),
            max: t(stats.maxTemp),
            l10n: l10n,
          ),
        ],
      ],
    );
  }

  Widget _statRow(
    BuildContext context,
    Color accent,
    String title, {
    required String min,
    required String avg,
    required String max,
    required AppLocalizations l10n,
  }) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          margin: const EdgeInsets.only(right: 7),
          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
        ),
        SizedBox(
          width: 56,
          child: Text(
            title,
            style: TextStyle(fontSize: 10.5, color: context.colors.muted),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(child: _stat(context, l10n.historyStatMin, min)),
        Expanded(child: _stat(context, l10n.historyStatAvg, avg)),
        Expanded(child: _stat(context, l10n.historyStatMax, max)),
      ],
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 8.5, color: context.colors.muted),
        ),
        Text(
          value,
          style: AppTextStyles.mono(
            context,
          ).copyWith(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
