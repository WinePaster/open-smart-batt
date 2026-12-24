// One row of the history list, its status tag, and the current figure both
// history surfaces print. Moved out of history_screen.dart unchanged
// (design 0118 H1); history_screen.dart exports it.

import 'package:flutter/material.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../data/history_repo.dart';
import '../../models/models.dart';
import '../../protocol/protocol.dart';
import '../../theme/app_theme.dart';
import '../dashboard/power_flow.dart';
import 'history_chart_core.dart';
import 'history_query.dart';

// ====================== list row + status tag ===========================

/// The `電流 …` fragment of a history row's sub-line, or null when the row's
/// unit cannot measure current at all.
///
/// 🔴 THE CLASS DECIDES, and it decides three different things — which is why
/// this is a function and not a `showCurrent` bool (its previous shape):
///
///  * **super-capacitor** — no fragment. Its `0x2E` is pinned at 0.0 A on a
///    unit that cannot measure current, and the CSV already blanks the column;
///    showing it here would have the two disagree about the same row.
///  * **battery** — MAGNITUDE plus a direction word (design 0056, ruled
///    2026-08-11). A bare `-35.0A` is the FB-47 defect: two people who knew the
///    protocol read one as a fault rather than as a direction.
///  * **power bank** — magnitude plus a word as well (ruled 2026-08-11, after
///    the battery shipped), but through its OWN derivation: `0x4A − 0x49` is
///    positive while DIScharging, the exact opposite of `0x2E`, so `packFlowOf`
///    would label it backwards. This is the family FB-47 was actually filed on,
///    which is why leaving it as the only bare signed number in the app did not
///    survive review.
///  * **a row whose class is unknown** — the stored number, signed, exactly as
///    before. Written before history carried a device id at all, it has no
///    family to pick a convention from, and guessing one is FB-43's shape.
///
/// PUBLIC so a test can call it without pumping the whole screen; the widget
/// test that proves the row actually renders it lives beside it.
String? historyCurrentBit(
  AppLocalizations l10n,
  ProductClass cls,
  double amps,
) {
  if (cls == ProductClass.supercapacitor) return null;
  if (cls == ProductClass.unknown) {
    return l10n.historyRowCurrent(amps.toStringAsFixed(1));
  }
  // 🔑 The direction is derived from the number the reader can SEE, not from
  // the stored one. A history row is a MINUTE AVERAGE, so unlike the live card
  // it is a float — and `packFlowOf`'s 1.5 A line would otherwise put −1.46 and
  // −1.52 on opposite sides of it while BOTH print as `1.5A`. Two rows, the
  // same visible number, different words, is a bug report waiting to happen.
  // Rounding first makes the word answerable from the row itself.
  final shown = (amps * 10).roundToDouble() / 10;
  // 🔴 ONE derivation per family, and never the other one's.
  //
  // Each keeps its own dead-band, because each band is a fact about its own
  // register rather than a taste setting:
  //
  //  * pack — the SAME 1.5 A line as the live readout. Averaging does not
  //    recover what quantisation threw away: `0x2E` is 1 A per count and a
  //    device that truncates reports a true 0.4 A as 0 in every sample of the
  //    minute, so an average inside one count is no more trustworthy than an
  //    instantaneous reading inside one count. A second, tighter threshold here
  //    would mean the same battery reads 靜置 on one screen and 放電中 on the
  //    other — the disagreement `power_flow.dart` exists to prevent.
  //  * power bank — its own 0.05 A band, at mA resolution.
  //
  // ⚠️ THE RAIL-OFF VETO CANNOT APPLY HERE, and that is a real limitation
  // rather than an oversight: the veto reads the same burst's `0x4B` b7, and
  // history stores no flag column (see the schema in `app_database.dart`) — a
  // per-minute average of a bit-field would not be one anyway. So a unit with
  // the RSPB-01 residual (a constant 58–69 mA charge-side offset with its boost
  // rail off) will show a small CHARGING row where the live screen reads
  // STANDBY. `powerFlowOf` is called with no flags, which is exactly its
  // documented pre-veto behaviour; widening the band here instead would be a
  // second derivation, which is the thing this comment exists to forbid.
  final flow = cls == ProductClass.powerBank
      ? powerFlowOf(shown)
      : packFlowOf(shown);
  // Its own vocabulary too. Nothing new was coined for this: `powerBankDirection*`
  // has been on the SOC dial and the energy-path row since design 0037. Sharing
  // ONE set of keys across the families would mean a wording change made for a
  // car battery silently rewording a power bank.
  final direction = cls == ProductClass.powerBank
      ? switch (flow) {
          PowerFlow.charging => l10n.powerBankDirectionCharging,
          PowerFlow.discharging => l10n.powerBankDirectionDischarging,
          PowerFlow.idle || PowerFlow.unknown => l10n.powerBankDirectionIdle,
        }
      : switch (flow) {
          PowerFlow.charging => l10n.packDirectionCharging,
          PowerFlow.discharging => l10n.packDirectionDischarging,
          PowerFlow.idle || PowerFlow.unknown => l10n.packDirectionIdle,
        };
  return l10n.historyRowCurrentDirected(
    shown.abs().toStringAsFixed(1),
    direction,
  );
}

