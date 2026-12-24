/// OpenSmartBatt — is the unit that answered the one that was asked for?
///
/// Holds what a connect was asked for (the saved record's id and the address
/// on it), which frames belong to the link it asked for, what the wire has
/// said about that address, and the re-keying of the record once the two agree
/// (designs 0068, 0077 and 0078).
///
/// Taken out of [ConnectionController] (design 0118, step C2), which is its
/// only user. The controller passes in the unit it wants and the unit the
/// transport holds, and carries out what a wrong unit calls for: the error,
/// the drop, the notify. Bracketed names that are not declared in this file
/// ([connect], [disconnect], [_onTelemetrySample], …) are the controller's
/// members.
library;

import 'dart:async';

import '../models/models.dart';
import 'device_controller.dart';

/// What the identity check (design 0068 C) has been able to say about the link
/// currently held — THREE answers, not two.
///
/// 🔑 design 0078 Q4. The controller used to carry a single `_identityMismatch`
/// bool, and `false` meant two entirely different things: "we compared the
/// wire's `0x38` against the saved record and they agree" and "we have not
/// compared anything — no record, no address on that record, or no `0x38` has
/// arrived yet". Nothing downstream could tell a verified link from an
/// unverifiable one, so nothing downstream could act on verification at all.
///
/// FB-93 (design 0077 Q1) is the caller that needs the distinction, which is
/// why it is added here rather than there: both features read the same few
/// lines of [LinkIdentity.verify], and splitting the change
/// across two releases would mean touching that method twice.
///
/// ⚠️ [verified] is a statement about THIS link, not about the unit: it is
/// reset by every [ConnectionController.connect]. And [unchecked] is not a
/// weaker [mismatch] — a first connect has no yardstick, only something to
/// learn, and treating "cannot tell" as "wrong unit" is precisely the naive
/// implementation design 0068 warns about.
enum IdentityVerdict {
  /// Nothing to compare yet (or ever): no saved record, no stored MAC on it, or
  /// no `0x38` frame so far. The state every connection starts in.
  unchecked,

  /// The wire's `0x38` matched the address the saved record holds. Positive:
  /// this link has been shown to be the unit that was asked for.
  verified,

  /// The wire's `0x38` disagreed with the saved record. The link is dropped and
  /// `wrong_device` is filed; see [LinkIdentity.verify]. Until
  /// the next [ConnectionController.connect] nothing that link sends is
  /// persisted or shown as `liveMac` (2026-12-24 review).
  mismatch,
}

/// What [ConnectionController] knows about who is on the other end of its link.
class LinkIdentity {
  LinkIdentity({
    required this.devices,
    required this.log,
    required this.onRebound,
    required this.onWrongUnit,
  });

  /// The saved records: where the expected address is read, and what a rebind
  /// writes to. Null in harnesses that have none; nothing is checked then.
  final DeviceController? devices;

  /// Writes a line to the diagnostic log, filed under `deviceId`.
  final void Function(String message, {String? deviceId}) log;

  /// A saved record moved from `oldId` to `newId`.
  final void Function(String oldId, String newId) onRebound;

  /// The unit on this link is not `asked`, the one the user asked for. Called
  /// once per connect, after the line in the log.
  final void Function(String? asked) onWrongUnit;

  /// The MAC the SAVED RECORD we were asked to dial says this unit has — the
  /// yardstick [verify] measures the wire's `0x38` against.
  ///
  /// 🔴 design 0068 (C). Null in the two cases where there is nothing to check:
  /// the target has no saved record, or the record has never seen a `0x38` (its
  /// FIRST connect). **This mechanism cannot protect a first connection**, and
  /// that limit is inherent — the yardstick is learned from the wire.
  String? _expectedMac;

  /// The SAVED record's id, when it is not the id we actually dialled.
  ///
  /// Non-null only after an iOS rebind ([connectToSaved]). It is what the user
  /// asked for and what every screen is keyed by, so it is the id a failure has
  /// to be reported under — see [verify] and [ConnectionError].
  String? _requestedDeviceId;

  /// design 0077 R6 — one rebind per connection, matching the one-shot shape
  /// [_identity] already has. Reset wherever [_requestedDeviceId] is set, so a
  /// second attempt on the same link cannot re-enter the transaction.
  bool _rebindAttempted = false;

