/// OpenSmartBatt — what the app remembers about connections that failed: the
/// last error of each unit, and the two runs of failures behind the give-up
/// cards.
///
/// Taken out of [ConnectionController] (design 0118, step C1), which is its
/// only user. Screens ask the controller, and every error reaches [setError]
/// through the controller's `_setError`. That used to follow from the fields
/// being private; `failure_bookkeeping_test.dart` checks it now.
///
/// No streams, timers, log lines or notifications in here. A method is one
/// state change, made at once; when to make it and what to say about it stays
/// with the controller. Bracketed names that are not declared in this file
/// ([connect], [disconnect], [_onLinkState], …) are the controller's members.
library;

import 'package:flutter/foundation.dart' show immutable;

import '../demo/demo.dart' show isDemoDeviceId;

/// The error codes that are facts about the PHONE'S RADIO, not about any one
/// unit.
///
/// They are the reason [ConnectionError] has a NULLABLE device: a radio that is
/// off is equally true of every device on the list, so filing one of these under
/// the unit that happened to be the connect target would make it disappear from
/// every other unit's screen — which is the opposite of the FB-86 defect, and
/// just as wrong.
///
/// 🔴 This is the SAME set the failure copy calls `radioCodes` (that name is now
/// an alias of this one). It lives here because the controller is what produces
/// the codes and now has to classify them, and two hand-kept copies of a code
/// set is precisely the drift `gaveUpCodes` already paid for once.
const radioLevelErrorCodes = <String>{
  'bluetooth_off',
  'bluetooth_unauthorized',
  'permission_denied',
};

/// A connection error TOGETHER WITH the unit it is a fact about (FB-86).
///
/// 🔴 WHY THIS TYPE EXISTS. The controller used to hold the error as a bare
/// `String?`, and attribution was a rule each consumer applied by hand: the
/// failure card passed `mine ? conn.lastError : null`, the row badge made
/// `isCurrentDevice` a required parameter — and the automatic-connect gate,
/// added later and three hundred lines away in the same file, simply forgot. A
/// connect to A that failed then blocked B's page from ever trying, while B's
/// own failure card was correctly suppressed, so the screen said "not connected"
/// and the app had deliberately not tried. That is FB-86, and it is what a rule
/// enforced by self-discipline produces the moment a fourth consumer is written.
///
/// So the attribution moved INTO the value. There is no way to read the code out
/// of [ConnectionController] without naming a unit ([ConnectionController
/// .lastErrorFor]) — the bare `lastError` getter is gone — and the one
/// unattributed accessor left is named [ConnectionController
/// .lastErrorUnattributed], whose call sites `last_error_attribution_test.dart`
/// pins to an allowlist.
///
/// The rule this encodes is the one `liveMac`'s comment already stated for
/// "every other live reading", and the one FB-41/FB-42 were about.
@immutable
class ConnectionError {
  const ConnectionError(this.code, {required this.deviceId, this.requestedId});

  /// The code a screen branches on (`device_unreachable`, `bluetooth_off`, …).
  final String code;

  /// The unit this is a fact about, or null when it is a fact about the RADIO
  /// and therefore true of all of them. See [radioLevelErrorCodes].
  final String? deviceId;

  /// The id the USER asked for, when it is not the one we dialled.
  ///
  /// 🔴 FB-87 ①. An iOS rebind dials a different id than the saved record holds
  /// ([ConnectionController.connectToSaved]), and every screen is keyed by the
  /// SAVED id — the detail page by `widget.deviceId`, the list row by `d.id`,
  /// and nothing anywhere writes the new id back onto the record (design 0057
  /// forbids re-keying: `history.device_id` holds BLE ids). So an error filed
  /// only under the dialled id answers `null` on every screen the user can
  /// actually be looking at, which is FB-86's symptom returning by another door.
  ///
  /// Both ids answer, deliberately. The failure is a fact about the attempt, and
  /// the attempt had two names.
  final String? requestedId;

