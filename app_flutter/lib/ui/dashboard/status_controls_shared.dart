/// OpenSmartBatt — shared primitives for the split protection controls.
///
/// The protection card has one body per product class ([CapacitorControls] /
/// [BatteryControls]) plus the unknown-class fallback [PackControls], because a
/// capacitor and a battery do not have the same controls. The badges, buttons,
/// advisory note, status interpretation and the action handlers all live here,
/// so the bodies differ ONLY in which of them they compose — no chrome is
/// duplicated and no body can quietly grow its own variant of a status rule.
///
/// SAFETY, and it is not symmetric:
///   * 復電 ([releaseCutOff]) writes "normal" (mode 0x00) and moves a pack
///     TOWARD running. One confirmation; the auth frame rides automatically
///     (cb from the device's own dealer code, pwSum from the built-in default),
///     so the owner needs no password — see its doc (design 0036).
///   * 斷電 ([cutOff]) and 防盜 ([antiTheft]) move a pack AWAY from running and
///     can leave a vehicle unable to start. Both require an explicit risk
///     confirmation and then the per-device auth dialog. In this build 斷電 has
///     no button anywhere; see [cutOff].
/// The gating helpers below encode the same lean: never refuse the way back,
/// never offer the way out on a device we cannot read.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../../ble/ble_models.dart' show WriteTargetChanged;
import '../../models/models.dart';
import '../../protocol/protocol.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';
import 'release_cutoff_dialog.dart';
import 'device_live_scope.dart';

// ---------------------------------------------------------------------------
// Status interpretation (pure helpers, shared by every control body).
// ---------------------------------------------------------------------------

/// Run mode of a pack (smart battery), decoded from selector `0x23`.
enum PackRunMode { normal, antiTheft, cutOff }

/// Decode the `0x23` byte in the PACK status space ([ReportedStatus]).
///
/// Returns null when the byte is not one of the three pack codes — which is the
/// normal outcome on a super-capacitor, whose `0x23` answers in an entirely
/// different space ([CapacitorStatus]). Callers render null as `--`.
///
/// EQUALITY, not a bitmask. The previous mask (`mode & cutOffActive != 0`)
/// reported every healthy super-capacitor as "cut-off active" in red, because
/// its byte is `5` and `5 & 4 != 0`. The same bug fires for 6, 7, 12, 13…
PackRunMode? packRunModeOf(int? mode) => switch (mode) {
      ReportedStatus.normal => PackRunMode.normal,
      ReportedStatus.antiTheftActive => PackRunMode.antiTheft,
      ReportedStatus.cutOffActive => PackRunMode.cutOff,
      _ => null,
    };

/// Run-mode badge value + tone. Null [mode] (or a byte outside the pack space)
/// renders as a neutral `--` — we say nothing rather than guess.
RunStatus runStatusOf(AppLocalizations l10n, int? mode) =>
    switch (packRunModeOf(mode)) {
      PackRunMode.cutOff => RunStatus(l10n.commonCutOff, ControlTone.locked),
      PackRunMode.antiTheft =>
        RunStatus(l10n.commonAntiTheft, ControlTone.good),
      PackRunMode.normal => RunStatus(l10n.commonNormal, ControlTone.good),
      null => const RunStatus('--', ControlTone.neutral),
    };

/// Run-mode badge value + tone.
class RunStatus {
  const RunStatus(this.label, this.tone);
  final String label;
  final ControlTone tone;
}

/// True only when the pack reports cut-off ACTIVE. Exact match — see
/// [packRunModeOf] for why a bitmask is wrong here.
bool isCutOffMode(int? mode) => packRunModeOf(mode) == PackRunMode.cutOff;

/// May we offer 斷電 (mode 0x02)?
///
/// ONLY when the device positively reports normal. Every other case — cut-off,
/// anti-theft, and a byte we cannot place in the pack space at all — is refused:
/// we do not send a lock command to a device whose state we cannot read.
bool cutOffActionEnabled(int? mode) =>
    packRunModeOf(mode) == PackRunMode.normal;

/// May we offer 復電 (write "normal")?
///
/// The MIRROR of [cutOffActionEnabled], and deliberately NOT its negation-plus-
/// unknown: an unreadable state leaves release ENABLED. The asymmetry is the
/// whole point — refusing the release on a device we cannot read risks locking
/// an owner out of their vehicle, while the cost of the opposite mistake is one
/// wasted write. These are two separate functions rather than one bool and its
/// negation precisely so that asymmetry is visible in the types and testable.
///
/// This used to be unconditional, so a battery reporting `normal` still offered
/// a large red button that could not possibly do anything, and reported "sent"
/// when pressed. That is exactly what a field report described: the function
/// was tried, and nothing happened.
bool releaseActionEnabled(int? mode) =>
    packRunModeOf(mode) != PackRunMode.normal;

/// Health of a super-capacitor as the DEVICE reports it (selector `0x23`).
///
/// Distinct from [readingBreachesThreshold], which is a threshold comparison WE compute
/// from live readings. Both are useful; conflating them is what made the old
/// capacitor card self-contradictory (device state shown in the threshold badge
/// and vice versa).
enum CapacitorHealth {
  /// The byte matches the value healthy units report ([CapacitorStatus.healthy]).
  healthy,

  /// A self-check is in progress ([CapacitorStatus.isSelfCheck]).
  ///
  /// 🔵 **FB-102.** This member is the fix: `0x06` / `0x07` used to fall into
  /// [unknown], so a unit that had merely been put into self-check was badged
  /// 「無法辨識」 in amber and its owner was told to export a diagnostic log.
  /// It is NOT a health verdict — it says the unit is busy, and nothing about
  /// whether it is well.
  selfCheck,

  /// The unit reports a FAILED self-check ([CapacitorStatus.isSelfCheckFailed]).
  ///
  /// 🔵 2026-11-10: `0x07` used to be read as [selfCheck] ("running"). Analysis
  /// 2026.11.10-002 §8 re-reads it as the unit's own fail verdict.
  selfCheckFailed,

  /// Some other byte. We have no captured fault sample to name a code from, so
  /// this is reported as unknown WITH the raw byte, never guessed at.
  unknown,
}

/// Decode the `0x23` byte in the CAPACITOR status space.
/// Null [mode] means nothing has arrived yet — callers render `--`.
CapacitorHealth? capacitorHealthOf(int? mode) => switch (mode) {
      null => null,
      CapacitorStatus.healthy => CapacitorHealth.healthy,
      _ => CapacitorStatus.isSelfCheck(mode)
          ? CapacitorHealth.selfCheck
          : CapacitorStatus.isSelfCheckFailed(mode)
              ? CapacitorHealth.selfCheckFailed
              : CapacitorHealth.unknown,
    };