/// One display window as a list row.
///
/// PUBLIC since design 0065 §3.2.1 ⑤. Every input is a plain value — including
/// [status], which the CALLER classifies: the detail page has to withhold the
/// live thresholds when the unit on screen is not the unit on the link
/// (§3.2.2), and a widget that classified for itself would have to be told the
/// same thing anyway, one layer deeper.
class HistoryRow extends StatelessWidget {
  const HistoryRow({
    super.key,
    required this.row,
    required this.tempUnit,
    required this.status,
    required this.deviceClass,
    this.onTap,
    this.showSeconds = false,
  });

  /// One display WINDOW (a minute), not a stored row — design 0061 T3a.
  final HistoryListRow row;

  /// Opens this window's drill-down (design 0074). Null leaves the row inert
  /// and unchanged — the chevron appears only when there is something to tap.
  ///
  /// 🔑 **Every row gets one, including a minute with no seconds in it**
  /// (design 0074 Q3, ruled 2026-08-19). Rows recorded before per-second
  /// storage cannot be expanded, but making exactly those rows dead is worse
  /// than opening a sheet that says why: the two kinds sit interleaved in one
  /// list, so "half the rows do not respond" is what a broken screen looks
  /// like. The sheet explains; the list does not have to.
  final VoidCallback? onTap;

  /// Print `HH:mm:ss` instead of `HH:mm` — design 0074 §3.6.
  ///
  /// 🔵 **This is the EXTENSION of design 0061 T3c, not a reversal of it.**
  /// T3c forbids a seconds place on the LIST, for two reasons that both hold
  /// there and neither of which holds here: the stamp was always `:00`, and the
  /// row is a minute window over per-second storage so a seconds figure would
  /// name one of sixty readings arbitrarily. Inside the drill-down a row IS one
  /// second's measurement, so the seconds place is the honest part of it. See
  /// the `HH:mm` comment in [build].
  final bool showSeconds;

  TelemetrySample get sample => row.sample;

  /// The stored product class of the row's unit, or [ProductClass.unknown] for
  /// a row written before history rows were attributed to a device at all.
  /// Read only by [historyCurrentBit] — see there for what each value means.
  final ProductClass deviceClass;

  final TempUnit tempUnit;
  final HistoryRowStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tap = onTap;
    final body = Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.colors.panel2,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: context.colors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              // 🔴 `HH:mm`, not `HH:mm:ss` (design 0061 T3c). The seconds place
              // was always `00` — every stored row was a whole minute — so it
              // was decoration that read as precision. It is now doubly wrong
              // to print: the row is a MINUTE WINDOW over per-second storage,
              // so a seconds figure would name one of sixty readings and
              // there would be no saying which.
              //
              // 🔵 **[showSeconds] is the one exception, and it does not
              // contradict the paragraph above** — design 0074 §3.6 (Q4, ruled
              // 2026-08-19). Inside the drill-down a row is ONE SECOND's
              // measurement, so neither reason applies. Read [showSeconds]
              // before concluding this screen prints seconds anywhere else.
              DateFormat(
                showSeconds ? 'HH:mm:ss' : 'HH:mm',
              ).format(sample.timestamp),
              style: AppTextStyles.mono(
                context,
              ).copyWith(fontSize: 10.5, color: context.colors.muted),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _primaryLine(),
                  style: AppTextStyles.mono(
                    context,
                  ).copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  _subLine(l10n),
                  style: TextStyle(fontSize: 10.5, color: context.colors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _StatusTag(status: status),
          if (tap != null)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Icon(
                Icons.chevron_right,
                size: 16,
                color: context.colors.muted,
              ),
            ),
        ],
      ),
    );
    if (tap == null) return body;
    // The ripple has to be UNDER the row's own background or it never shows —
    // the Container above paints `panel2` opaquely over anything Material would
    // draw behind it. Wrapping the other way round (InkWell inside) would put
    // the tap target inside the padding and lose the row's edges.
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: tap,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        child: body,
      ),
    );
  }

  String _primaryLine() {
    final parts = <String>[];
    final v = sample.pvlt;
    parts.add(v == null ? '—' : '${v.toStringAsFixed(2)} V');
    final t = sample.temperatureC;
    if (t != null) {
      final unit = historyTempUnitLabel(tempUnit);
      final str = tempUnit == TempUnit.fahrenheit
          ? historyDisplayTemp(t.toDouble(), tempUnit).toStringAsFixed(0)
          : t.toString();
      parts.add('$str$unit');
    }
    return parts.join(' · ');
  }

  String _subLine(AppLocalizations l10n) {
    switch (status) {
      case HistoryRowStatus.event:
        // FB-79. A window is a minute and a minute can hold BOTH modes, in
        // which case `sample.mode` — `MAX(mode)` — names only the cut-off and
        // the anti-theft leaves no trace on this screen at all. It is the
        // anti-theft that trips later, on a current spike, so this row is
        // exactly where an owner reconstructing "what happened at 19:45" needs
        // to be told both. `row.sawX` are the un-collapsed answer; `status` and
        // the badge still come from `MAX(mode)` and do not move.
        if (row.sawAntiTheft && row.sawCutOff) {
          return l10n.historyRowEventCutOffAndAntiTheft;
        }
        return sample.mode == ReportedStatus.cutOffActive
            ? l10n.historyRowEventCutOff
            : l10n.historyRowEventAntiTheft;
      case HistoryRowStatus.warning:
        return _warningText(l10n);
      case HistoryRowStatus.normal:
        final bits = <String>[];
        if (sample.sohBucket != null) {
          bits.add(l10n.historyRowSoh(sample.sohBucket!));
        }
        if (sample.current != null) {
          final bit = historyCurrentBit(l10n, deviceClass, sample.current!);
          if (bit != null) bits.add(bit);
        }
        return bits.isEmpty ? l10n.commonNormal : bits.join(' · ');
    }
  }

  String _warningText(AppLocalizations l10n) {
    final bits = <String>[];
    if (sample.sohBucket != null) {
      bits.add(l10n.historyRowSoh(sample.sohBucket!));
    }
    bits.add(l10n.historyRowThresholdWarning);
    return bits.join(' · ');
  }
}

