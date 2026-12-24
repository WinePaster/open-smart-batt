/// OpenSmartBatt — what the app says when a connection attempt has ended.
///
/// Extracted from `ui/dashboard/disconnected_state.dart` (design 0046 Step 1)
/// so the SAME words reach two screens: the dashboard's disconnected placeholder
/// and, from design 0046 onwards, the per-device detail page. Nothing here is
/// new — every set, every branch and every comment below is the FB-52 / FB-53
/// material moved verbatim, because the failure mode this file exists to prevent
/// is losing one of them in the move.
///
/// 🔴 The gatekeeper is `give_up_visibility_test.dart`: it derives the
/// controller's codes from `connection_controller.dart`'s own source and fails
/// if any of them lands nowhere. It is not to be relaxed, and it is why this
/// extraction was done as its own commit with the test count unchanged.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../../models/product_class.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';

/// The `lastError` codes that mean "we have stopped, and nothing else is
/// coming" — as opposed to the ones a retry is already under way for.
///
/// Named here rather than inlined because this set is the contract between the
/// controller and the screens that report it: a give-up code added to
/// [ConnectionController] and not to this set goes back to being invisible,
/// which is the whole FB-53 complaint.
///
/// 🔴 That is not a hypothetical. The set shipped with four of the seven codes
/// the controller can actually produce, and the three it left out are the three
/// a user meets FIRST: turning Bluetooth off and then tapping a quick-pick
/// short-circuits in `connect()`'s preflight (`bluetooth_off`,
/// `bluetooth_unauthorized`) or in its permission check (`permission_denied`),
/// none of which throws — so the tap set `lastError`, returned quietly, and the
/// screen fell straight back to "No device connected". Which is FB-53's
/// original report, still reproducible after FB-53 shipped.
///
/// `give_up_visibility_test.dart` now derives the controller's codes from its
/// source and fails if any of them lands nowhere, so the next one added cannot
/// repeat this.
const gaveUpCodes = <String>{
  'reconnect_exhausted',
  'device_stale',
  'device_unreachable',
  // The one that catches the rest. Android has no equivalent of
  // the stale-NSUUID fallback, so before this every connect failure the plugin
  // did not raise itself — a relayed GATT 133 is the ordinary one — reached the
  // screen as a raw exception string and matched nothing here. That was
  // survivable only while a failed first connect still bought a minute of
  // "Reconnecting… (attempt N of 5)"; with the ladder now reserved for links
  // that existed, a quick-pick tap ended in a screen identical to the one
  // before the tap. Which is the FB-53 complaint, word for word.
  'connect_failed',
  // The autoConnect watchdog. Split out of `reconnect_exhausted`, which is a
  // count and belongs to the ladder — this one made no attempts to count.
  'autoconnect_timeout',
  // design 0068 (C): the link came up and the unit on the other end was not the
  // one asked for, so we dropped it. It belongs here and not among the
  // "retrying" states because nothing is going to try again — and because the
  // whole point of the check is that this stops being silent.
  'wrong_device',
  // The three that never reach BLE at all. They are refusals, not failures:
  // `connect()` returns without throwing, so the quick-pick tap handler sees a
  // clean future and there is nothing anywhere else to report them.
  'bluetooth_off',
  'bluetooth_unauthorized',
  'permission_denied',
};

/// The subset of [gaveUpCodes] whose remedy is the phone, not the device.
///
/// They need their own hint because the standing one — "check the unit is
/// nearby and powered, then try again — or scan for it below" — is three
/// instructions that cannot work with the radio down, and the last of them
/// sends the user to a scan that will fail for the same reason.
///
/// 🔴 FB-86: THE SET ITSELF MOVED to [radioLevelErrorCodes], in the controller,
/// and this is now an alias of it. The controller needs the same three codes to
/// decide attribution — a radio that is off is true of every unit, so it is
/// filed under none — and a second copy kept by hand here is the drift
/// `gaveUpCodes` already paid for once. The name stays because the hint above is
/// what this file uses it for.
const radioCodes = radioLevelErrorCodes;

