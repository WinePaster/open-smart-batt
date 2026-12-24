/// Waiting for a link to become usable (FB-92 / design 0075), without a widget.
///
/// Extracted from the devices page (design 0118 D2). The page still decides what
/// to do with the answer — whether to open the unit's page, what to say when it
/// fails; this class only answers "is the wait over, and how did it end".
library;

import 'dart:async';

import 'connection_controller.dart';

/// What ended a wait for `ready` (FB-92 / design 0075 §6.2, plan B3).
///
/// The wait exists because `await connectToSaved()` returns at T1 — GATT
/// `connected`, 0.54 s after the tap in the wire capture — and the link is not
/// usable until T2 (`ready`, T0+2.01 s; `2026.08.17-001.md` §2.4). Navigating
/// on the `await` would land the user on a detail page that is still drawing
/// `_OfflineBody` for another 1.5–2.0 s, which is design 0075's rejected plan
/// B2 ("two spinners, in two places").
///
/// 🔴 EVERY MEMBER EXCEPT [ready] MEANS "STAY ON THE LIST". They are named
/// apart anyway because they are not the same event to a reader of a log or of
/// this code: [failed] and [stalled] have something to say to the user,
/// [abandoned] and [timedOut] deliberately do not. `ready` is the ONLY value
/// that may reach a `Navigator.push`.
enum ReadyOutcome {
  /// `isOnline` came up AND it is this unit's link (design 0075 C2).
  ready,

  /// `lastErrorFor(id)` answered (design 0075 C4) — including the radio-level
  /// codes, which answer for every id because they are true of every id.
  failed,

  /// `isSetupStalledFor(id)` latched: three connections that came up and said
  /// nothing (FB-52). This is the case a bare "wait for ready" never returns
  /// from, and C1 exists for it.
  stalled,

  /// The controller stopped working on this unit (it switched target, the user
  /// disconnected / left the tab / started another row's connect, or the
  /// attempt simply died with nobody retrying it). Nothing failed loudly; there
  /// is simply nothing left to wait for. See the backstop in
  /// [ReadyWaiter._outcomeFor].
  abandoned,

  /// The belt-and-braces cap. See [ReadyWaiter.deadline].
  timedOut,
}

/// Holds one wait for one unit's link to reach `ready`.
///
/// Owned by whoever starts the connect; [dispose] it with them. Only one wait
/// exists at a time.
class ReadyWaiter {
  ReadyWaiter(this._conn) {
    _conn.addListener(_onChanged);
  }

  final ConnectionController _conn;

  /// The unit [_waiter] is waiting on, or null when nothing is waiting.
  ///
  /// Kept beside the completer rather than inside it because [_onChanged] fires
  /// on EVERY controller notification and has to ask "is this about the unit we
  /// asked for?" before it may answer — C2.
  String? _id;

  /// Completed exactly once, by [_settle], with whatever ended the wait. Null
  /// when nothing is being waited for.
  Completer<ReadyOutcome>? _waiter;

  /// C1's last resort. See [deadline].
  Timer? _timer;

  /// Has the controller been seen actually working on [_id] yet?
  ///
  /// 🔴 The phase flag, and the wait is WRONG without it. The backstop in
  /// [_outcomeFor] says "nothing is running any more, stop waiting" — and for
  /// the first instants of a wait, nothing is running YET. The link-state stream
  /// is asynchronous, so `connect()` can return before `connecting` has
  /// been delivered to the controller: read `isBusy` at that moment and it is
  /// false, which is indistinguishable from the state the backstop is there to
  /// catch. Waiting for one observation of activity is what separates "not
  /// started" from "over".
  bool _sawWork = false;

  /// Hard cap on the wait for `ready` (design 0075 C1).
  ///
  /// 🔴 C1 names two terminating conditions — `lastErrorFor` and
  /// `isSetupStalledFor` — and a third, `connectedDeviceId` moving off this
  /// unit, falls out of C2. This timer is for the state NONE of them cover: a
  /// link that sits at `connected` and never advances, with the stall latch not
  /// yet at [ConnectionController.maxSetupFailures] (it needs THREE silent
  /// connections) and no error filed because nothing has failed yet. That is
  /// the literal shape of FB-51/FB-52, and without this the spinner would run
  /// until the app was killed — which is the defect v0.6.15 shipped a fix for
  /// and which this class must not reintroduce by a side door.
  ///
  /// 20 s, against a measured device switch of 3.1–5.3 s (independent median
  /// 4.97 s) and a `connected → ready` gap of 1.5–2.0 s: roughly four times the
  /// worst thing ever measured, so a healthy-but-slow link is never cut short.
  /// Hitting it is NOT reported as a failure — nothing failed, we simply stop
  /// promising a page. The row's badge still reads `working` off the controller
  /// and goes on saying 連線中, so the screen does not go quiet.
  static const Duration deadline = Duration(seconds: 20);