  /// What the identity check has been able to say about the link in hand.
  ///
  /// One identity REPORT per connection: the check runs on every telemetry
  /// sample (~5 Hz) and the answer cannot change within one link, so
  /// [IdentityVerdict.mismatch] is also the "already reported" latch.
  ///
  /// design 0078 Q4 replaced the `bool _identityMismatch` this used to be. One
  /// field with three states rather than two booleans, deliberately: "verified"
  /// and "mismatched" are answers to the SAME question, and this codebase has
  /// already paid for keeping one piece of state in two places.
  IdentityVerdict _identity = IdentityVerdict.unchecked;

  /// The answer so far. What it may be used for is on
  /// [ConnectionController.identityVerdict].
  IdentityVerdict get verdict => _identity;

  /// See [_requestedDeviceId]. A connect that fails is filed under it as well.
  String? get requestedDeviceId => _requestedDeviceId;

  /// The last foreign device id the controller refused a frame from, or null
  /// while frames are arriving from the expected link (design 0078 G1).
  ///
  /// Exists only so the diagnostic line is written ONCE per run of foreign
  /// frames instead of at the 5 Hz they arrive at: a 3.2 s teardown window is
  /// ~16 frames, and sixteen identical lines would bury the one fact worth
  /// having.
  String? _foreignFrameFrom;

  /// [connect] is going for [deviceId]; [requestedId] is the saved record's id
  /// when that differs.
  void expectUnit(String deviceId, {String? requestedId}) {
    // design 0068 (C): who we were ASKED for, and what that record says this
    // unit's address is. Read from the requested record and not from
    // `deviceId`, because on a rebind the record still lives under the old id —
    // the same reason [connect] takes a `seedClass`.
    _requestedDeviceId = requestedId == deviceId ? null : requestedId;
    _rebindAttempted = false; // design 0077 R6 — per connection
    _expectedMac = devices?.deviceFor(requestedId ?? deviceId)?.mac;
    _identity = IdentityVerdict.unchecked;
    // design 0078 G1: a fresh target means the previous run of refused frames
    // (if any) is over, so the next one gets its own diagnostic line.
    _foreignFrameFrom = null;
  }

  /// Is this frame from the link we are currently asking for?
  ///
  /// 🔴 FB-88 / design 0078. Switching from unit A to unit B replaces the
  /// target SYNCHRONOUSLY in [connect] (`_desiredDeviceId`, `_expectedMac`) and
  /// then tears A's link down ASYNCHRONOUSLY; A keeps sending for the length of
  /// that teardown — 49 ms and 3,240 ms in the two field captures — so A's
  /// frames arrive while B is the yardstick. Six device switches in
  /// `2026.08.18/008` produced two `wrong_device` drops that way, one of them
  /// 20 ms after the tap, which is less time than a BLE connect plus service
  /// discovery plus a `0x38` read physically takes. The unit was never wrong;
  /// the frame was never B's.
  ///
  /// TWO ways of saying "I cannot tell", and BOTH let the frame through:
  ///
  /// * **G2 — the sample does not say (`deviceId == null`).** Every sample a
  ///   test builds by hand is like this, and 45 test files publish samples on
  ///   their own stubbed `telemetry` stream. Dropping those would break them in
  ///   BEHAVIOUR rather than at compile time, which is the worse of the two
  ///   failure modes by a distance — a suite that still passes while testing
  ///   nothing. This is not the gate being lenient: the real transport stamps
  ///   every frame it publishes (`ble_service.dart`, `_onNotify`), and that is
  ///   pinned by its own guard test rather than left to trust, which is the
  ///   price of letting null through here.
  /// * **G3 — we have no target (`_desiredDeviceId == null`).** [disconnect]
  ///   clears it, so a frame still in flight after a manual disconnect has
  ///   nothing to be compared with. Refusing it would be a guess, and the
  ///   guard's whole point is to stop guessing about attribution.
  ///
  /// G3, on WHICH target: `_desiredDeviceId`, not `_ble.connectedDeviceId` and
  /// not `_expectedMac`.
  ///
  /// * `_desiredDeviceId` is written synchronously by [connect] before it
  ///   awaits anything, so throughout the whole teardown window it already
  ///   names B — which is exactly the interval that needs an answer. It is also
  ///   the id a take-back sets when iOS hands a restored link back
  ///   ([ConnectionController.takingBackId]), so the cold-start path is covered
  ///   rather than left fail-open.
  /// * `_ble.connectedDeviceId` would REPRODUCE the bug rather than catch it.
  ///   It reads `_current?.device?.remoteId`, and `BleService.connect` awaits
  ///   the platform disconnect of the previous link BEFORE it re-points
  ///   `_current` — so for the whole teardown window the service still answers
  ///   with A, the very unit whose frames need refusing. (Once `_teardown`
  ///   nulls `device` it answers null instead, which fails open. It is never
  ///   the id we want, in either phase.) Pinned by T2b.
  /// * `_expectedMac` is the wire address, a different namespace from the
  ///   platform id the frame is stamped with (an NSUUID on iOS), and it is the
  ///   yardstick this gate exists to protect. Comparing against it would be
  ///   circular.
  ///
  /// [want] is that target, the controller's `_desiredDeviceId`.
  bool sampleIsFromCurrentLink(TelemetrySample s, {required String? want}) {
    final from = s.deviceId;
    // G2 — see above. Absence of a claim is not a claim of absence.
    if (from == null) return true;
    // G3 — nothing to compare against.
    if (want == null) return true;
    if (from == want) {
      _foreignFrameFrom = null;
      return true;
    }
    // Once per run, not once per frame (see [_foreignFrameFrom]). Filed under
    // the unit we ASKED for, matching how every other line in the controller
    // is scoped; both ids are hashed because a diagnostic line is exported
    // material (design 0027 §3.1).
    if (_foreignFrameFrom != from) {
      _foreignFrameFrom = from;
      log(
          'telemetry from ${shortDeviceHash(from)} ignored: this link is '
          '${shortDeviceHash(want)} — the previous connection is still '
          'tearing down (FB-88)',
          deviceId: want);
    }
    return false;
  }