/// The per-row status badge — 🔵 **and since FB-104 it is drawn only for the
/// rows that have something to report.**
///
/// ## Why `normal` is not drawn (design 0090, ruled 2026-08-29)
///
/// A user asked for "one colour" on this list, saying it was 太花俏／看不清楚.
/// The literal reading of that report is already true — the direction words
/// (靜置／充電中／放電中) live inside [HistoryRow._subLine]'s single muted
/// string and have never been coloured. What they were actually looking at is
/// THIS widget, and the reason they read it as a DIRECTION is the defect:
///
/// | colour | dashboard means | this list means |
/// |---|---|---|
/// | [AppSemantics.good] | **charging** (`powerFlowColor`) | **normal** |
/// | [AppSemantics.warn] | **discharging** (`powerFlowColor`) | **warning** |
///
/// 🔴 **Two meanings sharing one pair of colours.** `power_flow.dart` already
/// forbids the mirror image of this ("a second copy of this table is how
/// charging ends up green on one line and amber on the line below it") — but
/// that rule guards one meaning against two tables, and nothing guarded this
/// direction. Dropping green from the history list severs the false
/// correspondence at the only end that was wrong.
///
/// It also costs nothing to read: `normal` is ~all of them. Across the whole
/// corpus only **165 of 567,201** samples classify as `event` (0.029%), so the
/// brightest semantic colour in the app was being spent, on almost every row,
/// to say that nothing happened — which is what buried the warnings that
/// matter. ⛔ **The badge is NOT removed for `warning`**: FB-100 made the
/// thresholds read-only, so this badge is the only protection signal a user can
/// still see.
///
/// ## Why it is hidden rather than omitted (Q2, ruled 案 (a) 保留空位)
///
/// [Visibility.maintainSize] keeps the box, so a `normal` row's text column is
/// exactly as wide as it was before this change and as wide as a `warning`
/// row's. Returning nothing instead would let rows with and without a badge
/// wrap their sub-line differently, and a per-minute list is precisely where
/// that reads as breakage.
///
/// ⚠️ **The child therefore stays in the widget tree** — `find.text('正常')`
/// still finds it. Tests must assert on [Visibility.visible] (and on the
/// painted output), never on the Text being absent.
class _StatusTag extends StatelessWidget {
  const _StatusTag({required this.status});

  final HistoryRowStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    late final Color tone;
    late final Color fg;
    late final String label;
    // 🔴 Three row states, three fixed status colours (design 0064). `event`
    // used to be `context.accent.accentSecondary` — the same constant the temperature series
    // and the gauge sub-line use, which now follow the accent. Splitting the
    // name is what stops the next person taking this switch along with them.
    switch (status) {
      case HistoryRowStatus.normal:
        tone = AppSemantics.good;
        fg = context.textColors.good;
        label = l10n.commonNormal;
      case HistoryRowStatus.warning:
        tone = AppSemantics.warn;
        fg = context.textColors.warn;
        label = l10n.commonWarning;
      case HistoryRowStatus.event:
        tone = AppSemantics.event;
        fg = context.textColors.event;
        label = l10n.historyStatusEvent;
    }
    final tag = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(color: tone.withValues(alpha: 0.32)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 9, letterSpacing: 1, color: fg),
      ),
    );
    if (status != HistoryRowStatus.normal) return tag;
    // 🔑 `maintainSize` forces `maintainAnimation` and `maintainState`, so all
    // three are set together — that is the API, not three separate opinions.
    // `ExcludeSemantics` is explicit rather than left to `Visibility`'s own
    // handling: a badge that cannot be seen must not be read out either, and
    // stating it here means the guarantee survives a Flutter upgrade that
    // changes that default.
    return ExcludeSemantics(
      child: Visibility(
        visible: false,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: tag,
      ),
    );
  }
}