  /// Decide, from the controller alone, whether the wait on [id] is over.
  ///
  /// Returns null while it is still legitimately in progress. [_onChanged] and
  /// [wait] both ask it, so "has it already happened?" and "has it just
  /// happened?" cannot answer differently — the race that would otherwise hang
  /// the spinner is a `ready` that lands between the `await connect()` returning
  /// and the completer being installed.
  ///
  /// 🔴 ORDER IS LOAD-BEARING. Failure is asked BEFORE success, because
  /// FB-88's `wrong_device` is filed while a link is up: we connected, read the
  /// unit's own address off `0x38` and it belonged to somebody else
  /// (`connection_controller.dart` `_setError('wrong_device', …)`). Ask
  /// `isOnline` first and that lands as a success — a detail page opened onto
  /// the wrong capacitor, which is the exact confusion design 0068 exists to
  /// prevent.
  ReadyOutcome? _outcomeFor(String id) {
    // C4: per-unit, ALWAYS. `lastErrorUnattributed` is whatever the controller
    // last recorded about anything, and design 0075 §4 B2 measured the gap it
    // gets wrong at 20 ms — a `wrong_device` filed just after our `await`
    // returned, against a unit that is not this row. `lastErrorFor` answers for
    // radio-level codes (`bluetooth_off` and friends) under any id, which is
    // correct: those are true of every unit. FB-86/FB-87 ① also make it answer
    // under the SAVED id after an iOS rebind, so this holds on the path where
    // the id we dialled is not the id the user is looking at.
    if (_conn.lastErrorFor(id) != null) return ReadyOutcome.failed;
    // C1: three connections that came up and never spoke (FB-52). The wire
    // capture that produced [ConnectionController.maxSetupFailures] ran
    // fourteen minutes and never recovered on its own, so this is a terminal
    // answer and not a slow one.
    if (_conn.isSetupStalledFor(id)) return ReadyOutcome.stalled;
    // C2: `isOnline` alone is not enough and never was — it is `_link == ready`
    // and says nothing about WHOSE link. Press 連線 on row B while row A is
    // coming up and an `isOnline`-only test opens B's page off A's link.
    if (_conn.isOnline && _conn.connectedDeviceId == id) {
      return ReadyOutcome.ready;
    }
    // C1's third exit, and it is not defensive noise: `connectedDeviceId` falls
    // back to `_desiredDeviceId`, so it stays on this unit through connecting,
    // through `connected`, and through the whole backoff ladder between
    // retries. It only stops being this unit when the controller has genuinely
    // moved on — `disconnect()` (which nulls the target), a connect to another
    // row, or an iOS rebind that landed on a different id. Any of those means
    // there is nothing left to wait for.
    //
    // ⚠️ The rebind case deliberately ends as [abandoned] rather than [ready]:
    // after `connectToSaved` rebinds, the live link belongs to the DIALLED id
    // and this row is keyed by the saved one, so the row itself does not flip
    // to 已連線 either (`isConnected: conn.isOnline && connectedId == d.id`, in
    // the devices page's `_savedList`). Navigating to a page for an id that is
    // not the one online would be the only thing on screen claiming otherwise.
    // Pre-existing gap, matched rather than widened; it belongs to whoever
    // re-keys the record.
    if (_conn.connectedDeviceId != id) return ReadyOutcome.abandoned;
    // 🔴 THE BACKSTOP, AND design 0075 §6.2 DOES NOT LIST IT. C1 names two
    // terminating conditions, `lastErrorFor` and `isSetupStalledFor`, and there
    // is a real, reachable state in which NEITHER of them ever becomes true and
    // the doc's version of this method therefore spins forever:
    //
    //   the user has turned 自動重連 off, and a link reaches `connected` and
    //   then drops before `ready`.
    //
    //   * No error is filed. `connect()` returned long ago — the drop arrives
    //     on the link-state stream, and a stream event has nothing to throw.
    //   * No retry is armed. `_scheduleReconnect` is gated on
    //     `_settings.autoReconnect`, there and again inside the timer
    //     callback, so with the setting off `isRetrying` stays false.
    //   * The stall latch does not fire. That needs
    //     [ConnectionController.maxSetupFailures] = 3 consecutive silent
    //     connections; this is the FIRST.
    //
    // ⇒ both of C1's conditions are false, forever, and the spinner never
    // stops. That is precisely the screen v0.6.15 shipped a fix for, arriving
    // through a door design 0075 did not check. So the wait also ends when
    // nothing is running any more: no live/settling link, no armed retry, no
    // outstanding iOS hand-off.
    //
    // ⚠️ Biased towards stopping, deliberately. The backoff ladder has a gap
    // between a timer firing and the connect it starts reaching `connecting`,
    // and a notification landing inside that gap ends the wait early. The cost
    // of being wrong there is that the user stays on the list with a stopped
    // spinner and a badge that still says what is happening — which is exactly
    // the behaviour the devices page had before FB-92. The cost of the opposite bias
    // is an infinite spinner, which is a defect with a report number.
    final working = _conn.isBusy || _conn.isRetrying || _conn.isAutoConnectArmed;
    if (working) {
      // Impure on purpose, and the only write in this method: the observation
      // has to be made wherever the controller is being read, and both callers
      // read it here.
      _sawWork = true;
      return null;
    }
    if (_sawWork) return ReadyOutcome.abandoned;
    return null;
  }