  /// Two MACs, one machine? Compared case-insensitively and trimmed, because
  /// the two sides reach us by different routes — one off the wire now, one out
  /// of SQLite from an earlier build — and `0x38` is ASCII text (§8.2.3), not
  /// bytes.
  static bool sameMac(String a, String b) =>
      a.trim().toUpperCase() == b.trim().toUpperCase();

  /// Is the unit that just answered the unit the user asked for? (design 0068 C)
  ///
  /// 🔴 WHY THIS EXISTS. On iOS the saved id can be REBOUND to another unit
  /// advertising the same name, and same-name units are not hypothetical: two
  /// capacitors both advertise `RCE-SCAP_II` and `2026.08.14/004` §5 S1 is a
  /// wire-level capture of the app connecting to the wrong one of them, three
  /// times, reaching `ready` each time. `saved_device.dart` states the cost of
  /// that in its own comment — *"silent, and indistinguishable afterwards"*.
  /// This is what stops it being silent.
  ///
  /// 🔑 The check has to live HERE and not in the scan, and that is the whole
  /// shape of design 0068: iOS hands an app no MAC before a connection and the
  /// advertisement carries no identity at all — no serial, no address, just a
  /// name that does not distinguish two units and five bytes of live
  /// measurement (`docs/knowledges/advertisement-payload.md`, two captures, six
  /// units). `0x38` is the first moment identity exists, so it is the first
  /// moment it can be checked.
  ///
  /// ⚠️ It cannot protect a FIRST connect: with no stored MAC there is no
  /// yardstick, only something to learn. That is a property of the problem.
  /// design 0077 §6.2 — the six preconditions, then re-key the saved record.
  ///
  /// Called only from the verified branch of [verify], which is
  /// already R2 (a `0x38` arrived), R3 (it matched) and R4 (there was something
  /// to match it against — a record with no stored MAC never reaches there).
  /// What is left here is R1, R5 and R6.
  ///
  /// 🔴 **R4 is why a first-time device is never rebound, and that is a ruling,
  /// not an oversight** (Q2). Those units keep the FB-93 symptom. The
  /// alternative is re-keying on the strength of a name two units share — which
  /// is FB-25, and it moved a unit's history onto another one.
  ///
  /// ⚠️ Fire-and-forget: this runs on the ~5 Hz telemetry path and must not
  /// hold it. A failed transaction leaves the record on its old id, which is
  /// today's behaviour — the symptom, not a new failure.
  void _maybeRebindSavedRecord(String wireMac, {required String? dialled}) {
    if (_rebindAttempted) return; // R6
    // R1 — only a rebind needs re-keying. `_requestedDeviceId` is non-null
    // exactly when the id we dialled differs from the one the user's record is
    // keyed by, which is the definition of the situation FB-93 describes.
    final asked = _requestedDeviceId;
    if (asked == null || dialled == null || asked == dialled) return;
    final devices = this.devices;
    if (devices == null) return;
    _rebindAttempted = true;
    // 0077 §6.4 — the audit line goes out BEFORE the write, because a field
    // log is the only thing that can ever say whether a rebind was right, and
    // there has been exactly one rebind in the whole corpus to learn from.
    // Hashed, like every other id on this path (design 0027 §3.1).
    log(
        'rebind: re-keying saved record ${shortDeviceHash(asked)} '
        '-> ${shortDeviceHash(dialled)} (wire mac ${shortDeviceHash(wireMac)} '
        'matched the stored one)',
        deviceId: asked);
    unawaited(devices.rebind(asked, dialled).then((ok) {
      if (ok) onRebound(asked, dialled);
      if (!ok) {
        // R5 lost a race, or the record went away. Say so — a silent no-op
        // here would leave the log claiming a rebind that never happened.
        log('rebind: not applied (target id already saved, or record gone)',
            deviceId: asked);
      }
    }).catchError((Object e) {
      log('rebind failed: $e', deviceId: asked);
    }));
  }

