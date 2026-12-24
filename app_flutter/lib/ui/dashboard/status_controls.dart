/// OpenSmartBatt — per-class protection controls (mockup 防護狀態 / 模式).
///
/// One `StatusControls` used to serve every pack, which meant a capacitor and a
/// battery were handed the same buttons. They are different hardware: a
/// capacitor has no run mode, so cut-off and anti-theft do not exist for it,
/// while a battery has no capacitor to self-check. The control set is therefore
/// split per class — see [DeviceCapabilities] for the authoritative matrix:
///   * [CapacitorControls] — capacitor-health badge + 檢測電容 (a real write
///     since 2026-08-28; see `capacitorSelfCheck`).
///   * [BatteryControls]  — cut-off badge + 復電 (confirmed, no auth) + 防盜
///     (model-gated, warned + auth-gated).
///   * [PackControls]     — the bounded [DeviceCapabilities.unknown] fallback
///     used while a pack is still being classified: 復電 only.
///
/// The bodies are driven by an EXPLICIT widget choice (which body the pack shell
/// builds), not by reading `caps.*` booleans — except the two genuinely
/// model-gated bits (anti-theft, and the union membership of the fallback). All
/// badges/buttons/note come from `status_controls_shared.dart`, so no chrome is
/// duplicated. SAFETY: destructive paths stay auth-gated exactly as before.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../../config/control_features.dart';
import '../../data/self_check_repo.dart' show SelfCheckRecord;
import '../../models/models.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';
import '../util/alert_thresholds_lookup.dart';
import 'status_controls_shared.dart';
import 'device_live_scope.dart';

// ---------------------------------------------------------------------------
// Capacitor body: health badge + 檢測電容 (read-only).
// ---------------------------------------------------------------------------

/// Protection card body for a super-capacitor.
///
/// 檢測電容 is an in-flight operation (design 0082 Q5 — lock the controls while
/// the check runs). ~~"Is this unit's check ours and still running" is a
/// property of this screen's press~~ — so it lived in this widget's State, and
/// a rotation or a re-entered page built a new State that had forgotten it
/// (2026-12-24 review). It is now [ConnectionController.modeWriteInFlight],
/// which outlives any control area. The device-side half of the same question
/// — whether the unit is IN self-check — is read from `0x23`, so the badge
/// stays right even for a check somebody else started.
class CapacitorControls extends StatelessWidget {
  const CapacitorControls({super.key, this.deviceId});

  /// The unit whose page this body sits on, or null when the caller names none.
  ///
  /// 🔴 **Design 0080 §3.9: a threshold follows the DEVICE, never "whoever is
  /// connected".** Design 0079 §0.3 logged what happens otherwise — unit A's
  /// rows judged against unit B's limits — so the id is threaded in from
  /// [PackView] rather than looked up from `ConnectionController` here, even
  /// though on this surface the two agree today (the detail page only builds a
  /// dashboard when the page's unit IS the live one).
  ///
  /// Null is a supported value and means "no saved record to consult": layer ①
  /// and the declaration both live in `saved_devices`, so an unnamed unit
  /// resolves from its own `0x2B` alone — which is exactly what design 0055 made
  /// an ordinary way to use the app, and what every widget test in this repo
  /// constructs.
  final String? deviceId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // design 0106 Phase 1: a unit live on a secondary link is judged from its
    // own link (the scope). Actions still go to the primary — each one asks
    // for the hand-over first ([ensurePrimaryFor]) and then reads the
    // controllers, so they are passed `context.read`, not this.
    final src = DeviceLiveScope.sourceOf(context);
    final PackReadings tele = src ?? context.watch<TelemetryController>();
    final online = src != null
        ? src.isOnline && !src.handingOff
        : context.select<ConnectionController, bool>((c) => c.isOnline);
    // Our own check (or restore) still running for this unit — the Q5 lock.
    final busy = watchModeWriteInFlight(context, src);