  /// Hold here until [id]'s link is usable, or until something says it will not
  /// be.
  ///
  /// This is the "small state machine" design 0075 §7 asks for, and the reason
  /// it is not simply a longer `await`: `connectToSaved` returns at GATT
  /// `connected` and there is no future anywhere in the app that completes at
  /// `ready`. The signal only exists as [ConnectionController] notifications,
  /// so the wait has to be assembled from one — hence the completer, the
  /// listener the constructor installs, and the cap.
  ///
  /// 📌 §6.1 FALLS OUT OF THIS, it is not implemented separately. On the
  /// devices page the row spinner is `_connectingId == d.id`, the callers hold
  /// `_connectingId` for the whole of this future, and `_ConnectButton` already
  /// refuses taps while it is showing (`onTap: connecting ? null : onTap`). So
  /// "the spinner runs to `ready` and the button stays locked" — 0075 §6.1,
  /// i.e. the fix for `2026.08.18-008.md` §3.3 mechanism ③ — is a property of
  /// this method rather than a second change to the button.
  Future<ReadyOutcome> wait(String id) {
    // Only ever one wait. A second tap on another row settles the first as
    // [abandoned] (C3), which unparks that caller so it can notice the spinner
    // is no longer its own and return without navigating.
    abandon();
    // The race named on [_outcomeFor]: in the fake-BLE tests, and on a warm link
    // in the field, `ready` can already be true by the time the `await` unwinds.
    // Installing a completer first would wait for a notification that has
    // already been sent.
    final settled = _outcomeFor(id);
    if (settled != null) return Future<ReadyOutcome>.value(settled);
    final waiter = Completer<ReadyOutcome>();
    _waiter = waiter;
    _id = id;
    _timer = Timer(deadline, () => _settle(ReadyOutcome.timedOut));
    return waiter.future;
  }

  /// Every controller notification, filtered down to "is our wait over?".
  ///
  /// Cheap on purpose — this runs on every telemetry-driven rebuild the
  /// controller announces, which at `ready` is one every keep-alive tick, and
  /// the first line makes it a null check in the ordinary case.
  void _onChanged() {
    final id = _id;
    if (id == null) return;
    final settled = _outcomeFor(id);
    if (settled != null) _settle(settled);
  }

  /// Finish the wait exactly once, and leave nothing running.
  ///
  /// Deliberately calls nobody but the waiting caller: it is reached from
  /// [dispose] and from a [ChangeNotifier] callback that can fire during
  /// another widget's build. The awaiting caller resumes in a microtask and
  /// does the UI work there, where `mounted` means something.
  void _settle(ReadyOutcome outcome) {
    _timer?.cancel();
    _timer = null;
    _sawWork = false;
    final waiter = _waiter;
    _waiter = null;
    _id = null;
    if (waiter != null && !waiter.isCompleted) waiter.complete(outcome);
  }

  /// "The user is no longer asking for this." C3's single entry point.
  void abandon() => _settle(ReadyOutcome.abandoned);

  /// Ends any wait and stops listening.
  void dispose() {
    abandon();
    _conn.removeListener(_onChanged);
  }
}