  /// The code, but ONLY if it is a fact about [unitId].
  ///
  /// A radio-level error ([deviceId] null) answers for every unit, including a
  /// caller that has no unit at all (`unitId == null`) — the dashboard's own
  /// disconnected state is such a caller.
  /// ⚠️ `requestedId != null` first, and it is not defensive noise: without it
  /// a caller passing null — the dashboard's unattributed placeholder does —
  /// would match a null [requestedId] and be handed another unit's failure,
  /// which is the exact bug this class exists to prevent.
  String? codeFor(String? unitId) =>
      deviceId == null ||
              deviceId == unitId ||
              (requestedId != null && requestedId == unitId)
          ? code
          : null;

  @override
  String toString() {
    if (deviceId == null) return code;
    final asked = requestedId == null ? '' : '←$requestedId';
    return '$code@$deviceId$asked';
  }
}

/// What the end of an attempt was, as far as the setup run is concerned — the
/// answer of [FailureLedger.attemptEnded].
enum AttemptEnd {
  /// Not a failed setup: it reached `ready`, or it never got to `connected`.
  notASetupFailure,

  /// It came up and said nothing, but the drop was ours. Not counted.
  endedByUs,

  /// Counted; the run is still short of [FailureLedger.maxSetupFailures].
  counted,

  /// Counted, and the run has reached [FailureLedger.maxSetupFailures].
  stalled,
}

/// The errors and the failure runs [ConnectionController] keeps.
class FailureLedger {
  /// The last connection error AND the unit it belongs to (FB-86).
  ///
  /// 🔴 Written only through [setError] / [clearErrorFor]. That is not style: the
  /// choice between "this is about the unit" and "this is about the radio" is
  /// made in ONE place there, so a new failure path cannot invent a third
  /// answer, and a code added to [radioLevelErrorCodes] reclassifies every site
  /// at once.
  /// Every live failure, newest last — design 0088 (FB-87 ④).
  ///
  /// 🔴 **One slot per unit, and the radio under the sentinel key `''`.** It was
  /// a single `ConnectionError?` until 2026-08-28, and that is FB-87 ④: dialling
  /// B wiped whatever A had failed with, so a user who tried two units in a row
  /// lost the first one's failure card and its automatic-connect block — a
  /// failure that was still perfectly true.
  ///
  /// 🔑 **The radio lives in the same map on purpose.** [ConnectionError.codeFor]
  /// already knows that a null [ConnectionError.deviceId] answers for every
  /// unit; giving the radio its own field would copy that rule into a second
  /// place, and a rule kept in two places is exactly what produced FB-86. A BLE
  /// id is never the empty string on either platform, so the sentinel cannot
  /// collide with a real one.
  ///
  /// **Insertion order is recency**: [setError] removes before it inserts, so
  /// `values.last` is the newest entry and no timestamp is needed.
  final Map<String, ConnectionError> _errors = <String, ConnectionError>{};

  /// The key [_errors] files a radio-level error under. See that field.
  static const String _radioSlot = '';

  /// The code of the newest failure that is a fact about [deviceId]. What it
  /// means to ask is on [ConnectionController.lastErrorFor].
  String? lastErrorFor(String? deviceId) {
    // Newest first, and that ordering is load-bearing: one unit can accumulate
    // `device_unreachable` and then `connect_failed`, and the screen has to
    // show what happened LAST, not what happened first.
    // design 0097: a demo unit needs no radio, so "Bluetooth is off" is not an
    // error OF it — without this, a reviewer with Bluetooth off would see the
    // demo refuse to open (the scan sets the radio slot, and every unit reads
    // it).
    final demo = isDemoDeviceId(deviceId);
    for (final e in _errors.values.toList().reversed) {
      if (demo && e.deviceId == null) continue;
      final code = e.codeFor(deviceId);
      if (code != null) return code;
    }
    return null;
  }

  /// The code of the newest failure, whatever unit it belongs to.
  String? get newestErrorCode =>
      _errors.isEmpty ? null : _errors.values.last.code;