/// The give-up codes that mean "the unit did not answer" — the ones a sleeping
/// black box produces.
///
/// FB-119 (feedback `2026.11.24/003`, field report from a dealer, one unit): a
/// black box stops advertising a few minutes after its link drops, and
/// switching the ignition on or even starting the engine does not reliably wake
/// it; turning on the headlight or blipping the throttle does. For that unit the
/// standing hint — "check it is nearby and powered" — points the wrong way: it
/// IS nearby and powered. Radio codes and `wrong_device` are not here: their
/// remedies are about the phone or the pairing, not the unit.
const blackBoxAsleepCodes = <String>{
  'device_unreachable',
  'autoconnect_timeout',
  'reconnect_exhausted',
  'connect_failed',
  'device_stale',
};

/// The four strings a screen needs to report one connection state.
///
/// [adviceHint] is non-null exactly when the attempt has ENDED — the stalled
/// latch or a give-up code — which is also exactly when a retry button has to be
/// on screen. Keeping the two in one object is what stops a caller from drawing
/// the give-up title without the way out of it.
@immutable
class ConnectionFailureCopy {
  const ConnectionFailureCopy({
    required this.title,
    required this.body,
    this.adviceHint,
  });

  final String title;
  final String body;

  /// The advice card's text, or null when nothing has ended yet.
  final String? adviceHint;

  /// Whether the caller must render [ConnectionAdviceCard].
  bool get hasAdvice => adviceHint != null;
}