/// True when a live reading breaches one of this unit's RESOLVED thresholds
/// (OV / UV / OT).
///
/// This is OUR computation from telemetry, NOT a device-reported state — see
/// [CapacitorHealth]. It drives an advisory line, never the status badge.
///
/// Named for the class it was written for; it is not capacitor-specific and all
/// three control bodies use it (FB-30 — the battery body was the one that never
/// did, and a battery over its own limits therefore said nothing).
///
/// 🔵 **Design 0080 §3.8 / §7.1 (P2): [thresholds] replaced three direct reads
/// of `tele.warnOv` / `warnUv` / `warnOt`.** That is the whole point of the
/// change and it is not a refactor:
///
///   * those three fields are layer ② ALONE, so this line used to ignore a
///     threshold the user had typed for this very unit and report「正常」while
///     the notification the same reading is about to raise says otherwise —
///     the "one fact, two sources" failure this repo has three logged incidents
///     of, aimed at an alarm;
///   * and it used to fire on a unit whose class nothing had identified, where
///     §7.5.6 C-2 says we do not know what 12.0 V even means. [AlertThresholds]
///     comes back empty in that case, so this returns false without needing to
///     know why — the SCREEN is the thing that must tell the two "empty"s apart
///     (`AlertsDisabledReason`), not this comparison.
///
/// 🔵 **2026-11-09 (design 0098): the comparison is INCLUSIVE** — `pvlt >= ov`,
/// `pvlt <= uv`, `temp >= ot` — by ruling (「>=15V警示 或小於等於11.5V」, and
/// 「大於等於」 for 80 °C). ~~strictly greater / strictly less~~. It is
/// deliberately the same shape as `AlertEvaluator._isBreaching`: two
/// comparators disagreeing on the boundary would put the advisory line and the
/// notification one hundredth of a volt apart.
bool readingBreachesThreshold(
  PackReadings tele,
  AlertThresholds thresholds,
) {
  // One comparison for the screen and the notification: [AlertKind.breaches].
  for (final kind in AlertKind.values) {
    final reading =
        kind.isVoltage ? tele.pvlt : tele.temperatureC?.toDouble();
    final limit = thresholds[kind].value;
    if (reading != null && limit != null && kind.breaches(reading, limit)) {
      return true;
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// Actions (auth-gated exactly as before the split).
// ---------------------------------------------------------------------------

/// How long the SELF-CHECK button stays locked waiting for the unit to report
/// [CapacitorStatus.healthy] again.
///
/// 🔴 **Read what this is and what it is not.** It is a cap on how long THIS
/// APP holds its own button, and nothing else. It is NOT a claim about how long
/// a self-check takes, and it is deliberately not a countdown on screen: the
/// one figure anybody ever wrote down for that ("about ten seconds") came from
/// a single observation of a single unit and does not survive the wire —
/// checks have been seen returning to normal in about six seconds and have been
/// seen staying in self-check across three reconnections and 23 minutes. A
/// hard-coded timer would be showing the user a number we know to be wrong,
/// which is worse than showing none. Same reasoning as design 0081's "no live
/// counter".
const Duration _selfCheckWatchLimit = Duration(seconds: 30);

/// How long we wait for the unit to acknowledge the write by moving `0x23` off
/// [CapacitorStatus.healthy] at all. Short, because the read-back is the first
/// thing that changes; the long wait is [_selfCheckWatchLimit], after it.
const Duration _selfCheckAckWindow = Duration(seconds: 8);

/// Gap between the standalone auth and the self-check write. The reference app
/// sends its standalone auth well before the mode write (seconds, in the
/// engineering-app capture); two seconds keeps the auth reply inside the raw
/// packet log ahead of the write, so a capture shows which one it answered.
const Duration _selfCheckAuthLead = Duration(seconds: 2);

/// What one press of 檢測電容 ended in — the four outcomes, so the caller's copy
/// and the tests name the same set.
enum CapacitorSelfCheckOutcome {
  /// The user backed out of the confirmation, or auth could not be derived.
  notSent,

  /// Sent, and `0x23` never moved. Nothing observable changed.
  noResponse,

  /// The unit entered self-check and then reported [CapacitorStatus.healthy]
  /// again on its own — the vendor app's "pass" (2026.11.10-002 §8).
  finished,

  /// The unit reported a fail code ([CapacitorStatus.isSelfCheckFailed]) and
  /// the follow-up [capacitorRestoreOutput] brought it back to normal.
  failedRestored,

  /// The unit reported a fail code and is still holding it: the restore write
  /// went unanswered (or could not be sent).
  failed,

  /// The unit entered self-check and was still in it when we stopped watching.
  ///
  /// 🔴 NOT a failure and NOT a cancellation — see [capacitorSelfCheck].
  stillRunning,

  /// 🔵 FB-111. `0x23` came back to [CapacitorStatus.healthy], but `0x3A` was
  /// still in a DIFFERENT group from the one it was in before the check
  /// started, when the watch ran out.
  ///
  /// A distinct outcome rather than a flavour of [finished], because the two
  /// differ in something the user is about to act on: whether every register we
  /// can see has come back to where the check found it.
  ///
  /// ⛔ Deliberately says nothing about what that group means physically — see
  /// [CapacitorFunctionFlags], whose polarity is not established by our own
  /// captures.
  flagNotBack,

  /// 2026-12-24 review: the primary link stopped being the unit this check was
  /// for (another unit promoted, or a reconnect) part-way through. Nothing
  /// more was written or watched, and nothing is recorded about the unit —
  /// what it did with the writes that had gone out is not known.
  targetChanged,
}

/// 檢測電容 — start a real self-check on a super-capacitor (design 0082 Q1).
///
/// 🔴 **This button used to send NOTHING.** It reprinted the SOH / voltage
/// numbers already on the screen into a snackbar and called that a check, which
/// is the reason design 0082 exists: a control named after an action that did
/// not happen. Confirmed on the wire as late as 2026-08-27 — a whole session
/// with the button pressed carried no outbound write except the routine polls.
///
/// What it does now: `0x23` <- [ModeArg.capacitorSelfCheck], bundled with the
/// auth sub-frame in one 15-byte write, i.e. exactly the shape every other mode
/// write in this app already had ([CommandBuilder.switchMode]). Auth comes from
/// the same plan the release uses ([releaseAuthPlan]) — the owner types
/// nothing.
///
/// 🔵 **FB-115, extended to this path (owner's ruling 2026-11-10).** This used
/// to send ONLY the cb derived from the dealer code
/// ([releaseAuthFromDealerCode]). On a `0169…` unit that is `0x00A9` — the
/// value FB-115 had already shown never releases a `0169…` pack — and capture
/// 2026.11.10/001 (a `0169…` capacitor, raw packet log off) ended in
/// [CapacitorSelfCheckOutcome.noResponse]. FB-115 had fixed 復電 and left
/// this second writer on the old rule. Now: `0x00A8` first; only if `0x23`
/// never entered self-check inside [_selfCheckAckWindow], the derived value
/// once. On a `0168…` unit the plan has one entry, so the bytes and the count
/// of writes are exactly what they were.
///
/// ⚠️ Whether a capacitor, like a battery, accepts only `0x00A8` is NOT
/// established — every accepted self-check in the corpus used `0x00A8`, and
/// none has ever used `0x00A9`. The plan is the conservative reading: it sends
/// the one value with a track record first and keeps the other as a fallback.
///
/// One attempt per credential, not the release's three: a self-check is the
/// write that makes the unit's voltage drop, so it is not something to repeat
/// on a unit that may simply be refusing it (2026.09.03/001 refused the
/// correct `0x00A8` twice).
///
/// ## The three rules this flow is built around
///
/// 1. **Confirm first, with the consequence, not with "are you sure".** The
///    capacitor's voltage drops while the check runs, so the dialog says that.
///    An `AlertDialog`, the same shape as the cut-off confirmation: two writes
///    that both change how a device behaves must not be presented differently.
/// 2. **Unlock on what the DEVICE says, never on a stopwatch.** We wait for
///    `0x23` to come back to [CapacitorStatus.healthy] **and** for `0x3A` to
///    come back to the group it was in before we sent anything
///    ([CapacitorFunctionFlags.group]). [_selfCheckWatchLimit] exists so the
///    button cannot be locked forever, and its expiry is a fact about this
///    app, not about the device.
///
///    🔵 **Both registers, since FB-111.** `0x23` alone was believed sufficient
///    on a 166/166 pairing with no counter-example. Capture 2026.09.03/002 is
///    the counter-example: `0x23` returned to `0x05` **5.61 seconds before**
///    `0x3A` came back, and for those seconds this function said 「檢測結束」
///    about a unit that was still reporting a state it had not been in when the
///    check started. Two independent registers describing the same physical
///    event will not move together.
///
///    🔑 **The gate is "back where it started", not "in the good group" —
///    and that is deliberate.** ~~`0x3A` bit 0 means the output is live, bit 3
///    means it is cut~~ was removed: the polarity was never supported by our
///    own captures (see [CapacitorFunctionFlags]). Comparing against the
///    pre-check reading needs no polarity at all — whatever the two groups
///    mean, a unit
///    that left one and came back to it has finished doing whatever it did —
///    and it is strictly more honest than naming a group "good".
/// 3. 🔴 **We never write the unit back out of self-check. Not on give-up, not
///    on any path.** (Owner's ruling, 2026-08-28, over an explicitly considered
///    alternative.) The known cost is accepted and is stated to the user rather
///    than hidden: when the watch expires we say the unit may still be in
///    self-check and that we have not taken it out. What we must not say is
///    "finished" or "cancelled" — both would be claims about a device we have
///    stopped being able to back up.
///
/// 🔵 2026-11-10: plus, after a FAILED check only, one [_restoreOnce] — see
/// [ModeArg.capacitorNormal]. Otherwise:
/// The ONE outbound write in this function is [ConnectionController
/// .capacitorSelfCheck] (sent at most once per credential in the plan, each
/// followed by its read-back). Anything that adds a different write is undoing
/// rule 3.
Future<CapacitorSelfCheckOutcome> capacitorSelfCheck(
    BuildContext context, TelemetryController tele) async {
  // design 0106 Phase 1 (ruling T1): a unit drawn from its secondary link is
  // handed over to the primary first — writes go through the primary only.
  if (!await ensurePrimaryFor(context, action: 'capacitor-self-check')) return CapacitorSelfCheckOutcome.notSent;
  if (!context.mounted) return CapacitorSelfCheckOutcome.notSent;
  final conn = context.read<ConnectionController>();
  // 2026-12-24 review: every write and watch below is bound to this unit —
  // see [sendModeWithAuthPlan]'s `target`.
  final target = conn.captureModeWriteTarget();
  return _oneFlowPerUnit(conn, target, 'capacitor-self-check',
      CapacitorSelfCheckOutcome.notSent,
      () => _capacitorSelfCheck(context, tele, conn, target));
}

Future<CapacitorSelfCheckOutcome> _capacitorSelfCheck(BuildContext context,
    TelemetryController tele, ConnectionController conn,
    ModeWriteTarget target) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  // 🔑 Read BEFORE the dialog, not after it. This is the reference the unlock
  // compares against, so it has to be the register's resting value — and the
  // confirmation dialog can sit open for as long as the owner takes to read it,
  // by which time `0x3A` may already have moved for reasons of its own.
  //
  // `null` (never answered, or a byte outside the two observed groups) means
  // there is nothing to compare against, and the unlock then does not gate on
  // `0x3A` at all — a gate keyed on a register the device does not answer is a
  // state with no exit (FB-50 / FB-52's shape).
  // A unit already holding a failed check is restored first (the button), not
  // re-checked: its fail code would read as this check's instant verdict.
  if (CapacitorStatus.isSelfCheckFailed(tele.mode)) {
    return CapacitorSelfCheckOutcome.notSent;
  }
  // Owner's ruling 2026-12-06: a unit whose last check failed gets one more
  // question before the usual one. Repeated failed checks can end with the
  // unit refusing the restore write (analysis 2026.12.06-001) — the app cannot
  // read how close a unit is to that, so it says so instead of counting.
  final unit = conn.connectedDeviceId;
  if (conn.selfCheckFailedBefore(unit)) {
    final again = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.capacitorSelfCheckRepeatDialogTitle),
        content: SingleChildScrollView(
          child: Text(
            l10n.capacitorSelfCheckRepeatDialogBody,
            style: TextStyle(color: ctx.colors.muted, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.capacitorSelfCheckRepeatDialogConfirm),
          ),
        ],
      ),
    );
    if (again != true) return CapacitorSelfCheckOutcome.notSent;
    if (!context.mounted) return CapacitorSelfCheckOutcome.notSent;
    // The dialog can sit open: the unit may have failed again on its own.
    if (CapacitorStatus.isSelfCheckFailed(tele.mode)) {
      return CapacitorSelfCheckOutcome.notSent;
    }
  }
  final baseline = CapacitorFunctionFlags.group(tele.funcFlagsRaw);
  bool backToBaseline() {
    if (baseline == null) return true;
    final now = CapacitorFunctionFlags.group(tele.funcFlagsRaw);
    // Unknown now = do not hold the user: same reason as a null baseline.
    return now == null || now == baseline;
  }

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.capacitorSelfCheckDialogTitle),
      content: SingleChildScrollView(
        child: Text(
          l10n.capacitorSelfCheckDialogBody,
          style: TextStyle(color: ctx.colors.muted, height: 1.5),
        ),
      ),
      actions: [
        // Cancel first — the safe choice is the one a hurried tap lands on,
        // same ordering as the cut-off dialog.
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n.capacitorSelfCheckDialogConfirm),
        ),
      ],
    ),
  );
  if (confirmed != true) return CapacitorSelfCheckOutcome.notSent;
  // The button was judged before the dialog: no `0x06` onto a unit that has
  // since entered (or failed) a check on its own.
  if (CapacitorStatus.isSelfCheck(tele.mode) ||
      CapacitorStatus.isSelfCheckFailed(tele.mode)) {
    _gateChanged(conn, messenger, l10n, target, l10n.controlDetectCapacitor,
        'self-check');
    return CapacitorSelfCheckOutcome.notSent;
  }

  // Auth rides along automatically, exactly as the release does. No manual
  // dialog fallback here: that dialog is written for the cut-off flow, and
  // borrowing it would put cut-off copy in front of a capacitor owner. The
  // dealer code arrives within seconds of a link going ready, so "not yet" is
  // a wait, not a dead end.
  final plan = releaseAuthPlan(tele.dealerCode);
  if (plan == null) {
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 3600),
      content: Text(l10n.capacitorSelfCheckNotReady),
    ));
    return CapacitorSelfCheckOutcome.notSent;
  }

  try {
    return await _selfCheckBoundTo(
        conn, tele, messenger, l10n, plan, target, unit, backToBaseline);
  } on WriteTargetChanged {
    conn.noteDetailEvent('self-check: stopped reason=target-changed',
        deviceId: target.deviceId);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 5200),
      content:
          Text(l10n.modeTargetChangedSnack(l10n.controlDetectCapacitor)),
    ));
    return CapacitorSelfCheckOutcome.targetChanged;
  }
}