  /// Record a failure against the unit it happened to — or against none, when
  /// the code says it is about the radio ([radioLevelErrorCodes]).
  ///
  /// 🔴 The classification is BY CODE, not by call site, and it has to be: three
  /// of its callers hand the classifier a platform exception that may come
  /// back either way (`connectFailureError` returns `bluetooth_off` for a radio
  /// that went down mid-connect and `device_unreachable` for a unit that never
  /// answered), so a site cannot know which kind it is producing.
  void setError(String code, {String? deviceId, String? requestedId}) {
    final radio = radioLevelErrorCodes.contains(code);
    final err = ConnectionError(
      code,
      deviceId: radio ? null : deviceId,
      // FB-87 ①: only for a unit-level failure, and only when the two ids
      // actually differ. A radio-level code already answers for everyone, so a
      // second id would be noise.
      requestedId: radio || requestedId == deviceId ? null : requestedId,
    );
    // design 0088 — remove before insert so the map's order stays newest-last.
    // A plain `[]=` on an existing key keeps the ORIGINAL position, which would
    // make `lastErrorUnattributed` report a stale entry as the most recent.
    final key = err.deviceId ?? _radioSlot;
    _errors.remove(key);
    _errors[key] = err;
  }

  /// Forget the failure entirely — for every unit.
  ///
  /// ⛔ SUPERSEDED REASONING, kept because it was wrong in an instructive way
  /// (FB-87 ③, ruled 2026-08-17): *"every clear site is an event that makes the
  /// old error stale whoever it belonged to (a fresh connect, a `ready`, a scan
  /// that worked)"*. That is false for the connect site and provably so —
  /// connecting to B does not make A's failure stale, and because this clear is
  /// global it erases A's failure card and unblocks A's automatic connect. It is
  /// FB-86's cross-device leak with the sign flipped: instead of another unit's
  /// failure BLOCKING this page, another unit's connect SILENTLY FORGETS this
  /// one's.
  ///
  /// 🔑 The behaviour is unchanged all the same, and deliberately: the fix is
  /// not a narrower clear, it is failure state that can hold more than one unit
  /// at a time (FB-87 ④). Narrowing the clear without that would leave errors
  /// from long-dead attempts alive in a single slot with no event able to reach
  /// them. Recorded here so the next reader does not re-derive the old
  /// justification and conclude there is nothing to fix.
  /// Forget [deviceId]'s failure — design 0088 §3, FB-87 ④.
  ///
  /// 🔴 **Only that unit's, and never the radio's.** The events that make a
  /// unit-level failure stop being true (this unit is being retried, came up,
  /// or was deleted) say nothing about the adapter, and clearing the radio
  /// entry here would erase a `bluetooth_off` that is still the reason nothing
  /// can connect.
  ///
  /// Matches through [ConnectionError.codeFor] rather than on the key, so an
  /// error filed under a dialled id is still found by the saved id the user's
  /// screen is keyed by (FB-87 ①).
  bool clearErrorFor(String? deviceId) {
    if (deviceId == null) return false;
    final gone = <String>[
      for (final entry in _errors.entries)
        if (entry.key != _radioSlot && entry.value.codeFor(deviceId) != null)
          entry.key,
    ];
    for (final k in gone) {
      _errors.remove(k);
    }
    return gone.isNotEmpty;
  }

  /// Forget the radio-level failure — design 0088 §3.
  ///
  /// ⚠️ **A successful scan proves the adapter works, and it proves nothing
  /// about any unit.** Using it to clear device errors is how the FB-52 / FB-58
  /// latches would get washed away by an unrelated scan. A connect that got past
  /// the permission and the adapter checks proves as much (2026-12-24).
  bool clearRadioError() => _errors.remove(_radioSlot) != null;

  /// Forget that Bluetooth is off, or not allowed: the adapter is on.
  ///
  /// `permission_denied` stays. It is the answer to this app's own permission
  /// request, and the adapter being on says nothing about that.
  void clearAdapterError() {
    if (_errors[_radioSlot]?.code != 'permission_denied') clearRadioError();
  }