    // A capacitor has no cut-off and no anti-theft (see the device capability
    // matrix in [DeviceCapabilities]). The badge that used to sit
    // here read the 0x23 byte
    // through the pack code space and rendered a healthy unit's `5` as a red
    // "cut-off" — see [packRunModeOf]. Removed, not fixed in place: the control
    // was never applicable to this class.
    final health = capacitorHealthOf(tele.mode);
    final selfChecking = health == CapacitorHealth.selfCheck;
    // 🔵 FB-102 ②. The unit's voltage falls far below its resting value while a
    // self-check runs, and every threshold this line compares against was
    // written for a unit that is NOT being checked — so the advisory would fire
    // on the check, name it 過壓/低壓/過溫, and be describing the measurement
    // rather than the pack. The notification path suppresses the same phase for
    // the same reason; see `AlertEvaluator.fold`. The two must agree, per the
    // standing rule that this comparator and the alarm's never diverge.
    // Same suppression after a FAILED check — kept in step with
    // `AlertEvaluator._inCapacitorSelfCheck`, which covers both.
    final thresholdBreach = !selfChecking &&
        health != CapacitorHealth.selfCheckFailed &&
        readingBreachesThreshold(
            tele, watchAlertThresholds(context, deviceId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatusBadge(
          icon: Icons.monitor_heart_outlined,
          label: l10n.statusBadgeCapacitorLabel,
          value: switch (health) {
            CapacitorHealth.healthy => l10n.commonNormal,
            // Busy, not broken. This member is the FB-102 fix: the byte used to
            // land in `unknown` and badge a working unit as 「無法辨識」.
            CapacitorHealth.selfCheck => l10n.statusBadgeCapacitorSelfCheck,
            CapacitorHealth.selfCheckFailed =>
              l10n.statusBadgeCapacitorSelfCheckFailed,
            // Plain language, never the raw byte: this app's readers are
            // vehicle owners. The byte still reaches us — ConnectionController
            // writes it to the diagnostic log via the always-on event path.
            CapacitorHealth.unknown => l10n.statusBadgeCapacitorUnknown,
            null => '--',
          },
          tone: switch (health) {
            CapacitorHealth.healthy => ControlTone.good,
            // Neutral, deliberately: amber here would put a working unit back
            // in the warning colour FB-102 is about, and green would claim a
            // verdict the byte does not carry.
            CapacitorHealth.selfCheck => ControlTone.neutral,
            // The unit's own verdict, so it may carry the warning colour.
            CapacitorHealth.selfCheckFailed => ControlTone.warn,
            CapacitorHealth.unknown => ControlTone.warn,
            null => ControlTone.neutral,
          },
        ),
        const SizedBox(height: 13),
        ControlButton(
          variant: ControlButtonVariant.ghost,
          icon: Icons.monitor_heart_outlined,
          label: l10n.controlDetectCapacitor,
          // Disabled while OUR check is in flight (Q5) and while the unit says
          // it is already in one — a second `0x06` on top of a running check is
          // a write we have no reason to believe is harmless.
          // Also disabled while the unit holds a FAILED check: the fail code
          // would read as an instant verdict on the new check, and what `0x06`
          // does to a latched unit is not captured. Restore first.
          onPressed: online &&
                  !busy &&
                  !selfChecking &&
                  health != CapacitorHealth.selfCheckFailed
              ? () => capacitorSelfCheck(
                  context, context.read<TelemetryController>())
              : null,
        ),
        // Owner ruling 2026-12-24 (review Q2): the last outcome this phone
        // recorded, kept across restarts. Keyed like the repeat-check guard —
        // the page's unit, else the unit on the link.
        if (context.select<ConnectionController, SelfCheckRecord?>((c) =>
                c.selfCheckRecordFor(deviceId ?? c.connectedDeviceId))
            case final last?) ...[
          const SizedBox(height: 7),
          _SelfCheckLastLine(record: last),
        ],
        // 🔵 Owner's ruling 2026-11-10, case B: a unit found holding a failed
        // self-check (output cut) is restored only from this button.
        if (health == CapacitorHealth.selfCheckFailed) ...[
          const SizedBox(height: 8),
          ControlButton(
            variant: ControlButtonVariant.ghost,
            icon: Icons.power_outlined,
            label: l10n.controlRestoreCapacitorOutput,
            onPressed: online && !busy
                ? () => capacitorRestoreOutput(
                    context, context.read<TelemetryController>())
                : null,
          ),
        ],
        // The permanent "this unit is a super-capacitor…" note was removed on
        // 2026-08-04 (design 0034 §5.4): it fired on every render and told the
        // owner nothing they could act on. What is left is conditional and
        // actionable. ⚠️ The accepted consequence is that a capacitor owner
        // now sees fewer buttons than a battery owner with NO explanation —
        // if that turns into a question, the answer is an expandable ⓘ, not
        // the permanent paragraph coming back.
        ...advisoryNotes([
          // What is happening and what to do about it, while the unit is busy.
          if (selfChecking)
            AdvisoryNote(text: l10n.statusAdvisoryCapacitorSelfCheck),
          if (health == CapacitorHealth.selfCheckFailed)
            AdvisoryNote(text: l10n.statusAdvisoryCapacitorSelfCheckFailed),
          // Tell the owner what to DO about an unrecognised status, instead of
          // showing them a hex byte they cannot act on.
          if (health == CapacitorHealth.unknown)
            AdvisoryNote(text: l10n.statusAdvisoryCapacitorUnknown),
          // Threshold breach is OUR computation, so it is an advisory line —
          // it must not masquerade as the device-reported status badge above.
          if (thresholdBreach)
            AdvisoryNote(text: l10n.statusAdvisoryThresholdBreach),
        ]),
      ],
    );
  }
}