/// [capacitorSelfCheck] from its first write on, every step bound to
/// [target]: throws [WriteTargetChanged] the moment the link is another unit.
Future<CapacitorSelfCheckOutcome> _selfCheckBoundTo(
  ConnectionController conn,
  TelemetryController tele,
  ScaffoldMessengerState messenger,
  AppLocalizations l10n,
  List<AuthCredentials> plan,
  ModeWriteTarget target,
  String? unit,
  bool Function() backToBaseline,
) async {
  // Throws only for another unit or connection: a plain drop leaves the
  // reading empty and is handled below exactly as it was before targets.
  void check() => conn.watchModeWriteTarget(target, step: 'watch');
  var entered = false;
  AuthCredentials? enteredWith;
  for (final creds in plan) {
    try {
      // 🔵 2026-11-10 (owner's ruling, analysis 2026.11.10-002 §8): both vendor
      // apps authenticate on their own first (standalone auth ++ `0x2A`
      // read-back, once per connection, in every engineering-app HCI capture)
      // and only then send the mode write.
      // A standalone auth is a credential check, not a state change — the same
      // frame the engineering app sends before every mode write.
      await conn.sendAuth(cb: creds.cb, pwSum: creds.pwSum, target: target);
      await conn.pollAuth(target: target);
      await Future<void>.delayed(_selfCheckAuthLead);
      await conn.capacitorSelfCheck(
          cb: creds.cb, pwSum: creds.pwSum, target: target);
      // The same write ++ read-back pairing the release uses. A lone mode
      // write was measured to be intermittent, and this is a read, so it
      // cannot take the device anywhere.
      await conn.pollMode(target: target);
    } on WriteTargetChanged {
      rethrow;
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 3600),
        content: Text(l10n.capacitorSelfCheckFailedSnack('$e')),
      ));
      return CapacitorSelfCheckOutcome.notSent;
    }
    // A fail code counts as "entered": the unit took the command and answered
    // with a verdict.
    entered = await _waitFor(
        tele,
        (m) =>
            CapacitorStatus.isSelfCheck(m) ||
            CapacitorStatus.isSelfCheckFailed(m),
        _selfCheckAckWindow,
        check: check);
    // No reading at all means the link went away: the next credential would
    // only be a write into a dead link. Same stop as [runReleasePlan] on
    // [ModeWatch.linkLost].
    if (entered) enteredWith = creds;
    if (entered || tele.mode == null) break;
  }
  if (!entered) {
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 4200),
      content: Text(l10n.capacitorSelfCheckNoResponseSnack),
    ));
    return CapacitorSelfCheckOutcome.noResponse;
  }

  // 🔵 FB-111: BOTH registers, inside the one existing window. The measured
  // lag between them is 5.61 s against a 30 s limit, so a unit behaving like
  // the captured one clears this comfortably; the limit did not need changing
  // and deliberately was not, because it is a statement about how long this app
  // holds its own button and nothing about it changed.
  final returned = await _waitFor(
      tele,
      (m) =>
          (m == CapacitorStatus.healthy && backToBaseline()) ||
          CapacitorStatus.isSelfCheckFailed(m),
      _selfCheckWatchLimit,
      check: check);
  // Which of the two halves is still outstanding decides what we say. Read
  // AFTER the wait, so it describes the state we actually gave up in.
  final modeBack = tele.mode == CapacitorStatus.healthy;
  final flagMoved = !backToBaseline();
  var outcome = CapacitorStatus.isSelfCheckFailed(tele.mode)
      ? CapacitorSelfCheckOutcome.failed
      : returned
          ? CapacitorSelfCheckOutcome.finished
          : modeBack && flagMoved
              ? CapacitorSelfCheckOutcome.flagNotBack
              : CapacitorSelfCheckOutcome.stillRunning;
  // 🔵 Owner's ruling 2026-11-10 (case A): a check WE started that ends in a
  // fail code is followed, once, by the restore write — the user agreed to it
  // in the confirmation dialog. A unit found failed at connect is case B: the
  // button, never this path.
  if (outcome == CapacitorSelfCheckOutcome.failed &&
      enteredWith != null &&
      await _restoreOnce(conn, tele, enteredWith, target)) {
    outcome = CapacitorSelfCheckOutcome.failedRestored;
  }
  final failed = outcome == CapacitorSelfCheckOutcome.failed ||
      outcome == CapacitorSelfCheckOutcome.failedRestored;
  // A pass clears the mark; a check that is still running decides nothing.
  if (failed || outcome == CapacitorSelfCheckOutcome.finished) {
    conn.noteSelfCheckResult(unit, failed: failed);
  }
  messenger.showSnackBar(SnackBar(
    // The failed copy carries the lock warning and needs the reading time.
    duration: Duration(milliseconds: failed ? 9000 : 5200),
    content: Text(switch (outcome) {
      CapacitorSelfCheckOutcome.finished => l10n.capacitorSelfCheckDoneSnack,
      CapacitorSelfCheckOutcome.failedRestored =>
        l10n.capacitorSelfCheckFailedRestoredSnack,
      CapacitorSelfCheckOutcome.failed => l10n.capacitorSelfCheckFailedResultSnack,
      // ⛔ Never silent, and never "finished": the timeout that matters most is
      // the one where the app would otherwise have claimed success.
      CapacitorSelfCheckOutcome.flagNotBack =>
        l10n.capacitorSelfCheckFlagNotBackSnack,
      _ => l10n.capacitorSelfCheckStillRunningSnack,
    }),
  ));
  // 🔴 Nothing is written here on any branch. See rule 3 above.
  return outcome;
}