  /// Consecutive connections that reached `connected` and left without ever
  /// reaching `ready`. FB-52, design 0031 §3.1.
  ///
  /// [_reconnectAttempts] cannot answer this question and should not be made to.
  /// It counts how many times the AUTO-RECONNECT LOOP has gone round, which is
  /// why [connect] resets it: a fresh manual connect is the user restating their
  /// intent, and the backoff has no business carrying over. But nothing was
  /// counting the thing the user actually experiences — how many times this
  /// device has come up and then failed to say anything.
  ///
  /// `2026.08.03/003` is the whole argument. Fourteen minutes, thirteen
  /// connections, zero `ready`, and `auto-reconnect gave up` appears **zero
  /// times** — because the user tapped connect twelve times, and between any two
  /// taps the loop only ever got to three. The cap was real and never once had
  /// the chance to fire. So this counter is deliberately NOT reset by a manual
  /// connect to the same unit.
  int _setupFailuresSinceReady = 0;

  /// Consecutive attempts that never even reached `connected` — design 0087.
  ///
  /// 🔴 **The sibling of [_setupFailuresSinceReady], and it exists because that
  /// one cannot see this failure at all.** That counter only moves for an
  /// attempt that got to `connected` and then never said `ready`; a connect
  /// that times out eight seconds in never gets that far, so a run of them
  /// leaves it at zero and the FB-52 card never appears (FB-58).
  ///
  /// 🔑 **What was missing was a LATCH, not a string.** `device_unreachable`
  /// already has copy, but the give-up card is gated on `!working`, and
  /// [connect] both clears [_lastError] and sets `isBusy` — so every manual
  /// retry wipes the card the user was about to read. Try, fail, try, fail: the
  /// window it could be seen in barely exists. That is FB-52's own "endless
  /// spinner", relocated to an earlier failure point.
  ///
  /// Cleared in exactly the three places [_setupFailuresSinceReady] is, and by
  /// nothing else — `ready` and switching device, never a fresh attempt.
  int _reachFailuresSinceReady = 0;

  /// Whose run [_setupFailuresSinceReady] is counting.
  ///
  /// The counter belongs to a UNIT, so the question "does a new connect reset
  /// it?" is "is this a different unit?" — and that has to be asked of
  /// something that survives a disconnect. It used to be asked of
  /// [_desiredDeviceId], which [disconnect] sets to null, so every path that
  /// goes out through `disconnect()` and back in through `connect()` compared
  /// the target against null, found them different, and zeroed the run.
  ///
  /// [reconnectCurrent] is exactly such a path, and it is what the give-up
  /// card's "try again" button calls — so design 0031 G3 ("a manual reconnect
  /// to the same unit must not wash the count out") held everywhere EXCEPT on
  /// the button built to be pressed when the count is what put the card there.
  /// Three failures, tap, three more, tap: the give-up card could be dismissed
  /// forever and the run never reach [maxSetupFailures] again.
  ///
  /// Deliberately NOT cleared by [disconnect]: a unit's run of silent
  /// connections is a fact about that unit, and the user cycling the link is
  /// not evidence it has ended. Only `ready` is (see [_onLinkState]).
  String? _setupFailuresDeviceId;

  /// The saved record's id for that run, when a rebind made it differ from
  /// [_setupFailuresDeviceId] (FB-87 ①). Written and cleared in the same breath
  /// as the field above, so the pair cannot drift.
  String? _setupFailuresRequestedId;

  /// Consecutive failed setups before the app stops trying and says so.
  ///
  /// Three, not one. A single `gatt setup failed` happens on healthy hardware —
  /// across the corpus 5 of 51 were rescued by the next attempt — so firing on
  /// the first would cry wolf. Three puts the honest answer in front of the user
  /// inside the first minute, against the forty they actually waited.
  ///
  /// ⚠️ Calibrated on n=51 failures. If a capture ever shows a setup succeeding
  /// on the fourth consecutive try, this number is wrong and should move.
  static const int maxSetupFailures = 3;

  /// How many unreachable attempts in a row before the card latches (0087 §3.2).
  ///
  /// ⚠️ **No data supports any particular number.** FB-58's capture was four
  /// timeouts out of five attempts, so three sits inside it. Matching
  /// [maxSetupFailures] is for explicability rather than evidence: a user
  /// should not have to know which KIND of failure they hit, and both kinds
  /// giving up at the third attempt is the only way that stays true. Changing
  /// it is one constant.
  static const int maxReachFailures = 3;