/// 「上次檢測：{date} 通過／未通過（連續 {n} 次）」 + 「這支手機記錄的結果」.
///
/// Review Q2. 🔴 The second line is not decoration: the unit keeps its own
/// count of failed checks and the app cannot read it, so everything above it
/// — the date, the verdict, the streak — is only what THIS phone saw. A check
/// run from another phone or the vendor app is not in it, and the copy must
/// not let it read as the unit's own record.
///
/// Neutral colours on purpose, the pass and the fail alike: the unit's live
/// verdict is the badge above, and a remembered result in amber would compete
/// with it — the repeat-check dialog is where a past failure gets its weight.
class _SelfCheckLastLine extends StatelessWidget {
  const _SelfCheckLastLine({required this.record});

  final SelfCheckRecord record;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    // Locale-free numeric date, the history range picker's format.
    final date = DateFormat('yyyy/MM/dd').format(record.checkedAt);
    final text = !record.failed
        ? l10n.capacitorSelfCheckLastPassed(date)
        : record.failStreak >= 2
            ? l10n.capacitorSelfCheckLastFailedStreak(date, record.failStreak)
            : l10n.capacitorSelfCheckLastFailed(date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: TextStyle(fontSize: 11.5, color: colors.text)),
        const SizedBox(height: 2),
        Text(
          l10n.capacitorSelfCheckLastSource,
          style: TextStyle(fontSize: 10.5, color: colors.muted),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Battery body: cut-off badge + 解除斷電 + 防盜 (model-gated).
// ---------------------------------------------------------------------------

/// Protection card body for a smart battery.
class BatteryControls extends StatelessWidget {
  const BatteryControls({super.key, this.deviceId});

  /// The unit whose page this body sits on, or null when the caller names none.
  ///
  /// 🔴 **Design 0080 §3.9: a threshold follows the DEVICE, never "whoever is
  /// connected".** Design 0079 §0.3 logged what happens otherwise — unit A's
  /// rows judged against unit B's limits — so the id is threaded in from
  /// [PackView] rather than looked up from `ConnectionController` here, even
  /// though on this surface the two agree today (the detail page only builds a
  /// dashboard when the page's unit IS the live one).
  ///
  /// Null is a supported value and means "no saved record to consult": layer ①
  /// and the declaration both live in `saved_devices`, so an unnamed unit
  /// resolves from its own `0x2B` alone — which is exactly what design 0055 made
  /// an ordinary way to use the app, and what every widget test in this repo
  /// constructs.
  final String? deviceId;


  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // design 0106 Phase 1: a unit live on a secondary link is judged from its
    // own link (the scope). Actions still go to the primary — each one asks
    // for the hand-over first ([ensurePrimaryFor]) and then reads the
    // controllers, so they are passed `context.read`, not this.
    final src = DeviceLiveScope.sourceOf(context);
    final PackReadings tele = src ?? context.watch<TelemetryController>();
    final online = src != null
        ? src.isOnline && !src.handingOff
        : context.select<ConnectionController, bool>((c) => c.isOnline);
    // Anti-theft is genuinely model-gated — some battery models have the
    // hardware and some do not, and nothing on the wire says which. It is the
    // only caps.* bit this body still consults; everything else about which
    // controls belong here is already decided by WHICH body the pack shell
    // built.
    final hasAntiTheft = src?.capabilities.hasAntiTheft ??
        context.select<ConnectionController, bool>(
            (c) => c.capabilities.hasAntiTheft);

    final runStatus = runStatusOf(l10n, tele.mode);
    final known = packRunModeOf(tele.mode) != null;
    // Named `isCutOff`, not `cutOff`: the latter now shadows the cut-off action
    // this body invokes.
    final isCutOff = isCutOffMode(tele.mode);
    // design 0111 §9 (P5, owner 「a+b」): the pack's own low-voltage protection
    // has disconnected the output while `0x23` still reads normal. Before this,
    // the badge said 「未斷電」 and 復電 was greyed out — pressed in the field
    // (2026.11.29/003 §6) it sent nothing.
    final label = src?.packLabel ??
        context.select<ConnectionController, ProductClass>((c) => c.packLabel);
    final protectionCut = outputCutByLowVoltageProtection(label,
        twf: tele.twfRaw, pvlt: tele.pvlt, svlt: tele.svlt);
    // See `releaseActionEnabled` for the gate's asymmetry and why it leans the
    // way it does.
    final canRelease = releaseActionEnabled(tele.mode) || protectionCut;
    // 斷電 exists only where a composition root injected it (design 0104: OSB
    // Pro). Absent provider ⇒ null ⇒ off, so the community build and every
    // test harness that does not provide one render exactly what they did.
    final features = context.watch<ControlFeatures?>();
    final offerCutOff = features?.cutOff ?? false;
    // design 0108: 上鎖 is offered either by the build (OSB Pro injects
    // `lock`) or, as before, by a per-model override — which nothing in `lib/`
    // sets, so on the community build the button still never appears.
    final offerLock = (features?.lock ?? false) || hasAntiTheft;
    final cutOffModeOk = cutOffActionEnabled(tele.mode);
    // design 0108 Q2 (owner: 「我覺得沒關係不限制」): the 0168／0169 limit is a
    // BATTERY rule (design 0104 Q1). A black box is not held to it.
    final cutOffGenOk = label == ProductClass.blackBox ||
        cutOffGenerationAllowed(tele.dealerCode);
    // 2026-12-24 review: while one of this unit's mode writes is in flight,
    // none of them is offered — two interleaved plans on one unit end on
    // whichever write lands last.
    final busy = watchModeWriteInFlight(context, src);
    final lockOk = online && !busy && cutOffModeOk && cutOffGenOk;
    // FB-30. This body was the ONLY one of the three that never consulted
    // `readingBreachesThreshold()` — a battery crossing the over/under-voltage or
    // over-temperature limits IT REPORTED (0x2B) said nothing at all, while a
    // capacitor and an unclassified pack both did. The gap widened when the
    // device-reported fault banner was removed — the bit it fired on turned out
    // to mean "charging" on a power bank, and had never had any supporting
    // evidence on a pack — leaving a battery with no abnormality signal of any
    // kind. This line is the one that remains.
    //
    // The name is historical — the helper is a threshold comparison over
    // PVLT/temperature against the device's own thresholds, and is not
    // capacitor-specific.
    final thresholdBreach =
        readingBreachesThreshold(tele, watchAlertThresholds(context, deviceId));
    // design 0111: the pack's OWN low-voltage protection (TWF bit1). Per cell
    // and with hysteresis, so the rail can read a normal 12.2 V while it is on
    // — the threshold line above never sees it (2026.11.29/003). Shown only
    // while reported; nothing is said when it is off.
    final lowVoltageProtection = lowVoltageProtectionActive(label, tele.twfRaw);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lowVoltageProtection) ...[
          AdvisoryNote(text: l10n.lowVoltageProtectionActive),
          const SizedBox(height: 11),
        ],
        Row(
          children: [
            Expanded(
              child: StatusBadge(
                icon: Icons.power_settings_new,
                label: l10n.statusBadgeRunModeLabel,
                value: runStatus.label,
                tone: runStatus.tone,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: StatusBadge(
                icon: Icons.power_off,
                label: l10n.commonCutOff,
                // `--` while the byte is outside the pack space: "off" would be
                // an assertion we cannot back (cf. [packRunModeOf]).
                value: protectionCut
                    ? l10n.statusBadgeCutOffOn
                    : !known
                        ? '--'
                        : isCutOff
                            ? l10n.statusBadgeCutOffOn
                            : l10n.statusBadgeCutOffOff,
                tone: isCutOff || protectionCut
                    ? ControlTone.locked
                    : ControlTone.neutral,
              ),
            ),
          ],
        ),
        const SizedBox(height: 13),
        // 🔴 The community build offers RELEASE ONLY (owner's decision,
        // 2026-07-30). Cut-off and anti-theft both leave a vehicle unable to
        // start, so the build that reaches the general public only ever moves a
        // pack toward normal. 斷電 appears only when [ControlFeatures.cutOff]
        // was injected (design 0104, OSB Pro), and is then live only on a pack
        // that positively reports normal AND belongs to a generation seen to
        // release on the wire.
        Row(
          children: [
            if (offerCutOff) ...[
              Expanded(
                child: ControlButton(
                  variant: ControlButtonVariant.ghost,
                  icon: Icons.power_off,
                  label: l10n.commonCutOffAction,
                  onPressed: online && !busy && cutOffModeOk && cutOffGenOk
                      ? () => cutOff(context, context.read<TelemetryController>())
                      : null,
                ),
              ),
              const SizedBox(width: 9),
            ],
            Expanded(
              child: ControlButton(
                variant: ControlButtonVariant.warn,
                icon: Icons.power_settings_new,
                label: l10n.commonReleaseCutOff,
                onPressed: online && !busy && canRelease
                    ? () => releaseCutOff(context, context.read<TelemetryController>())
                    : null,
              ),
            ),
            // 上鎖 (design 0108): same gate as 斷電 — it also leaves the
            // vehicle unable to start, so it is offered only from a positively
            // normal state, on a generation seen to release.
            if (offerLock) ...[
              const SizedBox(width: 9),
              Expanded(
                child: ControlButton(
                  variant: ControlButtonVariant.ghost,
                  icon: Icons.shield_outlined,
                  label: l10n.commonLockAction,
                  onPressed: lockOk
                      ? () => antiTheft(context, context.read<TelemetryController>())
                      : null,
                ),
              ),
            ],
          ],
        ),
        // The permanent "this unit is a smart battery…" note was removed on
        // 2026-08-04 (design 0034 §5.4). Both survivors are conditional and
        // both tell the reader what to do next.
        ...advisoryNotes([
          // A disabled button must say why. The gate exists because the button
          // used to be permanently live and report "command sent" against packs
          // that were already running normally — nothing could change, and the
          // user was told nothing had gone wrong either. Greying it out without
          // a reason would just move that confusion one step earlier. Only
          // shown while online: offline, everything is disabled for one obvious
          // reason and repeating it per-button is noise.
          if (online && !canRelease)
            AdvisoryNote.info(text: l10n.releaseDisabledNote),
          // Why 斷電 is grey, when it is offered at all. The mode reason wins:
          // it is the one the owner can act on (release first).
          if (online && !cutOffModeOk && (offerCutOff || offerLock))
            AdvisoryNote.info(
                text: offerCutOff && offerLock
                    ? l10n.cutOffLockDisabledNote
                    : offerCutOff
                        ? l10n.cutOffDisabledNote
                        : l10n.lockDisabledNote),
          if (online && cutOffModeOk && !cutOffGenOk &&
              (offerCutOff || offerLock))
            AdvisoryNote.info(
                text: offerCutOff && offerLock
                    ? l10n.cutOffLockGenerationNote
                    : offerCutOff
                        ? l10n.cutOffGenerationNote
                        : l10n.lockGenerationNote),
          // Same treatment as the other two bodies: OUR computation from the
          // device's own thresholds, so it is an advisory line and never a
          // device-reported status badge.
          if (thresholdBreach)
            AdvisoryNote(text: l10n.statusAdvisoryThresholdBreach),
        ]),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Fallback body: bounded union for an unclassified pack.
// ---------------------------------------------------------------------------

/// Protection card body for a pack that has not been classified yet: 復電 only,
/// gated by [DeviceCapabilities.unknown]. Lenient rather than empty, because
/// that control is auth-gated, so the worst case is an offered button that does
/// nothing — whereas hiding everything would leave a battery that needs 復電
/// with no way to ask for it. Converges to [CapacitorControls] /
/// [BatteryControls] the moment the cosmetic label resolves.
///
/// 🔵 **檢測電容 was removed from this body on 2026-08-28** (design 0082 Q8).
/// It was here as the other half of the "bounded union", and that union's whole
/// justification is the sentence above: nothing in it can change a device's
/// state. Q1 turned 檢測電容 into a real `0x23` write, so keeping it here would
/// have made that sentence false — and the class most likely to receive the
/// write through this route is a power-bank-labelled shell, which has no
/// capacitor at all.
class PackControls extends StatelessWidget {
  const PackControls({super.key, this.deviceId});

  /// The unit whose page this body sits on, or null when the caller names none.
  ///
  /// 🔴 **Design 0080 §3.9: a threshold follows the DEVICE, never "whoever is
  /// connected".** Design 0079 §0.3 logged what happens otherwise — unit A's
  /// rows judged against unit B's limits — so the id is threaded in from
  /// [PackView] rather than looked up from `ConnectionController` here, even
  /// though on this surface the two agree today (the detail page only builds a
  /// dashboard when the page's unit IS the live one).
  ///
  /// Null is a supported value and means "no saved record to consult": layer ①
  /// and the declaration both live in `saved_devices`, so an unnamed unit
  /// resolves from its own `0x2B` alone — which is exactly what design 0055 made
  /// an ordinary way to use the app, and what every widget test in this repo
  /// constructs.
  final String? deviceId;


  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // design 0106 Phase 1: a unit live on a secondary link is judged from its
    // own link (the scope). Actions still go to the primary — each one asks
    // for the hand-over first ([ensurePrimaryFor]) and then reads the
    // controllers, so they are passed `context.read`, not this.
    final src = DeviceLiveScope.sourceOf(context);
    final PackReadings tele = src ?? context.watch<TelemetryController>();
    final online = src != null
        ? src.isOnline && !src.handingOff
        : context.select<ConnectionController, bool>((c) => c.isOnline);
    final hasCutOff = src?.capabilities.hasCutOff ??
        context.select<ConnectionController, bool>(
            (c) => c.capabilities.hasCutOff);

    final runStatus = runStatusOf(l10n, tele.mode);
    final known = packRunModeOf(tele.mode) != null;
    final thresholdBreach =
        readingBreachesThreshold(tele, watchAlertThresholds(context, deviceId));
    final cutOff = isCutOffMode(tele.mode);
    // The same asymmetric gate as the battery body. There is deliberately NO
    // 斷電 button in this body (owner's ruling, 2026-07-30): an unclassified
    // pack is one whose device type we could not even read, and sending it a
    // command that can immobilise a vehicle has no justification. Release
    // stays — it is the escape hatch, and this body already offered it.
    final canRelease = releaseActionEnabled(tele.mode);
    final busy = watchModeWriteInFlight(context, src); // as the battery body

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Only the two PACK badges here. The capacitor-status badge is gone:
        // while the class is unresolved we do not know which code space the
        // 0x23 byte belongs to, so asserting capacitor health would be a guess.
        // Both badges self-disambiguate — a capacitor's byte is outside the
        // pack space, so they render `--` rather than a wrong state.
        Row(
          children: [
            Expanded(
              child: StatusBadge(
                icon: Icons.power_settings_new,
                label: l10n.statusBadgeRunModeLabel,
                value: runStatus.label,
                tone: runStatus.tone,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: StatusBadge(
                icon: Icons.power_off,
                label: l10n.commonCutOff,
                value: !known
                    ? '--'
                    : cutOff
                        ? l10n.statusBadgeCutOffOn
                        : l10n.statusBadgeCutOffOff,
                tone: cutOff ? ControlTone.locked : ControlTone.neutral,
              ),
            ),
          ],
        ),
        const SizedBox(height: 13),
        Row(
          children: [
            if (hasCutOff)
              Expanded(
                child: ControlButton(
                  variant: ControlButtonVariant.warn,
                  icon: Icons.power_settings_new,
                  label: l10n.commonReleaseCutOff,
                  onPressed: online && !busy && canRelease
                      ? () => releaseCutOff(context, context.read<TelemetryController>())
                      : null,
                ),
              ),
          ],
        ),
        // The permanent "the device type is not recognised yet…" note was
        // removed on 2026-08-04 (design 0034 §5.4). ⚠️ Note what it also
        // carried: "you can set the type above" — the only pointer to the
        // label picker in the chip. The picker itself is unchanged and still
        // the only place a class can be chosen.
        ...advisoryNotes([
          if (hasCutOff && online && !canRelease)
            AdvisoryNote.info(text: l10n.releaseDisabledNote),
          // Threshold breach is class-agnostic (it only needs 0x2B + a
          // reading), so it survives the badge removal above as an advisory
          // line.
          if (thresholdBreach)
            AdvisoryNote(text: l10n.statusAdvisoryThresholdBreach),
        ]),
      ],
    );
  }
}