/// Restore a FAILED capacitor's output: standalone auth ++ `0x2A` read-back,
/// the auth lead, then `0x23` <- `0x05` bundled with auth ++ the `0x23`
/// read-back — the self-check's own sequence with the mode byte changed.
/// ONE write; true when `0x23` reads [CapacitorStatus.healthy] within
/// [_selfCheckAckWindow].
///
/// ⛔ Callers gate on [CapacitorStatus.isSelfCheckFailed] — never on a unit
/// in self-check (`0x06`): the 2026-08-28 reason (we do not know what `0x05`
/// does to a check in progress) still holds there.
///
/// Bound to [target] like every mode write: [WriteTargetChanged] is passed
/// up, never folded into "false" (that would say the unit did not respond).
Future<bool> _restoreOnce(ConnectionController conn, TelemetryController tele,
    AuthCredentials creds, ModeWriteTarget target) async {
  if (!CapacitorStatus.isSelfCheckFailed(tele.mode)) return false;
  void check() => conn.watchModeWriteTarget(target, step: 'watch');
  try {
    await conn.sendAuth(cb: creds.cb, pwSum: creds.pwSum, target: target);
    await conn.pollAuth(target: target);
    await Future<void>.delayed(_selfCheckAuthLead);
    check(); // the reading below must still be this unit's
    if (!CapacitorStatus.isSelfCheckFailed(tele.mode)) {
      return tele.mode == CapacitorStatus.healthy;
    }
    await conn.capacitorRestoreOutput(
        cb: creds.cb, pwSum: creds.pwSum, target: target);
    await conn.pollMode(target: target);
  } on WriteTargetChanged {
    rethrow;
  } catch (_) {
    return false;
  }
  return _waitFor(
      tele, (m) => m == CapacitorStatus.healthy, _selfCheckAckWindow,
      check: check);
}

/// 恢復電容輸出 — case B of the owner's 2026-11-10 ruling: a unit found
/// reporting a failed self-check (not one this app just checked) is restored
/// only when the user presses the button and confirms. One write per
/// credential in [releaseAuthPlan], stopping at the first that works.
Future<bool> capacitorRestoreOutput(
    BuildContext context, TelemetryController tele) async {
  // design 0106 Phase 1 (ruling T1): a unit drawn from its secondary link is
  // handed over to the primary first — writes go through the primary only.
  if (!await ensurePrimaryFor(context, action: 'capacitor-restore-output')) return false;
  if (!context.mounted) return false;
  final conn = context.read<ConnectionController>();
  final target = conn.captureModeWriteTarget(); // 2026-12-24 review
  return _oneFlowPerUnit(conn, target, 'capacitor-restore-output', false,
      () => _capacitorRestoreOutput(context, tele, conn, target));
}

Future<bool> _capacitorRestoreOutput(BuildContext context,
    TelemetryController tele, ConnectionController conn,
    ModeWriteTarget target) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  if (!CapacitorStatus.isSelfCheckFailed(tele.mode)) return false;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.capacitorRestoreDialogTitle),
      content: SingleChildScrollView(
        child: Text(
          l10n.capacitorRestoreDialogBody,
          style: TextStyle(color: ctx.colors.muted, height: 1.5),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n.capacitorRestoreDialogConfirm),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  if (!CapacitorStatus.isSelfCheckFailed(tele.mode)) {
    _gateChanged(conn, messenger, l10n, target,
        l10n.controlRestoreCapacitorOutput, 'capacitor-restore');
    return false;
  }
  // Found holding a fail code: the next check on it gets the extra question.
  // `foundHolding`: not a check this phone ran — it must not count as another
  // failure in the remembered streak (review Q2).
  conn.noteSelfCheckResult(conn.connectedDeviceId,
      failed: true, foundHolding: true);
  final plan = releaseAuthPlan(tele.dealerCode);
  if (plan == null) {
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 3600),
      content: Text(l10n.capacitorSelfCheckNotReady),
    ));
    return false;
  }
  var ok = false;
  try {
    for (final creds in plan) {
      ok = await _restoreOnce(conn, tele, creds, target);
      if (ok || tele.mode == null) break;
    }
  } on WriteTargetChanged {
    conn.noteDetailEvent('capacitor-restore: stopped reason=target-changed',
        deviceId: target.deviceId);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 5200),
      content: Text(
          l10n.modeTargetChangedSnack(l10n.controlRestoreCapacitorOutput)),
    ));
    return false;
  }
  messenger.showSnackBar(SnackBar(
    duration: const Duration(milliseconds: 4200),
    content: Text(ok
        ? l10n.capacitorRestoreDoneSnack
        : l10n.capacitorRestoreNoResponseSnack),
  ));
  return ok;
}

/// Poll `0x23` until [test] accepts it or [window] runs out.
///
/// The read-only sibling of [watchModeAfterWrite]: that one asks "did it move
/// off the value it had", which cannot express "did it come back to 0x05" —
/// and the self-check needs the second question, because the value it started
/// from is the value it has to return to.
///
/// 🔑 `clock.now()`, not `DateTime.now()`. The two agree in production (the
/// default clock IS `DateTime.now`), and they differ in exactly one place that
/// matters: a test can substitute the first, so "the app gave up and STILL
/// wrote nothing" is checkable without spending the give-up window in real
/// seconds. Same reason `AlertEvaluator` and `connection_controller`'s
/// autoConnect deadline read it.
///
/// [check] runs before every reading and may throw — the flows pass their
/// [ConnectionController.watchModeWriteTarget], since `tele` follows whatever
/// the primary is.
Future<bool> _waitFor(
    TelemetryController tele, bool Function(int?) test, Duration window,
    {void Function()? check}) async {
  const step = Duration(milliseconds: 500);
  final deadline = clock.now().add(window);
  while (clock.now().isBefore(deadline)) {
    check?.call();
    if (test(tele.mode)) return true;
    await Future<void>.delayed(step);
  }
  check?.call();
  return test(tele.mode);
}