  /// The failure codes that mean "we never reached the unit" (0087 §3.4).
  ///
  /// ⛔ Deliberately excludes the adapter refusals. Those are about the phone,
  /// not the device, and the card this latch raises tells the user to check
  /// distance and power — advice that is wrong, and unfollowable, when the
  /// radio is the thing that is off.
  static const Set<String> kReachFailureCodes = {
    'device_unreachable',
    'connect_failed',
    'device_stale',
  };

  /// Whether the run currently being counted has stalled, WHOEVER it belongs to.
  ///
  /// 🔴 The controller's only, and that is FB-86's second half. This is the raw
  /// predicate; its callers are all inside the controller, where "the run" and
  /// "the unit we are working on" are the same thing by construction — [connect]
  /// writes [_desiredDeviceId] and [_setupFailuresDeviceId] in the same breath
  /// and zeroes the count whenever they would differ. Outside the controller
  /// that guarantee does not hold, which is why nothing outside can ask this.
  bool get stalled => _setupFailuresSinceReady >= maxSetupFailures;

  /// Whether [deviceId] has connected repeatedly without ever coming up.
  ///
  /// ⚖️ NO `ConnectionError`-STYLE VALUE TYPE HERE, deliberately. The error
  /// needed one because it had no owner at all; the stall already has
  /// [_setupFailuresDeviceId] — the same field that decides when the count
  /// resets — so a second copy of the owner would be a new source of drift
  /// rather than a fix. There is also no radio-level case to model: a stall is a
  /// fact about a unit, always.
  bool isSetupStalledFor(String? deviceId) => ownsRun(deviceId) && stalled;

  /// Is the run being counted [deviceId]'s?
  ///
  /// FB-87 ①: the run belongs to the unit we DIALLED, and after an iOS rebind
  /// that is not the id the user's screen is keyed by — so the id they asked
  /// for owns it too. Same rule, same reason, as [ConnectionError.requestedId];
  /// the `!= null` guard is there for the same reason as well.
  bool ownsRun(String? deviceId) =>
      _setupFailuresDeviceId == deviceId ||
      (_setupFailuresRequestedId != null &&
          _setupFailuresRequestedId == deviceId);

  /// How many consecutive setups have failed for [deviceId], zero for anyone
  /// else.
  int setupFailuresFor(String? deviceId) =>
      ownsRun(deviceId) ? _setupFailuresSinceReady : 0;

  /// Has [deviceId] failed to be reached [maxReachFailures] times running?
  ///
  /// Shares [ownsRun] with the setup latch on purpose (0087 §3.1): both
  /// counters describe the same run of the same unit, and a second ownership
  /// pair would be a second thing that can drift — which is the whole of what
  /// FB-87 ① cost.
  bool isUnreachableRunFor(String? deviceId) =>
      ownsRun(deviceId) && _reachFailuresSinceReady >= maxReachFailures;

  /// The count behind [isUnreachableRunFor], zero for anyone else.
  int reachFailuresFor(String? deviceId) =>
      ownsRun(deviceId) ? _reachFailuresSinceReady : 0;

  /// The same run without asking whose it is, on [stalled]'s terms.
  bool get unreachable => _reachFailuresSinceReady >= maxReachFailures;
  int get setupFailureCount => _setupFailuresSinceReady;
  int get reachFailureCount => _reachFailuresSinceReady;

  /// FB-113 — a ONE-SHOT permission to try the stalled unit once more.
  ///
  /// 🔴 **This is deliberately not a reset of [_setupFailuresSinceReady].**
  /// [beginRun], at the `_setupFailuresDeviceId != deviceId` guard, explains why
  /// the run's memory survives a manual retry: `2026.08.03/003` ran fourteen
  /// minutes with thirteen connections, zero `ready`, and `auto-reconnect gave
  /// up` **zero times**, because twelve taps kept the count from ever reaching
  /// three. A gate that zeroed the count would reopen exactly that hole, only
  /// with us holding the reset button instead of the user.
  ///
  /// So the two facts are kept apart: the run remembers (cleared only by
  /// `ready` / `forgetDevice` / switching unit), and this says whether we may
  /// spend one more attempt right now. Spending it clears the flag; if that
  /// attempt also comes up silent, [attemptEnded] counts it as usual and the stall
  /// stands.
  /// 🔴 **Spent, not "armed".** The first shape of this was a bool set by the
  /// trigger and cleared by the attempt — which deduped nothing, because arming
  /// and spending happen in the same instant. Coming back to the devices page
  /// raises `resumed` AND a scan back to back, so that version fired twice for
  /// one user action. The test `one-shot:` is that bug.
  ///
  /// So the flag records that this stall run has already had its automatic
  /// attempt. It is cleared by:
  ///   - the app going to the background — the next foreground visit is a new
  ///     user moment, and "切出去再回來會自動再試" is what the card now promises;
  ///   - `ready` / `forgetDevice` / switching unit, i.e. wherever the run's own
  ///     memory is cleared, because then there is no run left to have spent.
  ///
  /// ⛔ It is deliberately NOT cleared by a new failure: that would let a
  /// streaming scan (results arrive repeatedly while the page is open) fire an
  /// attempt, count the failure, and immediately qualify for another.
  bool _stallRetrySpent = false;