/// The title / body / advice for a connection state, as one pure function.
///
/// 🔴 THE BRANCH ORDER IS THE SEMANTICS: `stalled → gaveUp → retrying → busy →
/// idle`. `stalled` is a LATCH — only `ready` or switching device clears it —
/// but `lastError` is a single slot, so a manual retry that dies one step
/// earlier (say, a connect timeout) would otherwise overwrite the code and flip
/// the screen to "check the unit is nearby". That advice points the wrong way:
/// the only remedy with field evidence behind it is the stalled card's "close
/// the app fully and reopen it", so as long as the latch is set, the stalled
/// copy wins over whatever failed last (ruled 2026-08-04).
ConnectionFailureCopy connectionFailureCopy({
  required AppLocalizations l10n,
  required String? lastError,
  required bool working,
  required bool isBusy,
  required bool isRetrying,
  required bool autoConnectArmed,
  required bool setupStalled,
  required int setupFailures,
  required int reconnectAttempts,
  // design 0087 / FB-58. Defaulted rather than required so the two call sites
  // are the only places that have to know about it — and so that a third one
  // added later fails safe (no card) instead of failing to compile into
  // silence.
  bool unreachableRun = false,
  int reachFailures = 0,
  // FB-119. Defaulted for the reason `unreachableRun` is: a caller that does
  // not know the unit's class gets the generic advice, never a missing one.
  ProductClass? productClass,
}) {
  final blackBox = productClass == ProductClass.blackBox;
  // FB-52: the link has come up several times and never said anything. This
  // has to outrank the plain "not connected" copy — the user watched the
  // spinner and was told nothing, for forty minutes, in the capture that
  // motivated it. It is gated on `!working` so a manual retry still shows
  // progress: `connect()` clears `lastError`, so the failure only comes back
  // once the retry has failed too.
  final stalled =
      !working && (lastError == 'gatt_setup_stalled' || setupStalled);

  // FB-53: the three ways an attempt can END, which this screen used to sit
  // through in silence. The backoff ladder runs its 60 s, `lastError` is set,
  // `isRetrying` goes false — and the copy falls back to "no device
  // connected", the same words shown before anyone had tapped anything. So
  // the app stopped trying and the only way to find out was that the spinner
  // was gone. Same `!working` gate as `stalled`, for the same reason: a
  // manual retry has to look like progress, and `connect()` clears
  // `lastError`, so the message only returns once the retry has failed too.
  final gaveUp = !working && gaveUpCodes.contains(lastError);

  if (stalled) {
    return ConnectionFailureCopy(
      title: l10n.disconnectedStalledTitle,
      body: l10n.disconnectedStalledBody(setupFailures),
      adviceHint: l10n.disconnectedStalledHint,
    );
  }
  // design 0087 / FB-58: a run of attempts that never even reached the link.
  //
  // 🔴 AFTER `stalled` AND BEFORE `gaveUp`, and both halves of that are the
  // semantics. After `stalled`, because the two remedies point OPPOSITE ways —
  // "restart the app" (stalled, the only one with field evidence, ruled
  // 2026-08-03) versus "walk closer" — and when both latches are set the one
  // with evidence has to win. Before `gaveUp`, because `gaveUp` is a snapshot
  // of the LAST attempt while this is a latch over a run: without it, every
  // manual retry clears `lastError`, and the card the user was about to read
  // disappears under their thumb.
  if (!working && unreachableRun) {
    return ConnectionFailureCopy(
      title: l10n.disconnectedUnreachableRunTitle,
      body: l10n.disconnectedUnreachableRunBody(reachFailures),
      adviceHint: blackBox
          ? l10n.blackBoxAsleepHint
          : l10n.disconnectedUnreachableRunHint,
    );
  }
  if (gaveUp) {
    // The radio went off under an iOS link. Nothing has ended: the app asks for
    // the unit again once Bluetooth is on, so the give-up title is not true,
    // and neither is the advice, which says that it will not try again.
    final awaitsRadio = autoConnectArmed && radioCodes.contains(lastError);
    return ConnectionFailureCopy(
      title: awaitsRadio
          ? l10n.disconnectedAutoConnecting
          : l10n.disconnectedGaveUpTitle,
      // One title, three reasons — because the remedy is what differs, and the
      // remedy is the only part worth reading. `device_unreachable` is the one
      // FB-53 split out of `device_stale`: "walk over to it" and "scan again"
      // are different instructions, and the alarming one used to win by default.
      body: switch (lastError) {
        'device_unreachable' => l10n.devicesConnectFailedUnreachable,
        'device_stale' => l10n.devicesConnectFailedStale,
        // Not `disconnectedGaveUpBody` — see the note on the code itself. The
        // hand-off makes no attempts of ours, so "several attempts went by"
        // would be inventing work.
        'autoconnect_timeout' => l10n.disconnectedGaveUpAutoConnect,
        // The three refusals. Same strings the device list's snackbar shows
        // for the same codes — deliberately, so that "Bluetooth is off" reads
        // identically whichever screen the user happened to be on. Minting a
        // second wording per code is how two screens end up disagreeing about
        // what one state means.
        'bluetooth_off' => l10n.devicesConnectFailedBluetoothOff,
        'bluetooth_unauthorized' =>
          l10n.devicesConnectFailedBluetoothUnauthorized,
        'permission_denied' => l10n.devicesConnectFailedPermission,
        // The vague one, borrowed verbatim from the device list's snackbar so
        // that one code reads the same wherever it surfaces. Not
        // `disconnectedGaveUpBody`: "several attempts went by" is a claim, and
        // a single manual tap that failed once did not make several attempts —
        // R3 is precisely the change that stopped it from making them.
        'connect_failed' => l10n.devicesConnectFailed,
        // design 0068 (C). Same string as the device list's snackbar, for the
        // reason the radio codes above are: one code, one wording, wherever it
        // surfaces.
        'wrong_device' => l10n.devicesConnectFailedWrongDevice,
        _ => l10n.disconnectedGaveUpBody,
      },
      adviceHint: switch (lastError) {
        // The unit answered — it was simply not this one. "Check it is nearby
        // and powered" is the wrong instruction, and "scan for it below" is
        // only half of the remedy.
        'wrong_device' => l10n.disconnectedWrongDeviceHint,
        _ when awaitsRadio => null,
        // FB-119: before the radio test only because the two sets are
        // disjoint — a radio code never reaches this arm.
        final String code when blackBox && blackBoxAsleepCodes.contains(code) =>
          l10n.blackBoxAsleepHint,
        _ => radioCodes.contains(lastError)
            ? l10n.disconnectedGaveUpRadioHint
            : l10n.disconnectedGaveUpHint,
      },
    );
  }
  if (isRetrying) {
    return ConnectionFailureCopy(
      title: l10n.disconnectedRetrying(
          reconnectAttempts, ConnectionController.maxReconnectAttempts),
      body: l10n.disconnectedRetryingBody,
    );
  }
  if (isBusy) {
    return ConnectionFailureCopy(
      title: l10n.disconnectedConnecting,
      body: l10n.disconnectedBody,
    );
  }
  // FB-20 (2026-08-13 re-report): an armed iOS autoConnect, which is neither
  // `isBusy` nor `isRetrying` — see [ConnectionController.isAutoConnectArmed].
  // Ranked BELOW `isBusy` on purpose: a manual tap during the wait puts the
  // link into `connecting`, and "Connecting…" is then the truer sentence — the
  // user's own attempt outranks the OS's standing offer. It outranks only the
  // idle fallback, which is the state it was being mistaken for.
  if (autoConnectArmed) {
    return ConnectionFailureCopy(
      title: l10n.disconnectedAutoConnecting,
      // The deadline, not an elapsed count — the controller's getter says why.
      // Minutes, not seconds: 180 s is a promise about the OS's behaviour, and
      // "up to 3 minutes" is the part a person waiting can act on.
      body: l10n.disconnectedAutoConnectingBody(
          ConnectionController.autoConnectWatchdog.inMinutes),
    );
  }
  return ConnectionFailureCopy(
    title: l10n.disconnectedTitle,
    body: l10n.disconnectedBody,
  );
}