/// What watching `0x23` after a mode write found.
@visibleForTesting
enum ModeWatch {
  /// The device reported a mode other than [before] — or, with no reading
  /// before the write, the mode the write aims for (see [watchModeAfterWrite]).
  changed,

  /// The window ran out with the device still reporting [before].
  unchanged,

  /// The live mode went from a value to nothing: the link dropped and the
  /// telemetry controller cleared its sample. We stopped observing — that is
  /// not an answer from the device, in either direction.
  linkLost,
}

/// Polls `0x23` (via [read]) for up to [window] after a mode write.
///
/// 🔴 FB 2026.09.27/003: this used to be `mode != before`, and a disconnect
/// clears the live sample to null — so a link dropped mid-watch (common on a
/// reason-6 timeout ~0.7 s after the write) compared `null != 2`, returned
/// "changed", and the app announced 「復電完成 —— 裝置現在回報：--」 for a pack
/// that was still cut off. A null reading is never a change; it ends the watch
/// as [ModeWatch.linkLost] when there was a value before, and is just "no
/// reading yet" when there was not.
///
/// Shared by every mode write — 復電, 斷電 and (design 0108) 上鎖 all run
/// through [sendModeWithAuthPlan] — so none of them can report a disconnect as
/// success.
///
/// 🔴 2026-12-24 review: with no reading before the write ([before] null —
/// `0x23` not received yet), "any reading" used to count as a change. The
/// first reading is the one our own read-back provokes, so a pack still cut
/// off reported 「復電完成 —— 裝置現在回報：斷電」 and the plan stopped retrying.
/// Now, with [before] null, only [target] — the reading the write aims for,
/// see [modeWriteTargetReading] — counts; anything else is [ModeWatch
/// .unchanged] and the plan goes on to its retries. No [target] means nothing
/// can count. With [before] known, the rule is unchanged.
@visibleForTesting
Future<ModeWatch> watchModeAfterWrite(
    int? Function() read, int? before, Duration window,
    {int? target}) async {
  const step = Duration(milliseconds: 500);
  final deadline = clock.now().add(window);
  while (clock.now().isBefore(deadline)) {
    await Future<void>.delayed(step);
    final now = read();
    if (now == null) {
      if (before != null) return ModeWatch.linkLost;
      continue;
    }
    if (before == null) {
      if (target != null && now == target) return ModeWatch.changed;
      continue;
    }
    if (now != before) return ModeWatch.changed;
  }
  return ModeWatch.unchanged;
}

/// The `0x23` reading a pack run-mode write aims for: [ModeArg.unlock] ⇒
/// [ReportedStatus.normal], [ModeArg.antiTheft] ⇒ [ReportedStatus
/// .antiTheftActive], [ModeArg.cutOff] ⇒ [ReportedStatus.cutOffActive] — the
/// write encoding and the pack's reported status are numbered alike, and the
/// release's success on the wire is exactly this (`0x00` written, `0x23` 02→00).
/// Named so the correspondence is stated, not assumed. Null for any other mode.
@visibleForTesting
int? modeWriteTargetReading(int mode) => switch (mode) {
      ModeArg.unlock => ReportedStatus.normal,
      ModeArg.antiTheft => ReportedStatus.antiTheftActive,
      ModeArg.cutOff => ReportedStatus.cutOffActive,
      _ => null,
    };

/// The success check for a 復電 sent while the pack's low-voltage protection
/// had cut the output (design 0111 §9): `0x23` already reads normal and will
/// not move, so what is watched is the output rail coming back.
///
/// [read] is SVLT. Same null rule as [watchModeAfterWrite]: a reading going
/// away is a dropped link, never a success.
Future<ModeWatch> watchOutputRestored(
    double? Function() read, Duration window) async {
  const step = Duration(milliseconds: 500);
  final hadValue = read() != null;
  final deadline = clock.now().add(window);
  while (clock.now().isBefore(deadline)) {
    await Future<void>.delayed(step);
    final now = read();
    if (now == null) {
      if (hadValue) return ModeWatch.linkLost;
      continue;
    }
    if (now > kProtectionCutSvltMax) return ModeWatch.changed;
  }
  return ModeWatch.unchanged;
}

/// Resolve release auth WITHOUT asking the user (design 0036 §4.2):
///   * `cb`    — from the device's own dealer code (selector 0x27), via
///     [CommandBuilder.cbFromFieldCb] (the 4-char rule: `01680102` → `0168` →
///     168 = 0x00A8). ⚠️ Confirmed on `0168…` packs only; on a `0169…` pack the
///     derived 0x00A9 never released (FB 2026.09.27/003). 復電 therefore leads
///     with [kReleaseCbFirst] and uses this value only as the fallback — see
///     [releaseAuthPlan]. ⛔ Do not call this directly from a writer: the
///     capacitor self-check did, and sent 0x00A9 to a `0169…` unit
///     (FB-115, extended 2026-11-10). Go through [releaseAuthPlan].
///   * `pwSum` — the built-in [kDefaultCutoffPwSum]; the cut-off password is
///     assumed a dealer-wide constant (design 0036 §2, working assumption).
/// Returns null when the dealer code has not arrived on the wire yet, so the
/// caller can fall back to the manual auth dialog.
///
/// Pure and [visibleForTesting]: the whole point is the cb rule, so it must be
/// unit-testable without a live connection.
@visibleForTesting
AuthCredentials? releaseAuthFromDealerCode(String? dealerCode) {
  if (dealerCode == null) return null;
  try {
    return AuthCredentials(
      cb: CommandBuilder.cbFromFieldCb(dealerCode),
      pwSum: kDefaultCutoffPwSum,
    );
  } on ArgumentError {
    return null; // too short — dealer code not on the wire yet
  } on FormatException {
    return null; // leading chars not decimal
  }
}

/// The credentials 復電 tries, in order (FB 2026.09.27/003, owner's ruling
/// 2026-09-29): [kReleaseCbFirst] first, then — only if it differs — the `cb`
/// derived from the device's own dealer code. Both carry [kDefaultCutoffPwSum].
///
/// For a `0168…` pack the two are the same value, so the plan has one entry and
/// behaves exactly as before. Returns null when the dealer code has not arrived
/// on the wire yet (same contract as [releaseAuthFromDealerCode]), so the caller
/// still falls back to the manual auth dialog.
@visibleForTesting
List<AuthCredentials>? releaseAuthPlan(String? dealerCode) {
  final derived = releaseAuthFromDealerCode(dealerCode);
  if (derived == null) return null;
  const first =
      AuthCredentials(cb: kReleaseCbFirst, pwSum: kDefaultCutoffPwSum);
  return [first, if (derived.cb != first.cb) derived];
}

/// Release retries the mode+auth ++ read-back pair this many times PER
/// credential in the plan, watching `0x23` for [_releaseWindow] after each,
/// before it moves on or reports (design 0036 §10).
const int _releaseAttempts = 3;
const Duration _releaseWindow = Duration(seconds: 3);

/// Walks [plan] in order, sending each credential up to [perCredential] times
/// and moving to the next one only after that many writes left `0x23`
/// unchanged. Stops at the first [ModeWatch.changed], and on
/// [ModeWatch.linkLost] (the next write would only throw on a dead link).
///
/// Returns the final watch result and how many writes actually went out, so
/// the snack can report the real count (3 on a `0168…` pack, up to 6 otherwise).
@visibleForTesting
Future<({ModeWatch result, int writes})> runReleasePlan(
  List<AuthCredentials> plan, {
  required Future<void> Function(AuthCredentials creds) attempt,
  required Future<ModeWatch> Function() watch,
  int perCredential = _releaseAttempts,
}) async {
  var result = ModeWatch.unchanged;
  var writes = 0;
  for (final creds in plan) {
    for (var i = 0; i < perCredential; i++) {
      await attempt(creds);
      writes++;
      result = await watch();
      if (result != ModeWatch.unchanged) {
        return (result: result, writes: writes);
      }
    }
  }
  return (result: result, writes: writes);
}