  /// The unit that may be tried once more by itself (FB-113), or null: nothing
  /// has stalled, this run has had its attempt, or nobody owns it.
  String? get stallRetryTarget {
    if (!stalled) return null;
    if (_stallRetrySpent) return null;
    return _setupFailuresDeviceId;
  }

  /// The attempt [stallRetryTarget] offered is being made.
  void spendStallRetry() => _stallRetrySpent = true;

  /// The app went away, which is what makes the next return a new moment.
  void renewStallRetry() => _stallRetrySpent = false;

  /// True once this attempt got as far as `connected`. Distinguishes a setup
  /// that failed from a connect that never landed — the latter is already
  /// handled by [maxReconnectAttempts] and must not be counted twice.
  bool _reachedConnected = false;

  /// See [_reachedConnected]; the reconnect ladder asks too.
  bool get reachedConnected => _reachedConnected;

  /// True when the drop currently in progress is one WE asked the platform for.
  ///
  /// FB-72: [_setupFailuresSinceReady] used to count any attempt that reached
  /// `connected` and left without `ready`, WHOEVER ended it — and the app ends
  /// a great many of them itself. [BleService.connect] opens with
  /// `await disconnect()`, so a second tap on the connect button tears the
  /// first attempt down before it can finish its GATT setup. Three quick taps
  /// therefore reached [maxSetupFailures] on their own, and the give-up card
  /// appeared for a unit that was fine: in `2026.08.13/007` the very next
  /// session came up `ready`, and in `2026.08.14/001` half of a
  /// `gatt setup stalled: 3`/`4` pair was made of taps rather than of faults.
  ///
  /// [BleLinkState.disconnecting] is the marker because it is emitted from
  /// exactly one place — [BleService.disconnect] — and nothing else in the app
  /// can produce it. Every drop we did NOT ask for (a discovery that timed out,
  /// a peripheral that went away, a radio that dropped the link) arrives as a
  /// bare `disconnected` out of the teardown path, so a real stall still
  /// counts. That is the FB-51/FB-52 exit, and it is deliberately untouched.
  ///
  /// Scoped to one attempt: set at `disconnecting`, read once at
  /// `disconnected`, and cleared at both — plus at `connecting`, so a new
  /// attempt can never inherit the previous one's excuse.
  bool _selfInitiatedDrop = false;

  /// [connect] was asked for [deviceId]; [requestedId] is the saved record's id
  /// when that differs. The backoff starts over on every such call.
  ///
  /// FB-52: but the SETUP-failure run only resets when the target changes.
  /// Tapping connect again on the same unit is the user retrying the thing
  /// that just failed three times; treating it as a clean slate is exactly how
  /// `2026.08.03/003` kept the give-up path out of reach for fourteen minutes.
  ///
  /// Compared against [_setupFailuresDeviceId] and NOT against
  /// `_desiredDeviceId`: the latter is nulled by [disconnect], so on every
  /// path that leaves and re-enters through it — [reconnectCurrent], i.e. the
  /// give-up card's own button — the comparison was against null and always
  /// said "different unit".
  void beginRun(String deviceId, {String? requestedId}) {
    if (_setupFailuresDeviceId != deviceId) {
      _setupFailuresSinceReady = 0;
      _reachFailuresSinceReady = 0; // design 0087 — switching device clears both
      _stallRetrySpent = false; // FB-113 — no run left to have spent
      _setupFailuresDeviceId = deviceId;
    }
    // FB-87 ①: in the same breath, always — including when the id did not
    // change, because the same unit can be reached with and without a rebind
    // and a leftover requested id would attribute this run to a page the user
    // is no longer on.
    _setupFailuresRequestedId = requestedId == deviceId ? null : requestedId;
  }