/// The five states a saved row can be in, as ONE WORD each (design 0046 R21).
///
/// A list is read by scanning it, and a row carrying
/// `disconnectedStalledBody` — "close the App completely and open it again…
/// the same state once lasted forty minutes" — turns the page into a wall of
/// text while the only thing the user is doing there is picking a unit. The full
/// report lives one tap away, on the device's own page, and the badge is the tap
/// (T-new-6).
enum ConnectionBadge { connected, connecting, notAnswering, failed, offline }

/// Which badge one saved row shows.
///
/// The branch order mirrors [connectionFailureCopy]'s and must keep doing so:
/// a row reading 沒有回應 whose page then shows "could not connect" is two
/// screens disagreeing about one state, which is the defect design 0034 §12.3
/// and the FB-44 snackbar work each fixed once already.
///
/// [isCurrentDevice] is what keeps the controller's SINGULAR fields from
/// leaking onto every row: a row that is not that unit reports only 未連線
/// rather than borrowing another device's [isOnline], spinner or stall latch.
///
/// ⚠️ AMENDED (FB-86, 2026-08-17). It used to say the same about `lastError`,
/// and that is no longer where the error's attribution comes from: the caller
/// now passes [ConnectionController.lastErrorFor]`(this row's id)`, which is
/// already scoped. The parameter stays REQUIRED regardless — the other three
/// inputs are still singular, and a required parameter that has to be answered
/// is the reason this function was never the one that forgot.
ConnectionBadge connectionBadgeFor({
  required bool isCurrentDevice,
  required bool isOnline,
  required bool working,
  required bool setupStalled,
  required bool autoConnectArmed,
  required String? lastError,
}) {
  if (!isCurrentDevice) return ConnectionBadge.offline;
  if (isOnline) return ConnectionBadge.connected;
  if (working) return ConnectionBadge.connecting;
  if (setupStalled || lastError == 'gatt_setup_stalled') {
    return ConnectionBadge.notAnswering;
  }
  if (gaveUpCodes.contains(lastError) &&
      !(autoConnectArmed && radioCodes.contains(lastError))) {
    return ConnectionBadge.failed;
  }
  return ConnectionBadge.offline;
}

/// The badge's word. Deliberately one word per state — see [ConnectionBadge].
String connectionBadgeLabel(AppLocalizations l10n, ConnectionBadge b) =>
    switch (b) {
      ConnectionBadge.connected => l10n.deviceBadgeConnected,
      ConnectionBadge.connecting => l10n.deviceBadgeConnecting,
      ConnectionBadge.notAnswering => l10n.deviceBadgeNotAnswering,
      ConnectionBadge.failed => l10n.deviceBadgeFailed,
      ConnectionBadge.offline => l10n.deviceBadgeOffline,
    };