/// 復電 — write "normal" (mode 0x00) bundled with the auth frame.
///
/// Owner's decision 2026-08-04 (design 0036): the release always carries auth
/// (the only path proven to work on the wire — iOS eng-app HCI capture, mode-0
/// with auth moved `0x23` 02→00), but the owner never types a password: `cb`
/// comes from the device's own dealer code and `pwSum` from [kDefaultCutoffPwSum].
/// The no-auth mode-0 path is deliberately dropped (unproven; ruling Q3).
///
/// When the dealer code has not streamed yet, falls back to the manual auth
/// dialog so an owner who knows their code can still proceed.
///
/// Each attempt writes the mode+auth frame, then the `0x23` read-back poll
/// ([ConnectionController.pollMode]) — the pairing the engineering app uses —
/// and watches `0x23`. A single write was observed to be intermittent (an
/// identical frame failed at 15:58 and succeeded at 16:17 on the same pack,
/// FB 2026.08.04/003), so we retry the pair up to [_releaseAttempts] times
/// per credential before moving on or reporting. `0x23` back-reads make a wrong
/// assumption (e.g. a different dealer's password) surface as "unchanged"
/// rather than a false success.
///
/// Credentials come from [releaseAuthPlan]: [kReleaseCbFirst] three times,
/// then — only on a pack whose dealer code derives a different `cb` — the
/// derived value three times (FB 2026.09.27/003, owner's ruling 2026-09-29).
/// ⚠️ Worst case is therefore six writes, about 20 s before the snack (plus
/// one standalone auth and its 2 s lead per credential, since 2026-11-10).
///
/// Writing "normal" clears anti-theft as well as cut-off — hence the copy, and
/// hence the control is no longer named after cut-off alone.
Future<void> releaseCutOff(
    BuildContext context, TelemetryController tele) async {
  // design 0106 Phase 1 (ruling T1): a unit drawn from its secondary link is
  // handed over to the primary first — writes go through the primary only.
  if (!await ensurePrimaryFor(context, action: 'release-cut-off')) return;
  if (!context.mounted) return;
  final conn = context.read<ConnectionController>();
  // 2026-12-24 review: the unit this press is for, taken after the hand-over
  // and before the confirmation, so the confirmation is bound to it too.
  final target = conn.captureModeWriteTarget();
  await _oneFlowPerUnit<void>(conn, target, 'release-cut-off', null,
      () => _releaseCutOff(context, tele, conn, target));
}

Future<void> _releaseCutOff(BuildContext context, TelemetryController tele,
    ConnectionController conn, ModeWriteTarget target) async {
  final l10n = AppLocalizations.of(context);
  final action = l10n.commonReleaseCutOff;
  final before = tele.mode;
  // design 0111 §9: pressed because low-voltage protection cut the output, not
  // because of a cut-off mode. Same write; success is the rail coming back.
  bool protectionCutNow() => outputCutByLowVoltageProtection(conn.packLabel,
      twf: tele.twfRaw, pvlt: tele.pvlt, svlt: tele.svlt);
  final protectionCut = protectionCutNow();
  final gateBefore = releaseActionEnabled(before) || protectionCut;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n.releaseConfirmTitle),
      content: SingleChildScrollView(
        child: Text(
          l10n.releaseConfirmBody,
          style: TextStyle(color: ctx.colors.muted, height: 1.5),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n.releaseConfirmContinue),
        ),
      ],
    ),
  );
  if (ok != true) return;
  if (!context.mounted) return;
  // The button's gate, on what the pack reports now. Only a gate that passed
  // before the dialog and fails now refuses: that is a change during the
  // confirmation, and the release leans toward sending (see
  // [releaseActionEnabled]).
  if (gateBefore && !releaseActionEnabled(tele.mode) && !protectionCutNow()) {
    _gateChanged(conn, ScaffoldMessenger.of(context), l10n, target, action,
        'mode-write');
    return;
  }
  await sendModeWithAuthPlan(
    context,
    tele,
    mode: ModeArg.unlock,
    action: action,
    before: before,
    failedSnack: l10n.releaseFailedSnack,
    target: target,
    reason: protectionCut ? 'uv-output-cut' : null,
    // The rail reader goes through the same rule as the default watch's.
    watch: protectionCut
        ? () => watchOutputRestored(
            () => conn.watchModeWriteTarget(target, step: 'watch')
                ? tele.svlt
                : null,
            _releaseWindow)
        : null,
  );
}

/// The ONE way this app sends a run-mode write to a smart battery (design
/// 0104): 復電 (`ModeArg.unlock`) and, on a build that offers it, 斷電
/// (`ModeArg.cutOff`) both come through here and differ ONLY in [mode].
///
/// 🔑 "Cut-off is sent exactly like release" (owner, 2026-11-12) is enforced by
/// there being a single sequence, not by two copies kept in step:
///
/// 1. credentials from [releaseAuthPlan] (`0x00A8` first, the dealer-code
///    value only if different); dealer code not on the wire yet ⇒ the manual
///    auth dialog, which yields credentials or nothing (it has no mode-only
///    choice since the 2026-12-24 review);
/// 2. per credential, once: standalone auth ++ `0x2A` read-back, then
///    [_selfCheckAuthLead];
/// 3. the 15-byte mode+auth write, then the `0x23` read-back;
/// 4. watch `0x23` for [_releaseWindow]; unchanged ⇒ repeat 3, up to
///    [_releaseAttempts] per credential ([runReleasePlan]). Any change, or the
///    link dropping, stops the plan — so a write is never repeated onto a unit
///    already seen to have moved.
///
/// The engineering app's cut-off and release differ in the mode byte alone on
/// the wire (re-checked 2026-11-12 across four captures, 20 mode writes,
/// `0168` and `0169` packs, all `0x00A8`), which is why one routine is right.
///
/// [linkLostSnack] overrides the generic "couldn't confirm" text: after a
/// cut-off the honest next step is different (the pack may already be cut off
/// and stays so across a disconnect — reconnect and release).
///
/// [target] (2026-12-24 review): the unit the user pressed for, taken by the
/// caller before its confirmation ([ConnectionController
/// .captureModeWriteTarget]); omitted, it is taken here. Every write and every
/// watch reading of the plan is bound to it: if the primary link stops being
/// that unit (another unit promoted, a reconnect), nothing more is sent, the
/// plan stops, and the user is told so — never "done" about the wrong unit.
/// A plain drop is not that: the watch sees no reading and the plan ends in
/// its own link-lost answer ([linkLostSnack]), as it did before targets.
Future<void> sendModeWithAuthPlan(
  BuildContext context,
  TelemetryController tele, {
  required int mode,
  required String action,
  required int? before,
  required String Function(String error) failedSnack,
  String? linkLostSnack,
  String? reason,
  Future<ModeWatch> Function()? watch,
  ModeWriteTarget? target,
}) async {
  final conn = context.read<ConnectionController>();
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final bound = target ?? conn.captureModeWriteTarget();
  var plan = releaseAuthPlan(tele.dealerCode);
  var source = 'auto';
  if (plan == null) {
    // Dealer code not on the wire yet — let the owner supply auth manually.
    if (!context.mounted) return;
    final req = await showReleaseCutOffDialog(
      context,
      initialDealerCode: tele.dealerCode,
      mode: mode,
    );
    if (req == null) {
      // 2026-12-24 review: backing out here used to leave no trace at all.
      conn.noteDetailEvent(
          'mode-write: cancelled source=manual mode=${_modeHex(mode)}');
      return;
    }
    plan = [req.creds];
    source = 'manual';
  }
  // 2026.11.23/003: with the raw packet log off, a mode write left no trace at
  // all — a black box went from `02` to `00` and the log could not say the app
  // had sent anything. These lines always reach the diagnostic log. Which
  // credential, never its value: the auth is static and replayable.
  final modeHex = _modeHex(mode);
  conn.noteDetailEvent('mode-write: start mode=$modeHex '
      'before=${_modeHex(before)} creds=${plan.length} source=$source'
      '${reason == null ? '' : ' reason=$reason'}');
  var tries = 0;
  try {
    // 🔵 Owner's ruling 2026-11-10 (「多送一個授權也不影響」): before the first
    // write of each credential, the standalone auth ++ `0x2A` read-back the
    // engineering app sends ahead of EVERY mode write (HCI captures, batteries
    // included; analysis 2026.11.10-002 §8–§9). Once per credential, not per
    // retry: the engineering app authenticates once per connection.
    AuthCredentials? authed;
    final run = await runReleasePlan(
      plan,
      attempt: (creds) async {
        tries++;
        conn.noteDetailEvent('mode-write: send mode=$modeHex '
            'cred=${plan!.indexOf(creds) + 1}/${plan.length} try=$tries');
        if (!identical(authed, creds)) {
          await conn.sendAuth(cb: creds.cb, pwSum: creds.pwSum, target: bound);
          await conn.pollAuth(target: bound);
          await Future<void>.delayed(_selfCheckAuthLead);
          authed = creds;
        }
        await conn.switchMode(mode,
            cb: creds.cb, pwSum: creds.pwSum, target: bound);
        // 0x23 read-back — match the eng-app pairing
        await conn.pollMode(target: bound);
      },
      // `tele` follows the primary link, so a reading taken after it changed
      // would be another unit's: each poll checks first, and any watch's
      // verdict is checked again before it is believed.
      // A plain drop is not a change of unit: the reader then answers null,
      // and the watch's own link-lost rule applies, as before targets.
      watch: () async {
        final result = watch != null
            ? await watch()
            : await watchModeAfterWrite(
                () => conn.watchModeWriteTarget(bound, step: 'watch')
                    ? tele.mode
                    : null,
                before,
                _releaseWindow,
                target: modeWriteTargetReading(mode));
        conn.watchModeWriteTarget(bound, step: 'watch');
        return result;
      },
    );
    conn.noteDetailEvent('mode-write: result=${run.result.name} '
        'mode=$modeHex writes=${run.writes} now=${_modeHex(tele.mode)}');
    final status = runStatusOf(l10n, tele.mode).label;
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 4200),
      content: Text(switch (run.result) {
        ModeWatch.changed => l10n.modeChangedSnack(action, status),
        ModeWatch.linkLost => linkLostSnack ?? l10n.modeLinkLostSnack(action),
        ModeWatch.unchanged =>
          l10n.modeUnchangedRetriedSnack(action, run.writes, status),
      }),
    ));
  } on WriteTargetChanged {
    // Not a failure to send: a refusal to send to another unit. Writes before
    // the change may have landed, so the copy says to look, not "nothing
    // happened".
    conn.noteDetailEvent(
        'mode-write: stopped mode=$modeHex after=$tries reason=target-changed',
        deviceId: bound.deviceId);
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 5200),
      content: Text(l10n.modeTargetChangedSnack(action)),
    ));
  } catch (e) {
    conn.noteDetailEvent('mode-write: failed mode=$modeHex after=$tries '
        'error=${_short('$e')}');
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(failedSnack('$e')),
      ),
    );
  }
}