  /// A connect to the run's unit failed with [code].
  ///
  /// design 0087 §3.4 — count it only when the reason is "we could not
  /// reach the unit". A radio that is off or a permission that was
  /// refused is NOT that, and letting either of them latch would put
  /// "check the unit is nearby and powered" on screen — three
  /// instructions that cannot work with the radio down. The give-up
  /// hints were split for the same reason (connection_failure.dart:71).
  void countReachFailure(String code) {
    if (kReachFailureCodes.contains(code)) _reachFailuresSinceReady++;
  }

  /// The link reports `connecting`.
  void attemptStarted() {
    _reachedConnected = false;
    // FB-72: a fresh attempt owns none of the previous one's teardown.
    _selfInitiatedDrop = false;
  }

  /// The link reports `connected`.
  void attemptConnected() => _reachedConnected = true;

  /// The link reports `disconnecting`.
  ///
  /// FB-72: only [BleService.disconnect] emits this, so it is the app saying
  /// "I am ending this link" — whether the user pressed disconnect or a new
  /// `connect()` superseded the attempt in flight. See [_selfInitiatedDrop].
  void dropRequested() => _selfInitiatedDrop = true;

  /// The link reports `disconnected`. [cameUp] is whether this attempt ever
  /// reached `ready`.
  ///
  /// FB-52: counts a connection that came up and said nothing.
  AttemptEnd attemptEnded({required bool cameUp}) {
    final reachedConnected = _reachedConnected;
    _reachedConnected = false;
    // FB-72: and WHO ended it, read and spent in the same breath — the flag
    // describes this drop only, and leaving it set would excuse the next one.
    final selfInitiated = _selfInitiatedDrop;
    _selfInitiatedDrop = false;
    if (!reachedConnected || cameUp) return AttemptEnd.notASetupFailure;
    // FB-72: "said nothing" means the link went quiet on its own. An attempt
    // WE cut short never got to say anything, which is not the same fact and
    // must not be filed as one — see [_selfInitiatedDrop].
    //
    // The run is not cleared either — only `ready` does that. A tap that
    // interrupts round two leaves the count at two, so the unit still owes
    // one genuine silent connection before the card appears.
    if (selfInitiated) return AttemptEnd.endedByUs;
    _setupFailuresSinceReady++;
    return stalled ? AttemptEnd.stalled : AttemptEnd.counted;
  }

  /// The link reports `ready`.
  ///
  /// FB-52: `ready` is the ONLY thing that clears this one. Not a manual
  /// connect, not a new attempt — coming up is the only evidence that the
  /// run of failures has actually ended.
  void endRun() {
    _setupFailuresSinceReady = 0;
    _stallRetrySpent = false; // FB-113 — the run is over, so is its attempt
    // design 0087: `ready` is the only evidence the run of unreachable
    // attempts has actually ended, exactly as for the setup run above.
    _reachFailuresSinceReady = 0;
  }

  /// Forget everything about [deviceId]'s failures. True when there was
  /// something to forget.
  bool forget(String deviceId) {
    var changed = false;
    // design 0088: this unit's entries only. Before the map this had to test
    // `_lastError` first because the clear it called was global — the test is
    // now inside `clearErrorFor`, and the radio entry is untouched by
    // construction.
    if (clearErrorFor(deviceId)) changed = true;
    if (ownsRun(deviceId)) {
      _setupFailuresSinceReady = 0;
      _reachFailuresSinceReady = 0; // design 0087 — same run, same clearing point
      _stallRetrySpent = false; // FB-113 — no run left to have spent
      _setupFailuresDeviceId = null;
      _setupFailuresRequestedId = null;
      changed = true;
    }
    return changed;
  }
}