/// The failure that STAYS on screen, with the one thing left to do about it.
///
/// FB-52 built this for the stalled-setup case; FB-53 gives it the three
/// give-up codes as well, because they end the same way — nothing further will
/// happen unless the user does something.
///
/// Deliberately not a SnackBar. FB-44 gives the connect failures a snackbar and
/// that is right for them — they resolve in seconds. These do not: the capture
/// behind the stalled case ran fourteen minutes inside a forty-minute episode,
/// and a 3.2 s toast shown once at minute one is worth nothing to someone still
/// staring at the screen at minute thirty.
///
/// The stalled instruction is the blunt one on purpose (ruled 2026-08-03).
/// "Close the app completely and open it again" is the only action with field
/// evidence behind it — it is what the reporter did, unprompted, and it worked.
/// Telling them to wait would be worse than saying nothing, because waiting is
/// precisely what was already tried for forty minutes.
///
/// 🔴 ONE TAP, ONE ATTEMPT (feedback `2026.11.16/003`, ruled 2026-11-16).
/// A Redmi Pad 2 turned single presses of this button into two `connect →`
/// lines 15–19 ms apart, three times in two days; the second connect cancelled
/// the first (`connection canceled`) and only the second one ran. The callers'
/// own busy gate cannot catch that: both taps land inside one frame, before
/// `working` has had a chance to rebuild the page, and this card is only on
/// screen while `!working` anyway. So the card itself holds a latch — the
/// first tap fires, every tap inside [retryLockout] is dropped. The latch is
/// time-based rather than "until the link state moves" on purpose: a retry
/// that is refused synchronously (Bluetooth off) leaves this card mounted with
/// the same State, and a latch waiting for a state change would then disable
/// the only way out for good.
class ConnectionAdviceCard extends StatefulWidget {
  const ConnectionAdviceCard({
    super.key,
    required this.hint,
    required this.retryLabel,
    required this.onRetry,
  });

  final String hint;
  final String retryLabel;
  final VoidCallback onRetry;

  /// How long after a retry further taps are ignored. Long enough to swallow
  /// a duplicated touch event (field: 15–19 ms) and an impatient second press;
  /// short enough that a retry refused on the spot can be pressed again.
  static const Duration retryLockout = Duration(milliseconds: 1500);

  @override
  State<ConnectionAdviceCard> createState() => _ConnectionAdviceCardState();
}

class _ConnectionAdviceCardState extends State<ConnectionAdviceCard> {
  Timer? _lockout;

  void _onTap() {
    if (_lockout != null) return;
    _lockout = Timer(ConnectionAdviceCard.retryLockout, () {
      _lockout = null;
    });
    widget.onRetry();
  }

  @override
  void dispose() {
    _lockout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hint = widget.hint;
    final retryLabel = widget.retryLabel;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: context.colors.panel2,
          border: Border.all(color: context.colors.line),
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              hint,
              style: TextStyle(
                fontSize: 13,
                height: 1.7,
                color: context.colors.text,
              ),
            ),
            const SizedBox(height: 14),
            InkWell(
              onTap: _onTap,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: context.accent.accent,
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
                child: Text(
                  retryLabel,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: context.accent.onAccent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pulsing Bluetooth glyph (mockup `.bigico` + ring animation).
///
/// When [working] it also carries a steady progress ring. Steady is the point:
/// the ring must not blink out during the backoff wait, or it reports "stopped
/// trying" for the majority of a multi-attempt reconnect.
class ConnectionPulseIcon extends StatefulWidget {
  const ConnectionPulseIcon({super.key, required this.working});

  /// An attempt is running or scheduled — see [connectionFailureCopy].
  final bool working;

  @override
  State<ConnectionPulseIcon> createState() => _ConnectionPulseIconState();
}

class _ConnectionPulseIconState extends State<ConnectionPulseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 120,
      height: 120,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = _c.value;
              return Transform.scale(
                scale: 1 + 0.25 * t,
                child: Opacity(
                  opacity: (0.35 * (1 - t)).clamp(0.0, 1.0),
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: context.accent.accent),
                    ),
                  ),
                ),
              );
            },
          ),
          if (widget.working)
            SizedBox(
              width: 112,
              height: 112,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: context.accent.accent,
              ),
            ),
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              color: context.colors.panel,
              border: Border.all(color: context.colors.line),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(Icons.bluetooth, size: 42, color: context.accent.accent),
          ),
        ],
      ),
    );
  }
}