String _short(String s) => s.length <= 160 ? s : '${s.substring(0, 160)}…';

/// `0x23` value as two hex digits for the `mode-write:` lines; `-` unknown.
String _modeHex(int? m) =>
    m == null ? '-' : m.toRadixString(16).padLeft(2, '0');

/// Serial generations a cut-off may be sent to (design 0104 Q1): the two whose
/// cut-off AND release are both on the wire from the engineering app with
/// `0x00A8` (`0168…` and `0169…`). Matched on the dealer code (`0x27`), whose
/// first four characters are the serial's. Anything else — including no dealer
/// code yet — is refused: we do not lock a pack we have never seen unlocked.
const List<String> kCutOffGenerations = ['0168', '0169'];

/// Is [dealerCode] one of [kCutOffGenerations]?
bool cutOffGenerationAllowed(String? dealerCode) {
  if (dealerCode == null || dealerCode.length < 4) return false;
  return kCutOffGenerations.contains(dealerCode.substring(0, 4));
}

/// 斷電 — cut-off (`0x23` <- `0x02`), sent EXACTLY like 復電 (design 0104).
///
/// Offered only where a composition root injected
/// `ControlFeatures(cutOff: true)` (OSB Pro); the community build renders no
/// button for it. A caller must additionally gate the button on
/// [cutOffActionEnabled] (the pack positively reports normal) and
/// [cutOffGenerationAllowed] (a generation seen to release on the wire).
///
/// SAFETY: this is the app's only outbound command meant to immobilise a
/// vehicle. In front of it: the risk confirmation naming that consequence
/// (cancel first), then [sendModeWithAuthPlan] — the release's own sequence,
/// standalone auth first, with the mode byte changed and nothing else.
///
/// 🔴 Until 2026-11-12 this function wrote ONE mode+auth frame with no
/// standalone auth, no `0x23` read-back and no retry, and its auth dialog
/// offered a mode-only "skip auth" send. All of that is gone (the dialog's
/// switch itself lingered, inert, until the 2026-12-24 review): a cut-off that
/// does not authenticate the way the release does would be a lock whose key is
/// cut differently from the lock.
///
/// The release path that undoes it works on the wire (three packs, 5/5 in
/// 2026-08; engineering-app captures re-checked 2026-11-12) but not always on
/// the first write — the engineering app itself saw about one write in ten
/// draw no response — and a cut-off holds across a disconnect.
Future<void> cutOff(BuildContext context, TelemetryController tele) async {
  // design 0106 Phase 1 (ruling T1): a unit drawn from its secondary link is
  // handed over to the primary first — writes go through the primary only.
  if (!await ensurePrimaryFor(context, action: 'cut-off')) return;
  if (!context.mounted) return;
  final conn = context.read<ConnectionController>();
  // 2026-12-24 review: the unit this press is for, taken after the hand-over
  // and before the confirmation, so the confirmation is bound to it too.
  final target = conn.captureModeWriteTarget();
  await _oneFlowPerUnit<void>(conn, target, 'cut-off', null,
      () => _cutOff(context, tele, conn, target));
}