  /// The design 0068 (C) check itself; the reasoning is in the comment above
  /// [_maybeRebindSavedRecord], which it shares.
  ///
  /// Returns false when this link has been judged to be the WRONG unit —
  /// on this sample or an earlier one — and true otherwise, "cannot tell"
  /// included. False means nothing from this link may be attributed to the
  /// record it was dialled under (2026-12-24 review); [_identity] is reset only
  /// by [connect], so the answer holds for the whole teardown window.
  ///
  /// [want] is the unit the controller is after, [held] the one whose handle
  /// the transport has.
  bool verify(TelemetrySample s,
      {required String? want, required String? held}) {
    if (_identity == IdentityVerdict.mismatch) return false;
    final expected = _expectedMac;
    final actual = s.mac;
    // The two "cannot tell" cases, and they stay [IdentityVerdict.unchecked]
    // rather than becoming a weak pass (design 0078 Q4): no yardstick on the
    // saved record, and no `0x38` on this frame. A reader of [identityVerdict]
    // must be able to tell "shown to be the right unit" from "never asked".
    if (expected == null || expected.isEmpty) return true;
    if (actual == null || actual.isEmpty) return true;
    if (sameMac(expected, actual)) {
      // 🆕 design 0078 Q4 — the POSITIVE signal, the whole of what this case
      // adds. Previously this was a bare `return` and the absence of a mismatch
      // was the only trace, which is why nothing could act on verification.
      //
      // ⚠️ No `notifyListeners()` here, deliberately: Q4 asks for a new SIGNAL
      // and explicitly not for a behaviour change, and this method runs at
      // ~5 Hz on a path that already notifies when it has something to say. The
      // consumer that wants this on screen is FB-93 (design 0077 Q1); it can
      // add the notification together with the surface that reads it.
      _identity = IdentityVerdict.verified;
      // 🆕 design 0077 Q1 (FB-93) — the consumer design 0078 Q4 was written for.
      // THIS INSTANT AND NO OTHER: not `connect()` returning, not `ready`, not
      // "no mismatch so far". The first three all sit inside or before the race
      // window §5 describes; this one is the only moment the app holds a
      // hardware address off the wire and has compared it with the one it
      // stored.
      _maybeRebindSavedRecord(actual, dialled: held ?? want);
      return true;
    }
    _identity = IdentityVerdict.mismatch;
    // Filed under what the USER asked for — the saved record's id, which is the
    // id their screen is keyed by. Filing it under the id we dialled would put
    // the report on a unit they never chose (FB-87 ①).
    final asked = _requestedDeviceId ?? want;
    // Both addresses hashed, like every other id in this log: the export path
    // hashes MACs (design 0027 §3.1) and a diagnostic line is exported material.
    log(
        'identity mismatch: saved record says ${shortDeviceHash(expected)}, '
        'wire says ${shortDeviceHash(actual)} — dropping the link',
        deviceId: asked);
    onWrongUnit(asked);
    return false;
  }
}