Future<void> _cutOff(BuildContext context, TelemetryController tele,
    ConnectionController conn, ModeWriteTarget target) async {
  final l10n = AppLocalizations.of(context);
  final action = l10n.commonCutOffAction;
  final before = tele.mode;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(l10n.cutOffDialogTitle),
      content: SingleChildScrollView(
        child: Text(
          l10n.cutOffDialogBody,
          style: TextStyle(color: context.colors.muted, height: 1.5),
        ),
      ),
      actions: [
        // Cancel first and unstyled-destructive-last: the safe choice is the
        // one a hurried tap lands on.
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            l10n.cutOffDialogConfirm,
            style: TextStyle(color: context.textColors.danger),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  if (!context.mounted) return;
  // The button's mode gate, on what the pack reports now: never away from
  // running unless it positively reads normal (the dialog can sit open).
  if (!cutOffActionEnabled(tele.mode)) {
    _gateChanged(conn, ScaffoldMessenger.of(context), l10n, target, action,
        'mode-write');
    return;
  }
  await sendModeWithAuthPlan(
    context,
    tele,
    mode: ModeArg.cutOff,
    action: action,
    before: before,
    failedSnack: l10n.cutOffFailedSnack,
    target: target,
    linkLostSnack: l10n.cutOffLinkLostSnack,
  );
}

/// 上鎖 — anti-theft (`0x23` <- `0x01`), sent EXACTLY like 復電 and 斷電
/// (design 0108).
///
/// Offered where a composition root injected `ControlFeatures(lock: true)`
/// (OSB Pro) or a per-model override says so; the caller gates the button on
/// [cutOffActionEnabled] and, on a battery, [cutOffGenerationAllowed] — the
/// same gate as 斷電, because a lock also leaves the vehicle unable to start.
///
/// Wire basis: the engineering app's anti-theft writes on a `0169` pack (two,
/// 2026-08/09) used the same standalone auth, the same `0x00A8` and the same
/// 15-byte mode+auth frame as its cut-off and release, mode byte aside, and
/// each took on the first try (design 0104 §2.2 W5).
///
/// 🔴 Until design 0108 this function wrote ONE mode+auth frame with no
/// standalone auth, no `0x23` read-back and no retry, and its auth dialog
/// offered a mode-only "skip auth" send — the shape 斷電 had before design
/// 0104. Both are gone for the reason given on [cutOff].
Future<void> antiTheft(BuildContext context, TelemetryController tele) async {
  // design 0106 Phase 1 (ruling T1): a unit drawn from its secondary link is
  // handed over to the primary first — writes go through the primary only.
  if (!await ensurePrimaryFor(context, action: 'anti-theft')) return;
  if (!context.mounted) return;
  final conn = context.read<ConnectionController>();
  // 2026-12-24 review: the unit this press is for, taken after the hand-over
  // and before the confirmation, so the confirmation is bound to it too.
  final target = conn.captureModeWriteTarget();
  await _oneFlowPerUnit<void>(conn, target, 'anti-theft', null,
      () => _antiTheft(context, tele, conn, target));
}

Future<void> _antiTheft(BuildContext context, TelemetryController tele,
    ConnectionController conn, ModeWriteTarget target) async {
  final l10n = AppLocalizations.of(context);
  final action = l10n.commonLockAction;
  final before = tele.mode;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(l10n.lockDialogTitle),
      content: SingleChildScrollView(
        child: Text(
          l10n.lockDialogBody,
          style: TextStyle(color: context.colors.muted, height: 1.5),
        ),
      ),
      actions: [
        // Cancel first, as on 斷電.
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            l10n.lockDialogConfirm,
            style: TextStyle(color: context.textColors.danger),
          ),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  if (!context.mounted) return;
  // Same mode gate as 斷電, re-read after the dialog.
  if (!cutOffActionEnabled(tele.mode)) {
    _gateChanged(conn, ScaffoldMessenger.of(context), l10n, target, action,
        'mode-write');
    return;
  }
  await sendModeWithAuthPlan(
    context,
    tele,
    mode: ModeArg.antiTheft,
    action: action,
    before: before,
    failedSnack: l10n.lockFailedSnack,
    target: target,
    linkLostSnack: l10n.lockLinkLostSnack,
  );
}

/// 2026-12-24 review: run [body] as THE mode-write flow for [target]'s unit.
///
/// Refused — one log line, nothing sent, [refused] returned — when a flow is
/// already in flight for that unit; otherwise marked in flight on
/// [ConnectionController] until it ends, however it ends. The control areas
/// read the same mark to disable their buttons, but the button is not the
/// guard: two taps inside one frame both reach their `onPressed`.
Future<T> _oneFlowPerUnit<T>(ConnectionController conn, ModeWriteTarget target,
    String action, T refused, Future<T> Function() body) async {
  if (!conn.beginModeWrite(target.deviceId)) {
    conn.noteDetailEvent('mode-write: refused reason=in-flight action=$action',
        deviceId: target.deviceId);
    return refused;
  }
  try {
    return await body();
  } finally {
    conn.endModeWrite(target.deviceId);
  }
}

/// Whether a mode-write flow is in flight for the unit a control body shows
/// ([ConnectionController.modeWriteInFlight]), rebuilding when that changes.
/// The unit is [src]'s when the body draws a secondary link, else the primary
/// link's — the key the flows mark.
bool watchModeWriteInFlight(BuildContext context, DeviceLiveSource? src) =>
    context.select<ConnectionController, bool>(
        (c) => c.modeWriteInFlight(src?.deviceId ?? c.connectedDeviceId));

/// The action's gate passed when its button was drawn and fails on what the
/// unit reports now — the confirmation can sit open while the unit moves.
/// Nothing is sent; one log line under [logPrefix], and the user is told.
void _gateChanged(
    ConnectionController conn,
    ScaffoldMessengerState messenger,
    AppLocalizations l10n,
    ModeWriteTarget target,
    String action,
    String logPrefix) {
  conn.noteDetailEvent('$logPrefix: not sent reason=state-changed',
      deviceId: target.deviceId);
  messenger.showSnackBar(SnackBar(
    duration: const Duration(milliseconds: 4200),
    content: Text(l10n.modeGateChangedSnack(action)),
  ));
}

// ---------------------------------------------------------------------------
// Shared widgets (badge / button / note).
// ---------------------------------------------------------------------------

/// Badge tone (mockup `.badge` accents).
enum ControlTone { good, warn, locked, neutral }

/// Status badge (mockup `.badge` + `.active` / `.locked`).
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.tone,
  });

  final IconData icon;
  final String label;
  final String value;
  final ControlTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // 🔴 One switch, three status colours: they are only ever readable as a
    // set. If `warn` followed the user's accent (design 0064) and the accent
    // were red, "warning" and "locked" would render identically — and in the
    // default amber theme that mistake is invisible.
    final accent = switch (tone) {
      ControlTone.good => AppSemantics.good,
      ControlTone.warn => AppSemantics.warn,
      ControlTone.locked => AppSemantics.danger,
      ControlTone.neutral => colors.muted,
    };
    // The value is text, so it takes the text version of the same three
    // (design 0117); frame and icon keep [accent].
    final valueColor = switch (tone) {
      ControlTone.good => context.textColors.good,
      ControlTone.warn => context.textColors.warn,
      ControlTone.locked => context.textColors.danger,
      ControlTone.neutral => colors.text,
    };
    final borderColor = tone == ControlTone.neutral ? colors.line : accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
      decoration: BoxDecoration(
        color: colors.panel2,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: accent),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 9,
              letterSpacing: 1,
              color: colors.muted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Action-button variant (mockup `.btn` `.primary` / `.ghost` / `.warn`).
enum ControlButtonVariant { primary, ghost, warn }

/// Action button (mockup `.btn`). A null [onPressed] renders disabled (dimmed).
class ControlButton extends StatelessWidget {
  const ControlButton({
    super.key,
    required this.variant,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final ControlButtonVariant variant;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    late final Color bg;
    late final Color fg;
    late final Color border;
    switch (variant) {
      // BRAND, not status: this enum picks a BUTTON TREATMENT, and its own
      // `warn` member below uses `danger`, so `primary` is not "the amber
      // tone" — it is the app's filled primary action, the same thing
      // `ElevatedButtonTheme` paints. It follows the accent (design 0064).
      case ControlButtonVariant.primary:
        bg = context.accent.accent;
        fg = context.accent.onAccent;
        border = Colors.transparent;
      case ControlButtonVariant.ghost:
        bg = context.colors.panel2;
        fg = context.colors.text;
        border = context.colors.line;
      case ControlButtonVariant.warn:
        bg = Colors.transparent;
        fg = context.textColors.danger;
        border = AppSemantics.danger;
    }
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 7),
              // Flexible + ellipsis so multiple buttons never overflow on narrow
              // screens / high text scale.
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The advisory notes that close a control body, with their spacing.
///
/// Spacing lives here because the notes are CONDITIONAL: 11 px above the first
/// one that renders, 7 px between, and nothing trailing. Each call site used to
/// hard-code `SizedBox(height: 11)` before the block and `SizedBox(height: 7)`
/// after every note, which was correct only because a permanent note always
/// closed the column. Design 0034 §5.4 removed those permanent notes, so an
/// unconditional gap would now hang off the bottom of a card whenever no note
/// fires — which is the common case.
///
/// Pass the notes in display order; empty entries are omitted by the caller's
/// own collection-`if`, and an empty list renders nothing at all.
List<Widget> advisoryNotes(List<AdvisoryNote> notes) => [
      for (var i = 0; i < notes.length; i++) ...[
        SizedBox(height: i == 0 ? 11 : 7),
        notes[i],
      ],
    ];

/// A line under a card (mockup `.note`): amber ⚠ for a state the owner should
/// know about, grey ⓘ ([AdvisoryNote.info]) for why a button is off.
///
/// 🔴 The two must not look alike (2026-12-24 review, UXV-04). "Running
/// normally, nothing to restore" is on screen whenever all is well; drawn as a
/// warning, it teaches the reader to skip the real ones.
class AdvisoryNote extends StatelessWidget {
  const AdvisoryNote({super.key, required this.text}) : isInfo = false;
  const AdvisoryNote.info({super.key, required this.text}) : isInfo = true;

  final String text;
  final bool isInfo;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(isInfo ? Icons.info_outline : Icons.warning_amber_rounded,
            size: 14, color: isInfo ? context.colors.muted : AppSemantics.warn),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.6,
              color: isInfo ? context.colors.muted : context.textColors.warn,
            ),
          ),
        ),
      ],
    );
  }
}
